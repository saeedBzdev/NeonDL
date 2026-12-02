import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/archiver.dart';
import '../core/fmt.dart';
import '../services.dart';
import 'browser_page.dart';
import 'theme.dart';
import '../l10n/l10n.dart';

class ArchivePage extends StatefulWidget {
  final Services services;
  const ArchivePage({super.key, required this.services});
  @override
  State<ArchivePage> createState() => _ArchivePageState();
}

class _ArchiveInfo {
  final String dir, url, start;
  final int pages, bytes;
  final DateTime date;
  _ArchiveInfo(this.dir, this.url, this.start, this.pages, this.bytes, this.date);
}

class _ArchivePageState extends State<ArchivePage> {
  final _url = TextEditingController();
  final _pages = TextEditingController(text: '1');
  double _depth = 2;
  bool _sameHost = true;
  WebArchiver? _run;
  ArchiveProgress? _prog;
  List<_ArchiveInfo> _list = [];

  String get _root => widget.services.archiveDir;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = Directory(_root);
    final out = <_ArchiveInfo>[];
    if (await d.exists()) {
      await for (final e in d.list()) {
        final meta = File('${e.path}/.neondl_archive.json');
        if (e is Directory && await meta.exists()) {
          try {
            final j = jsonDecode(await meta.readAsString());
            out.add(_ArchiveInfo(e.path, j['url'], j['start'], j['pages'], j['bytes'], DateTime.fromMillisecondsSinceEpoch(j['date'])));
          } catch (_) {}
        }
      }
    }
    out.sort((a, b) => b.date.compareTo(a.date));
    if (mounted) setState(() => _list = out);
  }

  Future<void> _start() async {
    var u = _url.text.trim();
    if (u.isEmpty) return;
    if (!u.contains('://')) u = 'https://$u';
    final uri = Uri.tryParse(u);
    if (uri == null || uri.host.isEmpty) return;
    final maxPages = (int.tryParse(_pages.text.trim()) ?? 1).clamp(1, 5000);
    final stamp = DateTime.now();
    final dir = '$_root/${uri.host}-${stamp.millisecondsSinceEpoch ~/ 1000}';
    final m = widget.services.manager;
    final a = WebArchiver(uri, dir,
        maxPages: maxPages,
        maxDepth: _depth.round(),
        sameHostOnly: _sameHost,
        proxy: m.settings.proxy,
        userAgent: m.settings.userAgent,
        onProgress: (p) {
          if (mounted) setState(() => _prog = p);
        });
    setState(() {
      _run = a;
      _prog = a.progress;
    });
    try {
      final start = await a.run();
      await File('$dir/.neondl_archive.json').writeAsString(jsonEncode({
        'url': uri.toString(),
        'start': start,
        'pages': a.progress.pages,
        'bytes': a.progress.bytes,
        'date': stamp.millisecondsSinceEpoch,
      }));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{n} صفحه برای مشاهده آفلاین ذخیره شد', {'n': fa(a.progress.pages)}))));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('خطا: {e}', {'e': e}))));
    } finally {
      if (mounted) setState(() => _run = null);
      _load();
    }
  }

  void _open(_ArchiveInfo i) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (c) => Scaffold(
        body: SafeArea(child: BrowserPage(services: widget.services, localFile: '${i.dir}/${i.start}')),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final pr = _prog;
    return ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 40), children: [
      TextField(
        controller: _url,
        textDirection: TextDirection.ltr,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(labelText: tr('آدرس سایت یا صفحه'), prefixIcon: Icon(Icons.public_rounded)),
      ),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _pages,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('حداکثر صفحات (۱ = فقط همین صفحه)')),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('عمق لینک‌ها: {n}', {'n': fa(_depth.round())}), style: TextStyle(color: p.muted, fontSize: 12.5)),
            Slider(value: _depth, min: 1, max: 6, divisions: 5, onChanged: (v) => setState(() => _depth = v)),
          ]),
        ),
      ]),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _sameHost,
        onChanged: (v) => setState(() => _sameHost = v),
        title: Text(tr('فقط صفحات همین دامنه')),
      ),
      const SizedBox(height: 6),
      _run == null
          ? FilledButton.icon(onPressed: _start, icon: const Icon(Icons.archive_rounded), label: Text(tr('ذخیره برای مشاهده آفلاین')))
          : OutlinedButton.icon(
              onPressed: () => _run?.cancel(), icon: const Icon(Icons.stop_rounded), label: Text(tr('توقف'))),
      if (_run != null && pr != null) ...[
        const SizedBox(height: 14),
        const NeonBar(0, indeterminate: true),
        const SizedBox(height: 8),
        Text(fa(tr('صفحه: {p} · فایل: {f} · {size} · خطا: {e}', {'p': pr.pages, 'f': pr.assets, 'size': sz(pr.bytes), 'e': pr.failed})), style: TextStyle(color: p.muted)),
        Text(pr.current, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: TextStyle(color: p.muted, fontSize: 11)),
      ],
      SectionTitle(tr('آرشیوهای ذخیره‌شده')),
      if (_list.isEmpty) Text(tr('هنوز آرشیوی نساخته‌ای.'), style: TextStyle(color: p.muted)),
      for (final i in _list)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Card(
            child: ListTile(
              onTap: () => _open(i),
              leading: const NeonTile(Icons.public_rounded, Neon.purple, size: 40),
              title: Text(Uri.parse(i.url).host, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(fa(tr('{n} صفحه · {size} · {date}', {'n': i.pages, 'size': sz(i.bytes), 'date': jalaliStr(i.date)})), style: TextStyle(color: p.muted, fontSize: 12)),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: Neon.red),
                onPressed: () async {
                  await Directory(i.dir).delete(recursive: true);
                  _load();
                },
              ),
            ),
          ),
        ),
    ]);
  }
}
