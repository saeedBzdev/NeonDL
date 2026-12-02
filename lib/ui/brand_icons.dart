// Brand marks drawn as vectors (no icon-font / SVG dependency): the Telegram
// paper plane on its blue disc and the GitHub "invertocat" mark. The path data
// is the public SVG of each mark, parsed once by the tiny SVG-path reader below
// (M/L/H/V/C/S/Z, absolute and relative).
import 'package:material_ui/material_ui.dart';

/// Parses an SVG path `d` string (subset: M L H V C S Z, upper/lower case).
Path parseSvgPath(String d) {
  final path = Path();
  final tokens = RegExp(r'[MmLlHhVvCcSsZz]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?').allMatches(d).map((m) => m.group(0)!).toList();
  var i = 0;
  var cx = 0.0, cy = 0.0, sx = 0.0, sy = 0.0; // current point, subpath start
  double? lc2x, lc2y; // last cubic control point (for S)
  String cmd = 'M';
  bool isCmd(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);
  double n() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (isCmd(tokens[i])) cmd = tokens[i++];
    final rel = cmd == cmd.toLowerCase();
    final ox = rel ? cx : 0.0, oy = rel ? cy : 0.0;
    switch (cmd.toUpperCase()) {
      case 'M':
        cx = ox + n();
        cy = oy + n();
        sx = cx;
        sy = cy;
        path.moveTo(cx, cy);
        cmd = rel ? 'l' : 'L'; // implicit lineto after the first pair
        lc2x = null;
      case 'L':
        cx = ox + n();
        cy = oy + n();
        path.lineTo(cx, cy);
        lc2x = null;
      case 'H':
        cx = ox + n();
        path.lineTo(cx, cy);
        lc2x = null;
      case 'V':
        cy = oy + n();
        path.lineTo(cx, cy);
        lc2x = null;
      case 'C':
        final x1 = ox + n(), y1 = oy + n(), x2 = ox + n(), y2 = oy + n(), x = ox + n(), y = oy + n();
        path.cubicTo(x1, y1, x2, y2, x, y);
        lc2x = x2;
        lc2y = y2;
        cx = x;
        cy = y;
      case 'S':
        final x1 = lc2x == null ? cx : 2 * cx - lc2x;
        final y1 = lc2x == null ? cy : 2 * cy - lc2y!;
        final x2 = ox + n(), y2 = oy + n(), x = ox + n(), y = oy + n();
        path.cubicTo(x1, y1, x2, y2, x, y);
        lc2x = x2;
        lc2y = y2;
        cx = x;
        cy = y;
      case 'Z':
        path.close();
        cx = sx;
        cy = sy;
        lc2x = null;
      default:
        i++; // unsupported token: skip
    }
  }
  return path;
}

// Telegram logo plane, 240×240 viewBox (disc centred at 120,120, r 120).
const _telegramPlane =
    'M54.3,118.8c35-15.2,58.3-25.3,70-30.2c33.3-13.9,40.3-16.3,44.8-16.4c1,0,3.2,0.2,4.7,1.4c1.2,1,1.5,2.3,1.7,3.3'
    's0.4,3.1,0.2,4.7c-1.8,19-9.6,65.1-13.6,86.3c-1.7,9-5,12-8.2,12.3c-7,0.6-12.3-4.6-19-9c-10.6-6.9-16.5-11.2-26.8-18'
    'c-11.9-7.8-4.2-12.1,2.6-19.1c1.8-1.8,32.5-29.8,33.1-32.3c0.1-0.3,0.1-1.5-0.6-2.1c-0.7-0.6-1.7-0.4-2.5-0.2'
    'c-1.1,0.2-17.9,11.4-50.6,33.5c-4.8,3.3-9.1,4.9-13,4.8c-4.3-0.1-12.5-2.4-18.7-4.4c-7.5-2.4-13.5-3.7-13-7.9'
    'C45.7,123.3,48.7,121.1,54.3,118.8z';

// GitHub mark, 24×24 viewBox.
const _githubMark =
    'M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04'
    '-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236'
    ' 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22'
    '-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23'
    '.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286'
    ' 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12';

final Path _tgPath = parseSvgPath(_telegramPlane);
final Path _ghPath = parseSvgPath(_githubMark);

enum Brand { telegram, github }

const kTelegramBlue = Color(0xFF229ED9);

/// A brand mark of [size] logical pixels. Telegram is drawn in its own colours
/// (blue disc, white plane); GitHub uses [color] (defaults to the text colour,
/// so it follows light/dark themes like the official mark does).
class BrandMark extends StatelessWidget {
  final Brand brand;
  final double size;
  final Color? color;
  const BrandMark(this.brand, {super.key, this.size = 24, this.color});
  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _BrandPainter(brand, color ?? DefaultTextStyle.of(context).style.color ?? Colors.black)),
      );
}

class _BrandPainter extends CustomPainter {
  final Brand brand;
  final Color color;
  _BrandPainter(this.brand, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    switch (brand) {
      case Brand.telegram:
        final r = s / 2;
        final c = Offset(r, r);
        canvas.drawCircle(
            c,
            r,
            Paint()
              ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF2AABEE), kTelegramBlue])
                  .createShader(Rect.fromCircle(center: c, radius: r)));
        canvas.save();
        canvas.scale(s / 240);
        canvas.drawPath(_tgPath, Paint()..color = Colors.white);
        canvas.restore();
      case Brand.github:
        canvas.save();
        canvas.scale(s / 24);
        canvas.drawPath(_ghPath, Paint()..color = color);
        canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BrandPainter old) => old.brand != brand || old.color != color;
}
