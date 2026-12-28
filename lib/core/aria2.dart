// v2.0: aria2 engine for magnet/torrent downloads. Runs the bundled aria2c
// binary with an RPC server bound to 127.0.0.1 only, on a random ephemeral
// port, protected by a random 32-char secret. The Dart side talks to it via
// JSON-RPC and never exposes the port or token outside the device.
//
// Fail-open everywhere: if the binary is missing or refuses to start, the
// manager falls back to the built-in torrent engine — downloads never break.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'engine.dart' show DownloadError;
import 'models.dart';
import 'net.dart';
import 'sanitize.dart';

const _ch = MethodChannel('neondl/system');

/// Resolved aria2c binary path, or null when unavailable.
String? _binaryPath;
bool _probed = false;

/// Locates the aria2c binary:
/// - Android: jniLibs libaria2.so, unpacked to the app's nativeLibraryDir
///   (named `lib*.so` so the APK packager ships and extracts it).
/// - Windows: `aria2\aria2c.exe` next to the executable.
Future<String?> locateAria2() async {
  if (_probed) return _binaryPath;
  _probed = true;
  try {
    if (Platform.isAndroid) {
      final dir = await _ch.invokeMethod<String>('nativeLibDir');
      if (dir != null && dir.isNotEmpty) {
        final f = File('$dir/libaria2.so');
        if (await f.exists()) {
          _binaryPath = f.path;
          return _binaryPath;
        }
      }
    } else if (Platform.isWindows) {
      final exe = Platform.resolvedExecutable;
      for (final cand in [
        '${exe.substring(0, exe.lastIndexOf(Platform.pathSeparator))}/aria2/aria2c.exe',
        'aria2/aria2c.exe',
      ]) {
        final f = File(cand);
        if (await f.exists()) {
          _binaryPath = cand;
          return _binaryPath;
        }
      }
    }
  } catch (_) {}
  _binaryPath = null;
  return null;
}

String _randomToken([int length = 32]) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final r = Random.secure();
  return [for (var i = 0; i < length; i++) alphabet[r.nextInt(alphabet.length)]].join();
}

/// One shared aria2 daemon for the whole app (started lazily, restarted if
/// it dies). RPC is loopback-only with a per-session secret.
class Aria2Daemon {
  Aria2Daemon._();
  static final Aria2Daemon I = Aria2Daemon._();

  Process? _proc;
  int port = 0;
  String secret = '';
  int _seq = 0;

  bool get running => _proc != null;

  /// Starts (or reuses) the daemon inside [saveDir]. Throws on failure so the
  /// caller can fall back to the built-in engine.
  Future<void> ensure(String saveDir, {double seedRatio = 0, int seedTimeMinutes = 0}) async {
    if (_proc != null) {
      final alive = _proc!.pid != 0;
      if (alive) return;
      _proc = null;
    }
    final bin = await locateAria2();
    if (bin == null) throw const ProcessException('aria2c', []);
    final r = Random.secure();
    port = 49152 + r.nextInt(65535 - 49152);
    secret = _randomToken();
    await Directory(saveDir).create(recursive: true);
    final args = [
      bin,
      '--enable-rpc=true',
      '--rpc-listen-all=false',
      '--rpc-listen-port=$port',
      '--rpc-secret=$secret',
      '--dir=$saveDir',
      '--enable-dht=true',
      '--enable-peer-exchange=true',
      '--auto-file-renaming=false',
      '--allow-overwrite=false',
      '--continue=true',
      '--file-allocation=none',
      '--console-log-level=warn',
      '--seed-ratio=${seedRatio > 0 ? seedRatio : 0.0}',
      '--seed-time=${seedTimeMinutes > 0 ? '$seedTimeMinutes' : '0'}',
      '--dht-entry-point=router.bittorrent.com:6881',
      '--dht-file-path=$saveDir/.neondl-dht.dat',
    ];
    final p = await Process.start(args.first, args.sublist(1), workingDirectory: saveDir);
    // give it a moment; fail fast if it exits (bad binary, port taken twice, …)
    final killed = Completer<int>();
    unawaited(p.exitCode.then((c) => killed.complete(c)));
    await killed.future.timeout(const Duration(seconds: 2), onTimeout: () => -1).then((c) {
      if (c >= 0) throw StateError('aria2 exited immediately (code $c)');
      return c;
    });
    _proc = p;
    unawaited(p.exitCode.whenComplete(() => _proc = null));
  }

  void shutdown() {
    try {
      _proc?.kill();
    } catch (_) {}
    _proc = null;
  }

  Future<dynamic> call(String method, [List<dynamic> params = const []]) async {
    final c = buildClient();
    try {
      final req = await c.postUrl(Uri.parse('http://127.0.0.1:$port/jsonrpc'));
      req.headers.contentType = ContentType.json;
      // RPC calls only to 127.0.0.1, always with the secret token.
      req.headers.set('Authorization', 'token $secret');
      final id = ++_seq;
      req.write(jsonEncode({'jsonrpc': '2.0', 'id': '$id', 'method': method, 'params': params}));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await readBodyText(res);
      final j = jsonDecode(body);
      if (j is Map && j['error'] != null) throw StateError('aria2: ${j['error']}');
      return j is Map ? j['result'] : null;
    } finally {
      c.close(force: true);
    }
  }
}

/// A download handled by aria2. Mirrors the interface the manager expects
/// from the other runners (run / stop / stopped / speed).
class Aria2Runner {
  final DownloadTask task;
  final void Function() onProgress;
  final void Function(int bytes) onBytes;
  final Aria2Daemon daemon = Aria2Daemon.I;
  Timer? _timer;
  bool _stopped = false;
  String? _gid;
  int _lastCompleted = 0;
  int speed = 0;

  Aria2Runner(this.task, {required this.onProgress, required this.onBytes});

  bool get stopped => _stopped;

  Future<void> run() async {
    await daemon.ensure(task.saveDir);
    final opts = <String, dynamic>{
      'dir': task.saveDir,
      // v2.0: magnet dn= / file names are sanitized before touching the FS.
      'out': sanitizePathName(task.fileName),
      'select-file': task.torrentSelected.isEmpty
          ? null
          : [for (final i in task.torrentSelected) i + 1].join(','), // 1-based in aria2
      'seed-ratio': '0',
      'bt-save-metadata': task.magnet != null ? 'true' : null,
      'follow-torrent': 'true',
      'max-connection-per-server': '${task.threads}',
    }..removeWhere((k, v) => v == null);
    final r = await daemon.call('aria2.addUri', [
      [task.magnet ?? task.url],
      opts,
    ]);
    _gid = '$r';
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
    // wait until finished, error, or stopped
    while (!_stopped) {
      await Future.delayed(const Duration(seconds: 1));
      final st = _status;
      if (st == 'error') throw DownloadError('aria2 download failed');
      if (st == 'removed') {
        if (!_stopped) throw DownloadError('aria2 download removed', retryable: false);
        return;
      }
      if (_done) break;
    }
    _timer?.cancel();
    if (_stopped) return;
    task.downloadedBytes = task.totalBytes;
  }

  Map<String, dynamic>? _last;

  Future<void> _poll() async {
    if (_gid == null || _stopped) return;
    try {
      final r = await daemon.call('aria2.tellStatus', [_gid, ['status', 'completedLength', 'totalLength', 'downloadSpeed', 'numPieces', 'pieceLength']]);
      if (r is! Map) return;
      _last = Map<String, dynamic>.from(r);
      final done = int.tryParse('${r['completedLength']}') ?? 0;
      final total = int.tryParse('${r['totalLength']}') ?? 0;
      if (total > 0) task.totalBytes = total;
      if (done > _lastCompleted) onBytes(done - _lastCompleted);
      _lastCompleted = done;
      task.downloadedBytes = done;
      speed = int.tryParse('${r['downloadSpeed']}') ?? 0;
      task.speed = speed;
      onProgress();
    } catch (_) {}
  }

  String get _status {
    final s = '${_last?['status'] ?? 'active'}';
    if (s == 'complete') return 'complete';
    return s;
  }

  bool get _done => _status == 'complete';

  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    final gid = _gid;
    if (gid != null && daemon.running) {
      try {
        await daemon.call('aria2.forceRemove', [gid]);
      } catch (_) {}
    }
    _gid = null;
  }
}

/// True when the aria2 engine can be used on this device (binary present).
Future<bool> aria2Available() => locateAria2().then((p) => p != null);
