import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';

class Neon {
  static const navy = Color(0xFF0A0F1F);
  static const navy2 = Color(0xFF0F1630);
  static const card = Color(0xFF131B36);
  static const line = Color(0xFF1E2848);
  static const text = Color(0xFFE6ECFF);
  static const muted = Color(0xFF8B97B8);
  static const cyan = Color(0xFF22D3EE);
  static const purple = Color(0xFFA78BFA);
  static const green = Color(0xFF4ADE80);
  static const orange = Color(0xFFFB923C);
  static const pink = Color(0xFFF472B6);
  static const red = Color(0xFFF87171);
  static const yellow = Color(0xFFFACC15);
}

/// Font fallbacks: Vazirmatn covers Persian, Arabic and Latin; CJK falls back
/// to the system font on Android (Noto Sans CJK). 'NotoSansSC' is only loaded
/// by the screenshot tool (no CJK font is bundled in the APK).
const kFontFallback = ['NotoSansSC', 'Noto Sans CJK SC', 'sans-serif'];

// ------------------------------------------------------------------ backgrounds

/// A background choice: solid colour (one entry) or gradient.
class BgOption {
  final String id;
  final String nameFa; // translated with tr()
  final Brightness brightness;
  final List<Color> colors;
  const BgOption(this.id, this.nameFa, this.brightness, this.colors);
  bool get gradient => colors.length > 1;
  bool get dark => brightness == Brightness.dark;
  String get name => tr(nameFa);
  Gradient? get paint => gradient
      ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors)
      : null;
}

const kBgAuto = BgOption('auto', 'خودکار (پیش‌فرض پوسته)', Brightness.dark, [Neon.navy]);

const kBackgrounds = <BgOption>[
  kBgAuto,
  BgOption('navy', 'سرمه‌ای', Brightness.dark, [Neon.navy]),
  BgOption('dark', 'تیره', Brightness.dark, [Color(0xFF16181D)]),
  BgOption('amoled', 'مشکی AMOLED', Brightness.dark, [Colors.black]),
  BgOption('light', 'روشن', Brightness.light, [Color(0xFFF3F6FD)]),
  BgOption('aurora', 'شفق قطبی', Brightness.dark, [Color(0xFF1B1446), Color(0xFF3B1E7A), Color(0xFF0E7490), Color(0xFF10B981)]),
  BgOption('sunset', 'غروب', Brightness.dark, [Color(0xFF2B0A3D), Color(0xFF9D174D), Color(0xFFF97316)]),
  BgOption('ocean', 'اقیانوس', Brightness.dark, [Color(0xFF031A3A), Color(0xFF0B4F8A), Color(0xFF06B6D4)]),
  BgOption('forest', 'جنگل', Brightness.dark, [Color(0xFF052E16), Color(0xFF14532D), Color(0xFF65A30D)]),
  BgOption('grape', 'انگوری', Brightness.dark, [Color(0xFF1E0B3B), Color(0xFF6D28D9), Color(0xFFDB2777)]),
  BgOption('midnight', 'نیمه‌شب', Brightness.dark, [Color(0xFF020617), Color(0xFF1E1B4B), Color(0xFF312E81)]),
  BgOption('cyber', 'سایبر', Brightness.dark, [Color(0xFF0F0C29), Color(0xFF302B63), Color(0xFF24243E), Color(0xFF00C9FF)]),
  BgOption('ember', 'اخگر', Brightness.dark, [Color(0xFF1C0A00), Color(0xFF7C2D12), Color(0xFFDC2626)]),
  BgOption('slate', 'سنگی', Brightness.dark, [Color(0xFF1F2937)]),
  BgOption('peach', 'هلویی', Brightness.light, [Color(0xFFFFE4E6), Color(0xFFFED7AA), Color(0xFFFDE68A)]),
  BgOption('mint', 'نعنایی', Brightness.light, [Color(0xFFD1FAE5), Color(0xFFCCFBF1), Color(0xFFE0F2FE)]),
  BgOption('lavender', 'اسطوخودوس', Brightness.light, [Color(0xFFEDE9FE), Color(0xFFFCE7F3), Color(0xFFE0E7FF)]),
  BgOption('sky', 'آسمانی', Brightness.light, [Color(0xFFE0F2FE), Color(0xFFBAE6FD), Color(0xFFDDD6FE)]),
  BgOption('sand', 'شنی', Brightness.light, [Color(0xFFFAF3E0)]),
];

BgOption bgById(String id) => kBackgrounds.firstWhere((b) => b.id == id, orElse: () => kBgAuto);

/// The concrete background for a style when the user picked 'auto'.
BgOption resolveBg(AppStyle style, String id, {Brightness platform = Brightness.dark}) {
  final b = bgById(id);
  if (b.id != 'auto') return b;
  return switch (style) {
    AppStyle.neon => bgById('navy'),
    AppStyle.glass => bgById('aurora'),
    AppStyle.materialYou => platform == Brightness.light ? bgById('light') : bgById('dark'),
  };
}

// ------------------------------------------------------------------ palette

/// Colours and shape tokens that change with the selected style/background.
class Palette extends ThemeExtension<Palette> {
  final Color bg, surface, card, line, text, muted, accent, onAccent;
  final bool glass, dark, expressive;
  final double radius;
  final BgOption background;
  const Palette({
    required this.bg,
    required this.surface,
    required this.card,
    required this.line,
    required this.text,
    required this.muted,
    this.accent = Neon.cyan,
    this.onAccent = const Color(0xFF041018),
    this.glass = false,
    this.dark = true,
    this.expressive = false,
    this.radius = 18,
    this.background = kBgAuto,
  });
  static const navy = Palette(bg: Neon.navy, surface: Neon.navy2, card: Neon.card, line: Neon.line, text: Neon.text, muted: Neon.muted);
  @override
  Palette copyWith() => this;
  @override
  Palette lerp(ThemeExtension<Palette>? other, double t) => t < .5 ? this : (other as Palette? ?? this);
}

extension Pal on BuildContext {
  Palette get pal => Theme.of(this).extension<Palette>() ?? Palette.navy;
}

Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

Palette paletteFor(AppStyle style, BgOption bg, {ColorScheme? scheme}) {
  final base = bg.colors.first;
  final mid = bg.colors[bg.colors.length ~/ 2];
  switch (style) {
    case AppStyle.neon:
      if (bg.id == 'navy') return Palette.navy.withBg(bg);
      if (!bg.dark) {
        return Palette(
            bg: base,
            surface: Colors.white,
            card: bg.gradient ? Colors.white.withValues(alpha: .82) : Colors.white,
            line: const Color(0xFFDDE3F2),
            text: const Color(0xFF0F172A),
            muted: const Color(0xFF5B6785),
            accent: const Color(0xFF0891B2),
            onAccent: Colors.white,
            dark: false,
            background: bg);
      }
      return Palette(
          bg: base,
          surface: _mix(base, Colors.white, .06),
          card: bg.gradient ? Neon.card.withValues(alpha: .78) : _mix(base, Colors.white, .075),
          line: bg.gradient ? Colors.white.withValues(alpha: .10) : _mix(base, Colors.white, .13),
          text: Neon.text,
          muted: Neon.muted,
          background: bg);
    case AppStyle.glass:
      final dark = bg.dark;
      return Palette(
        bg: base,
        surface: dark ? _mix(mid, Colors.black, .55).withValues(alpha: .92) : Colors.white.withValues(alpha: .94),
        card: dark ? Colors.white.withValues(alpha: .09) : Colors.white.withValues(alpha: .42),
        line: dark ? Colors.white.withValues(alpha: .20) : Colors.white.withValues(alpha: .75),
        text: dark ? Colors.white : const Color(0xFF111827),
        muted: dark ? Colors.white.withValues(alpha: .68) : const Color(0xFF4B5563),
        accent: dark ? const Color(0xFF7DF9FF) : const Color(0xFF0369A1),
        onAccent: dark ? const Color(0xFF02131A) : Colors.white,
        glass: true,
        dark: dark,
        radius: 22,
        background: bg,
      );
    case AppStyle.materialYou:
      final cs = scheme!;
      final dark = cs.brightness == Brightness.dark;
      // Material You uses its own tonal surfaces unless a gradient/colour was chosen.
      final custom = bg.gradient || !(bg.id == 'light' || bg.id == 'dark');
      return Palette(
        bg: custom ? base : cs.surface,
        surface: cs.surfaceContainerLow,
        card: custom ? cs.surfaceContainerHigh.withValues(alpha: bg.gradient ? .86 : 1) : cs.surfaceContainerHigh,
        line: cs.outlineVariant.withValues(alpha: .6),
        text: cs.onSurface,
        muted: cs.onSurfaceVariant,
        accent: cs.primary,
        onAccent: cs.onPrimary,
        dark: dark,
        expressive: true,
        radius: 28,
        background: custom ? bg : BgOption(bg.id, bg.nameFa, cs.brightness, [cs.surface]),
      );
  }
}

extension on Palette {
  Palette withBg(BgOption b) => Palette(
      bg: bg, surface: surface, card: card, line: line, text: text, muted: muted, accent: accent, onAccent: onAccent, background: b);
}

/// Fallback seed when the platform has no dynamic colour (Android < 12, tests).
const kMaterialYouSeed = Color(0xFF6750A4);

ThemeData buildTheme(AppStyle style, BgOption bg, {ColorScheme? dynamicScheme}) {
  final Brightness br = bg.brightness;
  ColorScheme? scheme;
  if (style == AppStyle.materialYou) {
    scheme = dynamicScheme ??
        ColorScheme.fromSeed(seedColor: kMaterialYouSeed, brightness: br, dynamicSchemeVariant: DynamicSchemeVariant.vibrant);
  }
  final p = paletteFor(style, bg, scheme: scheme);
  final dark = p.dark;
  final r = p.radius;
  final heavy = p.expressive ? FontWeight.w900 : FontWeight.w800;
  final cs = scheme ??
      ColorScheme.fromSeed(
        seedColor: Neon.cyan,
        brightness: dark ? Brightness.dark : Brightness.light,
        primary: p.accent,
        onPrimary: p.onAccent,
        secondary: Neon.purple,
        surface: p.surface,
      );
  TextStyle ts({double? size, FontWeight? w, Color? c}) =>
      TextStyle(fontFamily: 'Vazirmatn', fontFamilyFallback: kFontFallback, fontSize: size, fontWeight: w, color: c);
  final transparentBg = p.background.gradient || p.glass;
  final base = ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    fontFamily: 'Vazirmatn',
    fontFamilyFallback: kFontFallback,
    colorScheme: cs,
    scaffoldBackgroundColor: transparentBg ? Colors.transparent : p.bg,
    canvasColor: p.surface,
    extensions: [p],
  );
  return base.copyWith(
    textTheme: p.expressive
        ? base.textTheme.copyWith(
            titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
            titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            labelLarge: base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
          )
        : base.textTheme,
    appBarTheme: AppBarTheme(
        backgroundColor: transparentBg ? Colors.transparent : p.bg,
        foregroundColor: p.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: ts(size: p.expressive ? 22 : 19, w: heavy, c: p.text)),
    drawerTheme: DrawerThemeData(
        backgroundColor: p.glass ? p.surface : p.surface,
        shape: p.expressive
            ? const RoundedRectangleBorder(borderRadius: BorderRadiusDirectional.horizontal(end: Radius.circular(32)))
            : null),
    cardTheme: CardThemeData(
        color: p.card, elevation: 0, margin: EdgeInsets.zero, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r), side: BorderSide(color: p.line))),
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.glass ? (dark ? Colors.white.withValues(alpha: .06) : Colors.white.withValues(alpha: .55)) : p.bg,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(r * .75), borderSide: BorderSide(color: p.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(r * .75), borderSide: BorderSide(color: p.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(r * .75), borderSide: BorderSide(color: p.accent, width: 1.4)),
      labelStyle: TextStyle(color: p.muted),
      hintStyle: TextStyle(color: p.muted.withValues(alpha: .7)),
    ),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            backgroundColor: p.accent,
            foregroundColor: p.onAccent,
            textStyle: ts(w: heavy, size: 15),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            shape: p.expressive ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(r * .75)))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            foregroundColor: p.accent,
            side: BorderSide(color: p.line),
            textStyle: ts(w: FontWeight.w700),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            shape: p.expressive ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(r * .75)))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: p.accent, textStyle: ts(w: FontWeight.w700))),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: p.accent, foregroundColor: p.onAccent, shape: const CircleBorder()),
    bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(p.expressive ? 32 : 26)))),
    dialogTheme: DialogThemeData(backgroundColor: p.surface, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(p.expressive ? 32 : 22))),
    snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.glass ? _mix(p.bg, dark ? Colors.black : Colors.white, .5) : (p.expressive ? cs.inverseSurface : p.card),
        contentTextStyle: ts(c: p.expressive ? cs.onInverseSurface : p.text),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r * .75))),
    chipTheme: ChipThemeData(
        backgroundColor: p.card,
        selectedColor: p.accent.withValues(alpha: .18),
        side: BorderSide(color: p.line),
        labelStyle: ts(c: p.text, size: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(p.expressive ? 20 : 12))),
    segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
      selectedBackgroundColor: p.accent.withValues(alpha: .20),
      selectedForegroundColor: p.text,
      foregroundColor: p.muted,
      side: BorderSide(color: p.line),
      textStyle: ts(size: 12.5, w: FontWeight.w700),
    )),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onAccent : p.muted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : p.line),
    ),
    sliderTheme: SliderThemeData(activeTrackColor: p.accent, thumbColor: p.accent, inactiveTrackColor: p.line),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent, linearTrackColor: p.line),
    listTileTheme: ListTileThemeData(textColor: p.text, iconColor: p.muted),
  );
}

// ------------------------------------------------------------------ widgets

/// Paints the selected background (solid / gradient) behind the whole app,
/// plus the soft neon glow (dark neon) or colourful blobs (liquid glass).
class AppBackground extends StatelessWidget {
  final Widget child;
  const AppBackground({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bg = p.background;
    return Stack(children: [
      Positioned.fill(
        child: DecoratedBox(decoration: BoxDecoration(color: bg.gradient ? null : p.bg, gradient: bg.paint)),
      ),
      if (p.glass) ...[
        _blob(context, const Alignment(-1.3, -0.75), 360, (p.dark ? const Color(0xFFEC4899) : const Color(0xFFF472B6)).withValues(alpha: .45)),
        _blob(context, const Alignment(1.4, 0.05), 420, (p.dark ? const Color(0xFF22D3EE) : const Color(0xFF38BDF8)).withValues(alpha: .40)),
        _blob(context, const Alignment(-0.9, 1.15), 380, (p.dark ? const Color(0xFFA78BFA) : const Color(0xFFC4B5FD)).withValues(alpha: .45)),
      ] else if (p.dark && !p.expressive)
        Positioned(
          left: -160,
          top: 260,
          child: IgnorePointer(
            child: Container(
              width: 520,
              height: 520,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [const Color(0xFF123047).withValues(alpha: .55), Colors.transparent]),
              ),
            ),
          ),
        ),
      Positioned.fill(child: child),
    ]);
  }

  Widget _blob(BuildContext context, Alignment a, double size, Color c) => Positioned.fill(
        child: IgnorePointer(
          child: Align(
            alignment: a,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [c, c.withValues(alpha: 0)])),
            ),
          ),
        ),
      );
}

/// Kept for compatibility: the background is now painted app-wide.
class GlowBackground extends StatelessWidget {
  final Widget child;
  const GlowBackground({super.key, required this.child});
  @override
  Widget build(BuildContext context) => child;
}

/// Frosted translucent surface (liquid glass): blur + tint + light border and
/// a subtle top highlight. In non-glass styles it is a plain card surface.
class Glass extends StatelessWidget {
  final Widget child;
  final BorderRadius? radius;
  final EdgeInsetsGeometry? padding;
  final double blur;
  final Color? tint;
  final bool forceGlass;
  final bool selected;
  const Glass(
      {super.key, required this.child, this.radius, this.padding, this.blur = 18, this.tint, this.forceGlass = false, this.selected = false});
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final br = radius ?? BorderRadius.circular(p.radius);
    final glass = p.glass || forceGlass;
    final border = selected ? p.accent.withValues(alpha: .6) : p.line;
    if (!glass) {
      return Container(
        padding: padding,
        decoration: BoxDecoration(color: tint ?? (selected ? p.accent.withValues(alpha: .10) : p.card), borderRadius: br, border: Border.all(color: border)),
        child: child,
      );
    }
    final dark = p.dark;
    final fill = tint ?? (selected ? p.accent.withValues(alpha: .16) : (p.glass ? p.card : (dark ? Colors.white.withValues(alpha: .08) : Colors.white.withValues(alpha: .55))));
    return ClipRRect(
      borderRadius: br,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: br,
            color: fill,
            border: Border.all(color: p.glass ? border : (dark ? Colors.white.withValues(alpha: .16) : Colors.white.withValues(alpha: .8))),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.white.withValues(alpha: dark ? .10 : .35), Colors.white.withValues(alpha: 0)],
              stops: const [0, .45],
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Rounded square tile with a tinted neon icon (as in the reference screens).
class NeonTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  const NeonTile(this.icon, this.color, {super.key, this.size = 48});
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = p.expressive && color == Neon.cyan ? p.accent : color;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.withValues(alpha: p.expressive ? .18 : .13),
        borderRadius: BorderRadius.circular(size * (p.expressive ? .42 : .3)),
        border: Border.all(color: c.withValues(alpha: .18)),
      ),
      child: Icon(icon, color: p.dark ? c : Color.lerp(c, Colors.black, .25), size: size * .5),
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  const SectionTitle(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(text,
            style: TextStyle(
                color: context.pal.glass ? context.pal.text.withValues(alpha: .8) : context.pal.muted,
                fontSize: 13,
                fontWeight: context.pal.expressive ? FontWeight.w800 : FontWeight.w600)),
      );
}

/// Neon gradient progress bar.
class NeonBar extends StatelessWidget {
  final double value;
  final Color color;
  final bool indeterminate;
  const NeonBar(this.value, {super.key, this.color = Neon.cyan, this.indeterminate = false});
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = color == Neon.cyan ? p.accent : color;
    final h = p.expressive ? 8.0 : 6.0;
    if (indeterminate) {
      return ClipRRect(
          borderRadius: BorderRadius.circular(h), child: LinearProgressIndicator(minHeight: h, color: c, backgroundColor: p.line));
    }
    return LayoutBuilder(builder: (ctx, cs) {
      final w = cs.maxWidth * value.clamp(0, 1);
      return Container(
        height: h,
        decoration: BoxDecoration(color: p.line, borderRadius: BorderRadius.circular(h)),
        alignment: AlignmentDirectional.centerStart,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          width: w,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(h),
            gradient: LinearGradient(colors: [c.withValues(alpha: .7), c]),
            boxShadow: p.expressive ? null : [BoxShadow(color: c.withValues(alpha: .45), blurRadius: 8)],
          ),
        ),
      );
    });
  }
}

/// Progress bar split into one segment per connection (v1.6): each segment
/// fills with its own part's progress, with small gaps between them. Same
/// height / colours as [NeonBar]; the first part sits at the reading start
/// (right in RTL). See `partProgress()` in core/segments.dart.
///
/// v1.9: while [active] (downloading), each new set of [parts] is reached
/// with a smooth animation from the values on screen (one ticker, running
/// only between updates — nothing ticks while paused or idle), and the parts
/// that are moving glow. The animation lasts about one progress tick, so a
/// steady download looks like continuous motion. Reduced motion
/// (MediaQuery.disableAnimations) jumps straight to the new values.
class SegmentedNeonBar extends StatefulWidget {
  final List<double> parts;
  final Color color;
  final double gap;
  final bool active;
  const SegmentedNeonBar(this.parts, {super.key, this.color = Neon.cyan, this.gap = 2, this.active = false});

  /// Duration of one smooth step (≈ the manager's 1 s progress tick).
  static const step = Duration(milliseconds: 950);

  @override
  State<SegmentedNeonBar> createState() => _SegmentedNeonBarState();
}

class _SegmentedNeonBarState extends State<SegmentedNeonBar> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this, duration: SegmentedNeonBar.step);
  late List<double> _from = _clamped(widget.parts);
  late List<double> _to = _from;
  /// Parts that moved forward in the last update (glow while active).
  List<bool> _moving = const [];

  static List<double> _clamped(List<double> v) => [for (final x in v) x.clamp(0.0, 1.0).toDouble()];

  List<double> get _shown {
    final t = _ctl.isAnimating ? Curves.easeOutCubic.transform(_ctl.value) : 1.0;
    return [for (var i = 0; i < _to.length; i++) _from[i] + (_to[i] - _from[i]) * t];
  }

  @override
  void didUpdateWidget(SegmentedNeonBar old) {
    super.didUpdateWidget(old);
    final next = _clamped(widget.parts);
    if (_sameValues(next, _to)) {
      if (!widget.active && _moving.isNotEmpty) _moving = const [];
      return;
    }
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (next.length != _to.length || !widget.active || reduce) {
      // Part count changed, paused / finished, or reduced motion: jump.
      _ctl.stop();
      _from = next;
      _to = next;
      _moving = const [];
      return;
    }
    final cur = _shown;
    _moving = [for (var i = 0; i < next.length; i++) next[i] > _to[i] + 1e-6 && next[i] < 1];
    _from = cur;
    _to = next;
    _ctl.forward(from: 0);
  }

  static bool _sameValues(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 1e-9) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = widget.color == Neon.cyan ? p.accent : widget.color;
    final h = p.expressive ? 8.0 : 6.0;
    final gap = widget.gap;
    // Very many parts on a narrow card: thinner gaps so the fills stay visible.
    return LayoutBuilder(builder: (ctx, cs) {
      final n = _to.length;
      final g = n > 1 && cs.maxWidth.isFinite && (cs.maxWidth - gap * (n - 1)) / n < 6 ? 1.0 : gap;
      return SizedBox(
        height: h,
        child: AnimatedBuilder(
          animation: _ctl,
          builder: (ctx, _) {
            final shown = _shown;
            return Row(children: [
              for (var i = 0; i < n; i++) ...[
                if (i > 0) SizedBox(width: g),
                Expanded(child: _part(p, c, h, i, shown[i], widget.active && i < _moving.length && _moving[i])),
              ],
            ]);
          },
        ),
      );
    });
  }

  Widget _part(Palette p, Color c, double h, int i, double v, bool glow) {
    // Neon dark / Liquid Glass: a soft neon halo, brighter on moving parts.
    // Material You (expressive): no halo, a brighter fill on moving parts.
    final List<BoxShadow>? shadow = p.expressive
        ? null
        : [
            BoxShadow(color: c.withValues(alpha: glow ? .7 : .35), blurRadius: glow ? 9 : 5, spreadRadius: glow ? .5 : 0),
            if (glow && p.glass) BoxShadow(color: Colors.white.withValues(alpha: .35), blurRadius: 4),
          ];
    final lo = p.expressive && glow ? c.withValues(alpha: .9) : c.withValues(alpha: .75);
    final hi = glow && !p.expressive ? Color.lerp(c, Colors.white, .25)! : c;
    return Container(
      key: ValueKey('seg-$i'),
      decoration: BoxDecoration(color: p.line, borderRadius: BorderRadius.circular(h / 2)),
      alignment: AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: v,
        heightFactor: 1,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(h / 2),
            gradient: LinearGradient(colors: [lo, hi]),
            boxShadow: shadow,
          ),
        ),
      ),
    );
  }
}

/// Plain bar, or one segment per connection while a multi-part download is
/// unfinished ([parts] from `partProgress()`; null → plain bar). [active]
/// (downloading) turns on the smooth animation and glow of the segments.
/// v2.0: value changes animate with a spring-like curve (Apple-style polish).
class TaskProgressBar extends StatelessWidget {
  final double value;
  final List<double>? parts;
  final Color color;
  final bool indeterminate;
  final bool active;
  const TaskProgressBar(this.value,
      {super.key, this.parts, this.color = Neon.cyan, this.indeterminate = false, this.active = false});
  @override
  Widget build(BuildContext context) {
    final ps = parts;
    if (!indeterminate && ps != null && ps.length > 1) {
      return SegmentedNeonBar(ps, key: const ValueKey('segmented-bar'), color: color, active: active);
    }
    final clamped = value.clamp(0.0, 1.0);
    return TweenAnimationBuilder<double>(
      key: const ValueKey('plain-bar'),
      tween: Tween<double>(begin: 0, end: clamped),
      // spring-ish settle (slight overshoot, clamped inside the bar below)
      curve: Curves.easeOutBack,
      duration: const Duration(milliseconds: 450),
      builder: (c, v, _) => NeonBar(v.clamp(0.0, 1.0), color: color, indeterminate: indeterminate),
    );
  }
}

/// Settings-style group container (glass aware).
class GroupCard extends StatelessWidget {
  final List<Widget> children;
  const GroupCard(this.children, {super.key});
  @override
  Widget build(BuildContext context) => Glass(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Material(type: MaterialType.transparency, child: Column(children: children)),
      );
}

