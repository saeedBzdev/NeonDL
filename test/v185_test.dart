// v1.8.5: update check, backup & restore, HLS quality selection.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/backup.dart';
import 'package:neondl/core/hls.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/net.dart';
import 'package:neondl/core/update_check.dart';
import 'package:neondl/core/version.dart';

void main() {
  group('version comparison', () {
    test('parses tags with v prefix, build and suffix', () {
      expect(parseVersion('v1.8.5'), [1, 8, 5]);
      expect(parseVersion('1.8.5+11'), [1, 8, 5]);
      expect(parseVersion('1.9'), [1, 9]);
      expect(parseVersion('v2.0.0-beta'), [2, 0, 0]);
      expect(parseVersion(''), isNull);
      expect(parseVersion('abc'), isNull);
      expect(parseVersion('v'), isNull);
    });

    test('compares numerically, missing parts are zero', () {
      expect(compareVersions('1.9.0', '1.8.5'), 1);
      expect(compareVersions('1.8.5', '1.9.0'), -1);
      expect(compareVersions('1.8', '1.8.0'), 0);
      expect(compareVersions('v1.8.5', '1.8.5'), 0);
      expect(compareVersions('1.10.0', '1.9.9'), 1); // not lexicographic
      expect(compareVersions('2.0', '1.99.99'), 1);
      expect(compareVersions('junk', '1.0.0'), 0); // never claims an update
    });

    test('isNewerVersion against the shipped version', () {
      expect(kAppVersion, '2.0.0');
      expect(isNewerVersion('v2.0.0', kAppVersion), isFalse);
      expect(isNewerVersion('v1.9.9', kAppVersion), isFalse);
      expect(isNewerVersion('v2.0.2', kAppVersion), isTrue);
      expect(isNewerVersion('v2.1.0', kAppVersion), isTrue);
      expect(isNewerVersion('v1.8.5', kAppVersion), isFalse);
      expect(displayVersion('v1.9.0'), '1.9.0');
    });

    test('release JSON: tag extracted, draft/prerelease/junk rejected', () {
      final ok = updateFromReleaseJson({'tag_name': 'v1.9.0', 'name': 'NeonDL 1.9.0'});
      expect(ok?.tag, 'v1.9.0');
      expect(ok?.version, '1.9.0');
      expect(updateFromReleaseJson({'tag_name': 'v1.9.0', 'draft': true}), isNull);
      expect(updateFromReleaseJson({'tag_name': 'v1.9.0', 'prerelease': true}), isNull);
      expect(updateFromReleaseJson({'name': 'no tag'}), isNull);
      expect(updateFromReleaseJson({'tag_name': 'nightly'}), isNull);
      expect(updateFromReleaseJson('nope'), isNull);
      expect(updateFromReleaseJson(null), isNull);
    });

    test('automatic check throttle: once a day', () {
      final now = DateTime(2026, 12, 12, 12);
      expect(updateCheckDue(0, now), isTrue);
      expect(updateCheckDue(now.millisecondsSinceEpoch, now), isFalse);
      expect(updateCheckDue(now.subtract(const Duration(hours: 23)).millisecondsSinceEpoch, now), isFalse);
      expect(updateCheckDue(now.subtract(const Duration(hours: 25)).millisecondsSinceEpoch, now), isTrue);
      // clock moved backwards: check rather than wait forever
      expect(updateCheckDue(now.add(const Duration(days: 2)).millisecondsSinceEpoch, now), isTrue);
    });

    test('current version prefers the installed package', () {
      expect(currentVersionOf(('1.8.0', 10)), '1.8.0');
      expect(currentVersionOf(null), kAppVersion);
      expect(currentVersionOf(('', 0)), kAppVersion);
    });

    test('download goes to the Neon Team channel', () {
      expect(kUpdateChannelUrl, 'https://t.me/neonappsupdate');
    });
  });

  group('backup & restore', () {
    DownloadTask task(String id, String url, String name, {TaskStatus status = TaskStatus.paused}) =>
        DownloadTask(id: id, url: url, fileName: name, saveDir: '/dl', status: status);

    test('round-trip: tasks, settings and history survive', () {
      final t = task('a1', 'https://x.example/f.zip', 'f.zip')
        ..hlsVariantUrl = 'https://cdn.example/hd.m3u8'
        ..hlsQuality = '1920x1080 · 5.0 Mbps';
      final text = encodeBackup(
        tasks: [t],
        settings: AppSettings(language: 'fa', defaultThreads: 12, lastUpdateCheckMs: 123),
        history: [
          HistoryEntry(
              name: 'f.zip',
              url: 'https://x.example/f.zip',
              bytes: 10,
              startedAt: DateTime(2026, 1, 1),
              endedAt: DateTime(2026, 1, 1, 0, 1),
              activeMs: 1000,
              peakSpeed: 5,
              success: true),
        ],
        exportedAt: DateTime(2026, 12, 12),
      );
      final back = decodeBackup(text);
      expect(back.tasks.single.id, 'a1');
      expect(back.tasks.single.hlsVariantUrl, 'https://cdn.example/hd.m3u8');
      expect(back.tasks.single.hlsQuality, '1920x1080 · 5.0 Mbps');
      expect(back.settings.language, 'fa');
      expect(back.settings.defaultThreads, 12);
      expect(back.history.single.name, 'f.zip');
      expect(back.appVersion, kAppVersion);
      expect(back.exportedAt, DateTime(2026, 12, 12));
    });

    test('invalid files are rejected, nothing half-parsed', () {
      expect(() => decodeBackup('not json'), throwsFormatException);
      expect(() => decodeBackup('[]'), throwsFormatException);
      expect(() => decodeBackup('{"app":"other","format":1,"settings":{},"tasks":[]}'), throwsFormatException);
      expect(() => decodeBackup('{"app":"neondl-backup","format":99,"settings":{},"tasks":[]}'),
          throwsA(predicate((e) => e is FormatException && e.message == 'format-too-new')));
      expect(() => decodeBackup('{"app":"neondl-backup","format":1,"tasks":[]}'), throwsFormatException);
      expect(() => decodeBackup('{"app":"neondl-backup","format":1,"settings":{}}'), throwsFormatException);
    });

    test('broken entries are skipped, good ones kept', () {
      final text = jsonEncode({
        'app': 'neondl-backup',
        'format': 1,
        'settings': AppSettings().toJson(),
        'tasks': [
          task('ok', 'https://x.example/a.bin', 'a.bin').toJson(),
          {'id': '', 'url': '', 'fileName': ''},
          'garbage',
          {'id': 'x'}, // missing required fields -> fromJson throws -> skipped
        ],
        'history': ['garbage'],
      });
      final back = decodeBackup(text);
      expect(back.tasks.map((t) => t.id), ['ok']);
      expect(back.history, isEmpty);
    });

    test('merge skips same id and same url+name, adds the rest paused', () {
      final existing = [task('a', 'https://x.example/a.bin', 'a.bin')];
      final imported = [
        task('a', 'https://y.example/other.bin', 'other.bin'), // same id
        task('b', 'https://x.example/a.bin', 'a.bin'), // same url+name
        task('c', 'https://x.example/c.bin', 'c.bin', status: TaskStatus.downloading),
      ];
      final r = mergeBackupTasks(existing, imported);
      expect(r.added, 1);
      expect(r.tasks.map((t) => t.id), ['a', 'c']);
      expect(r.tasks.last.status, TaskStatus.paused); // was downloading on old phone
    });

    test('restoredTask pauses active/queued, keeps finished', () {
      for (final st in [TaskStatus.downloading, TaskStatus.queued, TaskStatus.merging, TaskStatus.waiting]) {
        expect(restoredTask(task('x', 'u', 'n', status: st)).status, TaskStatus.paused, reason: '$st');
      }
      expect(restoredTask(task('x', 'u', 'n', status: TaskStatus.completed)).status, TaskStatus.completed);
      expect(restoredTask(task('x', 'u', 'n', status: TaskStatus.failed)).status, TaskStatus.failed);
    });

    test('backup file name', () {
      expect(backupFileName(DateTime(2026, 12, 12, 17, 30)), 'NeonDL-backup-20261212-1730.json');
      expect(backupFileName(DateTime(2027, 1, 2, 3, 4)), 'NeonDL-backup-20270102-0304.json');
    });
  });

  group('HLS quality selection', () {
    final base = Uri.parse('https://cdn.example.com/vod/master.m3u8');
    const master = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="en",DEFAULT=YES,URI="audio/en.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
hd/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
hd2/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=3840x2160,AUDIO="aud"
uhd/index.m3u8
''';

    test('sortedVariants: best first, duplicates collapsed', () {
      final p = parsePlaylist(master, base);
      final v = sortedVariants(p.variants);
      expect(v.map((x) => x.bandwidth), [9000000, 5000000, 800000]);
      // preselection stays the best *muxed* variant, not the 4K separate-audio one
      expect(pickBestVariant(p.variants, p.audioGroups).bandwidth, 5000000);
    });

    test('labels and separate-audio marking', () {
      final p = parsePlaylist(master, base);
      final hd = p.variants.firstWhere((x) => x.bandwidth == 5000000);
      final uhd = p.variants.firstWhere((x) => x.bandwidth == 9000000);
      expect(variantLabel(hd), '1920x1080 · 5.0 Mbps');
      expect(variantLabel(HlsVariant(base, 800000, null, null, null)), '0.8 Mbps');
      expect(variantNeedsSeparateAudio(uhd, p.audioGroups), isTrue);
      expect(variantNeedsSeparateAudio(hd, p.audioGroups), isFalse);
    });

    test('picked variant survives task JSON round-trip (resume)', () {
      final t = DownloadTask(
        id: 'h1',
        url: 'https://cdn.example.com/vod/master.m3u8',
        fileName: 'movie.ts',
        saveDir: '/dl',
        kind: TaskKind.hls,
        hlsVariantUrl: 'https://cdn.example.com/vod/low/index.m3u8',
        hlsQuality: '640x360 · 0.8 Mbps',
        hlsSeparateAudio: true,
      );
      final back = DownloadTask.fromJson(t.toJson());
      expect(back.hlsVariantUrl, t.hlsVariantUrl);
      expect(back.hlsQuality, '640x360 · 0.8 Mbps');
      expect(back.hlsSeparateAudio, isTrue);
      // legacy tasks without the fields still load, automatic quality
      final legacy = DownloadTask.fromJson({'id': 'x', 'url': 'u', 'fileName': 'n', 'saveDir': '/dl'});
      expect(legacy.hlsVariantUrl, isNull);
      expect(legacy.hlsQuality, '');
    });
  });

  group('update check over HTTP (gzip regression)', () {
    late HttpServer server;
    late List<String?> seenEncodings;
    var forceGzip = false;
    var status = 200;
    const release = {'tag_name': 'v9.9.9', 'name': 'NeonDL v9.9.9', 'draft': false, 'prerelease': false};

    setUp(() async {
      seenEncodings = [];
      forceGzip = false;
      status = 200;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final ae = req.headers.value(HttpHeaders.acceptEncodingHeader);
        seenEncodings.add(ae);
        final body = utf8.encode(jsonEncode(status == 200 ? release : {'message': 'API rate limit exceeded'}));
        req.response.statusCode = status;
        req.response.headers.contentType = ContentType.json;
        // Like GitHub: gzip whenever the client accepts it (or always when forced).
        if (forceGzip || (ae ?? '').contains('gzip')) {
          req.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
          req.response.add(gzip.encode(body));
        } else {
          req.response.add(body);
        }
        await req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    Uri api() => Uri.parse('http://127.0.0.1:${server.port}/repos/x/releases/latest');

    test('requests an uncompressed body and parses the release', () async {
      final info = await fetchLatestRelease(api: api());
      expect(seenEncodings.single, 'identity');
      expect(info?.tag, 'v9.9.9');
      expect(isNewerVersion(info!.tag, '1.8.5'), isTrue);
    });

    test('still decodes a gzip body when the server ignores identity', () async {
      forceGzip = true;
      final info = await fetchLatestRelease(api: api());
      expect(info?.version, '9.9.9');
    });

    test('HTTP errors (e.g. 403 rate limit) throw HttpException', () async {
      status = 403;
      await expectLater(fetchLatestRelease(api: api()), throwsA(isA<HttpException>()));
    });

    test('buildClient alone gets gzip it cannot utf8-decode (the 1.8.5 bug)', () async {
      final c = buildClient();
      try {
        final req = await c.getUrl(api());
        final res = await req.close();
        expect(res.headers.value(HttpHeaders.contentEncodingHeader), 'gzip');
        // readBodyText copes with it.
        expect(jsonDecode(await readBodyText(res))['tag_name'], 'v9.9.9');
      } finally {
        c.close(force: true);
      }
    });
  });
}
