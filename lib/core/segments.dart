// Pure helpers for segmented / resumable downloads (unit tested).
import 'models.dart';

const int kMinSegment = 512 * 1024;

/// Work stealing only splits when each half gets at least this much (fewer reconnects).
const int kMinStealSegment = 2 * 1024 * 1024;

/// Splits [total] bytes into at most [threads] contiguous inclusive ranges,
/// never making a range smaller than [minSegment] (except a lone small file).
List<Segment> splitRanges(int total, int threads, {int minSegment = kMinSegment}) {
  if (total <= 0) return [];
  var n = threads.clamp(1, 64);
  final maxByMin = (total / minSegment).floor();
  if (maxByMin < n) n = maxByMin < 1 ? 1 : maxByMin;
  final base = total ~/ n;
  final out = <Segment>[];
  var start = 0;
  for (var i = 0; i < n; i++) {
    final end = i == n - 1 ? total - 1 : start + base - 1;
    out.add(Segment(start, end));
    start = end + 1;
  }
  return out;
}

int doneBytes(List<Segment> segs) => segs.fold(0, (a, s) => a + (s.done > s.length ? s.length : s.done));

/// The byte ranges that still have to be fetched, merged and sorted.
List<List<int>> missingRanges(List<Segment> segs) {
  final r = <List<int>>[];
  final sorted = [...segs]..sort((a, b) => a.start.compareTo(b.start));
  for (final s in sorted) {
    if (s.complete) continue;
    final a = s.nextByte, b = s.end;
    if (r.isNotEmpty && r.last[1] + 1 == a) {
      r.last[1] = b;
    } else {
      r.add([a, b]);
    }
  }
  return r;
}

/// True when the segments exactly tile [0, total-1] with no gap or overlap.
bool segmentsCover(List<Segment> segs, int total) {
  if (total <= 0) return segs.isEmpty;
  final sorted = [...segs]..sort((a, b) => a.start.compareTo(b.start));
  var expect = 0;
  for (final s in sorted) {
    if (s.start != expect || s.end < s.start) return false;
    expect = s.end + 1;
  }
  return expect == total;
}

/// Work stealing: when a worker is idle, split the busy segment with the most
/// bytes left at the middle of what is left. [livePos] is the next byte the
/// busy worker will write (may be ahead of the durable `done`). Returns the new
/// segment and shrinks [victim].end, or null if not worth splitting.
Segment? stealSplit(Segment victim, int livePos, {int minSegment = kMinSegment}) {
  final remaining = victim.end - livePos + 1;
  if (remaining < 2 * minSegment) return null;
  final mid = livePos + remaining ~/ 2;
  final n = Segment(mid, victim.end);
  victim.end = mid - 1;
  return n;
}

/// Picks the segment that is best to split: most bytes still ahead of its live position.
int pickVictim(List<Segment> segs, Map<Segment, int> live) {
  var best = -1, bestRem = 0;
  for (var i = 0; i < segs.length; i++) {
    final s = segs[i];
    if (s.complete) continue;
    final pos = live[s] ?? s.nextByte;
    final rem = s.end - pos + 1;
    if (rem > bestRem) {
      bestRem = rem;
      best = i;
    }
  }
  return best;
}

/// Adaptive buffer: small writes for slow links (less memory, smoother
/// progress), big writes for fast links (fewer syscalls).
int adaptiveBufferSize(int bytesPerSec) {
  if (bytesPerSec < 64 * 1024) return 16 * 1024;
  if (bytesPerSec < 512 * 1024) return 64 * 1024;
  if (bytesPerSec < 2 * 1024 * 1024) return 256 * 1024;
  if (bytesPerSec < 8 * 1024 * 1024) return 512 * 1024;
  return 1024 * 1024;
}

String rangeHeader(int start, int end) => 'bytes=$start-$end';

/// Parses `bytes 0-0/12345` -> 12345 (or -1 when `*`/missing).
int totalFromContentRange(String? h) {
  if (h == null) return -1;
  final m = RegExp(r'bytes\s+(\d+|\*)-?(\d*)/(\d+|\*)').firstMatch(h.trim());
  if (m == null || m.group(3) == '*') return -1;
  return int.tryParse(m.group(3)!) ?? -1;
}

/// Start offset in a Content-Range header, or -1.
int startFromContentRange(String? h) {
  if (h == null) return -1;
  final m = RegExp(r'bytes\s+(\d+)-').firstMatch(h.trim());
  return m == null ? -1 : int.parse(m.group(1)!);
}

String? fileNameFromDisposition(String? h) {
  if (h == null) return null;
  final star = RegExp(r"filename\*\s*=\s*([^']*)'[^']*'([^;]+)", caseSensitive: false).firstMatch(h);
  if (star != null) {
    try {
      return sanitizeFileName(Uri.decodeComponent(star.group(2)!.trim().replaceAll('"', '')));
    } catch (_) {}
  }
  final m = RegExp(r'filename\s*=\s*"([^"]+)"|filename\s*=\s*([^;]+)', caseSensitive: false).firstMatch(h);
  if (m == null) return null;
  final v = (m.group(1) ?? m.group(2) ?? '').trim();
  return v.isEmpty ? null : sanitizeFileName(v);
}

String fileNameFromUrl(String url) {
  final u = Uri.tryParse(url);
  var name = '';
  if (u != null && u.pathSegments.isNotEmpty) {
    name = u.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');
    try {
      name = Uri.decodeComponent(name);
    } catch (_) {}
  }
  if (name.isEmpty) name = (u?.host.isNotEmpty ?? false) ? '${u!.host}.html' : 'download';
  return sanitizeFileName(name);
}

String sanitizeFileName(String s) {
  var r = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  if (r.startsWith('.')) r = '_$r';
  if (r.length > 180) {
    final dot = r.lastIndexOf('.');
    final ext = dot > 0 && r.length - dot <= 10 ? r.substring(dot) : '';
    r = r.substring(0, 180 - ext.length) + ext;
  }
  return r.isEmpty ? 'download' : r;
}

/// ETA in seconds, -1 when unknown.
int etaSeconds(int remaining, int speed) => (speed <= 0 || remaining < 0) ? -1 : (remaining / speed).ceil();
