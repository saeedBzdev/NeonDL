// v2.0: path sanitization for anything that becomes a local file name from an
// untrusted source: torrent metadata file names, magnet `dn=` display names,
// Content-Disposition, saved-webpage URL segments. Every caller must resolve
// the final path with [safeJoinInDir] before writing or opening, so a name
// that slips through can still never escape the download directory.
import 'dart:io';

/// Sanitizes a single path component from untrusted input:
/// - strips any directory parts (no '/', no '\\' and no drive letters),
/// - drops `.` / `..` components entirely,
/// - removes a leading dot (hidden files / `..` tricks),
/// - clamps the length to ~150 chars (keeps a short extension),
/// - falls back to `download` when nothing usable remains.
String sanitizePathName(String s) {
  var r = s.replaceAll('\\', '/');
  // keep only the last non-empty, non-traversal segment
  final segs = r.split('/').where((c) => c.isNotEmpty && c != '.' && c != '..').toList();
  r = (segs.isEmpty ? '' : segs.last).replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  if (r.startsWith('.')) r = '_${r.substring(1)}';
  if (r.isEmpty || r == '_') return 'download';
  const max = 150;
  if (r.length > max) {
    final dot = r.lastIndexOf('.');
    final ext = dot > 0 && r.length - dot <= 10 ? r.substring(dot) : '';
    r = r.substring(0, max - ext.length) + ext;
  }
  return r;
}

/// True when [name] cannot traverse out of a directory (no separators,
/// no `..`, not absolute, no leading dot).
bool isSafeName(String name) =>
    name.isNotEmpty &&
    !name.contains('/') &&
    !name.contains('\\') &&
    name != '.' &&
    name != '..' &&
    !name.startsWith('.');

/// Normalizes a path lexically (resolves `.` and `..` without touching the
/// file system), on the platform's own separators.
String _normalize(String path) {
  final isWin = Platform.isWindows;
  final p = path.replaceAll('\\', '/');
  var root = '';
  var rest = p;
  if (isWin && p.length > 2 && p[1] == ':') {
    root = p.substring(0, 3);
    rest = p.substring(3);
  } else if (p.startsWith('/')) {
    root = '/';
    rest = p.substring(1);
  }
  final out = <String>[];
  for (final c in rest.split('/')) {
    if (c.isEmpty || c == '.') continue;
    if (c == '..') {
      if (out.isNotEmpty) out.removeLast();
      continue;
    }
    out.add(c);
  }
  return '$root${out.join(isWin || root.isNotEmpty ? '/' : '/')}';
}

/// True when [path] (already normalized) is [baseDir] itself or below it.
bool isInsideDir(String baseDir, String path) {
  final b = _normalize(baseDir);
  final p = _normalize(path);
  if (Platform.isWindows) {
    return p.toLowerCase() == b.toLowerCase() || p.toLowerCase().startsWith('${b.toLowerCase()}/');
  }
  return p == b || p.startsWith('$b/');
}

/// Joins [baseDir] with an untrusted [relative] path (which may contain
/// sub-directories, e.g. multi-file torrent paths), sanitizing every
/// component. After joining, verifies — by canonical (symlink-resolved)
/// path comparison when the parent already exists, lexically otherwise —
/// that the result stays inside [baseDir]. Returns null when [relative]
/// collapses to nothing usable or escapes the base directory.
Future<String?> safeJoinInDir(String baseDir, String relative) async {
  final parts = relative
      .split(RegExp(r'[/\\]'))
      .where((c) => c.isNotEmpty && c != '.' && c != '..')
      .map(sanitizePathName)
      .toList();
  if (parts.isEmpty) return null;
  try {
    final base = Directory(baseDir);
    await base.create(recursive: true);
    final joined = '${base.path}${Platform.pathSeparator}${parts.join(Platform.pathSeparator)}';
    // Canonical containment check on the deepest existing ancestor: a
    // symlinked sub-directory must not be able to pull the target outside.
    var probe = Directory(joined);
    String canonical;
    while (true) {
      try {
        canonical = await probe.resolveSymbolicLinks();
        break;
      } catch (_) {
        final parent = probe.parent;
        if (parent.path == probe.path) return null; // reached fs root: shouldn't happen
        probe = parent;
      }
    }
    if (!isInsideDir(baseDir, canonical)) return null;
    return joined;
  } catch (_) {
    return null;
  }
}
