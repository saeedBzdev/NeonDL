// Multi-threaded, Range-based resumable HTTP downloader.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';
import 'net.dart';
import 'refresh.dart';
import 'segments.dart';

class DownloadError implements Exception {
  final String message;
  final bool retryable;
  final int status;
  /// v1.8: the link itself looks dead (the server swapped the file for a web
  /// page or a file of another size). Shown as "Link expired".
  final bool expired;
  DownloadError(this.message, {this.retryable = true, this.status = 0, this.expired = false});
  /// Server says "too many connections / slow down".
  bool get throttled => status == 429 || status == 503;
  @override
  String toString() => message;
}

/// Result of probing a URL before downloading.
class ProbeResult {
  final int statusCode;
  final int total; // -1 unknown
  final bool resumable;
  final String? fileName;
  final String? contentType;
  final String? etag;
  final String? lastModified;
  final String finalUrl;
  ProbeResult(this.statusCode, this.total, this.resumable, this.fileName, this.contentType, this.etag, this.lastModified,
      this.finalUrl);
  bool get isHls =>
      (contentType ?? '').contains('mpegurl') || finalUrl.toLowerCase().split('?').first.endsWith('.m3u8');
}

/// Probes [url] before downloading. Two upgrades happen here, both safe for
/// arbitrary user-pasted links:
/// 1. `user:pass@` in the URL is moved into a Basic-auth header.
/// 2. Opportunistic HTTPS upgrade: for a plain http:// URL the https://
/// version is tried first (short timeouts). A successful https answer
/// (status < 400) is used; a transport failure (connection / TLS / timeout /
/// proxy) or an https error status falls back to the plain http URL the user
/// gave. The http result is returned as-is, so the task keeps http.
Future<ProbeResult> probeUrl(String url,
    {ProxyConfig? proxy,
    Map<String, String> headers = const {},
    String cookies = '',
    String userAgent = kDefaultUA,
    String authUser = '',
    String authPass = ''}) async {
  var target = url;
  var user = authUser, pass = authPass;
  final parsed = Uri.tryParse(url);
  if (parsed != null && parsed.userInfo.isNotEmpty) {
    final s = splitAuth(parsed);
    target = s.uri.toString();
    user = s.user;
    pass = s.pass;
  }
  final hdrs = withBasicAuth(headers, user, pass);
  final tUri = Uri.tryParse(target);
  if (tUri != null && tUri.scheme == 'http') {
    try {
      final r = await _probeOnce(tUri.replace(scheme: 'https').toString(),
          proxy: proxy, headers: hdrs, cookies: cookies, userAgent: userAgent, quick: true);
      // Keep the https answer when it is usable. An https error status
      // (e.g. a default vhost answering 403/404 for an http-only mirror) falls
      // back to the URL the user actually gave, so the upgrade never breaks a
      // link that works over plain http.
      if (r.statusCode < 400) return r;
    } catch (_) {
      // https unreachable / TLS failure / timeout / proxy refused CONNECT:
      // fall through to plain http below.
    }
  }
  return _probeOnce(target, proxy: proxy, headers: hdrs, cookies: cookies, userAgent: userAgent);
}

Future<ProbeResult> _probeOnce(String url,
    {ProxyConfig? proxy,
    Map<String, String> headers = const {},
    String cookies = '',
    String userAgent = kDefaultUA,
    bool quick = false}) async {
  // `quick`: the opportunistic https attempt uses shorter timeouts so a
  // filtered port 443 delays the plain-http fallback by seconds, not ~45 s.
  final client = buildClient(proxy: proxy, userAgent: userAgent, timeout: Duration(seconds: quick ? 8 : 20));
  try {
    final req = await client.getUrl(Uri.parse(url));
    applyHeaders(req, headers: headers, cookies: cookies, userAgent: userAgent);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
    final res = await req.close().timeout(Duration(seconds: quick ? 12 : 25));
    final finalUrl = res.redirects.isNotEmpty ? res.redirects.last.location.toString() : url;
    final absFinal = Uri.parse(url).resolve(finalUrl).toString();
    int total = -1;
    bool resumable = false;
    if (res.statusCode == 206) {
      total = totalFromContentRange(res.headers.value(HttpHeaders.contentRangeHeader));
      resumable = total > 0;
    } else if (res.statusCode == 200) {
      total = res.contentLength;
    }
    final r = ProbeResult(
      res.statusCode,
      total,
      resumable,
      fileNameFromDisposition(res.headers.value('content-disposition')),
      res.headers.contentType?.mimeType ?? res.headers.value(HttpHeaders.contentTypeHeader),
      res.headers.value(HttpHeaders.etagHeader),
      res.headers.value(HttpHeaders.lastModifiedHeader),
      absFinal,
    );
    // Don't download the body here.
    try {
      (await res.detachSocket()).destroy();
    } catch (_) {}
    return r;
  } finally {
    client.close(force: true);
  }
}

typedef ProgressCb = void Function();

/// Runs one HTTP task until it completes, fails, or [stop] is called.
class HttpDownloader {
  final DownloadTask task;
  final ProxyConfig? proxy;
  final RateLimiter limiter;
  final SpeedMeter meter;
  final ProgressCb onProgress;
  final int maxRetries;
  /// v1.9 slow-part rescue: a free connection takes over the tail of a part
  /// whose connection is far behind (Settings → Download, default on).
  final bool rescueSlow;
  bool _stopped = false;
  late HttpClient _client;
  final Map<Segment, int> _live = {};
  final Set<Segment> _assigned = {};
  // v1.9: per-part speed (sliding window) and when the part's current
  // connection started, for the slow-part rescue.
  final Map<Segment, SpeedMeter> _segMeter = {};
  final Map<Segment, int> _segSince = {};
  int _nonResumableLive = 0;

  /// How many slow-part rescues happened in this run (tests / diagnostics).
  int rescues = 0;

  /// A part's speed counts for the rescue only after this long.
  static const int rescueWarmupMs = 2000;

  HttpDownloader(this.task,
      {this.proxy,
      required this.limiter,
      required this.meter,
      required this.onProgress,
      this.maxRetries = 5,
      this.rescueSlow = true});

  String get partPath => '${task.filePath}.ndl';

  void stop() => _stopped = true;
  bool get stopped => _stopped;

  int get liveBytes {
    if (!task.resumable || task.segments.isEmpty) return _nonResumableLive;
    var sum = 0;
    for (final s in task.segments) {
      final live = _live[s];
      sum += live != null ? (live - s.start).clamp(0, s.length) : s.done.clamp(0, s.length);
    }
    return sum;
  }

  Future<void> run() async {
    _client = buildClient(proxy: proxy, userAgent: task.userAgent.isEmpty ? kDefaultUA : task.userAgent);
    try {
      await Directory(task.saveDir).create(recursive: true);
      // Defence in depth: a task restored from an old store file may still
      // carry `user:pass@` in its URL — move it into the auth fields.
      final norm = splitAuth(Uri.parse(task.url));
      if (norm.user.isNotEmpty) {
        task.url = norm.uri.toString();
        task.authUser = norm.user;
        task.authPass = norm.pass;
      }
      final needsProbe = task.totalBytes < 0 || (task.resumable && task.segments.isEmpty);
      if (needsProbe) {
        final p = await probeUrl(task.url,
            proxy: proxy,
            headers: task.headers,
            cookies: task.cookies,
            userAgent: task.userAgent,
            authUser: task.authUser,
            authPass: task.authPass);
        if (p.statusCode >= 400) {
          throw DownloadError('HTTP ${p.statusCode}', retryable: p.statusCode >= 500 || p.statusCode == 429, status: p.statusCode);
        }
        _adoptHttpsUpgrade(p);
        task.totalBytes = p.total;
        task.resumable = p.resumable;
        task.etag = p.etag;
        task.lastModified = p.lastModified;
        // v1.6: the part count is decided here (smart table by size or the fixed
        // count) and remembered in task.parts, so the UI can draw one bar segment
        // per connection and a resume keeps the same split.
        task.segments = p.resumable ? splitRanges(p.total, partsFor(task, p.total, true)) : [];
        task.parts = task.segments.isEmpty ? 1 : task.segments.length;
        final f = File(partPath);
        if (await f.exists()) await f.delete();
        if (p.resumable) {
          final raf = await f.open(mode: FileMode.write);
          await raf.truncate(p.total); // pre-allocate (sparse)
          await raf.close();
        }
      } else if (task.url.startsWith('http://')) {
        // Resuming a task that already has segments: no probe is needed, but
        // still try the HTTPS upgrade once. Any failure is ignored — the
        // download keeps going over plain http exactly as before.
        try {
          final p = await probeUrl(task.url,
              proxy: proxy,
              headers: task.headers,
              cookies: task.cookies,
              userAgent: task.userAgent,
              authUser: task.authUser,
              authPass: task.authPass);
          _adoptHttpsUpgrade(p);
        } catch (_) {}
      }
      if (_stopped) return;
      if (task.resumable && task.totalBytes > 0) {
        await _runSegmented();
      } else {
        await _runSingle();
      }
      if (_stopped) return;
      // finalize
      final out = File(task.filePath);
      if (await out.exists()) await out.delete();
      await File(partPath).rename(task.filePath);
      task.downloadedBytes = task.totalBytes > 0 ? task.totalBytes : _nonResumableLive;
      if (task.totalBytes < 0) task.totalBytes = task.downloadedBytes;
    } finally {
      _client.close(force: true);
    }
  }

  /// Switches the task to the https URL the probe actually used, so every
  /// segment fetch (and any later resume) goes over the encrypted transport.
  /// Only applies when the probe's final URL is https.
  void _adoptHttpsUpgrade(ProbeResult p) {
    final u = Uri.tryParse(p.finalUrl);
    if (u != null && u.scheme == 'https' && Uri.tryParse(task.url)?.scheme == 'http') {
      task.url = p.finalUrl;
    }
  }

  // ------------------------------------------------------------ segmented
  Future<void> _runSegmented() async {
    if (!segmentsCover(task.segments, task.totalBytes)) {
      task.segments = splitRanges(task.totalBytes, task.parts > 0 ? task.parts : partsFor(task, task.totalBytes, true));
      task.parts = task.segments.length;
    }
    final f = File(partPath);
    if (!await f.exists()) {
      // partial file vanished: start over
      for (final s in task.segments) {
        s.done = 0;
      }
      final raf = await f.open(mode: FileMode.write);
      await raf.truncate(task.totalBytes);
      await raf.close();
    }
    Object? fatal;
    final workers = <Future>[];
    for (var i = 0; i < _workerCount; i++) {
      workers.add(_worker().catchError((e) {
        fatal ??= e;
        _stopped = true;
      }));
    }
    await Future.wait(workers);
    if (fatal != null && fatal is! _RestartSignal) throw fatal!;
    if (fatal is _RestartSignal) {
      // Server file changed (If-Range mismatch): restart from zero once.
      _stopped = false;
      task.segments = splitRanges(task.totalBytes, _workerCount);
      task.parts = task.segments.length;
      _live.clear();
      _assigned.clear();
      _segMeter.clear();
      _segSince.clear();
      return _runSegmented();
    }
    if (!_stopped && task.segments.any((s) => !s.complete)) {
      throw DownloadError('incomplete segments');
    }
  }

  /// Connections for a segmented run: the decided part count (legacy tasks: threads).
  int get _workerCount => (task.parts > 0 ? task.parts : task.threads).clamp(1, 32);

  /// Live write position per segment (for the per-part progress bar).
  Map<Segment, int> get livePositions => Map.unmodifiable(_live);

  /// Measured speeds of the parts being fetched (only parts whose current
  /// connection has run for at least [rescueWarmupMs]).
  Map<Segment, int> _measuredSpeeds() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final out = <Segment, int>{};
    for (final e in _segMeter.entries) {
      final since = _segSince[e.key];
      if (since == null || now - since < rescueWarmupMs) continue;
      out[e.key] = e.value.bytesPerSec;
    }
    return out;
  }

  /// [freeSpeed]: what the asking connection achieved on its last part.
  Segment? _nextSegment({int freeSpeed = 0}) {
    for (final s in task.segments) {
      if (!s.complete && !_assigned.contains(s)) return s;
    }
    final active = task.segments.where((s) => _assigned.contains(s) && !s.complete).toList();
    if (active.isEmpty) return null;
    // v1.9: rescue a slow part first — split it by speed so both connections
    // finish together.
    if (rescueSlow) {
      final plan = planRescue(active, _live, _measuredSpeeds(), freeSpeed: freeSpeed);
      if (plan != null) {
        final n = applyRescue(active[plan.index], plan.splitAt);
        task.segments.add(n);
        rescues++;
        return n;
      }
    }
    // steal from the busiest segment
    final idx = pickVictim(active, _live);
    if (idx < 0) return null;
    final victim = active[idx];
    final n = stealSplit(victim, _live[victim] ?? victim.nextByte, minSegment: kMinStealSegment);
    if (n == null) return null;
    task.segments.add(n);
    return n;
  }

  int _workers = 0;

  /// True while some running part is big enough that a rescue could still
  /// help, so an idle connection waits for it instead of exiting.
  bool _rescueMayHelp() =>
      rescueSlow &&
      task.segments.any((s) => _assigned.contains(s) && !s.complete && s.end - (_live[s] ?? s.nextByte) + 1 >= kRescueMinRemaining);

  Future<void> _worker() async {
    final raf = await File(partPath).open(mode: FileMode.append);
    _workers++;
    var lastSpeed = 0;
    try {
      while (!_stopped) {
        final seg = _nextSegment(freeSpeed: lastSpeed);
        if (seg == null) {
          // v1.9: stay available for a slow-part rescue while it can help.
          if (_rescueMayHelp()) {
            await Future.delayed(const Duration(milliseconds: 500));
            continue;
          }
          return;
        }
        _assigned.add(seg);
        var attempts = 0;
        while (!_stopped && !seg.complete) {
          try {
            await _fetchSegment(seg, raf);
            attempts = 0;
          } on _RestartSignal {
            rethrow;
          } catch (e) {
            if (_stopped) break;
            if (e is DownloadError && !e.retryable) rethrow;
            if (e is DownloadError && e.throttled && _workers > 1) {
              // The server limits connections: drop this worker, others take over.
              _assigned.remove(seg);
              _live.remove(seg);
              _segMeter.remove(seg);
              _segSince.remove(seg);
              return;
            }
            attempts++;
            if (attempts > maxRetries) rethrow;
            await Future.delayed(Duration(milliseconds: 500 * attempts * attempts));
          }
        }
        lastSpeed = _segMeter[seg]?.bytesPerSec ?? 0;
        _assigned.remove(seg);
        _live.remove(seg);
        _segMeter.remove(seg);
        _segSince.remove(seg);
      }
    } finally {
      _workers--;
      await raf.flush();
      await raf.close();
    }
  }

  Future<void> _fetchSegment(Segment seg, RandomAccessFile raf) async {
    final from = seg.nextByte;
    if (from > seg.end) {
      seg.done = seg.length;
      return;
    }
    final req = await _client.getUrl(Uri.parse(task.url));
    applyHeaders(req, headers: withBasicAuth(task.headers, task.authUser, task.authPass), cookies: task.cookies, userAgent: task.userAgent);
    req.headers.set(HttpHeaders.rangeHeader, rangeHeader(from, seg.end));
    final validator = task.etag != null && !task.etag!.startsWith('W/') ? task.etag : task.lastModified;
    if (validator != null) req.headers.set('If-Range', validator);
    final res = await req.close().timeout(const Duration(seconds: 30));
    // v1.8: an expired link often answers with a login / "link expired" web
    // page or a different file instead of the next bytes — fail as "Link
    // expired" (keeping the parts on disk) instead of restarting or writing
    // that page into the file.
    if (res.statusCode == 200 || res.statusCode == 206) _checkSwapped(res);
    if (res.statusCode == 200 && from > 0) {
      await res.drain<void>().catchError((_) {});
      if (validator != null) throw _RestartSignal();
      throw DownloadError('Server ignored Range request', retryable: false);
    }
    if (res.statusCode != 206 && res.statusCode != 200) {
      await res.drain<void>().catchError((_) {});
      throw DownloadError('HTTP ${res.statusCode}',
          retryable: res.statusCode >= 500 || res.statusCode == 429 || res.statusCode == 408, status: res.statusCode);
    }
    if (res.statusCode == 206) {
      final st = startFromContentRange(res.headers.value(HttpHeaders.contentRangeHeader));
      if (st >= 0 && st != from) throw DownloadError('Unexpected Content-Range start $st (wanted $from)');
    }
    var pos = from;
    _live[seg] = pos;
    final segMeter = _segMeter[seg] = SpeedMeter();
    _segSince[seg] = DateTime.now().millisecondsSinceEpoch;
    final buf = BytesBuilder(copy: false);
    var bufStart = pos;
    var lastCommit = DateTime.now().millisecondsSinceEpoch;
    var sinceCommit = 0;

    Future<void> writeBuf() async {
      if (buf.isEmpty) return;
      var data = buf.takeBytes();
      // the segment may have been shortened by work stealing
      final maxLen = seg.end - bufStart + 1;
      if (maxLen <= 0) return;
      if (data.length > maxLen) data = Uint8List.sublistView(data, 0, maxLen);
      await raf.setPosition(bufStart);
      await raf.writeFrom(data);
      bufStart += data.length;
      sinceCommit += data.length;
    }

    Future<void> commit() async {
      await raf.flush();
      seg.done = (bufStart - seg.start).clamp(0, seg.length);
      sinceCommit = 0;
      lastCommit = DateTime.now().millisecondsSinceEpoch;
    }

    try {
      await for (final chunk in res.timeout(const Duration(seconds: 30))) {
        if (_stopped) break;
        await limiter.acquire(chunk.length);
        buf.add(chunk);
        pos += chunk.length;
        _live[seg] = pos > seg.end + 1 ? seg.end + 1 : pos;
        meter.add(chunk.length);
        segMeter.add(chunk.length);
        final per = meter.bytesPerSec ~/ _workerCount;
        if (buf.length >= adaptiveBufferSize(per)) await writeBuf();
        final now = DateTime.now().millisecondsSinceEpoch;
        if (sinceCommit >= 4 * 1024 * 1024 || now - lastCommit > 1000) {
          await commit();
          onProgress();
        }
        if (pos > seg.end) break; // reached (possibly shrunk) end
      }
    } finally {
      await writeBuf();
      await commit();
      _live[seg] = seg.nextByte;
      onProgress();
    }
    if (!_stopped && !seg.complete) {
      throw DownloadError('connection closed early at ${seg.nextByte}');
    }
  }

  /// Throws a non-retryable "expired" [DownloadError] when the response is a
  /// web page for a non-HTML file, or reports another total size.
  void _checkSwapped(HttpClientResponse res) {
    final ct = res.headers.contentType?.mimeType ?? res.headers.value(HttpHeaders.contentTypeHeader);
    if (looksLikeHtmlSwap(task.fileName, ct)) {
      res.drain<void>().catchError((_) {});
      throw DownloadError('Server returned a web page instead of the file', retryable: false, expired: true, status: res.statusCode);
    }
    if (task.totalBytes <= 0) return;
    var total = -1;
    if (res.statusCode == 206) {
      total = totalFromContentRange(res.headers.value(HttpHeaders.contentRangeHeader));
    } else if (res.statusCode == 200 && res.contentLength > 0) {
      total = res.contentLength;
    }
    if (total > 0 && total != task.totalBytes) {
      res.drain<void>().catchError((_) {});
      throw DownloadError('Server file size changed ($total, expected ${task.totalBytes})',
          retryable: false, expired: true, status: res.statusCode);
    }
  }

  // ------------------------------------------------------------ single stream
  Future<void> _runSingle() async {
    final f = File(partPath);
    final raf = await f.open(mode: FileMode.write); // not resumable: restart
    _nonResumableLive = 0;
    try {
      final req = await _client.getUrl(Uri.parse(task.url));
      applyHeaders(req, headers: withBasicAuth(task.headers, task.authUser, task.authPass), cookies: task.cookies, userAgent: task.userAgent);
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode >= 400) {
        await res.drain<void>().catchError((_) {});
        throw DownloadError('HTTP ${res.statusCode}', retryable: res.statusCode >= 500, status: res.statusCode);
      }
      _checkSwapped(res);
      if (task.totalBytes < 0 && res.contentLength > 0) task.totalBytes = res.contentLength;
      final buf = BytesBuilder(copy: false);
      var last = 0;
      await for (final chunk in res.timeout(const Duration(seconds: 30))) {
        if (_stopped) break;
        await limiter.acquire(chunk.length);
        buf.add(chunk);
        _nonResumableLive += chunk.length;
        meter.add(chunk.length);
        if (buf.length >= adaptiveBufferSize(meter.bytesPerSec)) await raf.writeFrom(buf.takeBytes());
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - last > 500) {
          last = now;
          task.downloadedBytes = _nonResumableLive;
          onProgress();
        }
      }
      if (buf.isNotEmpty) await raf.writeFrom(buf.takeBytes());
      if (!_stopped && task.totalBytes > 0 && _nonResumableLive < task.totalBytes) {
        throw DownloadError('connection closed early');
      }
    } finally {
      await raf.close();
    }
  }
}

class _RestartSignal implements Exception {}
