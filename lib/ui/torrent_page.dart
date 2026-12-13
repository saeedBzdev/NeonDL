import 'dart:io';

import 'package:dtorrent_parser/dtorrent_parser.dart';
import 'package:material_ui/material_ui.dart';

import '../core/fmt.dart';
import '../core/models.dart';
import '../core/net.dart';
import '../core/torrent.dart';
import '../services.dart';
import 'downloads_page.dart';
import 'home.dart';
import 'task_sheet.dart';
import 'theme.dart';
import '../l10n/l10n.dart';

class TorrentPage extends StatefulWidget {
  final Services services;
  const TorrentPage({super.key, required this.services});
  static final pendingMagnet = ValueNotifier<String?>(null);
  @override
  State<TorrentPage> createState() => _TorrentPageState();
}

class _TorrentPageState extends State<TorrentPage> {
  final _in = TextEditingController();
  bool _busy = false;
  String? _status;
  List<File> _localTorrents = [];

  Services get s => widget.services;

  @override
  void initState() {
    super.initState();
    _scanLocal();
    TorrentPage.pendingMagnet.addListener(_pending);
    _pending();
  }

  @override
  void dispose() {
    TorrentPage.pendingMagnet.removeListener(_pending);
    super.dispose();
  }

  void _pending() {
    final m = TorrentPage.pendingMagnet.value;
    if (m == null) return;
    TorrentPage.pendingMagnet.value = null;
    _in.text = m;
    WidgetsBinding.instance.addPostFrameCallback((_) => _add());
  }

  Future<void> _scanLocal() async {
    final dirs = <String>{s.manager.settings.saveDir, Directory(s.manager.settings.saveDir).parent.path};
    final out = <File>[];
    for (final d in dirs) {
      try {
        await for (final e in Directory(d).list()) {
          if (e is File && e.path.toLowerCase().endsWith('.torrent')) out.add(e);
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _localTorrents = out);
  }

  Future<void> _add() async {
    final text = _in.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final dir = Directory('${s.dataDir}/torrents');
      await dir.create(recursive: true);
      String path;
      String? magnet;
      if (text.startsWith('magnet:')) {
        final m = parseMagnet(text);
        if (m == null) throw tr('لینک مگنت نامعتبر است');
        magnet = text;
        setState(() => _status = tr('در حال دریافت اطلاعات تورنت از شبکه (DHT/Tracker)…'));
        final bytes = await fetchMagnetMetadata(m);
        path = '${dir.path}/${m.infoHash}.torrent';
        await File(path).writeAsBytes(bytes);
      } else if (text.startsWith('http')) {
        setState(() => _status = tr('در حال دریافت فایل تورنت…'));
        final c = buildClient(proxy: s.manager.settings.proxy);
        try {
          final req = await c.getUrl(Uri.parse(text));
          // The client does not auto-uncompress: ask for the raw .torrent.
          req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
          final res = await req.close();
          final b = await res.fold<List<int>>([], (a, d) => a..addAll(d));
          path = '${dir.path}/${DateTime.now().millisecondsSinceEpoch}.torrent';
          await File(path).writeAsBytes(b);
        } finally {
          c.close(force: true);
        }
      } else {
        path = text;
      }
      await _select(path, magnet: magnet);
    } catch (e) {
      setState(() => _status = tr('خطا: {e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(String path, {String? magnet}) async {
    final Torrent model;
    try {
      model = await parseTorrentFile(path);
    } catch (e) {
      setState(() => _status = tr('فایل تورنت قابل خواندن نیست: {e}', {'e': e}));
      return;
    }
    if (!mounted) return;
    final sel = {for (var i = 0; i < model.files.length; i++) i};
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final size = sel.fold<int>(0, (a, i) => a + model.files[i].length);
          return AlertDialog(
            title: Text(model.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(fa(tr('{a} از {b} فایل · {size}', {'a': sel.length, 'b': model.files.length, 'size': sz(size)})), style: const TextStyle(color: Neon.cyan)),
                const SizedBox(height: 6),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (var i = 0; i < model.files.length; i++)
                      CheckboxListTile(
                        dense: true,
                        value: sel.contains(i),
                        onChanged: (v) => set(() => v! ? sel.add(i) : sel.remove(i)),
                        title: Text(model.files[i].name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                        subtitle: Text(sz(model.files[i].length), style: const TextStyle(fontSize: 11.5)),
                      ),
                  ]),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('لغو'))),
              FilledButton(onPressed: sel.isEmpty ? null : () => Navigator.pop(c, true), child: Text(tr('شروع دانلود'))),
            ],
          );
        },
      ),
    );
    if (ok != true) return;
    final m = s.manager;
    m.add(
      DownloadTask(
        id: m.newId(),
        url: magnet ?? path,
        magnet: magnet,
        torrentFile: path,
        torrentSelected: sel.length == model.files.length ? [] : (sel.toList()..sort()),
        kind: TaskKind.torrent,
        fileName: model.name,
        saveDir: m.settings.saveDir,
        totalBytes: sel.fold<int>(0, (a, i) => a + model.files[i].length),
      ),
    );
    _in.clear();
    setState(() => _status = tr('تورنت اضافه شد ✓'));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ManagerBuilder(
      manager: s.manager,
      builder: (context) {
        final tasks = s.manager.tasks.where((t) => t.kind == TaskKind.torrent).toList();
        return ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 40), children: [
          TextField(
            controller: _in,
            textDirection: TextDirection.ltr,
            maxLines: 3,
            minLines: 1,
            decoration: InputDecoration(labelText: tr('لینک مگنت، آدرس یا مسیر فایل torrent.'), prefixIcon: Icon(Icons.share_rounded)),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _busy ? null : _add,
            icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add_rounded),
            label: Text(tr('افزودن و انتخاب فایل‌ها')),
          ),
          if (_status != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_status!, style: TextStyle(color: p.muted))),
          if (_localTorrents.isNotEmpty) ...[
            SectionTitle(tr('فایل‌های torrent. در پوشه‌ی دانلود')),
            for (final f in _localTorrents)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const NeonTile(Icons.insert_drive_file_rounded, Neon.orange, size: 38),
                title: Text(f.uri.pathSegments.last, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.chevron_left_rounded),
                onTap: () => _select(f.path),
              ),
          ],
          SectionTitle(tr('تورنت‌ها')),
          if (tasks.isEmpty)
            Text(tr('فایل‌های تورنت و لینک‌های مگنت را دانلود کن. نئون دانلود به peerها متصل می‌شود، قطعات را موازی دانلود می‌کند و فایل نهایی را می‌سازد.'),
                style: TextStyle(color: p.muted)),
          for (final t in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TaskCard(
                task: t,
                services: s,
                selected: false,
                selecting: false,
                onTap: () => showTaskSheet(context, s, t),
                onLongPress: () {},
              ),
            ),
        ]);
      },
    );
  }
}
