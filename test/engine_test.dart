// Download engine against a local Range-capable server (no internet needed).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/engine.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/net.dart';
import 'package:neondl/core/segments.dart';
import 'package:neondl/core/remote_server.dart';
import 'package:neondl/core/torrent.dart';

late HttpServer server;
late Uint8List data;
int rangeRequests = 0;
bool supportRanges = true;

Future<void> serve(HttpRequest r) async {
  final res = r.response;
  final range = r.headers.value('range');
  res.headers.set('ETag', '"v1"');
  if (range != null && supportRanges && (r.headers.value('if-range') ?? '"v1"') == '"v1"') {
    rangeRequests++;
    final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
    final a = int.parse(m[1]!);
    final b = m[2]!.isEmpty ? data.length - 1 : min(int.parse(m[2]!), data.length - 1);
    res.statusCode = 206;
    res.headers.set('Content-Range', 'bytes $a-$b/${data.length}');
    res.contentLength = b - a + 1;
    // trickle so the test can stop mid-way
    for (var i = a; i <= b; i += 65536) {
      res.add(Uint8List.sublistView(data, i, min(i + 65536, b + 1)));
      await res.flush();
      await Future.delayed(const Duration(milliseconds: 15));
    }
  } else {
    res.contentLength = data.length;
    res.add(data);
  }
  await res.close();
}

void main() {
  setUpAll(() async {
    data = Uint8List.fromList(List.generate(6 * 1024 * 1024 + 123, (i) => (i * 31 + (i >> 9)) & 0xff));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(serve);
  });
  tearDownAll(() => server.close(force: true));

  String url() => 'http://127.0.0.1:${server.port}/file.bin';

  test('probe detects size + Range support', () async {
    final p = await probeUrl(url());
    expect(p.statusCode, 206);
    expect(p.total, data.length);
    expect(p.resumable, isTrue);
    expect(p.etag, '"v1"');
  });

  test('multi-threaded download, stop mid-way, resume only the missing parts', () async {
    final dir = Directory.systemTemp.createTempSync('eng').path;
    final t = DownloadTask(id: '1', url: url(), fileName: 'file.bin', saveDir: dir, threads: 6);
    final d1 = HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {});
    final run = d1.run();
    // stop after ~30% of the bytes were written
    while (d1.liveBytes < data.length * .3) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    d1.stop();
    await run;
    final saved = DownloadTask.fromJson(jsonDecode(jsonEncode(t.toJson()))); // persisted state
    final before = doneBytes(saved.segments);
    expect(before, greaterThan(0));
    expect(before, lessThan(data.length));
    expect(File('$dir/file.bin.ndl').existsSync(), isTrue);
    expect(File('$dir/file.bin').existsSync(), isFalse);
    rangeRequests = 0;
    final d2 = HttpDownloader(saved, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {});
    await d2.run();
    final out = File('$dir/file.bin').readAsBytesSync();
    expect(out.length, data.length);
    expect(sha256.convert(out), sha256.convert(data));
    expect(rangeRequests, greaterThan(0));
    expect(File('$dir/file.bin.ndl').existsSync(), isFalse);
  });

  test('server without Range support falls back to one stream', () async {
    supportRanges = false;
    addTearDown(() => supportRanges = true);
    final dir = Directory.systemTemp.createTempSync('eng2').path;
    final t = DownloadTask(id: '2', url: url(), fileName: 'f.bin', saveDir: dir, threads: 8);
    await HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {}).run();
    expect(t.resumable, isFalse);
    expect(sha256.convert(File('$dir/f.bin').readAsBytesSync()), sha256.convert(data));
  });

  test('speed limit is honoured', () async {
    final dir = Directory.systemTemp.createTempSync('eng3').path;
    final small = 'http://127.0.0.1:${server.port}/x';
    final t = DownloadTask(id: '3', url: small, fileName: 'x', saveDir: dir, threads: 2);
    final lim = RateLimiter(2 * 1024 * 1024); // 2 MB/s
    final sw = Stopwatch()..start();
    await HttpDownloader(t, limiter: lim, meter: SpeedMeter(), onProgress: () {}).run();
    // 6 MB at 2 MB/s => ~3 s (allow burst)
    expect(sw.elapsedMilliseconds, greaterThan(2200));
  });

  test('SOCKS5 proxy (local relay) carries the download', () async {
    var used = 0;
    final socks = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    socks.listen((c) async {
      used++;
      final buf = <int>[];
      final ready = Completer<Socket>();
      Socket? up;
      c.listen((d) async {
        if (up != null) {
          up!.add(d);
          return;
        }
        buf.addAll(d);
        if (buf.length >= 3 && buf.length == 3) {
          c.add([5, 0]);
          buf.clear();
          return;
        }
        if (buf.length > 6 && buf[0] == 5 && buf[1] == 1) {
          final len = buf[4];
          final host = utf8.decode(buf.sublist(5, 5 + len));
          final port = (buf[5 + len] << 8) | buf[6 + len];
          up = await Socket.connect(host, port);
          up!.listen(c.add, onDone: () => c.destroy());
          c.add([5, 0, 0, 1, 127, 0, 0, 1, 0, 0]);
          ready.complete(up);
        }
      }, onDone: () => up?.destroy());
    });
    addTearDown(socks.close);
    final dir = Directory.systemTemp.createTempSync('eng4').path;
    final t = DownloadTask(id: '4', url: url(), fileName: 's.bin', saveDir: dir, threads: 3);
    await HttpDownloader(t,
            proxy: ProxyConfig(type: ProxyType.socks5, host: '127.0.0.1', port: socks.port),
            limiter: RateLimiter(),
            meter: SpeedMeter(),
            onProgress: () {})
        .run();
    expect(used, greaterThan(0));
    expect(sha256.convert(File('$dir/s.bin').readAsBytesSync()), sha256.convert(data));
  });

  test('proxy url parsing + header lines', () {
    final p = ProxyConfig.parse('socks5://u:p%40ss@10.0.0.1:1080')!;
    expect(p.type, ProxyType.socks5);
    expect(p.pass, 'p@ss');
    expect(ProxyConfig.parse('http://1.2.3.4:8080')!.type, ProxyType.http);
    expect(ProxyConfig.parse('nonsense'), isNull);
    expect(parseHeaderLines('Referer: https://a.com/x\nX-Token:  abc \nbad line'), {'Referer': 'https://a.com/x', 'X-Token': 'abc'});
  });

  test('remote server accepts links only with the right key', () async {
    final got = <String>[];
    final rs = RemoteServer(onLinks: (u, s) async {
      got.addAll(u);
      return u.length;
    }, status: () => []);
    final addr = await rs.start(port: 18765);
    addTearDown(rs.stop);
    final key = Uri.parse(addr).queryParameters['k']!;
    final c = HttpClient();
    final bad = await (await c.getUrl(Uri.parse('http://127.0.0.1:${rs.port}/'))).close();
    expect(bad.statusCode, 403);
    await bad.drain();
    final page = await (await c.getUrl(Uri.parse('http://127.0.0.1:${rs.port}/?k=$key'))).close();
    expect(page.statusCode, 200);
    expect(await utf8.decodeStream(page), contains('NeonDL'));
    final req = await c.postUrl(Uri.parse('http://127.0.0.1:${rs.port}/add?k=$key'));
    req.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
    req.write('mode=queue&links=${Uri.encodeQueryComponent('https://a.com/1.zip\nhttps://b.com/2.mp4')}');
    final res = await req.close();
    expect(jsonDecode(await utf8.decodeStream(res))['added'], 2);
    expect(got, ['https://a.com/1.zip', 'https://b.com/2.mp4']);
    c.close();
  });

  test('magnet parsing and torrent piece selection', () {
    final m = parseMagnet('magnet:?xt=urn:btih:DD8255ECDC7CA55FB0BBF81323D87062DB1F6D1C&dn=Big+Buck+Bunny&tr=udp%3A%2F%2Ftracker.example%3A80')!;
    expect(m.infoHash, 'dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c');
    expect(m.name, 'Big Buck Bunny');
    expect(m.trackers.single.toString(), 'udp://tracker.example:80');
    // base32 form
    expect(parseMagnet('magnet:?xt=urn:btih:3WBFL3G4PSSV7MF37AJSHWDQMLNR63I4')!.infoHash, 'dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c');
    expect(parseMagnet('magnet:?dn=x'), isNull);
    // files: [0,100) [100,250) [250,1000) with 64-byte pieces
    final files = [(offset: 0, length: 100), (offset: 100, length: 150), (offset: 250, length: 750)];
    expect(wantedPieces(files, [1], 64, 16), {1, 2, 3});
    expect(wantedPieces(files, [0], 64, 16), {0, 1});
    expect(wantedPieces(files, [2], 64, 16), {3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15});
    final tf = buildTorrentFile(Uint8List.fromList(utf8.encode('d4:name1:xe')), [Uri.parse('udp://t:1')]);
    expect(utf8.decode(tf), 'd8:announce9:udp://t:113:announce-listll9:udp://t:1ee4:infod4:name1:xee');
  });
}
