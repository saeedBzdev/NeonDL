// Windows desktop layout (sidebar + table + wide glass dock) for wide
// windows, Android layout for narrow ones and for every non-Windows host.
// debugDesktopOverride forces the Windows code paths on the test host.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/downloads_page.dart';
import 'package:neondl/ui/home.dart';
import 'package:neondl/ui/theme.dart';
import 'package:neondl/win/desktop.dart';

Future<Services> setUpApp(WidgetTester tester, Size size, {String lang = 'en'}) async {
  final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final ch in [
    'neondl/notify',
    'neondl/system',
    'neondl/win',
    'flutter_foreground_task/methods',
    'plugins.flutter.io/path_provider',
    'io.material.plugins/dynamic_color'
  ]) {
    ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
  }
  L10n.lang = langFromCode(lang);
  final s = Services.I;
  s.manager.store = Store(Directory.systemTemp.createTempSync('desk').path);
  s.manager.settings = AppSettings(saveDir: '/tmp', language: lang);
  final now = DateTime.now();
  DownloadTask t(String id, String name, TaskStatus status, {int total = 0, int done = 0}) => DownloadTask(
      id: id,
      url: 'https://e.com/$name',
      fileName: name,
      saveDir: '/tmp',
      status: status,
      totalBytes: total,
      downloadedBytes: done,
      createdAt: now);
  s.manager.tasks
    ..clear()
    ..addAll([
      t('a', 'ubuntu-24.04-desktop-amd64.iso', TaskStatus.paused, total: 6100000000, done: 3800000000),
      t('b', 'Interstellar.2014.1080p.mkv', TaskStatus.queued, total: 2400000000, done: 760000000),
      t('c', 'Android-Studio-2026.zip', TaskStatus.failed, total: 1250000000, done: 945000000),
      t('d', 'Persian-Podcast-Ep42.mp3', TaskStatus.completed, total: 58200000, done: 58200000),
      t('e', 'NeonDL-Setup-v1.8.5-x64.exe', TaskStatus.completed, total: 32900000, done: 32900000),
    ]);
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(NeonDlApp(services: s, skipStartup: true, initialSection: Section.downloads));
  await tester.pump();
  return s;
}

void main() {
  tearDown(() {
    L10n.lang = AppLang.fa;
    debugDesktopOverride = null;
  });

  testWidgets('wide Windows window: sidebar, toolbar, table, wide glass dock', (tester) async {
    debugDesktopOverride = true;
    await setUpApp(tester, const Size(1280, 860));
    expect(find.byKey(const Key('desktop-shell')), findsOneWidget);
    // Sidebar with the drawer's sections + status card; no drawer.
    for (final sec in ['downloads', 'browser', 'torrent', 'remote', 'analytics', 'settings', 'help', 'extractor', 'archive', 'about']) {
      expect(find.byKey(Key('side-$sec')), findsOneWidget, reason: sec);
    }
    expect(find.byKey(const Key('side-status')), findsOneWidget);
    expect(find.byType(Drawer), findsNothing);
    // Toolbar: search + Resume all / Pause all, no separate "Add link" button.
    expect(find.byKey(const ValueKey('desktop-search')), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-resume-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-pause-all')), findsOneWidget);
    expect(find.text('Add link'), findsNothing);
    // Table header + one row per task.
    for (final h in ['File name', 'Speed', 'Time left', 'Status']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    expect(find.byType(DesktopTaskRow), findsNWidgets(5));
    expect(find.byType(TaskCard), findsNothing);
    // Wide dock with the add (+) action, 560..820 px wide and 76 px tall.
    expect(find.byKey(const ValueKey('dock-add')), findsOneWidget);
    final dock = tester.getSize(find.ancestor(of: find.byKey(const ValueKey('dock-all')), matching: find.byType(Glass)).first);
    expect(dock.width, inInclusiveRange(560, 820));
    expect(dock.height, greaterThanOrEqualTo(76));

    // Filters still work from the dock.
    await tester.tap(find.byKey(const ValueKey('dock-done')));
    await tester.pump();
    expect(find.byType(DesktopTaskRow), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('dock-all')));
    await tester.pump();

    // Live search.
    await tester.enterText(find.byKey(const ValueKey('desktop-search')), 'ubuntu');
    await tester.pump();
    expect(find.byType(DesktopTaskRow), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('desktop-search')), '');
    await tester.pump();

    // Right-click opens the item menu as a popup.
    await tester.tap(find.text('Persian-Podcast-Ep42.mp3'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ctx-details')), findsOneWidget);
    expect(find.byKey(const ValueKey('ctx-delete')), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    // Sidebar navigation.
    await tester.tap(find.byKey(const Key('side-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopTaskRow), findsNothing);
  });

  testWidgets('v1.9 on Windows: slow-part rescue + DoH shown, floating window and Wi-Fi/mobile choice hidden', (tester) async {
    debugDesktopOverride = true;
    final s = await setUpApp(tester, const Size(1280, 860));
    final wasAndroid = s.isAndroid, wasWindows = s.isWindows;
    s.isAndroid = false;
    s.isWindows = true;
    addTearDown(() {
      s.isAndroid = wasAndroid;
      s.isWindows = wasWindows;
    });
    await tester.tap(find.byKey(const Key('side-settings')));
    await tester.pumpAndSettle();
    final list = find.byWidget(tester.widget<Scrollable>(find.ancestor(of: find.text('Language'), matching: find.byType(Scrollable)).first));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('slow-rescue')), 250, scrollable: list);
    expect(find.byKey(const ValueKey('slow-rescue')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('doh-mode')), 250, scrollable: list);
    expect(find.byKey(const ValueKey('doh-mode')), findsOneWidget);
    expect(find.text('Wi-Fi only'), findsNothing);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('browser-dark')), 250, scrollable: list);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('check-update')), 250, scrollable: list);
    expect(find.byKey(const ValueKey('overlay')), findsNothing);
    expect(find.text('Floating window'), findsNothing);
  });

  test('first run (no settings yet) starts in English, LTR', () async {
    final st = await Store(Directory.systemTemp.createTempSync('fresh').path).loadSettings();
    expect(st.language, 'en');
    expect(langFromCode(st.language).rtl, isFalse);
  });

  testWidgets('narrow Windows window falls back to the Android layout', (tester) async {
    debugDesktopOverride = true;
    await setUpApp(tester, const Size(700, 900));
    expect(find.byKey(const Key('desktop-shell')), findsNothing);
    expect(find.byType(TaskCard), findsNWidgets(5));
    expect(find.byType(DesktopTaskRow), findsNothing);
  });

  testWidgets('non-Windows hosts (Android) never use the desktop layout', (tester) async {
    debugDesktopOverride = false;
    await setUpApp(tester, const Size(1400, 900));
    expect(find.byKey(const Key('desktop-shell')), findsNothing);
    expect(find.byType(TaskCard), findsNWidgets(5));
    // The Android dock keeps its 460 px cap.
    final dock = tester.getSize(find.ancestor(of: find.byKey(const ValueKey('dock-all')), matching: find.byType(Glass)).first);
    expect(dock.width, lessThanOrEqualTo(460));
  });
}
