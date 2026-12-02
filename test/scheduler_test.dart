import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/analytics.dart';
import 'package:neondl/core/fmt.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/scheduler.dart';

void main() {
  DateTime at(int h, int m) => DateTime(2026, 11, 29, h, m);
  group('time window', () {
    const nights = TimeWindow(enabled: true, startMinute: 23 * 60, endMinute: 7 * 60);
    const day = TimeWindow(enabled: true, startMinute: 9 * 60, endMinute: 17 * 60 + 30);
    test('wraps past midnight', () {
      expect(inWindow(nights, at(23, 0)), isTrue);
      expect(inWindow(nights, at(2, 15)), isTrue);
      expect(inWindow(nights, at(6, 59)), isTrue);
      expect(inWindow(nights, at(7, 0)), isFalse);
      expect(inWindow(nights, at(12, 0)), isFalse);
      expect(inWindow(nights, at(22, 59)), isFalse);
    });
    test('same-day window', () {
      expect(inWindow(day, at(8, 59)), isFalse);
      expect(inWindow(day, at(9, 0)), isTrue);
      expect(inWindow(day, at(17, 29)), isTrue);
      expect(inWindow(day, at(17, 30)), isFalse);
    });
    test('disabled or start==end means always', () {
      expect(inWindow(const TimeWindow(enabled: false, startMinute: 60, endMinute: 120), at(12, 0)), isTrue);
      expect(inWindow(const TimeWindow(enabled: true, startMinute: 300, endMinute: 300), at(12, 0)), isTrue);
    });
    test('next start / end', () {
      expect(nextWindowStart(nights, at(12, 0)), at(23, 0));
      expect(nextWindowStart(day, at(18, 0)), DateTime(2026, 11, 30, 9, 0));
      expect(nextWindowStart(day, at(10, 0)), at(10, 0));
      expect(windowEnd(nights, at(23, 30)), DateTime(2026, 11, 30, 7, 0));
      expect(windowEnd(day, at(10, 0)), at(17, 30));
      expect(hhmm(23 * 60 + 5), '23:05');
    });
  });

  group('analytics', () {
    test('totals, rates, monthly and hourly bins', () {
      final now = DateTime(2026, 11, 29, 12);
      HistoryEntry e(int bytes, DateTime start, int ms, bool ok, int peak) =>
          HistoryEntry(name: 'f', url: 'u', bytes: bytes, startedAt: start, endedAt: start.add(Duration(milliseconds: ms)), activeMs: ms, peakSpeed: peak, success: ok);
      final h = [
        e(10 * 1000 * 1000, DateTime(2026, 11, 2, 23, 10), 10000, true, 2000000),
        e(30 * 1000 * 1000, DateTime(2026, 10, 5, 23, 40), 10000, true, 5000000),
        e(1000, DateTime(2026, 11, 3, 23, 30), 1000, false, 0),
        e(5000, DateTime(2025, 1, 1, 8, 0), 1000, true, 0), // older than 12 months
      ];
      final s = computeStats(h, now);
      expect(s.count, 4);
      expect(s.success, 3);
      expect(s.successRate, closeTo(.75, 1e-9));
      expect(s.totalBytes, 40006000);
      expect(s.peakSpeed, 5000000);
      expect(s.avgSpeed, (40005000 * 1000 ~/ 21000));
      expect(s.monthlyBytes.last, 10001000); // November incl. failed partial
      expect(s.monthlyBytes[10], 30000000); // October
      expect(s.hourly[23], 3);
      expect(s.hourly[8], 1);
      expect(s.busiestHour, 23);
    });
  });

  test('jalali + persian digits', () {
    expect(toJalali(DateTime(2026, 11, 29)), (1405, 9, 8));
    expect(toJalali(DateTime(2025, 3, 21)), (1404, 1, 1));
    expect(fa('12.5 MB'), '۱۲.۵ MB');
    expect(sizeStr(1536), '1.50 KB');
    expect(durStr(3725), '1:02:05');
  });
}
