// MIME type of a finished download, for "Open" (v1.6).
//
// The extension decides when there is a known one; files without a usable
// extension (e.g. a Google Drive link saved as "view", "download", "file.php")
// are identified from their first bytes. Unknown → `*/*` (the native side then
// shows the system chooser with every app that opens files).
import 'dart:io';

const kMimeAny = '*/*';
const kMimeApk = 'application/vnd.android.package-archive';

const _byExt = <String, String>{
  // Android packages
  'apk': kMimeApk,
  // video
  'mp4': 'video/mp4', 'm4v': 'video/mp4', 'mkv': 'video/x-matroska', 'webm': 'video/webm', 'avi': 'video/x-msvideo',
  'mov': 'video/quicktime', '3gp': 'video/3gpp', 'flv': 'video/x-flv', 'wmv': 'video/x-ms-wmv', 'ts': 'video/mp2t',
  'mpg': 'video/mpeg', 'mpeg': 'video/mpeg', 'm3u8': 'application/vnd.apple.mpegurl',
  // audio
  'mp3': 'audio/mpeg', 'm4a': 'audio/mp4', 'aac': 'audio/aac', 'ogg': 'audio/ogg', 'oga': 'audio/ogg', 'opus': 'audio/ogg',
  'flac': 'audio/flac', 'wav': 'audio/wav', 'wma': 'audio/x-ms-wma', 'amr': 'audio/amr', 'mid': 'audio/midi',
  // images
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp',
  'bmp': 'image/bmp', 'svg': 'image/svg+xml', 'heic': 'image/heic', 'heif': 'image/heif', 'avif': 'image/avif',
  'ico': 'image/x-icon', 'tif': 'image/tiff', 'tiff': 'image/tiff',
  // documents
  'pdf': 'application/pdf', 'txt': 'text/plain', 'log': 'text/plain', 'md': 'text/markdown', 'csv': 'text/csv',
  'json': 'application/json', 'xml': 'text/xml', 'html': 'text/html', 'htm': 'text/html', 'rtf': 'application/rtf',
  'epub': 'application/epub+zip', 'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel', 'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'odt': 'application/vnd.oasis.opendocument.text', 'srt': 'application/x-subrip', 'vtt': 'text/vtt',
  // archives
  'zip': 'application/zip', 'rar': 'application/vnd.rar', '7z': 'application/x-7z-compressed',
  'tar': 'application/x-tar', 'gz': 'application/gzip', 'tgz': 'application/gzip', 'bz2': 'application/x-bzip2',
  'xz': 'application/x-xz', 'torrent': 'application/x-bittorrent', 'iso': 'application/x-iso9660-image',
};

/// Lower-case extension of [name] ('' when there is none).
String extensionOf(String name) {
  final base = name.split('/').last;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return '';
  return base.substring(dot + 1).toLowerCase();
}

/// MIME from the file name only (null when the extension is unknown / missing).
String? mimeFromName(String name) => _byExt[extensionOf(name)];

bool _starts(List<int> b, List<int> sig, [int at = 0]) {
  if (b.length < at + sig.length) return false;
  for (var i = 0; i < sig.length; i++) {
    if (b[at + i] != sig[i]) return false;
  }
  return true;
}

bool _ascii(List<int> b, String s, [int at = 0]) => _starts(b, s.codeUnits, at);

/// MIME from the first bytes of a file (null when not recognised).
/// [head] should hold at least the first 512 bytes when the file is that big.
String? sniffMime(List<int> head) {
  final b = head;
  if (b.isEmpty) return null;
  if (_ascii(b, '%PDF-')) return 'application/pdf';
  if (_starts(b, [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (_starts(b, [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (_ascii(b, 'GIF87a') || _ascii(b, 'GIF89a')) return 'image/gif';
  if (_ascii(b, 'RIFF') && _ascii(b, 'WEBP', 8)) return 'image/webp';
  if (_ascii(b, 'RIFF') && _ascii(b, 'WAVE', 8)) return 'audio/wav';
  if (_ascii(b, 'RIFF') && _ascii(b, 'AVI ', 8)) return 'video/x-msvideo';
  if (_ascii(b, 'BM') && b.length > 14 && b[6] == 0 && b[7] == 0) return 'image/bmp';
  if (_ascii(b, 'ftyp', 4)) {
    final brand = b.length >= 12 ? String.fromCharCodes(b.sublist(8, 12)) : '';
    if (brand.startsWith('heic') || brand.startsWith('heix') || brand.startsWith('mif1')) return 'image/heic';
    if (brand.startsWith('avif')) return 'image/avif';
    if (brand.startsWith('M4A')) return 'audio/mp4';
    if (brand.startsWith('3gp')) return 'video/3gpp';
    if (brand.startsWith('qt')) return 'video/quicktime';
    return 'video/mp4';
  }
  if (_starts(b, [0x1A, 0x45, 0xDF, 0xA3])) {
    final s = String.fromCharCodes(b.take(64).where((c) => c >= 0x20 && c < 0x7F));
    return s.contains('webm') ? 'video/webm' : 'video/x-matroska';
  }
  if (_ascii(b, 'ID3') || (b.length > 1 && b[0] == 0xFF && (b[1] & 0xE0) == 0xE0 && (b[1] & 0x06) != 0)) {
    return 'audio/mpeg';
  }
  if (_ascii(b, 'OggS')) return 'audio/ogg';
  if (_ascii(b, 'fLaC')) return 'audio/flac';
  if (_ascii(b, 'Rar!')) return 'application/vnd.rar';
  if (_starts(b, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) return 'application/x-7z-compressed';
  if (_starts(b, [0x1F, 0x8B])) return 'application/gzip';
  if (_ascii(b, 'BZh')) return 'application/x-bzip2';
  if (_starts(b, [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])) return 'application/x-xz';
  if (_ascii(b, 'PK') && b.length > 3 && (b[2] == 3 || b[2] == 5 || b[2] == 7)) {
    // A zip container: APK (AndroidManifest.xml / classes.dex near the start), EPUB, Office, or plain zip.
    final s = String.fromCharCodes(b.where((c) => c >= 0x20 && c < 0x7F));
    if (s.contains('AndroidManifest.xml') || s.contains('classes.dex') || (s.contains('META-INF/') && s.contains('.dex'))) {
      return kMimeApk;
    }
    if (s.contains('mimetypeapplication/epub+zip')) return 'application/epub+zip';
    if (s.contains('word/')) return _byExt['docx'];
    if (s.contains('xl/')) return _byExt['xlsx'];
    if (s.contains('ppt/')) return _byExt['pptx'];
    return 'application/zip';
  }
  if (_ascii(b, 'd8:announce') || _ascii(b, 'd4:info') || _ascii(b, 'd13:announce-list')) return 'application/x-bittorrent';
  // Text: skip a UTF-8 BOM and leading whitespace.
  var i = _starts(b, [0xEF, 0xBB, 0xBF]) ? 3 : 0;
  while (i < b.length && (b[i] == 0x20 || b[i] == 0x09 || b[i] == 0x0A || b[i] == 0x0D)) {
    i++;
  }
  final lead = String.fromCharCodes(b.skip(i).take(64).where((c) => c < 0x80)).toLowerCase();
  if (lead.startsWith('<!doctype html') || lead.startsWith('<html') || lead.startsWith('<head') || lead.startsWith('<!--')) {
    return 'text/html';
  }
  if (lead.startsWith('<?xml')) return lead.contains('<svg') ? 'image/svg+xml' : 'text/xml';
  if (lead.startsWith('<svg')) return 'image/svg+xml';
  if (lead.startsWith('#extm3u')) return 'application/vnd.apple.mpegurl';
  if (lead.startsWith('{') || lead.startsWith('[')) {
    if (_looksText(b)) return 'application/json';
  }
  if (_looksText(b)) return 'text/plain';
  return null;
}

/// True when the bytes look like text (UTF-8 / ASCII, no NULs or stray control bytes).
bool _looksText(List<int> b) {
  if (b.isEmpty) return false;
  var bad = 0;
  for (final c in b) {
    if (c == 0) return false;
    if (c < 0x09 || (c > 0x0D && c < 0x20 && c != 0x1B)) bad++;
  }
  return bad * 20 < b.length;
}

/// Best MIME type for the file at [path]: a known extension wins, otherwise
/// the content is sniffed; `*/*` when nothing matches.
Future<String> detectMime(String path) async {
  final byName = mimeFromName(path);
  if (byName != null) return byName;
  try {
    final raf = await File(path).open();
    try {
      final head = await raf.read(4096);
      return sniffMime(head) ?? kMimeAny;
    } finally {
      await raf.close();
    }
  } catch (_) {
    return kMimeAny;
  }
}
