// Sandbox sanity check of the real download engine (no Flutter).
//   dart run tool/engine_check.dart start  <stateDir> <url> [threads]   (kill it with SIGKILL mid-way)
//   dart run tool/engine_check.dart resume <stateDir>
//   dart run tool/engine_check.dart once   <stateDir> <url> [threads] [proxyUrl]
import 'dart:async';
import 'dart:io';

import 'package:neondl/core/manager.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/segments.dart';

Future<void> main(List<String> a) async {
  final mode = a[0], dir = a[1];
  final m = DownloadManager();
  await m.init('$dir/state', defaultSaveDir: '$dir/dl');
  m.settings.autoChecksum = true;
  m.settings.maxRetries = 3;
  if (mode == 'start' || mode == 'once') {
    final proxy = a.length > 4 ? ProxyConfig.parse(a[4]) : null;
    m.add(DownloadTask(
        id: m.newId(),
        url: a[2],
        fileName: fileNameFromUrl(a[2]),
        saveDir: '$dir/dl',
        threads: a.length > 3 ? int.parse(a[3]) : 8,
        proxy: proxy,
        kind: a[2].contains('.m3u8') ? TaskKind.hls : TaskKind.http));
  } else {
    final t = m.tasks.first;
    stdout.writeln('RESUME: status=${t.status.name} durable=${t.downloadedBytes}/${t.totalBytes} '
        'segments=${t.segments.length} missing=${missingRanges(t.segments).length} ranges');
  }
  final sw = Stopwatch()..start();
  final done = Completer<void>();
  Timer.periodic(const Duration(seconds: 1), (timer) {
    final t = m.tasks.first;
    stdout.writeln('${sw.elapsed.inSeconds}s ${t.status.name} ${t.downloadedBytes}/${t.totalBytes} '
        '${(t.speed / 1024 / 1024).toStringAsFixed(2)} MB/s segs=${t.segments.length} hls=${t.hlsDone}/${t.hlsTotal} ${t.error ?? ''}');
    if (t.status == TaskStatus.completed || t.status == TaskStatus.failed) {
      timer.cancel();
      stdout.writeln('RESULT ${t.status.name} file=${t.filePath} size=${File(t.filePath).existsSync() ? File(t.filePath).lengthSync() : -1} '
          '${t.hashAlgo}=${t.hashResult} activeMs=${t.activeMs} peak=${t.peakSpeed} err=${t.error}');
      done.complete();
    }
  });
  await done.future;
  await m.dispose();
  exit(0);
}
