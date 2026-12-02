// v1.5.1: About page (app, developer, Telegram + GitHub links) and its drawer
// item at the very bottom of the drawer, below the Tools section.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/core/version.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/about_page.dart';
import 'package:neondl/ui/brand_icons.dart';
import 'package:neondl/ui/home.dart';
import 'package:neondl/ui/theme.dart';

void main() {
  tearDown(() => L10n.lang = AppLang.fa);

  String? clipboard;
  setUp(() {
    clipboard = null;
    final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final ch in ['neondl/notify', 'neondl/system', 'flutter_foreground_task/methods', 'plugins.flutter.io/path_provider', 'io.material.plugins/dynamic_color']) {
      ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    ms.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String?;
      return null;
    });
  });

  test('version constant matches pubspec.yaml', () {
    final m = RegExp(r'^version:\s*(\S+)\+(\d+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(kAppVersion, m.group(1));
    expect(kAppBuild, int.parse(m.group(2)!));
  });

  test('SVG path reader builds non-empty brand marks inside their view boxes', () {
    final gh = parseSvgPath('M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385C20 22 24 17.6 24 12.3c0-6.6-5.4-12-12-12');
    final b = gh.getBounds();
    expect(b.left, closeTo(0, .01));
    expect(b.right, closeTo(24, .01));
    expect(b.top, closeTo(.297, .2));
    final sq = parseSvgPath('M0,0h10v10H0z');
    expect(sq.getBounds(), const Rect.fromLTRB(0, 0, 10, 10));
    expect(sq.contains(const Offset(5, 5)), isTrue);
  });

  Future<void> pumpApp(WidgetTester tester, {required String lang, String bg = 'navy', Section initial = Section.downloads}) async {
    L10n.lang = AppLang.values.firstWhere((l) => l.name == lang);
    final s = Services.I;
    s.manager.store = Store(Directory.systemTemp.createTempSync('about').path);
    s.manager.settings = AppSettings(saveDir: '/tmp', language: lang, background: bg);
    s.manager.tasks.clear();
    await tester.binding.setSurfaceSize(const Size(420, 900));
    await tester.pumpWidget(NeonDlApp(key: UniqueKey(), services: s, skipStartup: true, initialSection: initial));
    await tester.pump();
  }

  Future<void> openDrawer(WidgetTester tester) async {
    tester.firstState<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('drawer: About is the last item, below Web archive, after a divider', (tester) async {
    await pumpApp(tester, lang: 'en');
    await openDrawer(tester);
    final about = find.byKey(const Key('drawer-about'));
    await tester.scrollUntilVisible(about, 100, scrollable: find.descendant(of: find.byType(Drawer), matching: find.byType(Scrollable)));
    expect(about, findsOneWidget);
    expect(find.descendant(of: about, matching: find.text('About')), findsOneWidget);
    expect(find.descendant(of: about, matching: find.byIcon(Icons.info_outline_rounded)), findsOneWidget);
    final yAbout = tester.getTopLeft(about).dy;
    final yArchive = tester.getTopLeft(find.byKey(const Key('drawer-archive'))).dy;
    final yHelp = tester.getTopLeft(find.byKey(const Key('drawer-help'))).dy;
    final yDivider = tester.getTopLeft(find.byKey(const Key('drawer-about-divider'))).dy;
    expect(yArchive, greaterThan(yHelp));
    expect(yDivider, greaterThan(yArchive));
    expect(yAbout, greaterThan(yDivider));
    // Same tile style as the other entries.
    expect(find.descendant(of: about, matching: find.byType(NeonTile)), findsOneWidget);
  });

  testWidgets('tapping the drawer item opens the About page (fa, RTL)', (tester) async {
    await pumpApp(tester, lang: 'fa');
    await openDrawer(tester);
    final about = find.byKey(const Key('drawer-about'));
    await tester.scrollUntilVisible(about, 100, scrollable: find.descendant(of: find.byType(Drawer), matching: find.byType(Scrollable)));
    await tester.tap(about);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(AboutPage), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('about-telegram')), 200, scrollable: find.descendant(of: find.byType(AboutPage), matching: find.byType(Scrollable)));
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('درباره')), findsOneWidget);
    // RTL: the Telegram mark sits at the right of its title.
    final mark = tester.getCenter(find.byWidgetPredicate((w) => w is BrandMark && w.brand == Brand.telegram));
    final title = tester.getCenter(find.text('کانال تلگرام'));
    expect(mark.dx, greaterThan(title.dx));
    // Version with Persian digits.
    expect(find.textContaining('۱.۶.۰'), findsOneWidget);
  });

  Future<List<String>> pumpAbout(WidgetTester tester, String lang, {(String, int)? installed, bool openOk = true}) async {
    final opened = <String>[];
    L10n.lang = AppLang.values.firstWhere((l) => l.name == lang);
    await tester.binding.setSurfaceSize(const Size(420, 1400));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: const [Palette.navy]),
      home: Directionality(
        textDirection: L10n.direction,
        child: Scaffold(
          body: AboutPage(
            opener: (u) async {
              opened.add(u);
              return openOk;
            },
            versionLoader: () async => installed,
          ),
        ),
      ),
    ));
    await tester.pump();
    return opened;
  }

  testWidgets('About page shows app, developer and both links (en)', (tester) async {
    await pumpAbout(tester, 'en');
    expect(find.text('NeonDL'), findsWidgets);
    expect(find.text('Version $kAppVersion (build $kAppBuild)'), findsOneWidget);
    expect(find.textContaining('download manager for Android'), findsOneWidget);
    expect(find.text('Saeed Bz'), findsOneWidget);
    expect(find.text('@saeedBzdev'), findsOneWidget);
    expect(find.text('Telegram channel'), findsOneWidget);
    expect(find.text('@neondownloadupdate'), findsOneWidget);
    expect(find.text('GitHub repository'), findsOneWidget);
    expect(find.text('github.com/saeedBzdev/neonDL'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is BrandMark && w.brand == Brand.telegram), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is BrandMark && w.brand == Brand.github), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('installed package version wins over the constant', (tester) async {
    await pumpAbout(tester, 'en', installed: ('9.8.7', 42));
    await tester.pump();
    expect(find.text('Version 9.8.7 (build 42)'), findsOneWidget);
  });

  testWidgets('tap opens the link, copy button / long-press copy it with a snackbar', (tester) async {
    final opened = await pumpAbout(tester, 'en');
    await tester.tap(find.byKey(const Key('about-telegram')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('about-github')));
    await tester.pump();
    expect(opened, [kTelegramUrl, kGithubUrl]);
    expect(kTelegramUrl, 'https://t.me/neondownloadupdate');
    expect(kGithubUrl, 'https://github.com/saeedBzdev/neonDL');

    await tester.longPress(find.byKey(const Key('about-github')));
    await tester.pump();
    expect(clipboard, kGithubUrl);
    expect(opened.length, 2); // long-press copies, doesn't open
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Link copied'), findsOneWidget);

    await tester.tap(find.descendant(of: find.byKey(const Key('about-telegram')), matching: find.byIcon(Icons.copy_rounded)));
    await tester.pump();
    expect(clipboard, kTelegramUrl);
  });

  testWidgets('when nothing can open the link it is copied instead', (tester) async {
    await pumpAbout(tester, 'en', openOk: false);
    await tester.tap(find.byKey(const Key('about-telegram')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(clipboard, kTelegramUrl);
    expect(find.text("Couldn't open the link; it was copied instead"), findsOneWidget);
  });

  for (final lang in AppLang.values) {
    testWidgets('About page renders without overflow: ${lang.name}, narrow', (tester) async {
      L10n.lang = lang;
      await tester.binding.setSurfaceSize(const Size(320, 1600));
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Palette.navy]),
        home: Directionality(textDirection: L10n.direction, child: const Scaffold(body: AboutPage(versionLoader: _none))),
      ));
      await tester.pump();
      await tester.scrollUntilVisible(find.byKey(const Key('about-github')), 300, scrollable: find.byType(Scrollable).first);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('about-github')), findsOneWidget);
    });
  }

  test('every About string is translated', () {
    for (final k in ['درباره', 'کانال تلگرام', 'مخزن گیت‌هاب', 'سازنده', 'ارتباط با ما', 'نسخه {v} (بیلد {b})', 'لینک کپی شد', 'کپی لینک']) {
      expect(hasTranslation(k), isTrue, reason: k);
    }
  });
}

Future<(String, int)?> _none() async => null;
