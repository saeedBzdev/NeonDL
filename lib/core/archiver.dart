// Web archive: saves a page (or a same-site crawl) with HTML, CSS, JS and
// images, rewriting links so it can be browsed offline.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as hp;
import 'package:path/path.dart' as p;

import 'models.dart';
import 'net.dart';
import 'sanitize.dart' show isInsideDir;

/// Maps a URL to a relative local path inside the archive folder.
/// v2.0: each decoded segment is sanitized (`%2e%2e%2f` etc. can no longer
/// escape the save folder) and the result is checked against traversal.
String localPathFor(Uri u, {bool isPage = false}) {
  var path = u.path;
  if (path.isEmpty || path.endsWith('/')) path = '${path}index.html';
  var segs = path.split('/').where((s) => s.isNotEmpty && s != '.' && s != '..').map((s) {
    try {
      s = Uri.decodeComponent(s);
    } catch (_) {}
    // re-check after decoding: an encoded `%2e%2e` decodes to `..` here
    if (s == '.' || s == '..' || s.isEmpty) return '_';
    s = s.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    if (s.startsWith('.')) s = '_${s.substring(1)}';
    if (s.length > 150) s = s.substring(0, 150);
    return s.isEmpty ? '_' : s;
  }).where((s) => s.isNotEmpty && s != '.' && s != '..').toList();
  if (segs.isEmpty) segs = ['index.html'];
  var last = segs.removeLast();
  if (u.hasQuery) {
    final h = u.query.hashCode.toUnsigned(32).toRadixString(16);
    final dot = last.lastIndexOf('.');
    last = dot > 0 ? '${last.substring(0, dot)}_$h${last.substring(dot)}' : '${last}_$h';
  }
  if (isPage && !RegExp(r'\.html?$', caseSensitive: false).hasMatch(last)) last = '$last.html';
  return [u.host, ...segs, last].join('/');
}

String relLink(String fromFile, String toFile) => p.posix.relative(toFile, from: p.posix.dirname(fromFile));

final _cssUrl = RegExp(r'''url\(\s*(['"]?)([^'")]+)\1\s*\)''');
final _cssImport = RegExp(r'''@import\s+(['"])([^'"]+)\1''');

class ArchiveProgress {
  int pages = 0;
  int assets = 0;
  int bytes = 0;
  int failed = 0;
  String current = '';
}

class WebArchiver {
  final Uri start;
  final String outDir;
  final int maxPages;
  final int maxDepth;
  final bool sameHostOnly;
  final ProxyConfig? proxy;
  final String userAgent;
  final String cookies;
  final void Function(ArchiveProgress)? onProgress;
  final progress = ArchiveProgress();
  bool _cancel = false;
  late final HttpClient _client;
  final Map<String, String> _assetMap = {}; // url -> local path
  final Map<String, String> _pageMap = {};

  WebArchiver(this.start, this.outDir,
      {this.maxPages = 1,
      this.maxDepth = 2,
      this.sameHostOnly = true,
      this.proxy,
      this.userAgent = kDefaultUA,
      this.cookies = '',
      this.onProgress});

  void cancel() => _cancel = true;

  Future<(Uint8List, String?)?> _fetch(Uri u) async {
    try {
      final req = await _client.getUrl(u);
      applyHeaders(req, cookies: cookies, userAgent: userAgent);
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode >= 400) {
        await res.drain<void>().catchError((_) {});
        return null;
      }
      final b = BytesBuilder(copy: false);
      await for (final c in res.timeout(const Duration(seconds: 30))) {
        b.add(c);
        if (b.length > 64 * 1024 * 1024) break; // cap a single file at 64 MB
      }
      return (b.takeBytes(), res.headers.contentType?.mimeType);
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String rel, List<int> data) async {
    // v2.0: hard containment check — a rewritten path can never escape outDir.
    if (!isInsideDir(outDir, p.join(outDir, rel))) return;
    final f = File(p.join(outDir, rel));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(data);
    progress.bytes += data.length;
  }

  bool _inScope(Uri u) => (u.scheme == 'http' || u.scheme == 'https') && (!sameHostOnly || u.host == start.host);

  /// Returns the local path of the start page (relative to [outDir]).
  Future<String> run() async {
    _client = buildClient(proxy: proxy, userAgent: userAgent);
    try {
      await Directory(outDir).create(recursive: true);
      final queue = <(Uri, int)>[(start.removeFragment(), 0)];
      final seen = <String>{start.removeFragment().toString()};
      // first pass: discover the pages we will save (BFS) so links between them can be rewritten
      final pages = <(Uri, String)>[];
      while (queue.isNotEmpty && pages.length < maxPages && !_cancel) {
        final (u, depth) = queue.removeAt(0);
        progress.current = u.toString();
        onProgress?.call(progress);
        final r = await _fetch(u);
        if (r == null) {
          progress.failed++;
          continue;
        }
        final (bytes, mime) = r;
        if (mime != null && !mime.contains('html')) {
          // not a page: save as an asset
          final rel = localPathFor(u);
          await _write(rel, bytes);
          _pageMap[u.toString()] = rel;
          continue;
        }
        final html = utf8.decode(bytes, allowMalformed: true);
        pages.add((u, html));
        if (depth < maxDepth && maxPages > 1) {
          final doc = hp.parse(html);
          for (final a in doc.querySelectorAll('a[href]')) {
            final href = a.attributes['href']!.trim();
            if (href.startsWith('#') || href.startsWith('javascript:') || href.startsWith('mailto:')) continue;
            Uri n;
            try {
              n = u.resolve(href).removeFragment();
            } catch (_) {
              continue;
            }
            if (!_inScope(n)) continue;
            if (RegExp(r'\.(zip|rar|7z|exe|apk|iso|mp4|mkv|mp3|pdf|dmg)$', caseSensitive: false).hasMatch(n.path)) continue;
            if (seen.add(n.toString()) && seen.length <= maxPages * 4) queue.add((n, depth + 1));
          }
        }
      }
      // only pages we actually save are linked locally; others stay absolute
      for (final (u, _) in pages) {
        _pageMap[u.toString()] = localPathFor(u, isPage: true);
      }
      for (final (u, html) in pages) {
        if (_cancel) break;
        progress.current = u.toString();
        onProgress?.call(progress);
        await _savePage(u, html);
        progress.pages++;
        onProgress?.call(progress);
      }
      return localPathFor(start, isPage: true);
    } finally {
      _client.close(force: true);
    }
  }

  Future<String?> _asset(Uri u) async {
    final key = u.removeFragment().toString();
    if (_assetMap.containsKey(key)) return _assetMap[key];
    final rel = localPathFor(u);
    _assetMap[key] = rel; // reserve (also breaks CSS import cycles)
    final r = await _fetch(u);
    if (r == null) {
      progress.failed++;
      _assetMap.remove(key);
      return null;
    }
    var (bytes, mime) = r;
    if ((mime ?? '').contains('css') || rel.toLowerCase().endsWith('.css')) {
      final css = await _rewriteCss(utf8.decode(bytes, allowMalformed: true), u, rel);
      bytes = Uint8List.fromList(utf8.encode(css));
    }
    await _write(rel, bytes);
    progress.assets++;
    onProgress?.call(progress);
    return rel;
  }

  Future<String> _rewriteCss(String css, Uri base, String fromRel) async {
    final refs = <String, String>{};
    for (final m in [..._cssUrl.allMatches(css), ..._cssImport.allMatches(css)]) {
      final raw = m.group(2)!.trim();
      if (raw.startsWith('data:') || refs.containsKey(raw)) continue;
      try {
        final local = await _asset(base.resolve(raw));
        if (local != null) refs[raw] = relLink(fromRel, local);
      } catch (_) {}
    }
    css = css.replaceAllMapped(_cssUrl, (m) {
      final r = refs[m.group(2)!.trim()];
      return r == null ? m.group(0)! : "url('$r')";
    });
    return css.replaceAllMapped(_cssImport, (m) {
      final r = refs[m.group(2)!.trim()];
      return r == null ? m.group(0)! : "@import '$r'";
    });
  }

  Future<void> _savePage(Uri u, String html) async {
    final doc = hp.parse(html);
    final rel = localPathFor(u, isPage: true);
    var base = u;
    final baseEl = doc.querySelector('base[href]');
    if (baseEl != null) {
      try {
        base = u.resolve(baseEl.attributes['href']!);
      } catch (_) {}
      baseEl.remove();
    }
    Future<void> rewrite(dom.Element e, String attr) async {
      final v = e.attributes[attr]?.trim();
      if (v == null || v.isEmpty || v.startsWith('data:') || v.startsWith('#') || v.startsWith('javascript:')) return;
      try {
        final local = await _asset(base.resolve(v));
        if (local != null) e.attributes[attr] = relLink(rel, local);
      } catch (_) {}
    }

    for (final e in doc.querySelectorAll('link[href]')) {
      final relAttr = (e.attributes['rel'] ?? '').toLowerCase();
      if (relAttr.contains('stylesheet') || relAttr.contains('icon') || relAttr.contains('preload')) {
        await rewrite(e, 'href');
      }
    }
    for (final e in doc.querySelectorAll('script[src], img[src], source[src], video[poster], audio[src], input[src]')) {
      await rewrite(e, e.localName == 'video' ? 'poster' : 'src');
    }
    for (final e in doc.querySelectorAll('img[srcset], source[srcset]')) {
      final parts = <String>[];
      for (final part in e.attributes['srcset']!.split(',')) {
        final bits = part.trim().split(RegExp(r'\s+'));
        if (bits.first.isEmpty) continue;
        try {
          final local = await _asset(base.resolve(bits.first));
          parts.add([local == null ? bits.first : relLink(rel, local), ...bits.skip(1)].join(' '));
        } catch (_) {}
      }
      e.attributes['srcset'] = parts.join(', ');
    }
    for (final e in doc.querySelectorAll('[style]')) {
      e.attributes['style'] = await _rewriteCss(e.attributes['style']!, base, rel);
    }
    for (final e in doc.querySelectorAll('style')) {
      e.text = await _rewriteCss(e.text, base, rel);
    }
    // integrity hashes break after rewriting
    for (final e in doc.querySelectorAll('[integrity]')) {
      e.attributes.remove('integrity');
    }
    // links between saved pages -> local files
    for (final a in doc.querySelectorAll('a[href]')) {
      final v = a.attributes['href']!.trim();
      try {
        final t = base.resolve(v);
        final key = t.removeFragment().toString();
        final local = _pageMap[key];
        if (local != null) {
          a.attributes['href'] = relLink(rel, local) + (t.hasFragment ? '#${t.fragment}' : '');
        } else if (!v.startsWith('#') && (t.scheme == 'http' || t.scheme == 'https')) {
          a.attributes['href'] = t.toString();
        }
      } catch (_) {}
    }
    await _write(rel, utf8.encode(doc.outerHtml));
  }
}
