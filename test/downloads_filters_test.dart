// Downloads page filters: category (file type) and time chips — since v1.4 in
// the filter panel opened from the app bar, with an active-filters strip on
// the list — live search by file name (v1.4), the legacy createdAt sentinel,
// and the "notifications are off" banner (v1.3).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/home.dart';

void main() {
  tearDown(() => L10n.lang = AppLang.fa);

  group('createdAt migration', () {
    test('records without createdAt load as the epoch sentinel and round-trip', () {
      final t = DownloadTask(id: 'x', url: 'https://e.com/a.zip', fileName: 'a.zip', saveDir: '/tmp');
      final j = Map<String, dynamic>.from(t.toJson())..remove('createdAt');
      final old = DownloadTask.fromJson(j);
      expect(old.createdAt.millisecondsSinceEpoch, 0);
      final again = DownloadTask.fromJson(old.toJson());
      expect(again.createdAt.millisecondsSinceEpoch, 0);
    });

    test('records with createdAt keep it', () {
      final when = DateTime(2026, 11, 1, 10, 30);
      final t = DownloadTask(id: 'x', url: 'u', fileName: 'a.zip', saveDir: '/tmp', createdAt: when);
      expect(DownloadTask.fromJson(t.toJson()).createdAt, when);
    });
  });

  group('Downloads page filters', () {
    late List<MethodCall> systemCalls;

    Future<Services> setUpApp(WidgetTester tester) async {
      systemCalls = [];
      final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final ch in ['neondl/notify', 'flutter_foreground_task/methods', 'plugins.flutter.io/path_provider', 'io.material.plugins/dynamic_color']) {
        ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
      }
      ms.setMockMethodCallHandler(const MethodChannel('neondl/system'), (c) async {
        systemCalls.add(c);
        return null;
      });
      L10n.lang = AppLang.en;
      final s = Services.I;
      s.manager.store = Store(Directory.systemTemp.createTempSync('filters').path);
      s.manager.settings = AppSettings(saveDir: '/tmp', language: 'en');
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      DownloadTask t(String id, String name, DateTime created,
              {TaskKind kind = TaskKind.http, TaskStatus status = TaskStatus.completed}) =>
          DownloadTask(id: id, url: 'https://e.com/$name', fileName: name, saveDir: '/tmp', kind: kind, status: status, createdAt: created);
      s.manager.tasks
        ..clear()
        ..addAll([
          t('a', 'movie.mp4', now),
          t('b', 'backup.zip', today.subtract(const Duration(hours: 12)), status: TaskStatus.paused),
          t('c', 'song.mp3', now.subtract(const Duration(days: 10)), status: TaskStatus.failed),
          t('d', 'ubuntu.iso.torrent', now.subtract(const Duration(days: 400)), kind: TaskKind.torrent),
          t('e', 'report.pdf', DateTime.fromMillisecondsSinceEpoch(0)),
          t('f', 'live.ts', now, kind: TaskKind.hls),
        ]);
      await tester.binding.setSurfaceSize(const Size(500, 1400));
      await tester.pumpWidget(NeonDlApp(services: s, skipStartup: true, initialSection: Section.downloads));
      await tester.pump();
      return s;
    }

    Future<void> settleSheet(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
    }

    /// Opens the filter panel from the app bar, taps a chip, closes the panel.
    Future<void> pick(WidgetTester tester, String key) async {
      await tester.tap(find.byTooltip('Filter'));
      await settleSheet(tester);
      await tap(tester, key);
      await tester.tapAt(const Offset(250, 20)); // modal barrier
      await settleSheet(tester);
      expect(find.byKey(ValueKey(key)), findsNothing, reason: 'panel closed');
    }

    void expectShown(Set<String> shown) {
      for (final n in ['movie.mp4', 'backup.zip', 'song.mp3', 'ubuntu.iso.torrent', 'report.pdf', 'live.ts']) {
        expect(find.text(n), shown.contains(n) ? findsWidgets : findsNothing, reason: n);
      }
    }

    testWidgets('category chips filter by file type and toggle back to All', (tester) async {
      await setUpApp(tester);
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'ubuntu.iso.torrent', 'report.pdf', 'live.ts'});
      await pick(tester, 'cat-video');
      expectShown({'movie.mp4', 'live.ts'}); // HLS counts as video
      await pick(tester, 'cat-torrents');
      expectShown({'ubuntu.iso.torrent'});
      await pick(tester, 'cat-documents');
      expectShown({'report.pdf'});
      await pick(tester, 'cat-documents'); // tapping the active chip clears it
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'ubuntu.iso.torrent', 'report.pdf', 'live.ts'});
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('time chips use rolling windows; unknown dates count only as All/Year', (tester) async {
      await setUpApp(tester);
      await pick(tester, 'time-today');
      expectShown({'movie.mp4', 'live.ts'});
      await pick(tester, 'time-yesterday');
      expectShown({'backup.zip'});
      await pick(tester, 'time-month');
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'live.ts'});
      await pick(tester, 'time-year');
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'report.pdf', 'live.ts'});
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('no match shows a clear-filters button', (tester) async {
      await setUpApp(tester);
      await pick(tester, 'cat-music');
      await pick(tester, 'time-today');
      expectShown({});
      expect(find.text('No downloads match these filters'), findsOneWidget);
      await tap(tester, 'clear-filters');
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'ubuntu.iso.torrent', 'report.pdf', 'live.ts'});
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('selection drops tasks hidden by a filter', (tester) async {
      await setUpApp(tester);
      // v1.8: long-press opens the context menu; "Select" starts the selection.
      await tester.longPress(find.text('song.mp3'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ctx-select')));
      await tester.pumpAndSettle();
      expect(find.textContaining('selected'), findsOneWidget);
      await pick(tester, 'cat-video'); // song.mp3 is now hidden
      expect(find.textContaining('selected'), findsNothing);
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('active filters show above the list and clear with ×', (tester) async {
      await setUpApp(tester);
      expect(find.byKey(const ValueKey('active-filters')), findsNothing);
      await pick(tester, 'cat-video');
      await pick(tester, 'time-today');
      expect(find.byKey(const ValueKey('active-filters')), findsOneWidget);
      expect(find.text('Category: Video'), findsOneWidget);
      await tap(tester, 'active-cat-clear');
      expectShown({'movie.mp4', 'live.ts'}); // time filter still on
      await tap(tester, 'active-time-clear');
      expect(find.byKey(const ValueKey('active-filters')), findsNothing);
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'ubuntu.iso.torrent', 'report.pdf', 'live.ts'});
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('panel "Clear filters" resets category and time', (tester) async {
      await setUpApp(tester);
      await tester.tap(find.byTooltip('Filter'));
      await settleSheet(tester);
      await tap(tester, 'cat-music');
      await tap(tester, 'time-month');
      expect(find.text('song.mp3'), findsWidgets);
      await tap(tester, 'panel-clear');
      await tester.tapAt(const Offset(250, 20));
      await settleSheet(tester);
      expect(find.byKey(const ValueKey('active-filters')), findsNothing);
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'ubuntu.iso.torrent', 'report.pdf', 'live.ts'});
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('search filters by file name, case-insensitive; close clears it', (tester) async {
      await setUpApp(tester);
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'SONG');
      await tester.pump();
      expectShown({'song.mp3'});
      await tester.enterText(find.byType(TextField), 'nothing-like-this');
      await tester.pump();
      expect(find.text('No downloads match these filters'), findsOneWidget);
      await tap(tester, 'clear-filters');
      expect(find.byType(TextField), findsNothing);
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'ubuntu.iso.torrent', 'report.pdf', 'live.ts'});
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '.zip');
      await tester.pump();
      expectShown({'backup.zip'});
      await tester.tap(find.byTooltip('Search')); // toggle off clears the query
      await tester.pump();
      expectShown({'movie.mp4', 'backup.zip', 'song.mp3', 'ubuntu.iso.torrent', 'report.pdf', 'live.ts'});
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('notifications-off banner opens the notification settings', (tester) async {
      final s = await setUpApp(tester);
      expect(find.text('Notifications are off'), findsNothing);
      s.notificationsEnabled.value = false;
      await tester.pump();
      expect(find.text('Notifications are off'), findsOneWidget);
      s.isAndroid = true;
      await tester.tap(find.text('Turn on'));
      await tester.pump();
      s.isAndroid = false;
      expect(systemCalls.map((c) => c.method), contains('openNotificationSettings'));
      s.notificationsEnabled.value = true;
      await tester.pump();
      expect(find.text('Notifications are off'), findsNothing);
      await tester.binding.setSurfaceSize(null);
    });
  });
}
