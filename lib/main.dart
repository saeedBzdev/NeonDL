import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'core/models.dart';
import 'l10n/l10n.dart';
import 'services.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Services.I.init();
  runApp(NeonDlApp(services: Services.I));
}

class NeonDlApp extends StatefulWidget {
  final Services services;
  final bool skipStartup; // tests / screenshots
  final Section initialSection;
  const NeonDlApp({super.key, required this.services, this.skipStartup = false, this.initialSection = Section.downloads});
  @override
  State<NeonDlApp> createState() => _NeonDlAppState();
}

class _NeonDlAppState extends State<NeonDlApp> {
  AppSettings get _st => widget.services.manager.settings;
  late String _sig;

  /// Everything that changes the look or the language of the app.
  String _signature() => '${_st.style.name}|${_st.background}|${_st.language}';

  void _onChange() {
    final sig = _signature();
    if (sig == _sig) return;
    final langChanged = langFromCode(_st.language) != L10n.lang;
    L10n.lang = langFromCode(_st.language);
    setState(() => _sig = sig);
    if (langChanged) {
      // Strings are looked up with tr() during build: rebuild the whole tree
      // (keeping all state, e.g. the open page) so the new language applies instantly.
      WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildAll());
    }
  }

  void _rebuildAll() {
    void visit(Element e) {
      e.markNeedsBuild();
      e.visitChildren(visit);
    }

    if (mounted) (context as Element).visitChildren(visit);
  }

  @override
  void initState() {
    super.initState();
    L10n.lang = langFromCode(_st.language);
    _sig = _signature();
    widget.services.manager.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.services.manager.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(builder: (ColorScheme? light, ColorScheme? dark) {
      final platform = WidgetsBinding.instance.platformDispatcher.platformBrightness;
      final bg = resolveBg(_st.style, _st.background, platform: platform);
      final dyn = _st.style == AppStyle.materialYou ? (bg.dark ? dark : light) : null;
      final theme = buildTheme(_st.style, bg, dynamicScheme: dyn);
      final pal = theme.extension<Palette>()!;
      SystemChrome.setSystemUIOverlayStyle(pal.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark);
      return MaterialApp(
        title: 'NeonDL',
        debugShowCheckedModeBanner: false,
        theme: theme,
        locale: L10n.lang.locale,
        supportedLocales: [for (final l in AppLang.values) l.locale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => Directionality(
          textDirection: L10n.direction,
          child: AppBackground(child: child!),
        ),
        home: HomeShell(services: widget.services, skipStartup: widget.skipStartup, initial: widget.initialSection),
      );
    });
  }
}
