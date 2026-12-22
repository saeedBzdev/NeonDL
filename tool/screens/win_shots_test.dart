// ignore_for_file: invalid_use_of_visible_for_testing_member
// Windows (desktop layout) screenshots for NeonDL 1.9.x, English, neon dark.
// Not run by `flutter test`; regenerate with:
//   flutter test tool/screens/win_shots_test.dart --update-goldens
// Output: screenshots/windows/*.png (1280x800). Fictional / public data only.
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
import 'package:neondl/win/desktop.dart';

import 'screenshots_test.dart' show loadFonts;

const _saveDir = r'C:\Users\Demo\Downloads\NeonDL';

void _seed(Services s) {
  final m = s.manager;
  m.store = Store(Directory.systemTemp.createTempSync('winshots').path);
  m.settings = AppSettings(
      saveDir: _saveDir,
      language: 'en',
      maxConcurrent: 3,
      defaultThreads: 16,
      dohMode: 'cloudflare',
      window: const TimeWindow(enabled: false, startMinute: 60, endMinute: 420));
  m.settings.style = AppStyle.neon;
  m.settings.background = 'auto';
  final now = DateTime(2026, 12, 22, 14, 30);
  const fill = [.95, .7, .82, .4, .66, .9, .55, .3, .75, .6, .88, .45, .5, .72, .35, .8];
  DownloadTask t(String name, String host, TaskStatus st, int total, double p,
      {int speed = 0, TaskKind kind = TaskKind.http, int threads = 16, bool? ok, int eta = -1, int hls = 0}) {
    final task = DownloadTask(
      id: name,
      url: 'https://$host/$name',
      fileName: name,
      saveDir: _saveDir,
      threads: threads,
      status: st,
      kind: kind,
      totalBytes: total,
      downloadedBytes: (total * p).round(),
      hashOk: ok,
      createdAt: now,
      hlsTotal: hls,
      hlsDone: (hls * p).round(),
    )
      ..speed = speed
      ..eta = eta;
    if (kind == TaskKind.http && total > 0 && st != TaskStatus.completed) {
      task.smart = true;
      task.parts = smartPartCount(total, threads);
      task.segments = splitRanges(total, task.parts);
      for (var i = 0; i < task.segments.length; i++) {
        final g = task.segments[i];
        final f = st == TaskStatus.failed ? fill[i % 16] * .2 : fill[(i + name.length) % 16] * (p / .62);
        g.done = (g.length * f.clamp(0, 1)).round();
      }
      task.downloadedBytes = doneBytes(task.segments);
    }
    return task;
  }

  m.tasks
    ..clear()
    ..addAll([
      t('ubuntu-24.04.1-desktop-amd64.iso', 'releases.ubuntu.com', TaskStatus.downloading, 6114656256, .62,
          speed: 11 * 1024 * 1024 + 300000, eta: 214),
      t('Big_Buck_Bunny_1080p.mov', 'download.blender.org', TaskStatus.downloading, 928670754, .45, speed: 4200000, eta: 121),
      t('lecture-hls-stream.ts', 'media.example.org', TaskStatus.downloading, 412000000, .48,
          speed: 1800000, kind: TaskKind.hls, eta: 120, hls: 214),
      t('Fedora-Workstation-Live-x86_64-41.iso', 'download.fedoraproject.org', TaskStatus.paused, 2300000000, .38),
      t('debian-12.8.0-amd64-netinst.iso', 'cdimage.debian.org', TaskStatus.queued, 661651456, 0),
      t('Sintel.2010.4k.mkv', 'download.blender.org', TaskStatus.completed, 1209000000, 1, ok: true),
      t('python-3.13.1-amd64.exe', 'www.python.org', TaskStatus.completed, 28300000, 1, ok: true),
      t('LibreOffice_24.8.3_Win_x86-64.msi', 'download.documentfoundation.org', TaskStatus.completed, 356000000, 1),
    ]);
  m.totalSpeed = 17300000;
}

void main() {
  setUpAll(() async {
    await loadFonts();
    _seed(Services.I);
  });
  setUp(() {
    final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final ch in [
      'neondl/system',
      'neondl/notify',
      'neondl/win',
      'flutter_foreground_task/methods',
      'plugins.flutter.io/path_provider',
      'io.material.plugins/dynamic_color'
    ]) {
      ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
  });

  Future<void> shot(WidgetTester tester, String name, Section sec, {Future<void> Function()? act}) async {
    debugDesktopOverride = true;
    Services.I.isWindows = true;
    Services.I.isAndroid = false;
    L10n.lang = langFromCode('en');
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(NeonDlApp(key: UniqueKey(), services: Services.I, skipStartup: true, initialSection: sec));
    await tester.pump(const Duration(milliseconds: 600));
    // Let asset images (logo) finish decoding, then rebuild.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump(const Duration(milliseconds: 300));
    if (act != null) await act();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../../screenshots/windows/$name.png'));
    tester.view.resetPhysicalSize();
    debugDesktopOverride = null;
  }

  Future<void> scrollTo(WidgetTester t, Key key, double alignment) async {
    final f = find.byKey(key);
    final list = find.byWidget(t.widget<Scrollable>(find.ancestor(of: find.text('Language'), matching: find.byType(Scrollable)).first));
    await t.scrollUntilVisible(f, 250, scrollable: list);
    await t.pump(const Duration(milliseconds: 200));
    await Scrollable.ensureVisible(t.element(f), alignment: alignment);
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('1 downloads – segment bars', (t) => shot(t, '1_downloads', Section.downloads));
  testWidgets('2 settings – slow-part rescue', (t) => shot(t, '2_settings_rescue', Section.settings,
      act: () => scrollTo(t, const ValueKey('slow-rescue'), .3)));
  testWidgets('3 settings – secure DNS', (t) => shot(t, '3_settings_doh', Section.settings,
      act: () => scrollTo(t, const ValueKey('doh-mode'), .3)));
}
