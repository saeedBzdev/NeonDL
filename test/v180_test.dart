// v1.8.0: "Refresh link" (size match / mismatch, segment keeping, error →
// "Link expired" classification, auto-match) and the home-screen widget /
// Quick Settings tile bridge (payload, throttling, native wiring).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/engine.dart';
import 'package:neondl/core/manager.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/net.dart';
import 'package:neondl/core/refresh.dart';
import 'package:neondl/core/segments.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/add_sheet.dart';
import 'package:neondl/ui/refresh_sheet.dart';
import 'package:neondl/ui/task_sheet.dart';
import 'package:neondl/widget_bridge.dart';

const mb = 1024 * 1024;

ProbeResult probe({int status = 206, int total = 10 * mb, bool resumable = true, String? ct, String? etag, String? lm, String url = 'https://new.example/f.zip'}) =>
    ProbeResult(status, total, resumable, null, ct, etag, lm, url);

DownloadTask task({
  String id = 't1',
  String name = 'f.zip',
  int total = 10 * mb,
  int done = 4 * mb,
  TaskKind kind = TaskKind.http,
  TaskStatus status = TaskStatus.failed,
  String url = 'https://old.example/f.zip?sig=expired',
  String dir = '/tmp',
}) {
  final segs = total > 0 ? splitRanges(total, 2) : <Segment>[];
  var left = done;
  for (final s in segs) {
    final d = min(left, s.length);
    s.done = d;
    left -= d;
  }
  return DownloadTask(
      id: id,
      url: url,
      fileName: name,
      saveDir: dir,
      kind: kind,
      status: status,
      totalBytes: total,
      downloadedBytes: done,
      segments: segs,
      parts: segs.length,
      etag: '"v1"',
      headers: {'Referer': 'https://site.example/'},
      cookies: 'sid=1',
      userAgent: 'UA/1');
}

void main() {
  tearDown(() => L10n.lang = AppLang.fa);

  // ---------------------------------------------------------------- verdicts
  group('evaluateRefresh', () {
    test('same size + same validators -> keep', () {
      final c = evaluateRefresh(task(), probe(etag: '"v1"'));
      expect(c.verdict, RefreshVerdict.ok);
      expect(c.canKeep, isTrue);
      expect(c.warn, isFalse);
      expect(c.canStartOver, isTrue);
    });

    test('same size, unknown validators on the new host -> keep', () {
      expect(evaluateRefresh(task(), probe()).verdict, RefreshVerdict.ok);
    });

    test('same size, other ETag / Last-Modified -> warn but allow', () {
      final c = evaluateRefresh(task(), probe(etag: '"v2"'));
      expect(c.verdict, RefreshVerdict.validatorsChanged);
      expect(c.canKeep, isTrue);
      expect(c.warn, isTrue);
      final t = task()..lastModified = 'Mon, 01 Dec 2026 10:00:00 GMT';
      expect(evaluateRefresh(t, probe(etag: '"v1"', lm: 'Tue, 02 Dec 2026 10:00:00 GMT')).verdict, RefreshVerdict.validatorsChanged);
    });

    test('different size -> only start over', () {
      final c = evaluateRefresh(task(), probe(total: 10 * mb + 1));
      expect(c.verdict, RefreshVerdict.sizeMismatch);
      expect(c.canKeep, isFalse);
      expect(c.canStartOver, isTrue);
    });

    test('unknown size (new link or old task) -> only start over', () {
      expect(evaluateRefresh(task(), probe(status: 200, total: -1, resumable: false)).verdict, RefreshVerdict.sizeUnknown);
      final c = evaluateRefresh(task(total: -1, done: 0), probe());
      expect(c.verdict, RefreshVerdict.sizeUnknown);
      expect(c.canKeep, isFalse);
      expect(c.canStartOver, isTrue);
    });

    test('no Range support -> only start over', () {
      final c = evaluateRefresh(task(), probe(status: 200, resumable: false));
      expect(c.verdict, RefreshVerdict.noResume);
      expect(c.canKeep, isFalse);
      expect(c.canStartOver, isTrue);
    });

    test('HTTP error / HTML page -> nothing allowed', () {
      for (final c in [evaluateRefresh(task(), probe(status: 403)), evaluateRefresh(task(), probe(ct: 'text/html'))]) {
        expect(c.canKeep, isFalse);
        expect(c.canStartOver, isFalse);
      }
      expect(evaluateRefresh(task(), probe(status: 404)).verdict, RefreshVerdict.httpError);
      expect(evaluateRefresh(task(), probe(ct: 'text/html; charset=utf-8')).verdict, RefreshVerdict.htmlPage);
    });

    test('FTP / HLS / torrent / completed -> not supported', () {
      for (final k in [TaskKind.ftp, TaskKind.hls, TaskKind.torrent]) {
        expect(refreshSupported(task(kind: k)), isFalse);
        expect(evaluateRefresh(task(kind: k), probe()).verdict, RefreshVerdict.notSupported);
      }
      expect(refreshSupported(task(status: TaskStatus.completed)), isFalse);
      for (final st in [TaskStatus.failed, TaskStatus.paused, TaskStatus.queued, TaskStatus.downloading, TaskStatus.scheduled]) {
        expect(refreshSupported(task(status: st)), isTrue, reason: st.name);
      }
      expect(evaluateRefresh(task(), probe(url: 'https://x/a.m3u8')).verdict, RefreshVerdict.notSupported);
    });
  });

  // ---------------------------------------------------------------- classification
  group('Link expired classification', () {
    test('401/403/404/410 are expired, 5xx/429 are not', () {
      for (final s in [401, 403, 404, 410]) {
        expect(isLinkExpiredError(s, 'HTTP $s'), isTrue, reason: '$s');
      }
      for (final s in [500, 502, 503, 429, 408]) {
        expect(isLinkExpiredError(s, 'HTTP $s'), isFalse, reason: '$s');
      }
    });

    test('status in the message only / expired-style texts', () {
      expect(isLinkExpiredError(0, 'HTTP 403'), isTrue);
      expect(isLinkExpiredError(0, 'Request has expired'), isTrue);
      expect(isLinkExpiredError(0, 'AccessDenied: signature expired'), isTrue);
      expect(isLinkExpiredError(0, 'Invalid token'), isTrue);
      expect(isLinkExpiredError(0, 'Connection reset by peer'), isFalse);
      expect(isLinkExpiredError(0, 'connection closed early at 1234'), isFalse);
    });

    test('engine errors', () {
      expect(isExpiredFailure(DownloadError('HTTP 410', retryable: false, status: 410)), isTrue);
      expect(isExpiredFailure(DownloadError('x', retryable: false, expired: true)), isTrue);
      expect(isExpiredFailure(DownloadError('HTTP 503', status: 503)), isFalse);
      expect(isExpiredFailure(const SocketException('Failed host lookup')), isFalse);
    });

    test('HTML instead of a file', () {
      expect(looksLikeHtmlSwap('movie.mkv', 'text/html'), isTrue);
      expect(looksLikeHtmlSwap('setup.exe', 'application/xhtml+xml'), isTrue);
      expect(looksLikeHtmlSwap('page.html', 'text/html'), isFalse);
      expect(looksLikeHtmlSwap('movie.mkv', 'video/x-matroska'), isFalse);
      expect(looksLikeHtmlSwap('movie.mkv', null), isFalse);
    });

    test('linkExpired is persisted', () {
      final t = task()..linkExpired = true;
      expect(DownloadTask.fromJson(jsonDecode(jsonEncode(t.toJson()))).linkExpired, isTrue);
      expect(DownloadTask.fromJson(jsonDecode(jsonEncode(task().toJson()))).linkExpired, isFalse);
      expect(task().toJson().containsKey('expired'), isFalse);
    });
  });

  // ---------------------------------------------------------------- auto-match
  group('auto-match', () {
    test('same name + size of an unfinished download with data', () {
      final a = task(id: 'a');
      final tasks = [task(id: 'done', status: TaskStatus.completed), a];
      expect(findRefreshCandidate(tasks, fileName: 'f.zip', size: 10 * mb)?.id, 'a');
      expect(findRefreshCandidate(tasks, fileName: 'F.ZIP', size: 10 * mb)?.id, 'a');
      expect(findRefreshCandidate(tasks, fileName: 'f (1).zip', size: 10 * mb)?.id, 'a');
    });

    test('no match: other size / name / zero bytes / completed / FTP / same URL', () {
      final a = task(id: 'a');
      expect(findRefreshCandidate([a], fileName: 'f.zip', size: 10 * mb + 1), isNull);
      expect(findRefreshCandidate([a], fileName: 'g.zip', size: 10 * mb), isNull);
      expect(findRefreshCandidate([task(done: 0)], fileName: 'f.zip', size: 10 * mb), isNull);
      expect(findRefreshCandidate([task(status: TaskStatus.completed)], fileName: 'f.zip', size: 10 * mb), isNull);
      expect(findRefreshCandidate([task(kind: TaskKind.ftp)], fileName: 'f.zip', size: 10 * mb), isNull);
      expect(findRefreshCandidate([a], fileName: 'f.zip', size: 10 * mb, url: a.url), isNull);
      expect(findRefreshCandidate([a], fileName: 'f.zip', size: -1), isNull);
    });

    test('picks the download with the most data', () {
      final tasks = [task(id: 'small', done: mb), task(id: 'big', done: 8 * mb, status: TaskStatus.paused)];
      expect(findRefreshCandidate(tasks, fileName: 'f.zip', size: 10 * mb)?.id, 'big');
    });
  });

  // ---------------------------------------------------------------- manager.refreshLink
  group('refreshLink keeps segments', () {
    late DownloadManager m;
    late String dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('refresh').path;
      m = DownloadManager()..store = Store(dir);
    });

    test('keep parts: URL swapped, segments + .ndl kept, validators adopted, headers kept', () async {
      final t = task(dir: dir)..linkExpired = true;
      File('${t.filePath}.ndl').writeAsBytesSync(List.filled(16, 1));
      final segsBefore = t.segments.map((s) => s.toJson()).toList();
      m.tasks.add(t);
      final ok = await m.refreshLink(t.id, 'https://new.example/f.zip?sig=fresh',
          check: evaluateRefresh(t, probe(etag: '"v2"')), keepParts: true, resumeNow: false);
      expect(ok, isTrue);
      expect(t.url, 'https://new.example/f.zip?sig=fresh');
      expect(t.segments.map((s) => s.toJson()).toList(), segsBefore);
      expect(t.downloadedBytes, 4 * mb);
      expect(t.totalBytes, 10 * mb);
      expect(File('${t.filePath}.ndl').existsSync(), isTrue);
      expect(t.etag, '"v2"', reason: 'If-Range must use the new server version');
      expect(t.headers, {'Referer': 'https://site.example/'});
      expect(t.cookies, 'sid=1');
      expect(t.userAgent, 'UA/1');
      expect(t.linkExpired, isFalse);
      expect(t.error, isNull);
    });

    test('changed headers / cookies / UA replace the old ones', () async {
      final t = task(dir: dir);
      m.tasks.add(t);
      await m.refreshLink(t.id, 'https://new.example/f.zip',
          check: evaluateRefresh(t, probe()), keepParts: true, headers: {'Referer': 'https://b/'}, cookies: 'sid=2', userAgent: 'UA/2', resumeNow: false);
      expect(t.headers, {'Referer': 'https://b/'});
      expect(t.cookies, 'sid=2');
      expect(t.userAgent, 'UA/2');
    });

    test('start over: partial data dropped, engine re-probes', () async {
      final t = task(dir: dir);
      File('${t.filePath}.ndl').writeAsBytesSync([1, 2, 3]);
      m.tasks.add(t);
      final c = evaluateRefresh(t, probe(total: 3 * mb));
      expect(c.canKeep, isFalse);
      expect(await m.refreshLink(t.id, 'https://new.example/f.zip', check: c, keepParts: true, resumeNow: false), isFalse,
          reason: 'keeping parts of another file is refused');
      expect(t.url, contains('old.example'));
      expect(await m.refreshLink(t.id, 'https://new.example/f.zip', check: c, keepParts: false, resumeNow: false), isTrue);
      expect(t.segments, isEmpty);
      expect(t.downloadedBytes, 0);
      expect(t.totalBytes, -1);
      expect(File('${t.filePath}.ndl').existsSync(), isFalse);
    });

    test('refused for FTP / bad URL', () async {
      final f = task(id: 'ftp', kind: TaskKind.ftp, dir: dir);
      final h = task(id: 'h', dir: dir);
      m.tasks.addAll([f, h]);
      expect(await m.refreshLink('ftp', 'https://new/f.zip', check: evaluateRefresh(f, probe()), keepParts: false, resumeNow: false), isFalse);
      expect(await m.refreshLink('h', 'ftp://new/f.zip', check: evaluateRefresh(h, probe()), keepParts: true, resumeNow: false), isFalse);
    });
  });

  // ---------------------------------------------------------------- end to end with a local server
  group('engine: expired link → refresh → resume', () {
    late HttpServer server;
    final data = Uint8List.fromList(List.generate(3 * mb + 321, (i) => (i * 7 + (i >> 5)) & 0xff));
    final newRanges = <int>[];
    setUpAll(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final res = r.response;
        final path = r.uri.path;
        if (path == '/expired') {
          res.statusCode = 403;
          res.write('AccessDenied');
        } else if (path == '/html') {
          res.headers.contentType = ContentType.html;
          res.write('<html><body>Link expired, please log in</body></html>');
        } else if (path == '/other') {
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(r.headers.value('range') ?? 'bytes=0-')!;
          final a = int.parse(m[1]!);
          res.statusCode = 206;
          res.headers.set('Content-Range', 'bytes $a-${a + 9}/999');
          res.add(List.filled(10, 0));
        } else {
          final range = r.headers.value('range');
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range ?? 'bytes=0-')!;
          final a = int.parse(m[1]!);
          final b = m[2]!.isEmpty ? data.length - 1 : min(int.parse(m[2]!), data.length - 1);
          if (b > a) newRanges.add(a);
          res.statusCode = 206;
          res.headers.set('Content-Range', 'bytes $a-$b/${data.length}');
          res.contentLength = b - a + 1;
          res.add(Uint8List.sublistView(data, a, b + 1));
        }
        await res.close();
      });
    });
    tearDownAll(() => server.close(force: true));
    // The widget-test binding (initialised for other groups) installs a fake
    // HttpClient that answers 400; these tests talk to a real local server.
    HttpOverrides? saved;
    setUp(() {
      saved = HttpOverrides.current;
      HttpOverrides.global = null;
    });
    tearDown(() => HttpOverrides.global = saved);
    String u(String p) => 'http://127.0.0.1:${server.port}$p';

    /// A task whose first segment is half done, with those bytes on disk.
    DownloadTask halfDone(String dir, String url) {
      final segs = splitRanges(data.length, 2);
      segs[0].done = segs[0].length ~/ 2;
      final f = File('$dir/f.bin.ndl');
      final raf = f.openSync(mode: FileMode.write);
      raf.truncateSync(data.length);
      raf.setPositionSync(0);
      raf.writeFromSync(data, 0, segs[0].done);
      raf.closeSync();
      return DownloadTask(
          id: 'e',
          url: url,
          fileName: 'f.bin',
          saveDir: dir,
          totalBytes: data.length,
          downloadedBytes: segs[0].done,
          segments: segs,
          parts: 2,
          status: TaskStatus.queued);
    }

    test('403 marks the download "Link expired"; refresh keeps the parts and completes', () async {
      final dir = Directory.systemTemp.createTempSync('e2e').path;
      final m = DownloadManager();
      await m.init(dir, defaultSaveDir: dir);
      try {
        final t = halfDone(dir, u('/expired'));
        final kept = t.segments[0].done;
        m.tasks.add(t);
        for (var i = 0; i < 100 && t.status != TaskStatus.failed; i++) {
          await Future.delayed(const Duration(milliseconds: 50));
        }
        expect(t.status, TaskStatus.failed);
        expect(t.linkExpired, isTrue, reason: t.error);
        expect(t.segments[0].done, kept, reason: 'nothing lost');

        final p = await probeUrl(u('/fresh'));
        final c = evaluateRefresh(t, p);
        expect(c.verdict, RefreshVerdict.ok);
        newRanges.clear();
        expect(await m.refreshLink(t.id, u('/fresh'), check: c, keepParts: true), isTrue);
        for (var i = 0; i < 200 && t.status != TaskStatus.completed; i++) {
          await Future.delayed(const Duration(milliseconds: 50));
        }
        expect(t.status, TaskStatus.completed);
        expect(t.linkExpired, isFalse);
        expect(newRanges, isNot(contains(0)), reason: 'the first half was not downloaded again');
        expect(newRanges, contains(kept));
        expect(sha256.convert(File('$dir/f.bin').readAsBytesSync()), sha256.convert(data));
      } finally {
        await m.dispose();
      }
    });

    test('server answers with a web page / another size -> expired, parts kept', () async {
      for (final path in ['/html', '/other']) {
        final dir = Directory.systemTemp.createTempSync('swap').path;
        final t = halfDone(dir, u(path));
        final kept = t.segments[0].done;
        Object? err;
        try {
          await HttpDownloader(t, limiter: RateLimiter(), meter: SpeedMeter(), onProgress: () {}, maxRetries: 0).run();
        } catch (e) {
          err = e;
        }
        expect(err, isA<DownloadError>(), reason: path);
        expect(isExpiredFailure(err!), isTrue, reason: "$path $err");
        expect((err as DownloadError).retryable, isFalse);
        expect(t.segments[0].done, kept, reason: '$path: parts must survive');
      }
    });
  });

  // ---------------------------------------------------------------- widget bridge
  group('home widget bridge', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late List<Map<String, dynamic>> pushed;
    setUp(() {
      pushed = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('neondl/notify'), (c) async {
        if (c.method == 'widget') pushed.add(jsonDecode((c.arguments as Map)['json'] as String) as Map<String, dynamic>);
        return null;
      });
    });

    DownloadManager mgr(List<DownloadTask> ts) => DownloadManager()..tasks.addAll(ts);

    test('payload: count, speed, at most 3 items, labels, RTL', () {
      L10n.lang = AppLang.en;
      final m = mgr([
        for (var i = 0; i < 4; i++) task(id: 'a$i', name: 'f$i.zip', status: TaskStatus.downloading)..speed = mb,
        task(id: 'p', status: TaskStatus.paused),
      ])
        ..totalSpeed = 4 * mb;
      final p = HomeWidgetBridge.buildPayload(m);
      expect(p['active'], 4);
      expect(p['running'], isTrue);
      expect(p['resumable'], isTrue);
      expect((p['items'] as List).length, 3);
      expect(p['more'], 1);
      expect((p['items'] as List).first['pct'], 40);
      expect(p['speed'], contains('MB/s'));
      expect((p['labels'] as Map)['none'], 'No active downloads');
      expect(p['rtl'], isFalse);
      L10n.lang = AppLang.fa;
      expect(HomeWidgetBridge.buildPayload(m)['rtl'], isTrue);
    });

    test('empty state', () {
      L10n.lang = AppLang.en;
      final p = HomeWidgetBridge.buildPayload(mgr([task(status: TaskStatus.completed)]));
      expect(p['active'], 0);
      expect(p['running'], isFalse);
      expect(p['resumable'], isFalse);
      expect(p['items'], isEmpty);
    });

    test('throttled progress, immediate state changes', () async {
      var now = 1000000;
      final t = task(status: TaskStatus.downloading);
      final m = mgr([t]);
      final b = HomeWidgetBridge(m, now: () => now)..start();
      await Future<void>.delayed(Duration.zero);
      expect(pushed.length, 1);
      t.downloadedBytes += mb;
      now += 200;
      m.notify();
      await Future<void>.delayed(Duration.zero);
      expect(pushed.length, 1, reason: 'progress within 1 s is throttled');
      now += 900;
      t.downloadedBytes += mb;
      m.notify();
      await Future<void>.delayed(Duration.zero);
      expect(pushed.length, 2);
      now += 100;
      t.status = TaskStatus.paused;
      m.notify();
      await Future<void>.delayed(Duration.zero);
      expect(pushed.length, 3, reason: 'a status change is pushed at once');
      expect(pushed.last['running'], isFalse);
      expect(pushed.last['resumable'], isTrue);
      b.dispose();
    });

    test('widget / tile buttons reuse the notification Pause all / Resume all path', () {
      final kt = File('android/app/src/main/kotlin/com/neondl/neondl/NeonWidgetProvider.kt').readAsStringSync();
      final tile = File('android/app/src/main/kotlin/com/neondl/neondl/NeonTileService.kt').readAsStringSync();
      final app = File('android/app/src/main/kotlin/com/neondl/neondl/NeonApp.kt').readAsStringSync();
      expect(kt, contains('app.sendNotifAction(act, "all")'));
      expect(tile, contains('sendNotifAction(if (s.running) "pauseAll" else "resumeAll", "all")'));
      expect(app, contains('"widget" -> { WidgetState.save('));
      expect(File('lib/notifications.dart').readAsStringSync(), contains("case 'pauseAll':"));
    });
  });

  // ---------------------------------------------------------------- Android resources
  group('Android wiring', () {
    test('manifest: widget receiver, both tiles, tile long-press', () {
      final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(m, contains('android:name=".NeonWidgetProvider"'));
      expect(m, contains('@xml/neondl_widget_info'));
      expect(m, contains('android:name=".NeonTileService"'));
      expect(m, contains('android:name=".NeonAddTileService"'));
      expect(m, contains('android.permission.BIND_QUICK_SETTINGS_TILE'));
      expect(m, contains('QS_TILE_PREFERENCES'));
      final info = File('android/app/src/main/res/xml/neondl_widget_info.xml').readAsStringSync();
      expect(info, contains('horizontal|vertical'));
    });

    test('LTR and RTL widget layouts carry the same views', () {
      Set<String> ids(String f) => RegExp(r'@\+id/(\w+)').allMatches(File(f).readAsStringSync()).map((m) => m[1]!).toSet();
      final ltr = ids('android/app/src/main/res/layout/neondl_widget.xml');
      final rtl = ids('android/app/src/main/res/layout/neondl_widget_rtl.xml');
      expect(ltr, rtl);
      expect(ltr, containsAll(['root', 'w_pause', 'w_resume', 'w_add', 'w_empty', 'w_bar0', 'w_bar2', 'w_name1', 'w_pct2']));
      expect(File('android/app/src/main/res/layout/neondl_widget_rtl.xml').readAsStringSync(), contains('android:layoutDirection="rtl"'));
    });

    test('widget / tile strings in en, fa, ar, zh', () {
      Set<String> keys(String d) =>
          RegExp(r'<string name="(\w+)">').allMatches(File('android/app/src/main/res/$d/strings.xml').readAsStringSync()).map((m) => m[1]!).toSet();
      final en = keys('values');
      expect(en, containsAll(['widget_none', 'widget_pause_all', 'widget_resume_all', 'widget_add', 'tile_label', 'tile_add_label']));
      for (final d in ['values-fa', 'values-ar', 'values-zh']) {
        expect(keys(d), en, reason: d);
      }
    });

    test('failure notification carries "Refresh link" for expired links', () {
      final n = File('android/app/src/main/kotlin/com/neondl/neondl/Notifs.kt').readAsStringSync();
      expect(n, contains('openRefresh(ctx, id)'));
      expect(File('lib/notifications.dart').readAsStringSync(), contains("if (t.linkExpired) 'refresh': tr('تازه‌سازی لینک')"));
    });
  });

  // ---------------------------------------------------------------- UI
  group('Refresh link UI', () {
    setUp(() {
      final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final ch in ['neondl/notify', 'neondl/system', 'flutter_foreground_task/methods', 'plugins.flutter.io/path_provider', 'io.material.plugins/dynamic_color']) {
        ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
      }
      ms.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.getData') return {'text': 'https://fresh.example/f.zip?sig=new'};
        return null;
      });
    });
    tearDown(() {
      refreshProber = (url, t, proxy, {required headers, required cookies, required userAgent}) => probeUrl(url,
          proxy: proxy, headers: headers, cookies: cookies, userAgent: userAgent, authUser: t.authUser, authPass: t.authPass);
      addSheetProber = probeUrl;
    });

    Future<Services> pumpHome(WidgetTester tester, List<DownloadTask> tasks, {String lang = 'en'}) async {
      L10n.lang = langFromCode(lang);
      final s = Services.I;
      s.manager.store = Store(Directory.systemTemp.createTempSync('v180').path);
      // Closed download window: a refreshed task is queued, never started in the test.
      final now = DateTime.now();
      final start = (now.hour * 60 + now.minute + 120) % 1440;
      s.manager.settings = AppSettings(saveDir: '/tmp', language: lang, background: 'navy')
        ..window = TimeWindow(enabled: true, startMinute: start, endMinute: (start + 10) % 1440);
      s.manager.tasks
        ..clear()
        ..addAll(tasks);
      await tester.binding.setSurfaceSize(const Size(420, 900));
      await tester.pumpWidget(NeonDlApp(key: UniqueKey(), services: s, skipStartup: true));
      await tester.pump();
      return s;
    }

    testWidgets('expired item: label, refresh icon, sheet prefilled from clipboard, keep + resume', (tester) async {
      final t = task(dir: Directory.systemTemp.createTempSync('ui').path)..linkExpired = true;
      final s = await pumpHome(tester, [t]);
      expect(find.text('Link expired'), findsOneWidget);
      refreshProber = (url, t, proxy, {required headers, required cookies, required userAgent}) async => probe(url: url, etag: '"v1"');
      await tester.tap(find.byKey(ValueKey('refresh-${t.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-sheet')), findsOneWidget);
      expect(find.text('https://fresh.example/f.zip?sig=new'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('refresh-check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-verdict-ok')), findsOneWidget);
      expect(find.byKey(const ValueKey('refresh-keep')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('refresh-keep')));
      await tester.pumpAndSettle();
      expect(t.url, 'https://fresh.example/f.zip?sig=new');
      expect(t.downloadedBytes, 4 * mb);
      expect(t.linkExpired, isFalse);
      expect(s.manager.byId(t.id)!.segments.first.done, greaterThan(0));
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('size mismatch: warning and only "start over"', (tester) async {
      final t = task(status: TaskStatus.paused);
      final s = await pumpHome(tester, [t]);
      refreshProber = (url, t, proxy, {required headers, required cookies, required userAgent}) async => probe(url: url, total: 5 * mb);
      final ctx = tester.element(find.text('f.zip'));
      unawaited(showRefreshLinkSheet(ctx, s, t));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('refresh-check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-verdict-sizeMismatch')), findsOneWidget);
      expect(find.byKey(const ValueKey('refresh-keep')), findsNothing);
      expect(find.byKey(const ValueKey('refresh-startover')), findsOneWidget);
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('FTP: "not supported for this type"', (tester) async {
      final t = task(kind: TaskKind.ftp, status: TaskStatus.paused);
      final s = await pumpHome(tester, [t]);
      unawaited(showRefreshLinkSheet(tester.element(find.text('f.zip')), s, t));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-unsupported')), findsOneWidget);
      expect(find.byKey(const ValueKey('refresh-url')), findsNothing);
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('details sheet + long-press menu offer Refresh link only for unfinished', (tester) async {
      final t = task(status: TaskStatus.paused);
      final done = task(id: 'd', name: 'done.zip', status: TaskStatus.completed);
      final s = await pumpHome(tester, [t, done]);
      unawaited(showTaskSheet(tester.element(find.text('f.zip')), s, t));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sheet-refresh-link')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const ValueKey('sheet-refresh-link')))).pop();
      await tester.pumpAndSettle();
      unawaited(showTaskSheet(tester.element(find.text('done.zip')), s, done));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sheet-refresh-link')), findsNothing);
      Navigator.of(tester.element(find.byKey(const ValueKey('sheet-open')))).pop();
      await tester.pumpAndSettle();

      await tester.longPress(find.text('f.zip'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ctx-select')), findsOneWidget);
      expect(find.byKey(const ValueKey('ctx-refresh')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ctx-refresh')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-sheet')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const ValueKey('refresh-sheet')))).pop();
      await tester.pumpAndSettle();

      await tester.longPress(find.text('done.zip'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ctx-refresh')), findsNothing);
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('add sheet auto-match: use the link for the existing download', (tester) async {
      final t = task(status: TaskStatus.failed)..linkExpired = true;
      final s = await pumpHome(tester, [t]);
      addSheetProber = (url, {proxy, headers = const {}, cookies = '', userAgent = ''}) async => probe(url: url);
      unawaited(showAddSheet(tester.element(find.text('f.zip')), s, url: 'https://mirror.example/f.zip'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800)); // probe debounce
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-match')), findsOneWidget);
      expect(find.textContaining('Use as new link for the existing download'), findsOneWidget);
      expect(find.byKey(const ValueKey('refresh-match-new')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('refresh-match-use')));
      await tester.pumpAndSettle();
      expect(s.manager.tasks.length, 1, reason: 'no second download');
      expect(t.url, 'https://mirror.example/f.zip');
      expect(t.downloadedBytes, 4 * mb);
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('add sheet auto-match: "Add as new download" hides the offer', (tester) async {
      final t = task(status: TaskStatus.paused);
      final s = await pumpHome(tester, [t]);
      addSheetProber = (url, {proxy, headers = const {}, cookies = '', userAgent = ''}) async => probe(url: url);
      unawaited(showAddSheet(tester.element(find.text('f.zip')), s, url: 'https://mirror.example/f.zip'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800)); // probe debounce
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('refresh-match-new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-match')), findsNothing);
      expect(t.url, contains('old.example'));
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('Persian RTL: refresh sheet has no overflow at 320 dp', (tester) async {
      final t = task(status: TaskStatus.paused);
      final s = await pumpHome(tester, [t], lang: 'fa');
      await tester.binding.setSurfaceSize(const Size(320, 800));
      await tester.pump();
      refreshProber = (url, t, proxy, {required headers, required cookies, required userAgent}) async => probe(url: url, etag: '"v9"');
      unawaited(showRefreshLinkSheet(tester.element(find.text('f.zip')), s, t));
      await tester.pumpAndSettle();
      expect(find.text('تازه‌سازی لینک'), findsWidgets);
      expect(Directionality.of(tester.element(find.byKey(const ValueKey('refresh-sheet')))), TextDirection.rtl);
      await tester.tap(find.byKey(const ValueKey('refresh-check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-verdict-validatorsChanged')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.binding.setSurfaceSize(null);
    });
  });
}
