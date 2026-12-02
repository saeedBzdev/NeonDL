// Link extraction from HTML pages and free text (clipboard).
import 'package:html/parser.dart' as hp;
import '../l10n/l10n.dart';

enum LinkType { video, audio, document, archive, image, app, stream, torrent, other }

const _ext = <LinkType, List<String>>{
  LinkType.video: ['mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'wmv', 'm4v', '3gp', 'mpg', 'mpeg', 'ts'],
  LinkType.audio: ['mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'opus', 'wma'],
  LinkType.document: ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'epub', 'csv', 'rtf', 'odt', 'djvu', 'mobi'],
  LinkType.archive: ['zip', 'rar', '7z', 'tar', 'gz', 'tgz', 'bz2', 'xz', 'iso', 'img', 'bin', 'dat'],
  LinkType.image: ['jpg', 'jpeg', 'png', 'gif', 'webp', 'svg', 'bmp', 'heic', 'avif'],
  LinkType.app: ['apk', 'xapk', 'apks', 'exe', 'msi', 'dmg', 'deb', 'rpm', 'appimage'],
  LinkType.stream: ['m3u8'],
  LinkType.torrent: ['torrent'],
};

String extOf(String url) {
  final u = Uri.tryParse(url);
  final path = (u?.path ?? url).toLowerCase();
  final seg = path.split('/').last;
  final i = seg.lastIndexOf('.');
  return i < 0 ? '' : seg.substring(i + 1);
}

LinkType classify(String url) {
  if (url.startsWith('magnet:')) return LinkType.torrent;
  final e = extOf(url);
  for (final kv in _ext.entries) {
    if (kv.value.contains(e)) return kv.key;
  }
  return LinkType.other;
}

/// Downloadable = has a known file extension (not a web page).
bool isDownloadable(String url) => classify(url) != LinkType.other;

class FoundLink {
  final String url;
  final LinkType type;
  final String label;
  FoundLink(this.url, this.type, this.label);
  @override
  String toString() => '$type $url';
}

final _urlInText = RegExp(r'''(?:https?://|ftp://|magnet:\?)[^\s"'<>`،؛，。、「」【】\u200c\u200f\u202a-\u202e\u2066-\u2069\ufeff]+''', caseSensitive: false);

/// All URLs in free text (clipboard), de-duplicated, trailing punctuation trimmed.
List<String> urlsInText(String text) {
  final out = <String>[];
  for (final m in _urlInText.allMatches(text)) {
    var u = m.group(0)!;
    while (u.isNotEmpty && '.,;:!?)]}»،'.contains(u[u.length - 1])) {
      u = u.substring(0, u.length - 1);
    }
    if (u.isNotEmpty && !out.contains(u)) out.add(u);
  }
  return out;
}

/// All http / https / ftp / magnet links in the text of an imported file (one per
/// line or anywhere in free text, any line endings, optional BOM),
/// de-duplicated in order of appearance. Bare `www.` hosts are not links.
List<String> linksFromTextFile(String text) {
  final out = <String>[];
  final seen = <String>{};
  for (final u in urlsInText(text.replaceAll('\ufeff', ''))) {
    final lower = u.toLowerCase();
    if (lower.startsWith('magnet:')) {
      if (!lower.contains('xt=urn:')) continue; // not a usable magnet
    } else {
      final uri = Uri.tryParse(u);
      if (uri == null || uri.host.isEmpty) continue;
    }
    if (seen.add(u)) out.add(u);
  }
  return out;
}

/// Extracts downloadable links (media, docs, archives, ...) from [html].
/// With [includeImages] false, images are skipped. Relative URLs are
/// resolved against `<base href>` or [pageUrl].
List<FoundLink> extractLinks(String html, String pageUrl, {bool includeImages = true, bool includePages = false}) {
  final doc = hp.parse(html);
  var base = Uri.parse(pageUrl);
  final baseEl = doc.querySelector('base[href]');
  if (baseEl != null) {
    try {
      base = base.resolve(baseEl.attributes['href']!.trim());
    } catch (_) {}
  }
  final seen = <String>{};
  final out = <FoundLink>[];
  void add(String? raw, String label) {
    if (raw == null) return;
    var r = raw.trim().replaceAll('&amp;', '&');
    if (r.isEmpty || r.startsWith('#') || r.startsWith('javascript:') || r.startsWith('data:') || r.startsWith('mailto:')) {
      return;
    }
    String abs;
    if (r.startsWith('magnet:')) {
      abs = r;
    } else {
      try {
        final u = base.resolve(r);
        if (u.scheme != 'http' && u.scheme != 'https' && u.scheme != 'ftp') return;
        abs = u.removeFragment().toString();
      } catch (_) {
        return;
      }
    }
    final t = classify(abs);
    if (t == LinkType.other && !includePages) return;
    if (t == LinkType.image && !includeImages) return;
    if (!seen.add(abs)) return;
    out.add(FoundLink(abs, t, label.trim().isEmpty ? abs.split('/').last : label.trim().replaceAll(RegExp(r'\s+'), ' ')));
  }

  for (final a in doc.querySelectorAll('a[href]')) {
    add(a.attributes['href'], a.text);
  }
  for (final e in doc.querySelectorAll('video[src], audio[src], source[src], embed[src], iframe[src], track[src]')) {
    add(e.attributes['src'], e.attributes['title'] ?? '');
  }
  for (final e in doc.querySelectorAll('video[poster]')) {
    add(e.attributes['poster'], '');
  }
  for (final e in doc.querySelectorAll('img[src]')) {
    add(e.attributes['src'], e.attributes['alt'] ?? '');
  }
  for (final e in doc.querySelectorAll('img[srcset], source[srcset]')) {
    for (final part in e.attributes['srcset']!.split(',')) {
      add(part.trim().split(RegExp(r'\s+')).first, '');
    }
  }
  for (final e in doc.querySelectorAll('[data-src], [data-href], [data-url], [data-file]')) {
    for (final k in ['data-src', 'data-href', 'data-url', 'data-file']) {
      add(e.attributes[k], '');
    }
  }
  // URLs inside inline scripts/JSON (players often keep the media URL there)
  final scripts = doc.querySelectorAll('script').map((s) => s.text).join('\n').replaceAll(r'\/', '/');
  for (final u in urlsInText(scripts)) {
    if (isDownloadable(u)) add(u, '');
  }
  return out;
}

String linkTypeFa(LinkType t) => switch (t) {
      LinkType.video => tr('ویدیو'),
      LinkType.audio => tr('صوت'),
      LinkType.document => tr('سند'),
      LinkType.archive => tr('آرشیو'),
      LinkType.image => tr('تصویر'),
      LinkType.app => tr('برنامه'),
      LinkType.stream => tr('استریم HLS'),
      LinkType.torrent => tr('تورنت'),
      LinkType.other => tr('سایر'),
    };
