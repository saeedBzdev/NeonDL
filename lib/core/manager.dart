// Download manager: queue, concurrency, scheduling, persistence, stats.
// Pure Dart (no Flutter imports) so it can be exercised from plain tests.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as pth;

import 'analytics.dart';
import 'aria2.dart';
import 'backup.dart';
import 'checksum.dart';
import 'dup.dart';
import 'engine.dart';
import 'ftp.dart';
import 'hls.dart';
import 'models.dart';
import 'net.dart';
import 'refresh.dart';
import 'scheduler.dart';
import 'sanitize.dart';
import 'segments.dart';
import 'secrets.dart';
import 'store.dart';
import 'torrent.dart';

class Notifier {
  final _ls = <void Function()>[];
  void addListener(void Function() l) => _ls.add(l);
  void removeListener(void Function() l) => _ls.remove(l);
  void notify() {
    for (final l in List.of(_ls)) {
      l();
    }
  }
}

class ManagerEvent {
  final String kind; // completed | failed | added | info
  final String message;
  final DownloadTask? task;
  ManagerEvent(this.kind, this.message, [this.task]);
}

class _Run {
  final Object runner; // HttpDownloader | HlsDownloader | TorrentRunner | FtpDownloader
  final SpeedMeter meter;
  final int startedMs;
  _Run(this.runner, this.meter, this.startedMs);
  void stop() {
    final r = runner;
    if (r is HttpDownloader) r.stop();
    if (r is HlsDownloader) r.stop();
    if (r is TorrentRunner) r.stop();
    if (r is FtpDownloader) r.stop();
  }
}

class DownloadManager extends Notifier {
  late Store store;
  AppSettings settings = AppSettings();
  final List<DownloadTask> tasks = [];
  final List<HistoryEntry> history = [];
  final RateLimiter limiter = RateLimiter();
  final SpeedMeter totalMeter = SpeedMeter();
  final Map<String, _Run> _runs = {};
  final Set<String> _paused = {}; // user stop requests in flight
  final _events = StreamController<ManagerEvent>.broadcast();
  Timer? _tick;
  bool _dirty = false;
  int _lastSave = 0;
  bool initialized = false;
  int totalSpeed = 0;

  /// Hook for the platform layer (foreground service / notification).
  void Function(int active, int pending, String summary)? onActivity;

  /// Hook for the platform layer (media scanner etc.).
  void Function(String path)? onFileReady;

  /// Platform network-type probe, set by the Flutter layer (MethodChannel
  /// `neondl/system` -> `networkType`). Returns 'wifi' | 'mobile' |
  /// 'ethernet' | 'vpn' | 'other' | 'none', or null when unknown. When the
  /// hook is unset (plain `dart test`) the network is treated as allowed.
  Future<String?> Function()? networkType;

  /// True when downloads are currently blocked by the network-mode setting.
  bool get networkBlocked => settings.networkMode != NetworkMode.any && !_networkOk;

  bool _networkOk = true;
  DateTime _lastNetCheck = DateTime.fromMillisecondsSinceEpoch(0);
  bool _netChecking = false;

  bool _networkAllows(String? type) => switch (settings.networkMode) {
        NetworkMode.any => true,
        // Unknown type: allow (fail open) so a detection hiccup never
        // strands the queue; the next check retries.
        // Ethernet is unmetered like Wi-Fi, so "Wi-Fi only" allows it.
        NetworkMode.wifiOnly => type == null || type == 'wifi' || type == 'ethernet',
        NetworkMode.mobileOnly => type == null || type == 'mobile',
      };

  /// Refreshes the cached network verdict when it is stale. Fire-and-forget
  /// from the 1 s tick; the next tick picks up the new value.
  Future<void> _refreshNetwork() async {
    if (settings.networkMode == NetworkMode.any) {
      _networkOk = true;
      return;
    }
    final fn = networkType;
    if (fn == null || _netChecking) return;
    if (DateTime.now().difference(_lastNetCheck) < const Duration(seconds: 10)) return;
    _netChecking = true;
    try {
      final t = await fn().timeout(const Duration(seconds: 5));
      final ok = _networkAllows(t);
      if (ok != _networkOk) {
        _networkOk = ok;
        notify();
      }
    } catch (_) {
      // Detection failed: keep the previous verdict.
    } finally {
      _netChecking = false;
      _lastNetCheck = DateTime.now();
    }
  }

  Stream<ManagerEvent> get events => _events.stream;

  Future<void> init(String dataDir, {String defaultSaveDir = ''}) async {
    store = Store(dataDir);
    settings = await store.loadSettings();
    // v2.0: decrypt the Keystore-protected proxy password back into memory.
    if (settings.proxy.pass.startsWith('enc:v1:')) {
      settings.proxy = ProxyConfig(
          type: settings.proxy.type,
          host: settings.proxy.host,
          port: settings.proxy.port,
          user: settings.proxy.user,
          pass: await unprotectSecret(settings.proxy.pass));
    }
    if (settings.saveDir.isEmpty) settings.saveDir = defaultSaveDir;
    tasks
      ..clear()
      ..addAll(await store.loadTasks());
    history
      ..clear()
      ..addAll(await store.loadHistory());
    for (final t in tasks) {
      // interrupted by a kill/reboot: resume automatically
      if (t.status == TaskStatus.downloading || t.status == TaskStatus.merging || t.status == TaskStatus.verifying) {
        t.status = TaskStatus.queued;
      }
      if ((t.kind == TaskKind.http || t.kind == TaskKind.ftp) && t.resumable && t.segments.isNotEmpty) {
        t.downloadedBytes = doneBytes(t.segments);
      }
    }
    limiter.bytesPerSec = settings.speedLimitKBs * 1024;
    configureDoh(settings.dohMode, settings.dohUrl);
    initialized = true;
    // Know the network verdict before the first tick starts any queued task
    // (otherwise a Wi-Fi-only queue could briefly run on mobile data).
    await _refreshNetwork();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    _onTick();
    notify();
  }

  Future<void> dispose() async {
    _tick?.cancel();
    for (final r in _runs.values) {
      r.stop();
    }
    await save();
  }

  DownloadTask? byId(String id) {
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  String newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 20).toRadixString(36)}';

  // ---------------------------------------------------------------- settings
  Future<void> updateSettings(AppSettings s) async {
    final modeChanged = s.networkMode != settings.networkMode;
    settings = s;
    limiter.bytesPerSec = s.speedLimitKBs * 1024;
    configureDoh(s.dohMode, s.dohUrl);
    if (modeChanged) {
      _lastNetCheck = DateTime.fromMillisecondsSinceEpoch(0); // re-check now
      await _refreshNetwork();
    }
    // Apply first (instant UI: language/theme), then persist.
    _onTick();
    notify();
    // v2.0: persist the proxy password Keystore-encrypted; the in-memory copy
    // keeps the plain value so the UI keeps working.
    final stored = s;
    if (s.proxy.pass.isNotEmpty && !s.proxy.pass.startsWith('enc:v1:')) {
      final enc = await protectSecret(s.proxy.pass);
      stored.proxy = ProxyConfig(type: s.proxy.type, host: s.proxy.host, port: s.proxy.port, user: s.proxy.user, pass: enc);
    }
    await store.saveSettings(stored);
  }

  // ---------------------------------------------------------------- duplicates
  /// True if a file with this name exists in [dir] or another task targets it.
  bool isDuplicate(String dir, String name, {String? exceptId}) =>
      File('$dir/$name').existsSync() || tasks.any((t) => t.id != exceptId && t.saveDir == dir && t.fileName == name);

  String uniqueFileName(String dir, String name) => uniqueName(name, (c) => isDuplicate(dir, c));

  // ---------------------------------------------------------------- commands
  /// Adds a task. [startNow] starts it immediately (ignores the concurrency
  /// limit); otherwise it waits in the queue.
  DownloadTask add(DownloadTask t, {bool startNow = true, bool replaceExisting = false}) {
    if (replaceExisting) {
      final f = File(t.filePath);
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
      for (final o in tasks.where((o) => o.saveDir == t.saveDir && o.fileName == t.fileName).toList()) {
        remove(o.id, deleteFile: false);
      }
    }
    if (t.scheduledAt != null && t.scheduledAt!.isAfter(DateTime.now())) {
      t.status = TaskStatus.scheduled;
    } else {
      t.status = TaskStatus.queued;
    }
    tasks.insert(0, t);
    _events.add(ManagerEvent('added', t.fileName, t));
    if (startNow && t.status == TaskStatus.queued && inWindow(settings.window, DateTime.now()) && _networkOk) {
      _start(t);
    }
    _markDirty();
    _onTick();
    notify();
    return t;
  }

  /// Convenience: add plain URLs with default settings (remote server, clipboard, extractor).
  /// Accepts http(s), ftp and magnet links. `user:pass@` in a URL is moved
  /// into the task's auth fields (Basic auth for http(s), login for ftp).
  Future<int> addUrls(List<String> urls, {bool startNow = false, Map<String, String> headers = const {}, String cookies = ''}) async {
    var n = 0;
    for (final u in urls) {
      final url = u.trim();
      if (url.isEmpty) continue;
      if (url.startsWith('magnet:')) {
        final m = parseMagnet(url);
        if (m == null) continue;
        add(
            DownloadTask(
                id: newId(),
                url: url,
                magnet: url,
                kind: TaskKind.torrent,
                fileName: m.safeName,
                saveDir: settings.saveDir,
                threads: settings.defaultThreads),
            startNow: startNow);
        n++;
        continue;
      }
      final uri = Uri.tryParse(url);
      if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https' || uri.scheme == 'ftp')) continue;
      final auth = splitAuth(uri);
      final cleanUrl = auth.uri.toString();
      var name = fileNameFromUrl(cleanUrl);
      final isFtp = uri.scheme == 'ftp';
      final hls = !isFtp && name.toLowerCase().endsWith('.m3u8');
      if (hls) name = '${name.substring(0, name.length - 5)}.ts';
      name = uniqueFileName(settings.saveDir, name);
      add(
          DownloadTask(
              id: newId(),
              url: cleanUrl,
              fileName: name,
              saveDir: settings.saveDir,
              threads: settings.defaultThreads,
              smart: settings.smartParts,
              kind: isFtp ? TaskKind.ftp : (hls ? TaskKind.hls : TaskKind.http),
              headers: Map.of(headers),
              cookies: cookies,
              userAgent: settings.userAgent,
              authUser: auth.user,
              authPass: auth.pass),
          startNow: startNow);
      n++;
    }
    return n;
  }

  void pause(String id) {
    final t = byId(id);
    if (t == null) return;
    final r = _runs[id];
    if (r != null) {
      _paused.add(id);
      r.stop();
    }
    t.status = TaskStatus.paused;
    t.speed = 0;
    _markDirty();
    notify();
  }

  void resume(String id, {bool now = true}) {
    final t = byId(id);
    if (t == null || _runs.containsKey(id) || t.status == TaskStatus.completed) return;
    t.error = null;
    t.linkExpired = false;
    t.status = TaskStatus.queued;
    if (now && inWindow(settings.window, DateTime.now()) && _networkOk) _start(t);
    _markDirty();
    notify();
  }

  void retry(String id) {
    final t = byId(id);
    if (t == null) return;
    t.retries = 0;
    t.linkExpired = false;
    if (t.status == TaskStatus.completed) {
      // re-download from scratch
      t.segments = [];
      t.parts = 0; // decided again (smart table / current count)
      t.totalBytes = -1;
      t.downloadedBytes = 0;
      t.hashResult = null;
      t.hashOk = null;
    }
    resume(id);
  }

  Future<void> remove(String id, {bool deleteFile = false}) async {
    final t = byId(id);
    if (t == null) return;
    final r = _runs.remove(id);
    if (r != null) {
      _paused.add(id);
      r.stop();
      await Future.delayed(const Duration(milliseconds: 300));
    }
    tasks.remove(t);
    // partial data is always removed; the finished file only on request
    for (final p in ['${t.filePath}.ndl', '${t.filePath}.merge']) {
      try {
        if (File(p).existsSync()) File(p).deleteSync();
      } catch (_) {}
    }
    try {
      final d = Directory('${t.filePath}.hls');
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (_) {}
    if (deleteFile) {
      try {
        if (t.kind == TaskKind.torrent) {
          final d = Directory('${t.saveDir}/${t.fileName}');
          if (d.existsSync()) d.deleteSync(recursive: true);
        }
        if (File(t.filePath).existsSync()) File(t.filePath).deleteSync();
      } catch (_) {}
    }
    _markDirty();
    notify();
  }

  void pauseAll() {
    for (final t in tasks.where((t) => t.isActive || t.status == TaskStatus.queued || t.status == TaskStatus.waiting).toList()) {
      pause(t.id);
    }
  }

  void resumeAll() {
    for (final t in tasks.where((t) => t.status == TaskStatus.paused || t.status == TaskStatus.failed).toList()) {
      resume(t.id, now: false);
    }
    _onTick();
  }

  // ---------------------------------------------------------------- refresh link (v1.8)
  /// Gives the unfinished HTTP(S) download [id] a new URL.
  ///
  /// [keepParts] (only valid when [check].canKeep): keeps the segments and the
  /// partial file, adopts the new link's ETag / Last-Modified (so If-Range
  /// doesn't restart the file) and resumes from where it stopped.
  /// Otherwise ("start over with new link") the partial data is dropped and
  /// the download starts from zero with the new URL.
  /// [headers] / [cookies] / [userAgent] replace the task's values only when
  /// given (null = keep). A running download is stopped first.
  /// Returns false when the task can't take a new link.
  Future<bool> refreshLink(String id, String newUrl,
      {required RefreshCheck check,
      required bool keepParts,
      Map<String, String>? headers,
      String? cookies,
      String? userAgent,
      bool resumeNow = true}) async {
    final t = byId(id);
    if (t == null || !refreshSupported(t)) return false;
    if (keepParts && !check.canKeep) return false;
    if (!keepParts && !check.canStartOver) return false;
    final uri = Uri.tryParse(newUrl.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return false;
    // Stop a running download and wait until its writers closed the file.
    if (_runs.containsKey(id)) {
      pause(id);
      for (var i = 0; i < 100 && _runs.containsKey(id); i++) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      if (_runs.containsKey(id)) return false;
    }
    final auth = splitAuth(uri);
    t.url = auth.uri.toString();
    if (auth.user.isNotEmpty) {
      t.authUser = auth.user;
      t.authPass = auth.pass;
    }
    if (headers != null) t.headers = Map.of(headers);
    if (cookies != null) t.cookies = cookies;
    if (userAgent != null) t.userAgent = userAgent;
    final p = check.probe;
    if (keepParts) {
      // Same file, new address: the segments and the .ndl part file stay.
      t.etag = p?.etag;
      t.lastModified = p?.lastModified;
      if (t.segments.isNotEmpty) t.downloadedBytes = doneBytes(t.segments);
    } else {
      for (final f in ['${t.filePath}.ndl', '${t.filePath}.merge']) {
        try {
          if (File(f).existsSync()) File(f).deleteSync();
        } catch (_) {}
      }
      // Start over: the engine probes the new link and splits it again.
      t.segments = [];
      t.parts = 0;
      t.downloadedBytes = 0;
      t.totalBytes = -1;
      t.resumable = true;
      t.etag = null;
      t.lastModified = null;
    }
    t.linkExpired = false;
    t.error = null;
    t.retries = 0;
    t.scheduledAt = null;
    t.status = TaskStatus.paused;
    _markDirty();
    _events.add(ManagerEvent('refreshed', t.fileName, t));
    if (resumeNow) {
      resume(id);
    } else {
      notify();
    }
    unawaited(save());
    return true;
  }

  Future<void> clearHistory() async {
    history.clear();
    await store.saveHistory(history);
    notify();
  }

  // ---------------------------------------------------------------- backup (v1.8.5)
  /// Applies a validated backup. [replace] swaps the whole task list and
  /// history for the backup's; otherwise imported tasks merge in (same id
  /// or same URL+name are skipped) and history entries append. Settings are
  /// always taken from the backup, except the save folder: a folder from
  /// another phone may not exist here, so the current one is kept when the
  /// backup's is empty or unwritable-looking (not an absolute path).
  /// Running downloads are paused first. Returns how many tasks were added
  /// (merge) or restored (replace). Nothing here runs on an invalid file —
  /// decodeBackup() validates before this is called.
  Future<int> applyBackup(BackupData data, {required bool replace}) async {
    pauseAll();
    // Let stopped runners release their files before the list changes.
    for (var i = 0; i < 40 && _runs.isNotEmpty; i++) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    final int count;
    if (replace) {
      tasks
        ..clear()
        ..addAll(data.tasks.map(restoredTask));
      history
        ..clear()
        ..addAll(data.history);
      count = tasks.length;
    } else {
      final merged = mergeBackupTasks(tasks, data.tasks);
      tasks
        ..clear()
        ..addAll(merged.tasks);
      final seen = {for (final h in history) '${h.url}|${h.endedAt}'};
      history.addAll(data.history.where((h) => seen.add('${h.url}|${h.endedAt}')));
      count = merged.added;
    }
    final st = data.settings;
    // A backup from another device/OS (Android path on Windows or the other way
    // round) keeps this device's folder.
    if (st.saveDir.isEmpty || !pth.isAbsolute(st.saveDir) || (Platform.isWindows && st.saveDir.startsWith('/'))) {
      st.saveDir = settings.saveDir;
    }
    // The update-check throttle is device-local state, not user data.
    st.lastUpdateCheckMs = settings.lastUpdateCheckMs;
    // The floating window depends on a per-device permission.
    st.overlay = settings.overlay;
    await updateSettings(st);
    await store.saveTasks(tasks);
    await store.saveHistory(history);
    _dirty = false;
    notify();
    return count;
  }

  // ---------------------------------------------------------------- engine
  Future<void> _start(DownloadTask t) async {
    if (_runs.containsKey(t.id)) return;
    _paused.remove(t.id);
    final proxy = t.proxy ?? settings.proxy; // ProxyType.none on a task = direct
    final meter = SpeedMeter();
    void progress() {
      _dirty = true;
    }

    Object runner;
    switch (t.kind) {
      case TaskKind.http:
        runner = HttpDownloader(t,
            proxy: proxy,
            limiter: limiter,
            meter: _TeeMeter(meter, totalMeter),
            onProgress: progress,
            maxRetries: settings.maxRetries,
            rescueSlow: settings.slowRescue);
      case TaskKind.hls:
        runner = HlsDownloader(t,
            proxy: proxy, limiter: limiter, meter: _TeeMeter(meter, totalMeter), onProgress: progress, maxRetries: settings.maxRetries);
      case TaskKind.ftp:
        runner = FtpDownloader(t, limiter: limiter, meter: _TeeMeter(meter, totalMeter), onProgress: progress, maxRetries: settings.maxRetries);
      case TaskKind.torrent:
        // v2.0: aria2 engine (opt-in in Settings) with fail-open fallback to
        // the built-in dtorrent engine when aria2 is unavailable or fails
        // to start — downloads never break because of the engine switch.
        if (settings.engine == 'aria2') {
          try {
            final bin = await locateAria2();
            if (bin != null) {
              runner = Aria2Runner(t, onProgress: progress, onBytes: (n) {
                meter.add(n);
                totalMeter.add(n);
              });
              break;
            }
          } catch (_) {}
        }
        runner = TorrentRunner(t, onProgress: progress, onBytes: (n) {
          meter.add(n);
          totalMeter.add(n);
        });
    }
    final run = _Run(runner, meter, DateTime.now().millisecondsSinceEpoch);
    _runs[t.id] = run;
    t.status = TaskStatus.downloading;
    t.startedAt ??= DateTime.now();
    t.error = null;
    _markDirty();
    notify();
    _execute(t, run);
  }

  Future<void> _execute(DownloadTask t, _Run run) async {
    try {
      final r = run.runner;
      if (r is HttpDownloader) {
        await r.run();
        if (r.stopped) return _stopped(t, run);
      } else if (r is FtpDownloader) {
        await r.run();
        if (r.stopped) return _stopped(t, run);
      } else if (r is HlsDownloader) {
        await r.run();
        if (_paused.contains(t.id)) return _stopped(t, run);
      } else if (r is TorrentRunner) {
        if (t.torrentFile == null && t.magnet != null) {
          final m = parseMagnet(t.magnet!);
          if (m == null) throw DownloadError('Invalid magnet link', retryable: false);
          final bytes = await fetchMagnetMetadata(m);
          final dir = Directory('${store.dir}/torrents');
          await dir.create(recursive: true);
          final f = File('${dir.path}/${m.infoHash}.torrent');
          await f.writeAsBytes(bytes);
          t.torrentFile = f.path;
          final model = await parseTorrentFile(f.path);
          t.fileName = sanitizePathName(model.name);
        }
        if (_paused.contains(t.id)) return _stopped(t, run);
        await r.run();
        if (r.stopped) return _stopped(t, run);
      }
      _accumulate(t, run);
      _runs.remove(t.id);
      await _finish(t);
    } catch (e) {
      _accumulate(t, run);
      _runs.remove(t.id);
      if (_paused.contains(t.id)) {
        _paused.remove(t.id);
        _markDirty();
        notify();
        return;
      }
      final retryable = e is! DownloadError || e.retryable;
      if (retryable && t.retries < settings.maxRetries) {
        t.retries++;
        t.status = TaskStatus.queued;
        t.error = '$e (retry ${t.retries})';
        t.speed = 0;
        // back off before the queue picks it up again
        t.scheduledAt = DateTime.now().add(Duration(seconds: min(60, 3 * t.retries * t.retries)));
        t.status = TaskStatus.scheduled;
      } else {
        t.status = TaskStatus.failed;
        t.error = '$e';
        t.speed = 0;
        // v1.8: 401/403/404/410, "expired" texts, an HTML page or another size
        // -> "Link expired" with a Refresh link action (HTTP(S) only).
        t.linkExpired = t.kind == TaskKind.http && isExpiredFailure(e);
        _addHistory(t, success: false);
        _events.add(ManagerEvent('failed', t.fileName, t));
      }
      _markDirty();
      notify();
    }
  }

  void _accumulate(DownloadTask t, _Run run) {
    t.activeMs += DateTime.now().millisecondsSinceEpoch - run.startedMs;
    final p = run.meter.peak;
    if (p > t.peakSpeed) t.peakSpeed = p;
  }

  void _stopped(DownloadTask t, _Run run) {
    _accumulate(t, run);
    _runs.remove(t.id);
    _paused.remove(t.id);
    if (t.status == TaskStatus.downloading) t.status = TaskStatus.paused;
    t.speed = 0;
    _markDirty();
    notify();
  }

  Future<void> _finish(DownloadTask t) async {
    t.speed = 0;
    t.eta = -1;
    final wantHash = t.expectedHash.trim().isNotEmpty || settings.autoChecksum;
    if (wantHash && t.kind != TaskKind.torrent && File(t.filePath).existsSync()) {
      t.status = TaskStatus.verifying;
      notify();
      try {
        final algo = t.expectedHash.trim().isNotEmpty ? (algoForDigest(t.expectedHash) ?? t.hashAlgo) : t.hashAlgo;
        t.hashAlgo = algo;
        t.hashResult = await fileHashIsolate(t.filePath, algo);
        t.hashOk = t.expectedHash.trim().isEmpty ? null : hashMatches(t.expectedHash, t.hashResult!);
      } catch (e) {
        t.hashResult = null;
      }
    }
    t.status = TaskStatus.completed;
    t.completedAt = DateTime.now();
    t.retries = 0;
    if (t.hashOk == false) t.error = 'Checksum mismatch';
    _addHistory(t, success: true);
    onFileReady?.call(t.kind == TaskKind.torrent ? '${t.saveDir}/${t.fileName}' : t.filePath);
    _events.add(ManagerEvent('completed', t.fileName, t));
    _markDirty();
    await save();
    notify();
  }

  void _addHistory(DownloadTask t, {required bool success}) {
    history.add(HistoryEntry(
      name: t.fileName,
      url: t.url,
      bytes: success ? max(0, t.totalBytes) : max(0, t.downloadedBytes),
      // createdAt may be the epoch sentinel for very old records (models.dart).
      startedAt: t.startedAt ?? (t.createdAt.millisecondsSinceEpoch > 0 ? t.createdAt : DateTime.now()),
      endedAt: DateTime.now(),
      activeMs: t.activeMs,
      peakSpeed: t.peakSpeed,
      success: success,
      kind: t.kind.name,
    ));
    if (history.length > 5000) history.removeRange(0, history.length - 5000);
    store.saveHistory(history);
  }

  Stats stats() => computeStats(history, DateTime.now());

  // ---------------------------------------------------------------- tick
  void _onTick() {
    if (!initialized) return;
    final now = DateTime.now();
    // Keep the network verdict fresh (at most one probe per 10 s).
    _refreshNetwork();
    final open = inWindow(settings.window, now) && _networkOk;
    for (final t in tasks) {
      if (t.status == TaskStatus.scheduled && t.scheduledAt != null && !now.isBefore(t.scheduledAt!)) {
        t.status = TaskStatus.queued;
        t.scheduledAt = null;
        _dirty = true;
      }
      if (!open && (t.status == TaskStatus.downloading || t.status == TaskStatus.queued)) {
        // outside the allowed window: pause until it opens again
        final r = _runs[t.id];
        if (r != null) {
          _paused.add(t.id);
          r.stop();
        }
        t.status = TaskStatus.waiting;
        t.speed = 0;
        _dirty = true;
      } else if (open && t.status == TaskStatus.waiting) {
        t.status = TaskStatus.queued;
        _dirty = true;
      }
    }
    if (open) {
      var running = _runs.length;
      final queued = tasks.where((t) => t.status == TaskStatus.queued).toList().reversed; // oldest first
      for (final t in queued) {
        if (running >= settings.maxConcurrent) break;
        _start(t);
        running++;
      }
    }
    // speeds / ETA
    for (final t in tasks) {
      final r = _runs[t.id];
      if (r == null) continue;
      final runner = r.runner;
      if (runner is HttpDownloader) t.downloadedBytes = runner.liveBytes;
      if (runner is FtpDownloader) t.downloadedBytes = runner.liveBytes;
      if (runner is! TorrentRunner) t.speed = r.meter.bytesPerSec;
      if (t.speed > t.peakSpeed) t.peakSpeed = t.speed;
      t.eta = t.totalBytes > 0 ? etaSeconds(t.totalBytes - t.downloadedBytes, t.speed) : -1;
    }
    totalSpeed = totalMeter.bytesPerSec;
    final active = _runs.length;
    final pending = tasks
        .where((t) => t.status == TaskStatus.queued || t.status == TaskStatus.waiting || t.status == TaskStatus.scheduled)
        .length;
    onActivity?.call(active, pending, summary());
    final ms = now.millisecondsSinceEpoch;
    if (_dirty && ms - _lastSave > 2000) {
      save();
    }
    if (active > 0 || _dirty) notify();
  }

  String summary() {
    final active = _runs.length;
    if (active == 0) {
      final w = tasks.where((t) => t.status == TaskStatus.waiting).length;
      final s = tasks.where((t) => t.status == TaskStatus.scheduled).length;
      if (w > 0) return networkBlocked ? 'Waiting for allowed network ($w)' : 'Waiting for the download window ($w)';
      if (s > 0) return 'Scheduled downloads: $s';
      return 'Idle';
    }
    var done = 0, total = 0;
    for (final t in tasks.where((t) => _runs.containsKey(t.id))) {
      if (t.totalBytes > 0) {
        done += t.downloadedBytes;
        total += t.totalBytes;
      }
    }
    final pct = total > 0 ? ' · ${(done * 100 ~/ total)}%' : '';
    return '$active active · ${_fmtSpeed(totalSpeed)}$pct';
  }

  static String _fmtSpeed(int b) {
    if (b > 1024 * 1024) return '${(b / 1024 / 1024).toStringAsFixed(1)} MB/s';
    return '${(b / 1024).toStringAsFixed(0)} KB/s';
  }

  void _markDirty() => _dirty = true;

  Future<void> save() async {
    _dirty = false;
    _lastSave = DateTime.now().millisecondsSinceEpoch;
    try {
      await store.saveTasks(tasks);
    } catch (_) {
      _dirty = true;
    }
  }

  bool isRunning(String id) => _runs.containsKey(id);
  int get activeCount => _runs.length;
  /// Live write positions of a running segmented HTTP/FTP download (for the
  /// per-part progress bar), or null.
  Map<Segment, int>? livePositions(String id) {
    final r = _runs[id]?.runner;
    if (r is HttpDownloader) return r.livePositions;
    if (r is FtpDownloader) return r.livePositions;
    return null;
  }

  TorrentRunner? torrentRunner(String id) {
    final r = _runs[id]?.runner;
    return r is TorrentRunner ? r : null;
  }
}

/// Feeds a task meter and the global meter at once.
class _TeeMeter extends SpeedMeter {
  final SpeedMeter a, b;
  _TeeMeter(this.a, this.b);
  @override
  void add(int bytes) {
    a.add(bytes);
    b.add(bytes);
  }

  @override
  int get bytesPerSec => a.bytesPerSec;
  @override
  int get peak => a.peak;
}
