import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/segments.dart';

void main() {
  group('splitRanges', () {
    test('tiles the whole file with no gaps/overlaps', () {
      for (final total in [1, 1000, 524288, 10 * 1024 * 1024 + 7, 104857600]) {
        for (final n in [1, 3, 8, 16, 32]) {
          final s = splitRanges(total, n);
          expect(segmentsCover(s, total), isTrue, reason: 'total=$total n=$n');
          expect(s.length, lessThanOrEqualTo(n));
        }
      }
    });
    test('respects minimum segment size', () {
      final s = splitRanges(1024 * 1024, 16); // 1 MB -> max 2 x 512 KB
      expect(s.length, 2);
      expect(splitRanges(1000, 8).length, 1);
    });
    test('100 MB in 8 threads', () {
      final s = splitRanges(104857600, 8);
      expect(s.length, 8);
      expect(s.first.start, 0);
      expect(s.last.end, 104857599);
      expect(s.map((e) => e.length).reduce((a, b) => a + b), 104857600);
    });
  });

  group('resume math', () {
    test('only missing parts are re-downloaded', () {
      final s = splitRanges(4000000, 4); // 4 x 1,000,000
      s[0].done = s[0].length; // complete
      s[1].done = 250000;
      s[2].done = 0;
      s[3].done = 999999; // one byte left
      final m = missingRanges(s);
      expect(m, [
        [1250000, 2999999], // seg1 rest + whole seg2, merged
        [3999999, 3999999],
      ]);
      expect(doneBytes(s), 1000000 + 250000 + 999999);
      expect(s[1].nextByte, 1250000);
      expect(s[3].remaining, 1);
    });
    test('json round trip keeps progress', () {
      final t = DownloadTask(id: 'x', url: 'http://a/b.bin', fileName: 'b.bin', saveDir: '/tmp', segments: [Segment(0, 9, 4), Segment(10, 19, 10)]);
      final r = DownloadTask.fromJson(t.toJson());
      expect(r.segments.map((e) => e.toJson()).toList(), t.segments.map((e) => e.toJson()).toList());
      expect(doneBytes(r.segments), 14);
    });
  });

  group('work stealing', () {
    test('splits the remaining bytes of the busiest segment in half', () {
      final v = Segment(0, 9999999);
      final n = stealSplit(v, 2000000, minSegment: 1000000)!;
      expect(v.end, n.start - 1);
      expect(n.end, 9999999);
      expect(n.start, 2000000 + 4000000);
      expect(segmentsCover([Segment(0, v.end), n], 10000000), isTrue);
    });
    test('refuses to split small leftovers', () {
      expect(stealSplit(Segment(0, 999), 0, minSegment: 1000), isNull);
    });
    test('pickVictim prefers most remaining live bytes', () {
      final a = Segment(0, 999), b = Segment(1000, 19999), c = Segment(20000, 29999);
      expect(pickVictim([a, b, c], {b: 19000}), 2); // b is nearly done live, c has the most left
      expect(pickVictim([a, b, c], {}), 1);
    });
  });

  group('headers', () {
    test('Content-Range', () {
      expect(totalFromContentRange('bytes 0-0/104857600'), 104857600);
      expect(totalFromContentRange('bytes 0-0/*'), -1);
      expect(startFromContentRange('bytes 500-999/1000'), 500);
    });
    test('Content-Disposition', () {
      expect(fileNameFromDisposition('attachment; filename="report 2024.pdf"'), 'report 2024.pdf');
      expect(fileNameFromDisposition("attachment; filename*=UTF-8''%D9%81%D8%A7%DB%8C%D9%84.zip"), 'فایل.zip');
      expect(fileNameFromDisposition('inline'), isNull);
    });
    test('file name from url', () {
      expect(fileNameFromUrl('https://x.com/a/b/movie%20one.mp4?x=1'), 'movie one.mp4');
      expect(fileNameFromUrl('https://x.com/'), 'x.com.html');
      expect(sanitizeFileName('a/b:c?.txt'), 'a_b_c_.txt');
    });
  });

  test('adaptive buffer grows with speed', () {
    final speeds = [10 * 1024, 100 * 1024, 1024 * 1024, 4 * 1024 * 1024, 50 * 1024 * 1024];
    final sizes = speeds.map(adaptiveBufferSize).toList();
    for (var i = 1; i < sizes.length; i++) {
      expect(sizes[i], greaterThanOrEqualTo(sizes[i - 1]));
    }
    expect(sizes.first, 16 * 1024);
    expect(sizes.last, 1024 * 1024);
    expect(etaSeconds(1000, 100), 10);
    expect(etaSeconds(1000, 0), -1);
  });
}
