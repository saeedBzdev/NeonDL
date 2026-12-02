// Regenerates screenshots/v1.1/*.png:
//   flutter test tool/screens/screenshots_test.dart --update-goldens
// Noto Sans SC (tool/screens/fonts, OFL) is loaded only here so Chinese renders
// in golden tests; the APK relies on Android's system CJK font instead.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/segments.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/home.dart';

Future<void> loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await l.load();
  }

  final vz = [for (final w in ['Light', 'Regular', 'Medium', 'Bold', 'ExtraBold']) 'assets/fonts/Vazirmatn-$w.ttf'];
  await load('Vazirmatn', vz);
  await load('Roboto', vz);
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/tmp/sdk/flutter';
  await load('NotoSansSC', ['tool/screens/fonts/NotoSansSC-Regular.otf', 'tool/screens/fonts/NotoSansSC-Bold.otf']);
  await load('MaterialIcons', ['$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

void seed(Services s) {
  final m = s.manager;
  final dir = Directory.systemTemp.createTempSync('shots').path;
  m.store = Store(dir);
  m.settings = AppSettings(saveDir: '/storage/emulated/0/Download/NeonDL', maxConcurrent: 3, defaultThreads: 8,
      window: const TimeWindow(enabled: false, startMinute: 60, endMinute: 420));
  final now = DateTime(2026, 11, 29, 14, 30);
  DownloadTask t(String name, TaskStatus st, int total, double p,
      {int speed = 0, TaskKind kind = TaskKind.http, int threads = 8, bool? ok, int eta = -1, int hls = 0}) {
    final segs = kind == TaskKind.http && total > 0 ? splitRanges(total, threads) : <Segment>[];
    for (final g in segs) {
      g.done = (g.length * p).round();
    }
    return DownloadTask(
      id: name,
      url: 'https://cdn.example.com/$name',
      fileName: name,
      saveDir: m.settings.saveDir,
      threads: threads,
      status: st,
      kind: kind,
      totalBytes: total,
      downloadedBytes: (total * p).round(),
      segments: segs,
      hashOk: ok,
      createdAt: now,
      hlsTotal: hls,
      hlsDone: (hls * p).round(),
    )
      ..speed = speed
      ..eta = eta;
  }

  m.tasks.addAll([
    t('ubuntu-24.04-desktop-amd64.iso', TaskStatus.downloading, 6114656256, .62, speed: 9 * 1024 * 1024 + 300000, eta: 251, threads: 16),
    t('Interstellar.2014.1080p.mkv', TaskStatus.downloading, 2400000000, .31, speed: 3400000, eta: 488),
    t('lecture-hls-stream.ts', TaskStatus.downloading, 412000000, .48, speed: 1800000, kind: TaskKind.hls, eta: 120, hls: 214),
    t('Big Buck Bunny', TaskStatus.queued, 276000000, 0, kind: TaskKind.torrent),
    t('Android-Studio-2026.zip', TaskStatus.paused, 1250000000, .74),
    t('Persian-Podcast-Ep42.mp3', TaskStatus.completed, 58200000, 1, ok: true),
    t('report-2026.pdf', TaskStatus.completed, 4300000, 1),
    t('broken-link.rar', TaskStatus.failed, 900000000, .12)..error = 'HTTP 404',
  ]);
  m.totalSpeed = 14200000;
  // history for analytics
  final rnd = [3, 7, 2, 9, 5, 11, 6, 4, 8, 12, 10, 7];
  for (var i = 0; i < 60; i++) {
    final month = DateTime(2026, 11 - (i % 12), 1 + i % 27, [1, 2, 23, 22, 13, 9, 0, 21][i % 8], 10);
    final bytes = (rnd[i % 12] * 90 + i * 13) * 1024 * 1024;
    m.history.add(HistoryEntry(
        name: ['ubuntu.iso', 'movie.mkv', 'song.mp3', 'docs.pdf', 'game.apk'][i % 5],
        url: 'u',
        bytes: bytes,
        startedAt: month,
        endedAt: month.add(Duration(seconds: 30 + i * 7)),
        activeMs: (30 + i * 7) * 1000,
        peakSpeed: 4 * 1024 * 1024 + i * 250000,
        success: i % 9 != 4));
  }
}

void main() {
  setUpAll(() async {
    await loadFonts();
    seed(Services.I);
  });
  setUp(() {
    final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final ch in ['neondl/system', 'neondl/notify', 'flutter_foreground_task/methods', 'plugins.flutter.io/path_provider', 'io.material.plugins/dynamic_color']) {
      ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
  });

  Future<void> shot(WidgetTester tester, String name, Section sec,
      {AppStyle style = AppStyle.neon, String bg = 'auto', String lang = 'fa', String dir = 'v1.1', Future<void> Function()? act}) async {
    final st = Services.I.manager.settings;
    st.style = style;
    st.background = bg;
    st.language = lang;
    L10n.lang = langFromCode(lang);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1080 / 393;
    await tester.pumpWidget(NeonDlApp(key: UniqueKey(), services: Services.I, skipStartup: true, initialSection: sec));
    await tester.pump(const Duration(milliseconds: 600));
    if (act != null) await act();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../../screenshots/$dir/$name.png'));
    tester.view.resetPhysicalSize();
  }

  testWidgets('home – neon dark with glass dock', (t) => shot(t, '1_home_neon_dock', Section.downloads));
  testWidgets('home – liquid glass', (t) => shot(t, '2_home_liquid_glass', Section.downloads, style: AppStyle.glass));
  testWidgets('home – material you expressive (light)',
      (t) => shot(t, '3_home_material_you_light', Section.downloads, style: AppStyle.materialYou, bg: 'light'));
  testWidgets('home – material you expressive (dark)',
      (t) => shot(t, '4_home_material_you_dark', Section.downloads, style: AppStyle.materialYou, bg: 'dark'));
  testWidgets('settings – language / theme / import', (t) => shot(t, '5_settings', Section.settings));
  testWidgets('home – English', (t) => shot(t, '6_home_english', Section.downloads, lang: 'en'));
  testWidgets('settings – Chinese', (t) => shot(t, '7_settings_chinese', Section.settings, lang: 'zh', style: AppStyle.glass));
  testWidgets('home – Arabic, sunset background', (t) => shot(t, '8_home_arabic_sunset', Section.downloads, lang: 'ar', bg: 'sunset'));
  testWidgets('add sheet – User-Agent presets', (t) => shot(t, '9_add_sheet_ua', Section.downloads, act: () async {
        await t.tap(find.byKey(const ValueKey('dock-add')));
        await t.pump(const Duration(milliseconds: 500));
        await t.enterText(find.byType(TextField).first, 'https://releases.example.com/files/NeonDL-demo-video.mp4');
        await t.pump(const Duration(milliseconds: 100));
        final adv = find.text('تنظیمات پیشرفته (Advanced Options)');
        await t.ensureVisible(adv);
        await t.pump(const Duration(milliseconds: 100));
        await t.tap(adv, warnIfMissed: false);
        await t.pump(const Duration(milliseconds: 450));
        final ua = find.byKey(const ValueKey('ua-presets'));
        await t.ensureVisible(ua);
        await t.pump(const Duration(milliseconds: 100));
        await t.drag(find.byType(Scrollable).last, const Offset(0, -500), warnIfMissed: false);
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(find.text('NeonDL (پیش‌فرض)'), warnIfMissed: false);
        await t.pump(const Duration(milliseconds: 300));
        await t.pump(const Duration(milliseconds: 500));
      }));
  testWidgets('drawer – English', (t) => shot(t, '10_drawer_english', Section.downloads, lang: 'en', act: () async {
        t.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
        await t.pump();
        await t.pump(const Duration(milliseconds: 600));
      }));

  // v1.5: drawer header with the glass-arrow app icon on a theme-adaptive tile.
  Future<void> openDrawerWithIcon(WidgetTester t) async {
    t.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await t.pump();
    await t.runAsync(() => precacheImage(const AssetImage('assets/icons/app-icon-glass-arrow.png'), t.element(find.byType(Scaffold).first)));
    await t.pump(const Duration(milliseconds: 600));
  }

  testWidgets('v1.5 drawer – neon dark, Persian (RTL)',
      (t) => shot(t, 'drawer_neon_dark_fa', Section.downloads, dir: 'v1.5', act: () => openDrawerWithIcon(t)));
  testWidgets('v1.5 drawer – material you light, English',
      (t) => shot(t, 'drawer_material_light_en', Section.downloads, dir: 'v1.5', style: AppStyle.materialYou, bg: 'light', lang: 'en', act: () => openDrawerWithIcon(t)));
  testWidgets('v1.5 drawer – liquid glass, Arabic (RTL), sunset',
      (t) => shot(t, 'drawer_glass_sunset_ar', Section.downloads, dir: 'v1.5', style: AppStyle.glass, bg: 'sunset', lang: 'ar', act: () => openDrawerWithIcon(t)));
  testWidgets('v1.5 drawer – liquid glass light, English',
      (t) => shot(t, 'drawer_glass_light_en', Section.downloads, dir: 'v1.5', style: AppStyle.glass, bg: 'light', lang: 'en', act: () => openDrawerWithIcon(t)));

  // v1.5.1: About page (Persian light, English dark).
  Future<void> aboutReady(WidgetTester t) async {
    await t.runAsync(() => precacheImage(const AssetImage('assets/icons/app-icon-glass-arrow.png'), t.element(find.byType(Scaffold).first)));
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('v1.5.1 about – Persian, light',
      (t) => shot(t, 'about_fa_light', Section.about, dir: 'v1.5.1', bg: 'light', act: () => aboutReady(t)));
  testWidgets('v1.5.1 about – English, dark',
      (t) => shot(t, 'about_en_dark', Section.about, dir: 'v1.5.1', bg: 'dark', lang: 'en', act: () => aboutReady(t)));
  Future<void> aboutBottom(WidgetTester t) async {
    await aboutReady(t);
    await t.drag(find.byKey(const Key('about-page')), const Offset(0, -3000));
    await t.pump(const Duration(milliseconds: 600));
  }

  testWidgets('v1.5.1 about – Persian, light, scrolled to the end',
      (t) => shot(t, 'about_fa_light_bottom', Section.about, dir: 'v1.5.1', bg: 'light', act: () => aboutBottom(t)));
  testWidgets('v1.5.1 about – English, dark, scrolled to the end',
      (t) => shot(t, 'about_en_dark_bottom', Section.about, dir: 'v1.5.1', bg: 'dark', lang: 'en', act: () => aboutBottom(t)));
  testWidgets('v1.5.1 drawer – About at the bottom, English',
      (t) => shot(t, 'drawer_about_en', Section.downloads, dir: 'v1.5.1', lang: 'en', act: () async {
            await openDrawerWithIcon(t);
            await t.drag(find.descendant(of: find.byType(Drawer), matching: find.byType(Scrollable)).first, const Offset(0, -600));
            await t.pump(const Duration(milliseconds: 400));
          }));
  testWidgets('v1.5.1 drawer – About at the bottom, Persian',
      (t) => shot(t, 'drawer_about_fa', Section.downloads, dir: 'v1.5.1', act: () async {
            await openDrawerWithIcon(t);
            await t.drag(find.descendant(of: find.byType(Drawer), matching: find.byType(Scrollable)).first, const Offset(0, -600));
            await t.pump(const Duration(milliseconds: 400));
          }));

  // v1.6.0: one progress-bar segment per connection (uneven per-part progress,
  // as in a real download), and the "Smart download" setting.
  void unevenParts() {
    final m = Services.I.manager;
    const fill = [.95, .7, .82, .4, .66, .9, .55, .3, .75, .6, .88, .45, .5, .72, .35, .8];
    for (final t in m.tasks.where((t) => t.kind == TaskKind.http && t.status != TaskStatus.completed && t.totalBytes > 0)) {
      t.smart = true;
      t.parts = smartPartCount(t.totalBytes, t.threads);
      t.segments = splitRanges(t.totalBytes, t.parts);
      for (var i = 0; i < t.segments.length; i++) {
        final g = t.segments[i];
        g.done = (g.length * (t.status == TaskStatus.failed ? fill[i % 16] * .2 : fill[(i + t.fileName.length) % 16])).round();
      }
      t.downloadedBytes = doneBytes(t.segments);
    }
  }

  Future<void> smartSetting(WidgetTester t) async {
    final sw = find.byKey(const ValueKey('smart-download'));
    await t.scrollUntilVisible(sw, 250, scrollable: find.byType(Scrollable).first);
    await t.pump(const Duration(milliseconds: 200));
    await Scrollable.ensureVisible(t.element(sw), alignment: .35);
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('v1.6.0 segmented bars – English, material you light', (t) async {
    unevenParts();
    await shot(t, 'segmented_bars_en_light', Section.downloads, dir: 'v1.6.0', style: AppStyle.materialYou, bg: 'light', lang: 'en');
  });
  testWidgets('v1.6.0 segmented bars – Persian, neon dark', (t) async {
    unevenParts();
    await shot(t, 'segmented_bars_fa_dark', Section.downloads, dir: 'v1.6.0');
  });
  testWidgets('v1.6.0 smart download setting – English',
      (t) => shot(t, 'smart_download_setting_en', Section.settings, dir: 'v1.6.0', lang: 'en', act: () => smartSetting(t)));
  testWidgets('v1.6.0 smart download setting – Persian',
      (t) => shot(t, 'smart_download_setting_fa', Section.settings, dir: 'v1.6.0', act: () => smartSetting(t)));
}
