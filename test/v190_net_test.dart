// v1.9.0 network tests (real sockets on loopback, so no testWidgets in this
// file: TestWidgetsFlutterBinding would answer every HttpClient with 400):
// slow-part rescue in the engine and DNS-over-HTTPS.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/doh.dart';
import 'package:neondl/core/engine.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/net.dart';
import 'package:neondl/core/segments.dart';

const mb = 1024 * 1024;

// ------------------------------------------------------------------ test server
late HttpServer server;
late Uint8List data;
final hostsSeen = <String>[];

/// Range server where a request starting at byte 0 trickles (the "slow
/// connection"); every other range is fast.
Future<void> serve(HttpRequest r) async {
  final res = r.response;
  hostsSeen.add(r.headers.value('host') ?? '');
  final range = r.headers.value('range');
  res.headers.set('ETag', '"v9"');
  if (range != null) {
    final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
    final a = int.parse(m[1]!);
    final b = m[2]!.isEmpty ? data.length - 1 : min(int.parse(m[2]!), data.length - 1);
    res.statusCode = 206;
    res.headers.set('Content-Range', 'bytes $a-$b/${data.length}');
    res.contentLength = b - a + 1;
    final slow = a == 0 && b > 0;
    final chunk = slow ? 16 * 1024 : 64 * 1024;
    try {
      for (var i = a; i <= b; i += chunk) {
        res.add(Uint8List.sublistView(data, i, min(i + chunk, b + 1)));
        await res.flush();
        await Future.delayed(Duration(milliseconds: slow ? 100 : 5));
      }
    } catch (_) {
      return; // client went away (split / stop)
    }
  } else {
    res.contentLength = data.length;
    res.add(data);
  }
  try {
    await res.close();
  } catch (_) {}
}

// ------------------------------------------------------------------ DNS helpers
/// A DNS response for [host]: CNAME (compressed) + A [ip] (+ optional AAAA).
Uint8List dnsResponse(String host, List<int> ip, {int rcode = 0, List<int>? ip6}) {
  final q = buildDnsQuery(host, kDnsA);
  final b = BytesBuilder();
  final an = rcode == 0 ? (ip6 == null ? 2 : 3) : 0;
  b.add([0, 0, 0x81, 0x80 | rcode, 0, 1, 0, an, 0, 0, 0, 0]);
  b.add(q.sublist(12)); // question
  if (an > 0) {
    // CNAME: name = pointer to the question name (offset 12) -> "cdn" + pointer
    b.add([0xC0, 12, 0, kDnsCname, 0, 1, 0, 0, 0, 60]);
    b.add([0, 6, 3, 0x63, 0x64, 0x6e, 0xC0, 12]); // "cdn" + ptr
    b.add([0xC0, 12, 0, kDnsA, 0, 1, 0, 0, 1, 0x2c, 0, 4, ...ip]); // ttl 300
    if (ip6 != null) b.add([0xC0, 12, 0, kDnsAAAA, 0, 1, 0, 0, 0, 30, 0, 16, ...ip6]);
  }
  return b.takeBytes();
}

void main() {
  setUpAll(() async {
    data = Uint8List.fromList(List.generate(8 * mb + 77, (i) => (i * 13 + (i >> 11)) & 0xff));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(serve);
  });
  tearDownAll(() => server.close(force: true));
  tearDown(() {
    dohResolver = null;
  });

  String url([String host = '127.0.0.1']) => 'http://$host:${server.port}/big.bin';

  // ================================================================ rescue: engine
  group('slow-part rescue in the engine', () {
    test('a free connection takes over the tail of the slow part; file is intact', () async {
      final dir = Directory.systemTemp.createTempSync('rescue').path;
      final t = DownloadTask(id: 'r1', url: url(), fileName: 'big.bin', saveDir: dir, threads: 4);
      final d = HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {});
      await d.run().timeout(const Duration(seconds: 40));
      expect(d.rescues, greaterThanOrEqualTo(1));
      expect(t.parts, 4);
      expect(t.segments.length, greaterThan(4)); // the slow part was split
      expect(segmentsCover(t.segments, data.length), isTrue);
      expect(File('$dir/big.bin').readAsBytesSync(), data);
      // The per-connection bar still has one entry per original part.
      expect(partProgress(t)!.length, 4);
    });

    test('rescue off: same result, no split of the slow part', () async {
      final dir = Directory.systemTemp.createTempSync('rescue-off').path;
      final t = DownloadTask(id: 'r2', url: url(), fileName: 'big.bin', saveDir: dir, threads: 4);
      final d = HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {}, rescueSlow: false);
      await d.run().timeout(const Duration(seconds: 60));
      expect(d.rescues, 0);
      expect(File('$dir/big.bin').readAsBytesSync(), data);
    });

    test('stop after a rescue, persist, resume with a new downloader: intact', () async {
      final dir = Directory.systemTemp.createTempSync('rescue-resume').path;
      final t = DownloadTask(id: 'r3', url: url(), fileName: 'big.bin', saveDir: dir, threads: 4);
      final d1 = HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {});
      final run = d1.run();
      final until = DateTime.now().add(const Duration(seconds: 20));
      while (d1.rescues == 0 && DateTime.now().isBefore(until)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      await Future.delayed(const Duration(milliseconds: 150));
      d1.stop();
      await run;
      expect(d1.rescues, greaterThanOrEqualTo(1));
      final saved = DownloadTask.fromJson(jsonDecode(jsonEncode(t.toJson())));
      expect(segmentsCover(saved.segments, data.length), isTrue);
      expect(saved.segments.length, greaterThan(4));
      final p = partProgress(saved)!;
      expect(p.length, 4);
      expect(p.every((v) => v >= 0 && v <= 1), isTrue);
      final d2 = HttpDownloader(saved, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {});
      await d2.run().timeout(const Duration(seconds: 40));
      expect(File('$dir/big.bin').readAsBytesSync(), data);
    });
  });

  // ================================================================ DoH
  group('DNS-over-HTTPS', () {
    test('query encoding (RFC 1035 / 8484)', () {
      final q = buildDnsQuery('example.com', kDnsA);
      expect(q.sublist(0, 12), [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
      expect(q.sublist(12), [7, ...utf8.encode('example'), 3, ...utf8.encode('com'), 0, 0, 1, 0, 1]);
      expect(base64UrlNoPad(q), isNot(contains('=')));
      expect(buildDnsQuery('example.com.', kDnsAAAA).sublist(12), [7, ...utf8.encode('example'), 3, ...utf8.encode('com'), 0, 0, 28, 0, 1]);
      expect(() => buildDnsQuery('bad..name', kDnsA), throwsFormatException);
    });

    test('wire response: CNAME skipped, compressed names, A + AAAA', () {
      final r = parseDnsResponse(dnsResponse('dl.example.com', [93, 184, 216, 34],
          ip6: [0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]));
      expect(r.map((a) => a.address.address).toList(), ['93.184.216.34', '2001:db8::1']);
      expect(r.first.ttl, 300);
    });

    test('wire response: errors', () {
      expect(() => parseDnsResponse(dnsResponse('x.example', [1, 2, 3, 4], rcode: 3)), throwsFormatException); // NXDOMAIN
      expect(() => parseDnsResponse(Uint8List.fromList([0, 0, 1, 0])), throwsFormatException);
      final q = buildDnsQuery('x.example', kDnsA); // a query, not a response
      expect(() => parseDnsResponse(q), throwsFormatException);
      final cut = dnsResponse('x.example', [1, 2, 3, 4]);
      expect(() => parseDnsResponse(Uint8List.sublistView(cut, 0, cut.length - 2)), throwsFormatException);
    });

    test('JSON response (application/dns-json)', () {
      final r = parseDnsJson(
          '{"Status":0,"Answer":[{"name":"a.example.","type":5,"TTL":10,"data":"b.example."},{"name":"b.example.","type":1,"TTL":120,"data":"10.0.0.7"}]}');
      expect(r.single.address.address, '10.0.0.7');
      expect(r.single.ttl, 120);
      expect(() => parseDnsJson('{"Status":3}'), throwsFormatException);
      expect(() => parseDnsJson('[]'), throwsFormatException);
    });

    test('settings modes -> endpoints; custom must be https', () {
      expect(dohEndpoint('off', ''), isNull);
      expect(dohEndpoint('cloudflare', ''), 'https://cloudflare-dns.com/dns-query');
      expect(dohEndpoint('google', ''), 'https://dns.google/dns-query');
      expect(dohEndpoint('adguard', ''), 'https://dns.adguard-dns.com/dns-query');
      expect(dohEndpoint('custom', 'https://doh.example/dns-query'), 'https://doh.example/dns-query');
      expect(dohEndpoint('custom', 'http://doh.example/dns-query'), isNull);
      expect(validDohUrl('nonsense'), isFalse);
      configureDoh('google', '');
      final r = dohResolver;
      expect(r?.endpoint, 'https://dns.google/dns-query');
      configureDoh('google', '');
      expect(identical(dohResolver, r), isTrue); // cache kept
      configureDoh('off', '');
      expect(dohResolver, isNull);
    });

    test('downloads resolve through DoH; Host header keeps the name', () async {
      // Local "DoH server" (http so the test needs no certificate).
      final doh = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var queries = 0;
      doh.listen((r) async {
        queries++;
        final q = base64Url.decode(base64Url.normalize(r.uri.queryParameters['dns']!));
        final isA = q[q.length - 3] == kDnsA;
        r.response.headers.contentType = ContentType('application', 'dns-message');
        r.response.add(isA ? dnsResponse('files.neondl.test', [127, 0, 0, 1]) : dnsResponse('files.neondl.test', [], rcode: 3));
        await r.response.close();
      });
      dohResolver = DohResolver('http://127.0.0.1:${doh.port}/dns-query');
      try {
        hostsSeen.clear();
        final dir = Directory.systemTemp.createTempSync('doh').path;
        final t = DownloadTask(id: 'd1', url: url('files.neondl.test'), fileName: 'big.bin', saveDir: dir, threads: 2);
        await HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {}, rescueSlow: false)
            .run()
            .timeout(const Duration(seconds: 60));
        expect(File('$dir/big.bin').readAsBytesSync(), data);
        expect(queries, greaterThanOrEqualTo(1));
        expect(dohResolver!.hits, greaterThanOrEqualTo(1));
        expect(hostsSeen, everyElement('files.neondl.test:${server.port}'));
      } finally {
        await doh.close(force: true);
      }
    });

    test('DoH failure falls back to the system DNS', () async {
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      dohResolver = DohResolver('http://127.0.0.1:$port/dns-query', timeout: const Duration(seconds: 2));
      final p = await probeUrl(url('localhost'));
      expect(p.statusCode, 206);
      expect(p.total, data.length);
      expect(dohResolver!.failures, greaterThanOrEqualTo(1));
    });

    test('a proxy bypasses DoH (no connection factory override for DoH)', () async {
      dohResolver = DohResolver('http://127.0.0.1:9/dns-query', timeout: const Duration(seconds: 1));
      // Through an HTTP proxy that is our own range server: the request still
      // works and the resolver is never asked.
      final c = buildClient(proxy: ProxyConfig(type: ProxyType.http, host: '127.0.0.1', port: server.port));
      try {
        final req = await c.getUrl(Uri.parse('http://unresolvable.neondl.test/big.bin'));
        req.headers.set('range', 'bytes=0-0');
        final res = await req.close();
        await res.drain<void>();
        expect(res.statusCode, 206);
      } finally {
        c.close(force: true);
      }
      expect(dohResolver!.hits + dohResolver!.failures, 0);
    });
  });

}
