// v1.6.0: "Smart download" against a local Range-capable server — the part
// count picked from the size is the number of connections actually used.
// (Separate from v160_test.dart: widget tests there mock HttpClient.)
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/engine.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/net.dart';
import 'package:neondl/core/segments.dart';

const mb = 1024 * 1024;

void main() {
  group('engine', () {
    late HttpServer server;
    final data = Uint8List.fromList(List.generate(6 * mb + 77, (i) => (i * 13 + (i >> 7)) & 0xff));
    var maxParallel = 0, parallel = 0;
    setUpAll(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final res = r.response;
        final range = r.headers.value('range');
        if (range != null) {
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
          final a = int.parse(m[1]!);
          final b = m[2]!.isEmpty ? data.length - 1 : min(int.parse(m[2]!), data.length - 1);
          res.statusCode = 206;
          res.headers.set('Content-Range', 'bytes $a-$b/${data.length}');
          res.contentLength = b - a + 1;
          if (b - a > 0) {
            parallel++;
            maxParallel = max(maxParallel, parallel);
          }
          for (var i = a; i <= b; i += 262144) {
            res.add(Uint8List.sublistView(data, i, min(i + 262144, b + 1)));
            await res.flush();
            await Future.delayed(const Duration(milliseconds: 5));
          }
          if (b - a > 0) parallel--;
        } else {
          res.contentLength = data.length;
          res.add(data);
        }
        await res.close();
      });
    });
    tearDownAll(() => server.close(force: true));

    test('smart: a 6 MB file is split into 2 parts / 2 connections even with max 16', () async {
      maxParallel = 0;
      final dir = Directory.systemTemp.createTempSync('smart').path;
      final t = DownloadTask(id: '1', url: 'http://127.0.0.1:${server.port}/f.bin', fileName: 'f.bin', saveDir: dir, threads: 16, smart: true);
      await HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {}).run();
      expect(t.parts, 2);
      expect(effectivePartCount(t), 2);
      expect(maxParallel, lessThanOrEqualTo(2));
      expect(sha256.convert(File('$dir/f.bin').readAsBytesSync()), sha256.convert(data));
    });

    test('smart off: the fixed count is used', () async {
      final dir = Directory.systemTemp.createTempSync('fixed').path;
      final t = DownloadTask(id: '2', url: 'http://127.0.0.1:${server.port}/f.bin', fileName: 'f.bin', saveDir: dir, threads: 8);
      await HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {}).run();
      expect(t.parts, 8);
      expect(sha256.convert(File('$dir/f.bin').readAsBytesSync()), sha256.convert(data));
    });
  });

}
