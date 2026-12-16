// ignore_for_file: invalid_use_of_visible_for_testing_member
// Renders the Windows desktop layout to PNGs with the real fonts (not run by
// `flutter test`; run: flutter test tool/preview/desktop_preview_test.dart --update-goldens).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/home.dart';
import 'package:neondl/win/desktop.dart';

Future<void> _fonts() async {
  final v = FontLoader('Vazirmatn');
  for (final w in ['Regular', 'Medium', 'Bold', 'ExtraBold', 'Light']) {
    v.addFont(rootBundle.load('assets/fonts/Vazirmatn-$w.ttf'));
  }
  await v.load();
  final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await icons.load();
}

void main() {
  for (final lang in ['fa', 'en']) {
    testWidgets('preview $lang', (tester) async {
      await tester.runAsync(_fonts);
      debugDesktopOverride = true;
      final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final ch in ['neondl/notify', 'neondl/system', 'neondl/win', 'plugins.flutter.io/path_provider', 'io.material.plugins/dynamic_color']) {
        ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
      }
      L10n.lang = langFromCode(lang);
      final s = Services.I;
      s.manager.store = Store(Directory.systemTemp.createTempSync('prev').path);
      s.manager.settings = AppSettings(saveDir: '/tmp', language: lang);
      DownloadTask t(String id, String name, TaskStatus st, int total, int done) => DownloadTask(
          id: id, url: 'https://e.com/$name', fileName: name, saveDir: '/tmp', status: st, totalBytes: total, downloadedBytes: done);
      s.manager.tasks
        ..clear()
        ..addAll([
          t('a', 'ubuntu-24.04-desktop-amd64.iso', TaskStatus.paused, 6100000000, 3800000000),
          t('b', 'Interstellar.2014.1080p.mkv', TaskStatus.queued, 2400000000, 760000000),
          t('c', 'lecture-hls-stream.ts', TaskStatus.queued, 411000000, 197000000),
          t('d', 'Android-Studio-2026.zip', TaskStatus.failed, 1250000000, 945000000),
          t('e', 'Persian-Podcast-Ep42.mp3', TaskStatus.completed, 58200000, 58200000),
          t('f', 'NeonDL-Setup-v1.8.5-x64.exe', TaskStatus.completed, 32900000, 32900000),
        ]);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 860);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(NeonDlApp(services: s, skipStartup: true, initialSection: Section.downloads));
      await tester.pump(const Duration(milliseconds: 300));
      await expectLater(find.byType(NeonDlApp), matchesGoldenFile('desktop_$lang.png'));
      debugDesktopOverride = null;
    });
  }
}
