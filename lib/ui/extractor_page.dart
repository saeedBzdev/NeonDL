import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/fmt.dart';
import '../core/links.dart';
import '../core/net.dart';
import '../services.dart';
import 'browser_page.dart' show linkIcon, linkColor;
import 'theme.dart';
import '../l10n/l10n.dart';

/// Fetches a page and lists every downloadable link on it.
Future<List<FoundLink>> scrapePage(String url, Services s) async {
  final m = s.manager;
  final client = buildClient(proxy: m.settings.proxy, userAgent: m.settings.userAgent);
  try {
    final req = await client.getUrl(Uri.parse(url));
    applyHeaders(req, userAgent: m.settings.userAgent);
    final res = await req.close().timeout(const Duration(seconds: 30));
    final bb = await res.fold<BytesBuilder>(BytesBuilder(copy: false), (b, d) => b..add(d)).timeout(const Duration(seconds: 60));
    final body = utf8.decode(bb.takeBytes(), allowMalformed: true);
    final finalUrl = res.redirects.isNotEmpty ? Uri.parse(url).resolve(res.redirects.last.location.toString()).toString() : url;
    return extractLinks(body, finalUrl);
  } finally {
    client.close(force: true);
  }
}

class ExtractorPage extends StatefulWidget {
  final Services services;
  const ExtractorPage({super.key, required this.services});
  @override
  State<ExtractorPage> createState() => _ExtractorPageState();
}

class _ExtractorPageState extends State<ExtractorPage> {
  final _url = TextEditingController();
  List<FoundLink> _links = [];
  final Set<String> _sel = {};
  final Set<LinkType> _types = {LinkType.video, LinkType.audio, LinkType.document, LinkType.archive, LinkType.app, LinkType.stream, LinkType.torrent};
  bool _busy = false;
  String? _err;

  Future<void> _scrape() async {
    var u = _url.text.trim();
    if (u.isEmpty) return;
    if (!u.contains('://')) u = 'https://$u';
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final l = await scrapePage(u, widget.services);
      setState(() {
        _links = l;
        _sel
          ..clear()
          ..addAll(l.where((x) => _types.contains(x.type)).map((x) => x.url));
      });
    } catch (e) {
      setState(() => _err = '$e'.split('\n').first);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(bool start) async {
    final urls = _visible.where((l) => _sel.contains(l.url)).map((l) => l.url).toList();
    if (urls.isEmpty) return;
    final page = _url.text.trim();
    final n = await widget.services.manager
        .addUrls(urls, startNow: start, headers: {if (page.startsWith('http')) 'Referer': page});
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(start ? tr('{n} دانلود شروع شد', {'n': fa(n)}) : tr('{n} دانلود به صف اضافه شد', {'n': fa(n)}))));
  }

  List<FoundLink> get _visible => _links.where((l) => _types.contains(l.type)).toList();

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final vis = _visible;
    final counts = <LinkType, int>{};
    for (final l in _links) {
      counts[l.type] = (counts[l.type] ?? 0) + 1;
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _url,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              onSubmitted: (_) => _scrape(),
              decoration: InputDecoration(labelText: tr('آدرس صفحه'), prefixIcon: Icon(Icons.travel_explore_rounded)),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _busy ? null : _scrape,
            child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('Scrape Links')),
          ),
        ]),
      ),
      if (_err != null) Padding(padding: const EdgeInsets.all(8), child: Text(_err!, style: const TextStyle(color: Neon.red))),
      if (_links.isNotEmpty)
        SizedBox(
          height: 40,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 14), children: [
            for (final t in LinkType.values.where((t) => counts.containsKey(t)))
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: FilterChip(
                  label: Text('${linkTypeFa(t)} (${counts[t]})'),
                  selected: _types.contains(t),
                  onSelected: (v) => setState(() => v ? _types.add(t) : _types.remove(t)),
                ),
              ),
          ]),
        ),
      Expanded(
        child: _links.isEmpty
            ? Center(
                child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const NeonTile(Icons.travel_explore_rounded, Neon.green, size: 70),
                  const SizedBox(height: 14),
                  Text(tr('آدرس یک صفحه را بده تا همه‌ی لینک‌های قابل‌دانلود (ویدیو، صوت، سند، آرشیو…) پیدا شوند.'),
                      textAlign: TextAlign.center, style: TextStyle(color: p.muted)),
                ]),
              ))
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 100),
                itemCount: vis.length,
                itemBuilder: (c, i) {
                  final l = vis[i];
                  return CheckboxListTile(
                    value: _sel.contains(l.url),
                    onChanged: (v) => setState(() => v! ? _sel.add(l.url) : _sel.remove(l.url)),
                    secondary: NeonTile(linkIcon(l.type), linkColor(l.type), size: 38),
                    title: Text(l.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                    subtitle: Text(l.url, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: TextStyle(fontSize: 11, color: p.muted)),
                  );
                },
              ),
      ),
      if (_links.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
          child: Row(children: [
            TextButton(
                onPressed: () => setState(() => _sel.length == vis.length ? _sel.clear() : _sel.addAll(vis.map((l) => l.url))),
                child: Text('${_sel.length}/${vis.length}')),
            const Spacer(),
            OutlinedButton(onPressed: () => _add(false), child: Text(tr('افزودن به صف'))),
            const SizedBox(width: 8),
            FilledButton(onPressed: () => _add(true), child: Text(tr('دانلود'))),
          ]),
        ),
    ]);
  }
}
