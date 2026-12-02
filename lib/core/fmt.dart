import '../l10n/l10n.dart';
// Formatting helpers (sizes, speeds, durations, Persian digits, Jalali dates).
const _fa = ['۰', '۱', '۲', '۳', '۴', '۵', '۶', '۷', '۸', '۹'];
const _ar = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];

/// Localizes the digits of [s] for the current language (Persian / Arabic-Indic
/// digits for fa / ar, Western digits for en / zh).
String fa(Object s) => switch (L10n.lang) {
      AppLang.fa => s.toString().replaceAllMapped(RegExp(r'[0-9]'), (m) => _fa[int.parse(m[0]!)]),
      AppLang.ar => s.toString().replaceAllMapped(RegExp(r'[0-9]'), (m) => _ar[int.parse(m[0]!)]),
      _ => s.toString(),
    };

/// Localized percent sign.
String get pct => L10n.rtl ? '٪' : '%';

String sizeStr(int b) {
  if (b < 0) return '?';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  double v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : (v < 10 ? 2 : 1))} ${u[i]}';
}

String speedStr(int bps) => '${sizeStr(bps)}/s';

String durStr(int sec) {
  if (sec < 0) return '--';
  final h = sec ~/ 3600, m = sec % 3600 ~/ 60, s = sec % 60;
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// Gregorian -> Jalali (y, m, d).
(int, int, int) toJalali(DateTime g) {
  final gy = g.year, gm = g.month, gd = g.day;
  const gdm = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
  final gy2 = gm > 2 ? gy + 1 : gy;
  var days = 355666 + 365 * gy + (gy2 + 3) ~/ 4 - (gy2 + 99) ~/ 100 + (gy2 + 399) ~/ 400 + gd + gdm[gm - 1];
  var jy = -1595 + 33 * (days ~/ 12053);
  days %= 12053;
  jy += 4 * (days ~/ 1461);
  days %= 1461;
  if (days > 365) {
    jy += (days - 1) ~/ 365;
    days = (days - 1) % 365;
  }
  final jm = days < 186 ? 1 + days ~/ 31 : 7 + (days - 186) ~/ 30;
  final jd = 1 + (days < 186 ? days % 31 : (days - 186) % 30);
  return (jy, jm, jd);
}

const kJalaliMonths = ['فروردین', 'اردیبهشت', 'خرداد', 'تیر', 'مرداد', 'شهریور', 'مهر', 'آبان', 'آذر', 'دی', 'بهمن', 'اسفند'];

/// Date (Jalali for Persian, Gregorian otherwise) with optional time.
String jalaliStr(DateTime d, {bool time = true}) {
  final (y, m, dd) = L10n.lang == AppLang.fa ? toJalali(d) : (d.year, d.month, d.day);
  final t = time ? ' ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}' : '';
  return ltr(fa('$y/${m.toString().padLeft(2, '0')}/${dd.toString().padLeft(2, '0')}$t'));
}

/// Bidi-isolated (LTR) localized-digit forms for use inside RTL text.
String ltr(String s) => L10n.rtl ? '\u2066$s\u2069' : s;
String sz(int b) => ltr(fa(sizeStr(b)));
String sp(int b) => ltr(fa(speedStr(b)));
String du(int s) => ltr(fa(durStr(s)));
