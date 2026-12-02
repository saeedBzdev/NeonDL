// Duplicate file detection and unique naming.
enum DupAction { rename, replace, cancel }

/// `movie.mp4` -> `movie (1).mp4`, `movie (1).mp4` -> `movie (2).mp4` ...
String uniqueName(String name, bool Function(String candidate) exists) {
  if (!exists(name)) return name;
  final (base, ext) = splitExt(name);
  final m = RegExp(r'^(.*) \((\d+)\)$').firstMatch(base);
  final stem = m != null ? m.group(1)! : base;
  var i = m != null ? int.parse(m.group(2)!) + 1 : 1;
  while (true) {
    final c = '$stem ($i)$ext';
    if (!exists(c)) return c;
    i++;
  }
}

/// Splits off the extension, keeping double extensions like `.tar.gz`.
(String, String) splitExt(String name) {
  final lower = name.toLowerCase();
  for (final d in ['.tar.gz', '.tar.bz2', '.tar.xz']) {
    if (lower.endsWith(d) && name.length > d.length) {
      return (name.substring(0, name.length - d.length), name.substring(name.length - d.length));
    }
  }
  final i = name.lastIndexOf('.');
  if (i <= 0 || name.length - i > 10) return (name, '');
  return (name.substring(0, i), name.substring(i));
}
