// v1.6.0: smart part count, per-connection segmented progress bar, "Open" for
// finished downloads (MIME detection + feedback), share-to-app delivery,
// English defaults, and the Android wiring behind them.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/mime.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/segments.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/add_sheet.dart';
import 'package:neondl/ui/downloads_page.dart';
import 'package:neondl/ui/file_open.dart';
import 'package:neondl/ui/home.dart';
import 'package:neondl/ui/settings_page.dart';
import 'package:neondl/ui/theme.dart';

const mb = 1024 * 1024;

void main() {
  tearDown(() {
    L10n.lang = AppLang.fa;
    Services.I.fileOpenerOverride = null;
  });

  setUp(() {
    final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final ch in ['neondl/notify', 'neondl/system', 'flutter_foreground_task/methods', 'plugins.flutter.io/path_provider', 'io.material.plugins/dynamic_color']) {
      ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    ms.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  // ---------------------------------------------------------------- smart parts
  group('smart part count', () {
    test('size table (20 MB -> 2 parts)', () {
      expect(smartPartCount(20 * mb, 32), 2);
      expect(smartPartCount(1 * mb, 32), 1);
      expect(smartPartCount(5 * mb - 1, 32), 1);
      expect(smartPartCount(5 * mb, 32), 2);
      expect(smartPartCount(50 * mb - 1, 32), 2);
      expect(smartPartCount(50 * mb, 32), 4);
      expect(smartPartCount(200 * mb - 1, 32), 4);
      expect(smartPartCount(200 * mb, 32), 8);
      expect(smartPartCount(1024 * mb, 32), 8);
      expect(smartPartCount(1024 * mb + 1, 32), 16);
      expect(smartPartCount(8 * 1024 * mb, 32), 16);
    });

    test('never above the user maximum; unknown size / no Range -> 1', () {
      expect(smartPartCount(4 * 1024 * mb, 8), 8);
      expect(smartPartCount(100 * mb, 3), 3);
      expect(smartPartCount(100 * mb, 1), 1);
      expect(smartPartCount(100 * mb, 0), 1);
      expect(smartPartCount(-1, 16), 1);
      expect(smartPartCount(0, 16), 1);
      expect(smartPartCount(500 * mb, 16, resumable: false), 1);
    });

    test('partsFor: smart uses the table, off uses the fixed count', () {
      final t = DownloadTask(id: 'a', url: 'http://x/y', fileName: 'y', saveDir: '/tmp', threads: 8, smart: true);
      expect(partsFor(t, 20 * mb, true), 2);
      expect(partsFor(t, 2 * 1024 * mb, true), 8); // capped by threads = 8
      t.smart = false;
      expect(partsFor(t, 20 * mb, true), 8);
      expect(partsFor(t, 20 * mb, false), 1);
    });

    test('task smart / parts survive a save + load; legacy tasks default to off / undecided', () {
      final t = DownloadTask(id: 'a', url: 'http://x/y', fileName: 'y', saveDir: '/tmp', smart: true, parts: 4);
      final back = DownloadTask.fromJson(t.toJson());
      expect(back.smart, isTrue);
      expect(back.parts, 4);
      final legacy = DownloadTask.fromJson({'id': 'b', 'url': 'http://x', 'fileName': 'f', 'saveDir': '/tmp', 'threads': 6});
      expect(legacy.smart, isFalse);
      expect(legacy.parts, 0);
    });
  });

  group('defaults', () {
    test('fresh install: English, 8 connections, smart download on', () {
      final s = AppSettings();
      expect(s.language, 'en');
      expect(s.defaultThreads, 8);
      expect(s.smartParts, isTrue);
      // A settings file without the new keys (upgrade) keeps smart on and 8 threads.
      final up = AppSettings.fromJson({'lang': 'fa'});
      expect(up.language, 'fa'); // saved choice kept
      expect(up.smartParts, isTrue);
      expect(up.defaultThreads, 8);
      expect(AppSettings.fromJson(AppSettings(smartParts: false).toJson()).smartParts, isFalse);
      expect(AppSettings.fromJson(AppSettings(language: 'ar').toJson()).language, 'ar');
      // Notification settings (v1.6.0+notifications): defaults match the
      // pre-existing behavior (sound on, no vibration, shown on lock screen).
      final n = AppSettings();
      expect(n.notifSound, isTrue);
      expect(n.notifSoundUri, isEmpty);
      expect(n.notifVibrate, isFalse);
      expect(n.notifLockScreen, isTrue);
      expect(AppSettings.fromJson(AppSettings().toJson()).notifSound, isTrue);
      expect(AppSettings.fromJson(AppSettings(notifVibrate: true, notifLockScreen: false).toJson()).notifVibrate, isTrue);
      expect(AppSettings.fromJson(AppSettings(notifVibrate: true, notifLockScreen: false).toJson()).notifLockScreen, isFalse);
      expect(AppSettings.fromJson(AppSettings(notifSoundUri: 'content://x/song.mp3', notifSoundName: 'song.mp3').toJson()).notifSoundName,
          'song.mp3');
      // A settings file without the new keys (upgrade) keeps the old behavior.
      final upNotif = AppSettings.fromJson({'lang': 'fa'});
      expect(upNotif.notifSound, isTrue);
      expect(upNotif.notifVibrate, isFalse);
      expect(upNotif.notifLockScreen, isTrue);
    });

    test('a fresh install reads English before the manager starts', () async {
      final dir = Directory.systemTemp.createTempSync('fresh').path;
      final st = await Store(dir).loadSettings(); // no settings.json
      expect(langFromCode(st.language), AppLang.en);
    });
  });

  // ---------------------------------------------------------------- per-part progress
  group('per-part progress', () {
    DownloadTask seg(int total, int parts, {List<Segment>? segs, TaskKind kind = TaskKind.http}) => DownloadTask(
        id: 's', url: 'http://x/f', fileName: 'f', saveDir: '/tmp', kind: kind, parts: parts, totalBytes: total, resumable: true,
        segments: segs ?? splitRanges(total, parts));

    test('one value per part, each from its own range', () {
      final t = seg(40 * mb, 4);
      expect(t.segments.length, 4);
      t.segments[0].done = t.segments[0].length; // part 1 complete
      t.segments[1].done = t.segments[1].length ~/ 2; // part 2 half
      final p = partProgress(t)!;
      expect(p.length, 4);
      expect(p[0], 1.0);
      expect(p[1], closeTo(.5, .001));
      expect(p[2], 0.0);
      expect(p[3], 0.0);
      expect(effectivePartCount(t), 4);
    });

    test('work stealing (extra segments) still maps onto the original parts', () {
      final t = seg(20 * mb, 2);
      final a = t.segments[0];
      // a second worker stole the upper half of part 1 and finished it
      final stolen = stealSplit(a, a.start, minSegment: kMinStealSegment)!;
      stolen.done = stolen.length;
      t.segments.add(stolen);
      final p = partProgress(t)!;
      expect(p.length, 2);
      expect(p[0], closeTo(.5, .001));
      expect(p[1], 0.0);
    });

    test('live positions are ahead of the durable done', () {
      final t = seg(20 * mb, 2);
      final live = {t.segments[1]: t.segments[1].start + t.segments[1].length ~/ 4};
      expect(partProgress(t, live: live)![1], closeTo(.25, .001));
    });

    test('plain bar for single connection, unknown size, HLS, torrent, not resumable, legacy threads', () {
      expect(partProgress(seg(20 * mb, 1)), isNull);
      expect(partProgress(DownloadTask(id: 'u', url: 'http://x', fileName: 'f', saveDir: '/tmp')), isNull);
      expect(partProgress(seg(20 * mb, 4, kind: TaskKind.hls)), isNull);
      expect(partProgress(seg(20 * mb, 4, kind: TaskKind.torrent)), isNull);
      final nr = seg(20 * mb, 4)..resumable = false;
      expect(partProgress(nr), isNull);
      // legacy task (parts = 0): the thread count it was split with applies
      final legacy = DownloadTask(id: 'l', url: 'http://x', fileName: 'f', saveDir: '/tmp', threads: 3, totalBytes: 30 * mb, segments: splitRanges(30 * mb, 3));
      expect(partProgress(legacy)!.length, 3);
      expect(partProgress(seg(20 * mb, 4, kind: TaskKind.ftp))!.length, 4);
    });
  });

  // ---------------------------------------------------------------- MIME
  group('mime', () {
    List<int> b(String s) => s.codeUnits;
    test('extension wins; extension-less files are sniffed', () {
      expect(mimeFromName('/a/b/app.APK'), kMimeApk);
      expect(mimeFromName('/a/movie.mkv'), 'video/x-matroska');
      expect(mimeFromName('/a/view'), isNull);
      expect(mimeFromName('/a/.hidden'), isNull);
      expect(extensionOf('/dir.with.dot/view'), '');
      expect(sniffMime(b('<!DOCTYPE html><html><head>')), 'text/html');
      expect(sniffMime([0xEF, 0xBB, 0xBF, ...b('\n  <html lang="fa">')]), 'text/html');
      expect(sniffMime(b('%PDF-1.7\n')), 'application/pdf');
      expect(sniffMime([0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10]), 'image/png');
      expect(sniffMime([0xFF, 0xD8, 0xFF, 0xE0]), 'image/jpeg');
      expect(sniffMime([0, 0, 0, 0x20, ...b('ftypisom'), 0, 0]), 'video/mp4');
      expect(sniffMime([0x1A, 0x45, 0xDF, 0xA3, ...b('....webm')]), 'video/webm');
      expect(sniffMime(b('ID3\x03')), 'audio/mpeg');
      expect(sniffMime([...b('PK'), 3, 4, ...List.filled(26, 0), ...b('AndroidManifest.xml')]), kMimeApk);
      expect(sniffMime([...b('PK'), 3, 4, ...List.filled(26, 0), ...b('readme.txt')]), 'application/zip');
      expect(sniffMime(b('{"a": 1}')), 'application/json');
      expect(sniffMime(b('plain words\nmore words')), 'text/plain');
      expect(sniffMime([0, 1, 2, 3, 0, 0xFE]), isNull);
    });

    test('detectMime reads the file head (Google-Drive-like "view" page)', () async {
      final dir = Directory.systemTemp.createTempSync('mime').path;
      File('$dir/view').writeAsStringSync('<!doctype html><html><body>Drive</body></html>');
      expect(await detectMime('$dir/view'), 'text/html');
      File('$dir/blob').writeAsBytesSync([0, 1, 2, 3, 0, 9, 0xFE, 0]);
      expect(await detectMime('$dir/blob'), kMimeAny);
      expect(await detectMime('$dir/missing'), kMimeAny);
    });
  });

  // ---------------------------------------------------------------- open + UI
  Future<Services> pumpHome(WidgetTester tester, {String lang = 'en', List<DownloadTask> tasks = const [], Section initial = Section.downloads}) async {
    L10n.lang = langFromCode(lang);
    final s = Services.I;
    s.manager.store = Store(Directory.systemTemp.createTempSync('v160').path);
    s.manager.settings = AppSettings(saveDir: '/tmp', language: lang, background: 'navy');
    s.manager.tasks
      ..clear()
      ..addAll(tasks);
    await tester.binding.setSurfaceSize(const Size(420, 900));
    await tester.pumpWidget(NeonDlApp(key: UniqueKey(), services: s, skipStartup: true, initialSection: initial));
    await tester.pump();
    return s;
  }

  test('open failure messages', () {
    L10n.lang = AppLang.en;
    expect(openFailureMessage('ok'), isNull);
    expect(openFailureMessage('missing'), contains('not found'));
    expect(openFailureMessage('noapp', mime: 'text/html'), contains('text/html'));
    expect(openFailureMessage('installPermission'), contains('Install unknown apps'));
    expect(openFailureMessage('error:boom'), contains('boom'));
    expect(openFailureMessage('dir', path: '/x/y'), contains('/x/y'));
  });

  testWidgets('list: the open icon of a completed item opens the file (with sniffed MIME), not the details', (tester) async {
    final dir = Directory.systemTemp.createTempSync('open').path;
    File('$dir/view').writeAsStringSync('<!DOCTYPE html><html></html>');
    final t = DownloadTask(id: 'done1', url: 'https://drive.example/view', fileName: 'view', saveDir: dir, status: TaskStatus.completed, totalBytes: 30, downloadedBytes: 30);
    final s = await pumpHome(tester, tasks: [t]);
    final calls = <List<String>>[];
    s.fileOpenerOverride = (p, m) async {
      calls.add([p, m]);
      return 'ok';
    };
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('open-done1')));
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(calls, [
      ['$dir/view', 'text/html']
    ]);
    expect(find.byKey(const ValueKey('sheet-open')), findsNothing); // the details sheet did not open
  });

  testWidgets('open: missing file and "no app" each show a snackbar with the reason', (tester) async {
    final dir = Directory.systemTemp.createTempSync('open2').path;
    File('$dir/a.xyz').writeAsBytesSync([0, 1, 2, 0]);
    final gone = DownloadTask(id: 'gone', url: 'https://e/x.zip', fileName: 'x.zip', saveDir: dir, status: TaskStatus.completed, totalBytes: 4, downloadedBytes: 4);
    final odd = DownloadTask(id: 'odd', url: 'https://e/a.xyz', fileName: 'a.xyz', saveDir: dir, status: TaskStatus.completed, totalBytes: 4, downloadedBytes: 4);
    final s = await pumpHome(tester, tasks: [gone, odd]);
    String? mime;
    s.fileOpenerOverride = (p, m) async {
      mime = m;
      return 'noapp';
    };
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('open-gone')));
      await Future.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('File not found'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('open-odd')));
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(mime, kMimeAny); // unknown type -> */* (native side shows the chooser)
    expect(find.textContaining('No app found'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6)); // let the snackbar finish
  });

  testWidgets('details sheet: Open uses the same logic', (tester) async {
    final dir = Directory.systemTemp.createTempSync('open3').path;
    File('$dir/app.apk').writeAsBytesSync([1, 2, 3]);
    final t = DownloadTask(id: 'apk', url: 'https://e/app.apk', fileName: 'app.apk', saveDir: dir, status: TaskStatus.completed, totalBytes: 3, downloadedBytes: 3);
    final s = await pumpHome(tester, tasks: [t]);
    final calls = <String>[];
    s.fileOpenerOverride = (p, m) async {
      calls.add(m);
      return 'installPermission';
    };
    await tester.tap(find.text('app.apk'));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('sheet-open'));
    await tester.ensureVisible(open);
    await tester.runAsync(() async {
      await tester.tap(open);
      await Future.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, [kMimeApk]);
    expect(find.textContaining('Install unknown apps'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('list: a downloading 4-part task shows 4 bar segments; single-connection shows a plain bar', (tester) async {
    final total = 80 * mb;
    final multi = DownloadTask(
        id: 'm', url: 'https://e/big.bin', fileName: 'big.bin', saveDir: '/tmp', status: TaskStatus.downloading,
        totalBytes: total, downloadedBytes: 10 * mb, parts: 4, smart: true, segments: splitRanges(total, 4));
    multi.segments[0].done = 10 * mb;
    final single = DownloadTask(
        id: 'o', url: 'https://e/one.bin', fileName: 'one.bin', saveDir: '/tmp', status: TaskStatus.downloading,
        totalBytes: 2 * mb, downloadedBytes: mb, parts: 1, segments: splitRanges(2 * mb, 1));
    await pumpHome(tester, tasks: [multi, single]);
    final cardM = find.ancestor(of: find.text('big.bin'), matching: find.byType(TaskCard));
    final cardO = find.ancestor(of: find.text('one.bin'), matching: find.byType(TaskCard));
    expect(find.descendant(of: cardM, matching: find.byType(SegmentedNeonBar)), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      expect(find.descendant(of: cardM, matching: find.byKey(ValueKey('seg-$i'))), findsOneWidget);
    }
    expect(find.descendant(of: cardM, matching: find.byKey(const ValueKey('seg-4'))), findsNothing);
    expect(find.descendant(of: cardO, matching: find.byType(SegmentedNeonBar)), findsNothing);
    expect(find.descendant(of: cardO, matching: find.byType(NeonBar)), findsOneWidget);
    // the first segment is (about) half full: 10 of 20 MB
    final fill = tester.widget<FractionallySizedBox>(
        find.descendant(of: find.descendant(of: cardM, matching: find.byKey(const ValueKey('seg-0'))), matching: find.byType(FractionallySizedBox)));
    expect(fill.widthFactor, closeTo(.5, .01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('segmented bar: 16 parts fit a 320 dp card in RTL', (tester) async {
    final total = 2048 * mb;
    final t = DownloadTask(
        id: 'r', url: 'https://e/huge.iso', fileName: 'huge.iso', saveDir: '/tmp', status: TaskStatus.paused,
        totalBytes: total, downloadedBytes: 0, parts: 16, smart: true, segments: splitRanges(total, 16));
    for (final sgm in t.segments) {
      sgm.done = sgm.length ~/ 3;
    }
    await pumpHome(tester, lang: 'fa', tasks: [t]);
    await tester.binding.setSurfaceSize(const Size(320, 700));
    await tester.pump();
    expect(find.byKey(const ValueKey('seg-15')), findsOneWidget);
    expect(tester.takeException(), isNull);
    // RTL: part 1 is at the right
    expect(tester.getCenter(find.byKey(const ValueKey('seg-0'))).dx, greaterThan(tester.getCenter(find.byKey(const ValueKey('seg-15'))).dx));
  });

  testWidgets('settings: "Smart download" switch (on by default) toggles and persists', (tester) async {
    final s = await pumpHome(tester, initial: Section.settings);
    final sw = find.byKey(const ValueKey('smart-download'));
    await tester.scrollUntilVisible(sw, 200, scrollable: find.descendant(of: find.byType(SettingsPage), matching: find.byType(Scrollable)).first);
    expect(find.text('Smart download'), findsOneWidget);
    expect(find.text('Max connections'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(sw).value, isTrue);
    await tester.runAsync(() async {
      await tester.tap(sw);
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(s.manager.settings.smartParts, isFalse);
    expect(find.text('Max connections'), findsNothing);
  });

  // ---------------------------------------------------------------- share
  testWidgets('share: every share opens the add sheet — repeated same link and while one is open', (tester) async {
    final s = await pumpHome(tester);
    Future<void> share(String text) async {
      s.debugDeliverShared(text);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await share('https://example.com/file.zip');
    expect(find.byType(AddSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(AddSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(AddSheet), findsNothing);

    await share('https://example.com/file.zip'); // the same link again
    expect(find.byType(AddSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(AddSheet))).pop();
    await tester.pumpAndSettle();

    await share('look at https://example.com/other.mp4 please');
    expect(find.byType(AddSheet), findsOneWidget);
    await share('https://example.com/third.pdf'); // arrives while a sheet is open
    expect(find.byType(AddSheet), findsWidgets);
    final fields = tester.widgetList<TextField>(find.byType(TextField)).map((f) => f.controller?.text ?? '').toList();
    expect(fields, contains('https://example.com/third.pdf'));
  });

  test('share: native "shared" calls reach the stream every time (no de-dup)', () async {
    final s = Services.I;
    final got = <String>[];
    final sub = s.sharedLinks.listen(got.add);
    s.debugDeliverShared('https://a/b');
    s.debugDeliverShared('https://a/b');
    await Future<void>.delayed(Duration.zero);
    expect(got, ['https://a/b', 'https://a/b']);
    await sub.cancel();
  });

  // ---------------------------------------------------------------- Android wiring (static checks)
  test('manifest: English label, singleTask, FileProvider, install permission, no open_filex', () {
    final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(m, contains('android:label="NeonDL"'));
    expect(m, contains('android:launchMode="singleTask"'));
    expect(m, contains('androidx.core.content.FileProvider'));
    expect(m, contains(r'android:authorities="${applicationId}.files"'));
    expect(m, contains('@xml/neondl_file_paths'));
    expect(m, contains('android.permission.REQUEST_INSTALL_PACKAGES'));
    expect(File('android/app/src/main/res/xml/neondl_file_paths.xml').readAsStringSync(), contains('<external-path'));
    expect(File('pubspec.yaml').readAsStringSync(), isNot(contains('open_filex')));
    final kt = File('android/app/src/main/kotlin/com/neondl/neondl/MainActivity.kt').readAsStringSync();
    expect(kt, contains('"openFile"'));
    expect(kt, contains('override fun onNewIntent'));
    expect(kt, contains('setIntent(intent)'));
    expect(kt, contains('FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY'));
    final fo = File('android/app/src/main/kotlin/com/neondl/neondl/FileOpener.kt').readAsStringSync();
    expect(fo, contains('"\${a.packageName}.files"'));
    expect(fo, contains('canRequestPackageInstalls'));
    expect(fo, contains('Intent.createChooser'));
  });
}
