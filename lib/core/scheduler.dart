// Global download time window (e.g. nights only).
import 'models.dart';

/// True if [now] falls inside the window. Windows may wrap past midnight
/// (e.g. 23:00 -> 07:00). start == end means "all day".
bool inWindow(TimeWindow w, DateTime now) {
  if (!w.enabled) return true;
  final m = now.hour * 60 + now.minute;
  final s = w.startMinute % 1440, e = w.endMinute % 1440;
  if (s == e) return true;
  if (s < e) return m >= s && m < e;
  return m >= s || m < e;
}

/// When the window next opens (now if already open).
DateTime nextWindowStart(TimeWindow w, DateTime now) {
  if (inWindow(w, now)) return now;
  var t = DateTime(now.year, now.month, now.day, w.startMinute ~/ 60, w.startMinute % 60);
  if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
  return t;
}

/// When the current window closes (null if not in a window / always open).
DateTime? windowEnd(TimeWindow w, DateTime now) {
  if (!w.enabled || !inWindow(w, now) || w.startMinute % 1440 == w.endMinute % 1440) return null;
  var t = DateTime(now.year, now.month, now.day, w.endMinute ~/ 60, w.endMinute % 60);
  if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
  return t;
}

String hhmm(int minutes) =>
    '${(minutes ~/ 60 % 24).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
