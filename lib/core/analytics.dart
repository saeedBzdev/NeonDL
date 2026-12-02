// Download statistics from history (pure, unit tested).
import 'models.dart';

class Stats {
  final int totalBytes;
  final int count;
  final int success;
  final int avgSpeed;
  final int peakSpeed;
  final List<int> monthlyBytes; // oldest -> newest, 12 months ending this month
  final List<DateTime> months;
  final List<int> hourly; // 24 bins (count of downloads by start hour)
  const Stats(this.totalBytes, this.count, this.success, this.avgSpeed, this.peakSpeed, this.monthlyBytes, this.months,
      this.hourly);
  double get successRate => count == 0 ? 0 : success / count;
  int get busiestHour {
    var best = 0;
    for (var i = 1; i < 24; i++) {
      if (hourly[i] > hourly[best]) best = i;
    }
    return best;
  }
}

Stats computeStats(List<HistoryEntry> h, DateTime now) {
  var total = 0, ok = 0, peak = 0, activeMs = 0, okBytes = 0;
  final months = [for (var i = 11; i >= 0; i--) DateTime(now.year, now.month - i, 1)];
  final monthly = List<int>.filled(12, 0);
  final hourly = List<int>.filled(24, 0);
  for (final e in h) {
    total += e.bytes;
    if (e.success) {
      ok++;
      okBytes += e.bytes;
      activeMs += e.activeMs;
    }
    if (e.peakSpeed > peak) peak = e.peakSpeed;
    hourly[e.startedAt.hour]++;
    final idx = (e.endedAt.year - months.first.year) * 12 + e.endedAt.month - months.first.month;
    if (idx >= 0 && idx < 12) monthly[idx] += e.bytes;
  }
  final avg = activeMs > 0 ? okBytes * 1000 ~/ activeMs : 0;
  return Stats(total, h.length, ok, avg, peak < avg ? avg : peak, monthly, months, hourly);
}
