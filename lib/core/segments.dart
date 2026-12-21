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

// ------------------------------------------------------------ smart parts (v1.6)

const int _mb = 1024 * 1024;

/// "Smart download": number of parts (connections) for a file of [total]
/// bytes, never above the user's maximum [maxParts]. Unknown size or a server
/// without Range support → 1.
///
/// | size          | parts |
/// |---------------|-------|
/// | < 5 MB        | 1     |
/// | 5 – 50 MB     | 2     |
/// | 50 – 200 MB   | 4     |
/// | 200 MB – 1 GB | 8     |
/// | > 1 GB        | 16    |
int smartPartCount(int total, int maxParts, {bool resumable = true}) {
  final cap = maxParts < 1 ? 1 : maxParts;
  if (!resumable || total <= 0) return 1;
  final int n;
  if (total < 5 * _mb) {
    n = 1;
  } else if (total < 50 * _mb) {
    n = 2;
  } else if (total < 200 * _mb) {
    n = 4;
  } else if (total <= 1024 * _mb) {
    n = 8;
  } else {
    n = 16;
  }
  return n < cap ? n : cap;
}

/// Parts (connections) to use for [task]: smart table or the fixed count.
int partsFor(DownloadTask task, int total, bool resumable) =>
    task.smart ? smartPartCount(total, task.threads, resumable: resumable) : (resumable ? task.threads.clamp(1, 64) : 1);

/// Number of parts the task actually uses (decided when the download started).
/// Legacy tasks (before v1.6) used `threads`; the initial split also enforces
/// the minimum segment size, which is why the split length is the truth.
int effectivePartCount(DownloadTask t) {
  if (t.totalBytes <= 0 || !t.resumable) return 1;
  final n = t.parts > 0 ? t.parts : t.threads;
  return splitRanges(t.totalBytes, n).length;
}

/// Per-part progress (0..1 each) of a segmented download, or null when the
/// task should show a plain bar: single connection, unknown size, not
/// resumable, HLS or torrent. Each part is one of the initial ranges the file
/// was split into; work stealing later splits ranges further, so the fill of a
/// part is the share of its bytes already written by any segment.
/// [live] optionally maps a segment to the next byte its worker will write
/// (ahead of the durable `done`).
List<double>? partProgress(DownloadTask t, {Map<Segment, int>? live}) {
  if (t.kind != TaskKind.http && t.kind != TaskKind.ftp) return null;
  if (!t.resumable || t.totalBytes <= 0 || t.segments.isEmpty) return null;
  final n = t.parts > 0 ? t.parts : t.threads;
  final ranges = splitRanges(t.totalBytes, n);
  if (ranges.length < 2) return null;
  // Written spans [a, b) of all segments.
  final spans = <List<int>>[];
  for (final s in t.segments) {
    final pos = live?[s];
    final done = pos != null ? (pos - s.start).clamp(0, s.length) : s.done.clamp(0, s.length);
    if (done > 0) spans.add([s.start, s.start + done]);
  }
  return [
    for (final r in ranges)
      () {
        var got = 0;
        final a = r.start, b = r.end + 1;
        for (final sp in spans) {
          final lo = sp[0] > a ? sp[0] : a;
          final hi = sp[1] < b ? sp[1] : b;
          if (hi > lo) got += hi - lo;
        }
        return (got / r.length).clamp(0.0, 1.0).toDouble();
      }(),
  ];
}

// ------------------------------------------------------------ slow-part rescue (v1.9)

/// A part is only rescued while at least this much is still ahead of it.
const int kRescueMinRemaining = 1024 * 1024;

/// The tail handed to the free connection is never shorter than this
/// (shorter tails are not worth a new request).
const int kRescueMinTail = 256 * 1024;

/// The slow connection always keeps at least this much of its range, so the
/// bytes already on their way to it are not thrown away.
const int kRescueMinKeep = 64 * 1024;

/// A part is "slow" when its speed is below this share of the reference
/// speed (the average of the measured connections, including the free one).
const double kRescueSlowRatio = 0.5;

/// Result of [planRescue]: split `active[index]` so that bytes from
/// [splitAt] to its end go to the free connection.
class RescuePlan {
  final int index;
  final int splitAt;
  const RescuePlan(this.index, this.splitAt);
  @override
  String toString() => 'RescuePlan($index @ $splitAt)';
}

/// Slow-segment rescue: a connection just became free. If another part is far
/// behind (at least [minRemaining] bytes left) and its connection is well
/// below the reference speed, split what it has left so that both connections
/// finish at about the same time, and return where to split.
///
/// [active] are the parts being fetched, [live] the next byte each of them
/// will write (falls back to `nextByte`), [speeds] the measured bytes/s of
/// each part (a part that is missing has not been measured long enough and is
/// never rescued). [freeSpeed] is what the free connection achieved on its
/// last part (0 = unknown; the average is used instead).
///
/// The slowest part by estimated time left wins. The split keeps
/// `rem * slow / (slow + fast)` bytes for the slow connection (at least
/// [kRescueMinKeep]) and gives the rest to the free one; null when nothing is
/// slow or the tail would be shorter than [minTail].
RescuePlan? planRescue(List<Segment> active, Map<Segment, int> live, Map<Segment, int> speeds,
    {int freeSpeed = 0,
    int minRemaining = kRescueMinRemaining,
    int minTail = kRescueMinTail,
    double slowRatio = kRescueSlowRatio}) {
  final measured = <int>[for (final s in active) if (!s.complete && speeds.containsKey(s)) speeds[s]!];
  if (freeSpeed > 0) measured.add(freeSpeed);
  if (measured.isEmpty) return null;
  final avg = measured.fold<int>(0, (a, b) => a + b) / measured.length;
  if (avg <= 0) return null;
  var best = -1;
  var bestEta = -1.0;
  for (var i = 0; i < active.length; i++) {
    final s = active[i];
    if (s.complete) continue;
    final sp = speeds[s];
    if (sp == null) continue;
    final pos = live[s] ?? s.nextByte;
    final rem = s.end - pos + 1;
    if (rem < minRemaining) continue;
    if (sp >= avg * slowRatio) continue;
    final eta = rem / (sp <= 0 ? 1 : sp);
    if (eta > bestEta) {
      bestEta = eta;
      best = i;
    }
  }
  if (best < 0) return null;
  final s = active[best];
  final pos = live[s] ?? s.nextByte;
  final rem = s.end - pos + 1;
  final slow = speeds[s]! < 0 ? 0 : speeds[s]!;
  final fast = freeSpeed > 0 ? freeSpeed : avg;
  var keep = (rem * slow / (slow + fast)).floor();
  if (keep < kRescueMinKeep) keep = kRescueMinKeep;
  final tail = rem - keep;
  if (tail < minTail) return null;
  return RescuePlan(best, pos + keep);
}

/// Applies a [RescuePlan]: shrinks the victim and returns the new tail part.
Segment applyRescue(Segment victim, int splitAt) {
  final n = Segment(splitAt, victim.end);
  victim.end = splitAt - 1;
  return n;
}
