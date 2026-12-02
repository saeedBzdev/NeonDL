// v1.2 features: FTP downloads, Basic-auth credentials (user:pass@ in URLs),
// network-mode setting. The FTP integration tests run against a local
// pyftpdlib server (test/fixtures/ftp_server.py) and are skipped when
// python3 + pyftpdlib are not installed.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/engine.dart';
import 'package:neondl/core/ftp.dart';
import 'package:neondl/core/links.dart';
import 'package:neondl/core/manager.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/net.dart';

bool _hasPyFtpd() {
  try {
    return Process.runSync('python3', ['-c', 'import pyftpdlib']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

class _FtpServer {
  final Process proc;
  final int port;
  _FtpServer(this.proc, this.port);

  static Future<_FtpServer> start(String root, [List<String> extra = const []]) async {
    final p = await Process.start('python3', ['test/fixtures/ftp_server.py', root, ...extra]);
    final c = Completer<int>();
    p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
      final m = RegExp(r'^PORT (\d+)').firstMatch(l);
      if (m != null && !c.isCompleted) c.complete(int.parse(m[1]!));
    });
    p.stderr.drain<void>();
    return _FtpServer(p, await c.future.timeout(const Duration(seconds: 15)));
  }

  void stop() => proc.kill();
}

AppSettings _with(DownloadManager m, NetworkMode mode) =>
    AppSettings.fromJson(jsonDecode(jsonEncode(m.settings.toJson())))..networkMode = mode;

String _sha(List<int> b) => sha256.convert(b).toString();

void main() {
  group('FTP reply / URL parsing', () {
    test('PASV port (host part ignored)', () {
      expect(parsePasvPort('227 Entering Passive Mode (10,0,0,5,195,80).'), 195 * 256 + 80);
      expect(parsePasvPort('227 =127,0,0,1,4,1'), 1025);
      expect(parsePasvPort('227 garbage'), isNull);
    });
    test('EPSV port', () {
      expect(parseEpsvPort('229 Entering Extended Passive Mode (|||50123|)'), 50123);
      expect(parseEpsvPort('229 Entering Extended Passive Mode (!!!2121!)'), 2121);
      expect(parseEpsvPort('229 nope'), isNull);
    });
    test('ftpPath decodes, drops ;type=, rejects dirs and CR/LF', () {
      expect(ftpPath(Uri.parse('ftp://h/pub/a%20b.iso')), '/pub/a b.iso');
      expect(ftpPath(Uri.parse('ftp://h/pub/x.bin;type=i')), '/pub/x.bin');
      expect(() => ftpPath(Uri.parse('ftp://h/')), throwsA(isA<DownloadError>()));
      expect(() => ftpPath(Uri.parse('ftp://h/pub/')), throwsA(isA<DownloadError>()));
      expect(() => ftpPath(Uri.parse('ftp://h/a%0D%0ADELE%20x')), throwsA(isA<DownloadError>()));
    });
    test('ftp links are found in text / imported files', () {
      expect(urlsInText('get ftp://mirror.example/pub/f.iso now'), ['ftp://mirror.example/pub/f.iso']);
      expect(linksFromTextFile('ftp://a.example/x.zip\nhttps://b.example/y.zip'),
          ['ftp://a.example/x.zip', 'https://b.example/y.zip']);
    });
  });

  group('credentials', () {
    test('splitAuth moves percent-decoded user:pass out of the URL', () {
      final a = splitAuth(Uri.parse('https://bob:p%40ss%3Aw@example.com/f.zip'));
      expect(a.uri.toString(), 'https://example.com/f.zip');
      expect(a.user, 'bob');
      expect(a.pass, 'p@ss:w');
      final none = splitAuth(Uri.parse('https://example.com/f.zip'));
      expect(none.user, '');
      expect(none.uri.toString(), 'https://example.com/f.zip');
    });
    test('withBasicAuth adds a header unless one is set', () {
      final h = withBasicAuth({'X': '1'}, 'bob', 'pw');
      expect(h['Authorization'], 'Basic ${base64Encode(utf8.encode('bob:pw'))}');
      expect(withBasicAuth({'authorization': 'Bearer t'}, 'bob', 'pw'), {'authorization': 'Bearer t'});
      expect(withBasicAuth({'X': '1'}, '', 'pw'), {'X': '1'});
    });
    test('task auth + kind ftp + network mode persist; old JSON defaults', () {
      final t = DownloadTask(id: '1', url: 'ftp://h/f', fileName: 'f', saveDir: '/tmp', kind: TaskKind.ftp, authUser: 'u', authPass: 'p');
      final back = DownloadTask.fromJson(jsonDecode(jsonEncode(t.toJson())));
      expect(back.kind, TaskKind.ftp);
      expect(back.authUser, 'u');
      expect(back.authPass, 'p');
      final legacy = Map<String, dynamic>.from(t.toJson())
        ..remove('authUser')
        ..remove('authPass');
      expect(DownloadTask.fromJson(legacy).authUser, '');
      final s = AppSettings(networkMode: NetworkMode.wifiOnly);
      expect(AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson()))).networkMode, NetworkMode.wifiOnly);
      expect(AppSettings.fromJson({}).networkMode, NetworkMode.any);
      expect(AppSettings.fromJson({'netMode': 'bogus'}).networkMode, NetworkMode.any);
    });
  });

  group('HTTP Basic auth + https upgrade fallback', () {
    late HttpServer server;
    final body = Uint8List.fromList(List.generate(300000, (i) => i * 7 & 0xff));
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final ok = r.headers.value('authorization') == 'Basic ${base64Encode(utf8.encode('bob:s3cr:et'))}';
        if (!ok) {
          r.response.statusCode = 401;
          await r.response.close();
          return;
        }
        final range = r.headers.value('range');
        if (range != null) {
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
          final a = int.parse(m[1]!);
          final b = m[2]!.isEmpty ? body.length - 1 : min(int.parse(m[2]!), body.length - 1);
          r.response.statusCode = 206;
          r.response.headers.set('Content-Range', 'bytes $a-$b/${body.length}');
          r.response.contentLength = b - a + 1;
          r.response.add(Uint8List.sublistView(body, a, b + 1));
        } else {
          r.response.contentLength = body.length;
          r.response.add(body);
        }
        await r.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    test('user:pass@ in an http URL downloads (https attempt falls back)', () async {
      final dir = await Directory.systemTemp.createTemp('ndl_auth');
      final url = 'http://bob:s3cr%3Aet@127.0.0.1:${server.port}/f.bin';
      final p = await probeUrl(url);
      expect(p.statusCode, 206);
      expect(p.finalUrl.startsWith('http://'), isTrue); // no https here: kept http
      final t = DownloadTask(id: 'a', url: url, fileName: 'f.bin', saveDir: dir.path, threads: 3);
      await HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {}).run();
      expect(t.url.contains('@'), isFalse, reason: 'credentials moved out of the URL');
      expect(t.authUser, 'bob');
      expect(_sha(await File(t.filePath).readAsBytes()), _sha(body));
      await dir.delete(recursive: true);
    });

    test('without credentials the server says 401', () async {
      final p = await probeUrl('http://127.0.0.1:${server.port}/f.bin');
      expect(p.statusCode, 401);
    });
  });

  group('network mode', () {
    test('Wi-Fi only blocks on mobile data, allows Wi-Fi / Ethernet; unknown fails open', () async {
      final dir = await Directory.systemTemp.createTemp('ndl_net');
      final m = DownloadManager();
      String? type = 'mobile';
      m.networkType = () async => type;
      await m.init(dir.path, defaultSaveDir: dir.path);
      expect(m.networkBlocked, isFalse); // mode any
      await m.updateSettings(_with(m, NetworkMode.wifiOnly));
      expect(m.networkBlocked, isTrue);
      type = 'ethernet';
      await m.updateSettings(_with(m, NetworkMode.any));
      await m.updateSettings(_with(m, NetworkMode.wifiOnly));
      expect(m.networkBlocked, isFalse);
      type = null;
      await m.updateSettings(_with(m, NetworkMode.mobileOnly));
      expect(m.networkBlocked, isFalse);
      await m.dispose();
      await dir.delete(recursive: true);
    });
  });

  group('FTP downloads (local pyftpdlib)', () {
    final skip = _hasPyFtpd() ? false : 'python3 + pyftpdlib not installed';
    late Directory root;
    late Uint8List data;

    setUpAll(() async {
      root = await Directory.systemTemp.createTemp('ndl_ftproot');
      final r = Random(42);
      data = Uint8List.fromList(List.generate(2 * 1024 * 1024 + 12345, (_) => r.nextInt(256)));
      await File('${root.path}/big file.bin').writeAsBytes(data);
    });
    tearDownAll(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    Future<DownloadTask> run(int port, {String user = '', String pass = '', int threads = 4, int limit = 0}) async {
      final dir = await Directory.systemTemp.createTemp('ndl_ftpout');
      final t = DownloadTask(
          id: 'f', url: 'ftp://127.0.0.1:$port/big%20file.bin', fileName: 'out.bin', saveDir: dir.path, threads: threads,
          kind: TaskKind.ftp, authUser: user, authPass: pass);
      await FtpDownloader(t, limiter: RateLimiter(limit), meter: SpeedMeter(), onProgress: () {}).run();
      return t;
    }

    test('segmented download with login (password with @ and :) via masqueraded PASV', () async {
      final s = await _FtpServer.start(root.path);
      try {
        final t = await run(s.port, user: 'user', pass: 'p@ss:word');
        expect(t.resumable, isTrue);
        expect(t.segments.length, greaterThan(1));
        expect(t.totalBytes, data.length);
        expect(_sha(await File(t.filePath).readAsBytes()), _sha(data));
      } finally {
        s.stop();
      }
    }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

    test('anonymous login works', () async {
      final s = await _FtpServer.start(root.path);
      try {
        final t = await run(s.port, threads: 2);
        expect(_sha(await File(t.filePath).readAsBytes()), _sha(data));
      } finally {
        s.stop();
      }
    }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

    test('server without REST falls back to a single stream', () async {
      final s = await _FtpServer.start(root.path, ['--no-rest']);
      try {
        final t = await run(s.port, user: 'user', pass: 'p@ss:word');
        expect(t.resumable, isFalse);
        expect(_sha(await File(t.filePath).readAsBytes()), _sha(data));
      } finally {
        s.stop();
      }
    }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

    test('per-IP connection limit (421): extra workers drop out, download completes', () async {
      final s = await _FtpServer.start(root.path, ['--max-per-ip', '2']);
      try {
        final t = await run(s.port, user: 'user', pass: 'p@ss:word', threads: 6);
        expect(_sha(await File(t.filePath).readAsBytes()), _sha(data));
      } finally {
        s.stop();
      }
    }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

    test('wrong password fails without retrying', () async {
      final s = await _FtpServer.start(root.path);
      try {
        await expectLater(run(s.port, user: 'user', pass: 'nope'),
            throwsA(isA<DownloadError>().having((e) => e.retryable, 'retryable', isFalse)));
      } finally {
        s.stop();
      }
    }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

    test('pause mid-way keeps committed progress and resumes with REST', () async {
      final s = await _FtpServer.start(root.path);
      final dir = await Directory.systemTemp.createTemp('ndl_ftpres');
      try {
        final t = DownloadTask(
            id: 'r', url: 'ftp://127.0.0.1:${s.port}/big%20file.bin', fileName: 'out.bin', saveDir: dir.path, threads: 3,
            kind: TaskKind.ftp, authUser: 'user', authPass: 'p@ss:word');
        final d1 = FtpDownloader(t, limiter: RateLimiter(600 * 1024), meter: SpeedMeter(), onProgress: () {});
        final f1 = d1.run();
        // wait for real progress (the machine may be busy running other tests)
        for (var i = 0; i < 200 && d1.liveBytes < 300 * 1024; i++) {
          await Future.delayed(const Duration(milliseconds: 100));
        }
        expect(d1.liveBytes, greaterThan(0));
        final sw = Stopwatch()..start();
        d1.stop();
        await f1.timeout(const Duration(seconds: 10));
        expect(sw.elapsed.inSeconds, lessThan(5), reason: 'stop() aborts sockets promptly');
        final done = t.segments.fold<int>(0, (a, s) => a + s.done);
        expect(done, greaterThan(0));
        expect(done, lessThan(data.length));
        final back = DownloadTask.fromJson(jsonDecode(jsonEncode(t.toJson()))); // persisted + reloaded
        await FtpDownloader(back, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {}).run();
        expect(_sha(await File(back.filePath).readAsBytes()), _sha(data));
      } finally {
        s.stop();
        await dir.delete(recursive: true);
      }
    }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
  });
}
