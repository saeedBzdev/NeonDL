// Minimal passive-mode FTP client + segmented, resumable FTP downloader.
//
// Plain FTP only (no FTPS): ftp:// URLs are plain FTP by definition, and the
// download engine's HTTP/SOCKS5 proxy settings do not apply to raw sockets,
// so FTP downloads always go direct. Credentials come from the task
// (authUser/authPass, filled from `user:pass@` in the URL) or fall back to
// anonymous login. Each segment is fetched with its own control connection
// (REST offset + RETR), so a stalled segment cannot block the others.
// Data connections are passive: EPSV on IPv6, PASV on IPv4 (EPSV fallback);
// the PASV address is ignored in favour of the control connection's peer
// (like curl's default), which fixes servers behind NAT that advertise a
// private IP.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'engine.dart' show DownloadError, ProbeResult, ProgressCb;
import 'models.dart';
import 'net.dart';
import 'segments.dart';

/// Result of probing an FTP URL: file size when the server reports it.
/// Resumable (segmented) only when the size is known and the server accepts
/// REST (some servers reject REST, which would otherwise fail every segment).
Future<ProbeResult> probeFtp(String url, {String user = '', String pass = ''}) async {
  final uri = Uri.parse(url);
  final path = ftpPath(uri);
  final ftp = await _Ftp.connect(uri, user: user, pass: pass);
  try {
    final size = await ftp.size(path);
    final rest = size > 0 && await ftp.supportsRest();
    return ProbeResult(200, size, rest, fileNameFromUrl(url), null, null, null, url);
  } finally {
    await ftp.close();
  }
}

/// Server path of an ftp:// URL: percent-decoded, `;type=x` suffix dropped.
/// Throws a non-retryable [DownloadError] for an empty path or one that
/// contains CR/LF (would inject FTP commands).
String ftpPath(Uri uri) {
  var p = uri.path;
  final semi = p.toLowerCase().lastIndexOf(';type=');
  if (semi >= 0) p = p.substring(0, semi);
  try {
    p = Uri.decodeComponent(p);
  } catch (_) {}
  if (p.isEmpty || p == '/' || p.endsWith('/')) throw DownloadError('FTP: URL has no file name', retryable: false);
  if (p.contains('\r') || p.contains('\n')) throw DownloadError('FTP: invalid path', retryable: false);
  return p;
}

/// Runs one FTP task until it completes, fails, or [stop] is called.
/// Mirrors HttpDownloader's shape so the manager can treat them alike.
class FtpDownloader {
  final DownloadTask task;
  final RateLimiter limiter;
  final SpeedMeter meter;
  final ProgressCb onProgress;
  final int maxRetries;
  bool _stopped = false;
  final Map<Segment, int> _live = {};
  final Set<Segment> _assigned = {};
  int _nonResumableLive = 0;

  FtpDownloader(this.task, {required this.limiter, required this.meter, required this.onProgress, this.maxRetries = 5});

  String get partPath => '${task.filePath}.ndl';

  final Set<_Ftp> _conns = {};

  /// Stops all workers. Open connections are torn down at once so a stalled
  /// data socket does not keep the task "downloading" for up to 30 s.
  void stop() {
    _stopped = true;
    for (final c in _conns.toList()) {
      c.abort();
    }
  }

  Future<_Ftp> _connect() async {
    final c = await _Ftp.connect(Uri.parse(task.url), user: _user, pass: _pass);
    if (_stopped) {
      await c.close();
      throw DownloadError('stopped');
    }
    _conns.add(c);
    return c;
  }

  Future<void> _release(_Ftp c) async {
    _conns.remove(c);
    await c.close();
  }
  bool get stopped => _stopped;

  String get _user => task.authUser.isEmpty ? 'anonymous' : task.authUser;
  String get _pass => task.authPass.isEmpty ? 'anonymous' : task.authPass;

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
    await Directory(task.saveDir).create(recursive: true);
    if (task.totalBytes < 0 || (task.resumable && task.segments.isEmpty)) {
      final p = await probeFtp(task.url, user: _user, pass: _pass);
      task.totalBytes = p.total;
      task.resumable = p.resumable;
      // v1.6: smart / fixed part count, at most 8 FTP connections; remembered in task.parts.
      task.segments = p.resumable ? splitRanges(p.total, partsFor(task, p.total, true).clamp(1, 8)) : [];
      task.parts = task.segments.isEmpty ? 1 : task.segments.length;
      final f = File(partPath);
      if (await f.exists()) await f.delete();
      if (p.resumable) {
        final raf = await f.open(mode: FileMode.write);
        await raf.truncate(p.total); // pre-allocate (sparse)
        await raf.close();
      }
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
  }

  // ------------------------------------------------------------ segmented
  Future<void> _runSegmented() async {
    if (!segmentsCover(task.segments, task.totalBytes)) {
      task.segments = splitRanges(task.totalBytes, _workerCount);
      task.parts = task.segments.length;
    }
    final f = File(partPath);
    if (!await f.exists()) {
      for (final s in task.segments) {
        s.done = 0;
      }
      final raf = await f.open(mode: FileMode.write);
      await raf.truncate(task.totalBytes);
      await raf.close();
    }
    Object? fatal;
    final workers = <Future>[];
    // FTP servers usually cap parallel connections: at most 8 workers.
    for (var i = 0; i < _workerCount; i++) {
      workers.add(_worker().catchError((e) {
        fatal ??= e;
        _stopped = true;
      }));
    }
    await Future.wait(workers);
    if (fatal != null) throw fatal!;
    if (!_stopped && task.segments.any((s) => !s.complete)) {
      throw DownloadError('incomplete segments');
    }
  }

  /// Live write position per segment (for the per-part progress bar).
  Map<Segment, int> get livePositions => Map.unmodifiable(_live);

  int get _workerCount =>
      (task.parts > 0 ? task.parts : (task.smart ? partsFor(task, task.totalBytes, true) : task.threads)).clamp(1, 8);

  Segment? _nextSegment() {
    for (final s in task.segments) {
      if (!s.complete && !_assigned.contains(s)) return s;
    }
    return null;
  }

  int _workers = 0;

  Future<void> _worker() async {
    final raf = await File(partPath).open(mode: FileMode.append);
    _workers++;
    try {
      while (!_stopped) {
        final seg = _nextSegment();
        if (seg == null) return;
        _assigned.add(seg);
        var attempts = 0;
        while (!_stopped && !seg.complete) {
          try {
            await _fetchSegment(seg, raf);
            attempts = 0;
          } catch (e) {
            if (_stopped) break;
            if (e is DownloadError && !e.retryable) rethrow;
            if (e is DownloadError && e.status == 421 && _workers > 1) {
              // "Too many connections": drop this worker, the others go on.
              _assigned.remove(seg);
              _live.remove(seg);
              return;
            }
            attempts++;
            if (attempts > maxRetries) rethrow;
            await Future.delayed(Duration(milliseconds: 500 * attempts * attempts));
          }
        }
        _assigned.remove(seg);
        _live.remove(seg);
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
    final want = seg.end - from + 1;
    final ftp = await _connect();
    try {
      final got = await ftp.retrieve(ftpPath(Uri.parse(task.url)), from, want, raf, from, limiter, meter,
          (n) => _live[seg] = from + n, onProgress, () => _stopped,
          // Persisted progress only counts bytes already written to the
          // file, so a pause / crash / retry resumes at the right offset.
          onCommitted: (end) => seg.done = (end - seg.start).clamp(0, seg.length));
      if (!_stopped && got < want) throw DownloadError('FTP connection closed early at ${from + got}');
      if (!_stopped) seg.done = seg.length;
    } finally {
      await _release(ftp);
    }
    onProgress();
  }

  // ------------------------------------------------------------ single stream
  Future<void> _runSingle() async {
    final f = File(partPath);
    final raf = await f.open(mode: FileMode.write); // not resumable: restart
    _nonResumableLive = 0;
    _Ftp? ftp;
    try {
      ftp = await _connect();
      final got = await ftp.retrieve(ftpPath(Uri.parse(task.url)), 0, -1, raf, 0, limiter, meter, (n) => _nonResumableLive = n,
          () {
        task.downloadedBytes = _nonResumableLive;
        onProgress();
      }, () => _stopped);
      _nonResumableLive = got;
      if (!_stopped && task.totalBytes > 0 && got < task.totalBytes) {
        throw DownloadError('FTP connection closed early');
      }
    } finally {
      if (ftp != null) await _release(ftp);
      await raf.close();
    }
  }
}

// ---------------------------------------------------------------- FTP client

class _Reply {
  final int code;
  final String text;
  _Reply(this.code, this.text);
}

/// One FTP control connection. Only passive mode (PASV) is used: active mode
/// almost never works behind NAT / mobile networks.
class _Ftp {
  final Socket _ctrl;
  late final StreamIterator<String> _lines;
  bool _closed = false;

  _Ftp._(this._ctrl) {
    // Tolerate non-UTF-8 server banners / file names (latin-1, CP1256…).
    _lines = StreamIterator(_ctrl.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()));
  }

  static Future<_Ftp> connect(Uri uri, {required String user, required String pass}) async {
    final socket = await Socket.connect(uri.host, uri.hasPort ? uri.port : 21, timeout: const Duration(seconds: 20));
    socket.setOption(SocketOption.tcpNoDelay, true);
    final ftp = _Ftp._(socket);
    try {
      var g = await ftp._readReply().timeout(const Duration(seconds: 20));
      // 120 = "service ready in n minutes": wait for the real greeting.
      if (g.code == 120) g = await ftp._readReply().timeout(const Duration(seconds: 60));
      if (g.code != 220) {
        // 421 at greeting = too many connections (per-IP limit): retryable.
        throw DownloadError('FTP: ${g.text}', retryable: g.code >= 400 && g.code < 500, status: g.code);
      }
      if (user.contains('\r') || user.contains('\n') || pass.contains('\r') || pass.contains('\n')) {
        throw DownloadError('FTP: invalid user name or password', retryable: false);
      }
      final u = await ftp._cmd('USER $user', expect: const [230, 331, 332]);
      if (u.code == 331) {
        final pr = await ftp._cmd('PASS $pass', expect: const [230, 202, 332, 530]);
        if (pr.code == 530) throw DownloadError('FTP login failed: ${pr.text}', retryable: false, status: 530);
        if (pr.code == 332) throw DownloadError('FTP: account (ACCT) required — not supported', retryable: false);
      } else if (u.code == 332) {
        throw DownloadError('FTP: account (ACCT) required — not supported', retryable: false);
      }
      await ftp._cmd('TYPE I', expect: const [200]);
      return ftp;
    } catch (e) {
      await ftp.close();
      rethrow;
    }
  }

  /// Immediate teardown (used by stop()); pending reads fail and the
  /// worker unwinds.
  void abort() {
    _closed = true;
    _data?.destroy();
    _ctrl.destroy();
  }

  Socket? _data;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      _ctrl.add(utf8.encode('QUIT\r\n'));
      await _ctrl.flush().timeout(const Duration(seconds: 3));
    } catch (_) {}
    try {
      await _lines.cancel();
    } catch (_) {}
    _ctrl.destroy();
  }

  /// Reads one (possibly multi-line) reply: `123-...` lines until `123 ...`.
  Future<_Reply> _readReply() async {
    String? first;
    final buf = StringBuffer();
    while (true) {
      if (!await _lines.moveNext()) throw const SocketException('FTP control connection closed');
      final line = _lines.current;
      if (first == null) {
        first = line;
        buf.writeln(line);
        if (line.length < 4 || line[3] != '-') break;
      } else {
        buf.writeln(line);
        if (line.length >= 4 && line[3] == ' ' && line.substring(0, 3) == first.substring(0, 3)) break;
      }
    }
    final code = first.length >= 3 ? int.tryParse(first.substring(0, 3)) ?? 0 : 0;
    return _Reply(code, buf.toString().trim());
  }

  Future<_Reply> _cmd(String cmd, {List<int> expect = const [200]}) async {
    _ctrl.add(utf8.encode('$cmd\r\n'));
    await _ctrl.flush();
    final r = await _readReply().timeout(const Duration(seconds: 30));
    if (!expect.contains(r.code)) {
      final shown = cmd.startsWith('PASS ') ? 'PASS ****' : cmd;
      throw DownloadError('FTP $shown: ${r.text}', retryable: r.code >= 400 && r.code < 500, status: r.code);
    }
    return r;
  }

  /// File size, or -1 when the server does not report it.
  Future<int> size(String path) async {
    try {
      final r = await _cmd('SIZE $path', expect: const [213]);
      return int.tryParse(r.text.split(RegExp(r'\s+')).last) ?? -1;
    } on DownloadError {
      return -1;
    }
  }

  /// True when the server accepts `REST` (needed for segments / resume).
  Future<bool> supportsRest() async {
    try {
      await _cmd('REST 1', expect: const [350]);
      await _cmd('REST 0', expect: const [350]);
      return true;
    } on DownloadError {
      return false;
    }
  }

  /// Opens a passive data connection to the control connection's peer.
  Future<Socket> _openData() async {
    final peer = _ctrl.remoteAddress;
    int? port;
    if (peer.type == InternetAddressType.IPv6) {
      port = await _epsv();
    } else {
      try {
        final r = await _cmd('PASV', expect: const [227]);
        port = parsePasvPort(r.text);
      } on DownloadError {
        port = await _epsv(); // PASV refused: some servers only do EPSV
      }
    }
    if (port == null) throw DownloadError('FTP: cannot parse passive-mode reply', retryable: false);
    final s = await Socket.connect(peer, port, timeout: const Duration(seconds: 20));
    _data = s;
    return s;
  }

  Future<int?> _epsv() async {
    final r = await _cmd('EPSV', expect: const [229]);
    return parseEpsvPort(r.text);
  }

  /// Downloads bytes [offset..offset+length) of [path] (length < 0 = to EOF)
  /// into [raf] at [fileOffset]. Returns bytes written.
  Future<int> retrieve(String path, int offset, int length, RandomAccessFile raf, int fileOffset, RateLimiter limiter,
      SpeedMeter meter, void Function(int written) onWritten, ProgressCb onProgress, bool Function() stopped,
      {void Function(int committedEnd)? onCommitted}) async {
    final data = await _openData();
    try {
      if (offset > 0) {
        await _cmd('REST $offset', expect: const [350]);
      }
      await _cmd('RETR $path', expect: const [125, 150]);
      var written = 0;
      var lastCommit = DateTime.now().millisecondsSinceEpoch;
      final buf = BytesBuilder(copy: false);
      var bufStart = fileOffset;

      Future<void> writeBuf() async {
        if (buf.isEmpty) return;
        var d = buf.takeBytes();
        if (length >= 0) {
          final maxLen = fileOffset + length - bufStart;
          if (maxLen <= 0) return;
          if (d.length > maxLen) d = Uint8List.sublistView(d, 0, maxLen);
        }
        await raf.setPosition(bufStart);
        await raf.writeFrom(d);
        bufStart += d.length;
        onCommitted?.call(bufStart);
      }

      try {
        await for (final chunk in data.timeout(const Duration(seconds: 30))) {
          if (stopped()) break;
          // Throttle in small slices so a large socket read under a low speed
          // limit cannot delay stop() by seconds.
          var throttled = 0;
          while (throttled < chunk.length && !stopped()) {
            final n = min(16384, chunk.length - throttled);
            await limiter.acquire(n);
            throttled += n;
          }
          if (stopped()) break;
          buf.add(chunk);
          written += chunk.length;
          if (length >= 0 && written > length) {
            // server sent past the requested range: keep only `length` bytes
            written = length;
          }
          meter.add(chunk.length);
          onWritten(written);
          if (buf.length >= adaptiveBufferSize(meter.bytesPerSec)) await writeBuf();
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastCommit > 1000) {
            await raf.flush();
            lastCommit = now;
            onProgress();
          }
          if (length >= 0 && written >= length) break;
        }
      } finally {
        await writeBuf();
        await raf.flush();
        // Close the data socket *before* waiting for the closing reply: when
        // we stop early (end of a segment) the server only answers (426/226)
        // once the data connection is gone.
        data.destroy();
      }
      try {
        await _readReply().timeout(const Duration(seconds: 10));
      } catch (_) {}
      return written;
    } finally {
      data.destroy();
      _data = null;
    }
  }
}

/// Port from a `227 Entering Passive Mode (h1,h2,h3,h4,p1,p2)` reply (the
/// host part is ignored), or null.
int? parsePasvPort(String reply) {
  final m = RegExp(r'(\d+),\s*(\d+),\s*(\d+),\s*(\d+),\s*(\d+),\s*(\d+)').firstMatch(reply);
  if (m == null) return null;
  final p = int.parse(m[5]!) * 256 + int.parse(m[6]!);
  return p > 0 && p < 65536 ? p : null;
}

/// Port from a `229 Entering Extended Passive Mode (|||port|)` reply, or null.
int? parseEpsvPort(String reply) {
  final m = RegExp(r'\((.)\1\1(\d+)\1\)').firstMatch(reply);
  if (m == null) return null;
  final p = int.parse(m[2]!);
  return p > 0 && p < 65536 ? p : null;
}
