// Data model shared by the engine, the store and the UI.
import 'dart:convert';

enum TaskStatus { queued, downloading, paused, completed, failed, scheduled, waiting, merging, verifying }

enum TaskKind { http, hls, torrent, ftp }

/// Which network a download may run on. `any` is the default (no restriction).
enum NetworkMode { any, wifiOnly, mobileOnly }

enum ProxyType { none, http, socks5 }

class ProxyConfig {
  final ProxyType type;
  final String host;
  final int port;
  final String user;
  final String pass;
  const ProxyConfig({this.type = ProxyType.none, this.host = '', this.port = 0, this.user = '', this.pass = ''});

  bool get enabled => type != ProxyType.none && host.isNotEmpty && port > 0;

  Map<String, dynamic> toJson() => {'type': type.name, 'host': host, 'port': port, 'user': user, 'pass': pass};
  factory ProxyConfig.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const ProxyConfig();
    return ProxyConfig(
      type: ProxyType.values.firstWhere((t) => t.name == j['type'], orElse: () => ProxyType.none),
      host: j['host'] ?? '',
      port: (j['port'] ?? 0) as int,
      user: j['user'] ?? '',
      pass: j['pass'] ?? '',
    );
  }

  /// Parses `http://user:pass@host:port` or `socks5://host:port`.
  static ProxyConfig? parse(String s) {
    final u = Uri.tryParse(s.trim());
    if (u == null || u.host.isEmpty || !u.hasPort) return null;
    final t = switch (u.scheme) {
      'http' || 'https' => ProxyType.http,
      'socks5' || 'socks' || 'socks5h' => ProxyType.socks5,
      _ => null,
    };
    if (t == null) return null;
    final ui = u.userInfo.split(':');
    return ProxyConfig(
        type: t,
        host: u.host,
        port: u.port,
        user: ui.isNotEmpty ? Uri.decodeComponent(ui[0]) : '',
        pass: ui.length > 1 ? Uri.decodeComponent(ui.sublist(1).join(':')) : '');
  }

  @override
  String toString() => enabled ? '${type == ProxyType.http ? 'http' : 'socks5'}://$host:$port' : '';
}

/// One byte range of a segmented download. [end] is inclusive; [done] counts
/// bytes durably written from [start].
class Segment {
  int start;
  int end;
  int done;
  Segment(this.start, this.end, [this.done = 0]);

  int get length => end - start + 1;
  int get remaining => length - done;
  bool get complete => done >= length;
  int get nextByte => start + done;

  Map<String, dynamic> toJson() => {'s': start, 'e': end, 'd': done};
  factory Segment.fromJson(Map<String, dynamic> j) => Segment(j['s'], j['e'], j['d'] ?? 0);
  @override
  String toString() => 'Seg($start-$end, done=$done)';
}

class DownloadTask {
  final String id;
  String url;
  String fileName;
  String saveDir;
  /// Fixed part count, or the maximum when [smart] is on.
  int threads;
  /// "Smart download" (v1.6): the part count is picked from the file size
  /// (capped by [threads]) when the download starts.
  bool smart;
  /// Parts (connections) actually used, decided when the file was split;
  /// 0 = not decided yet / legacy task (then [threads] applies).
  int parts;
  TaskStatus status;
  TaskKind kind;
  int totalBytes; // -1 unknown
  int downloadedBytes;
  bool resumable;
  List<Segment> segments;
  Map<String, String> headers;
  String cookies;
  String userAgent;
  // Credentials for HTTP Basic auth (and FTP login). Kept separate from
  // [headers] so the Authorization header is derived at request time.
  // Empty = anonymous / no auth. Filled from `user:pass@` in the URL.
  String authUser;
  String authPass;
  ProxyConfig? proxy; // null => use global
  DateTime? scheduledAt;
  DateTime createdAt;
  DateTime? startedAt;
  DateTime? completedAt;
  String? error;
  String? etag;
  String? lastModified;
  String hashAlgo; // md5|sha1|sha256|sha512
  String expectedHash;
  String? hashResult;
  bool? hashOk;
  int activeMs; // accumulated running time
  int peakSpeed;
  // HLS
  int hlsTotal;
  int hlsDone;
  /// v1.8.5: the variant playlist the user picked in the quality dialog
  /// (absolute URL), so resume keeps downloading the same quality instead of
  /// re-picking the best. Null = automatic (best muxed variant).
  String? hlsVariantUrl;
  /// Human label of the picked quality, e.g. `1920x1080 · 5.0 Mbps`.
  String hlsQuality;
  /// The picked variant needs a separate audio rendition (not merged).
  bool hlsSeparateAudio;
  // Torrent
  String? torrentFile; // path of saved .torrent
  String? magnet;
  List<int> torrentSelected;
  int retries;
  /// v1.8: the last failure looks like an expired / dead link (HTTP 401/403/
  /// 404/410, an "expired" error, or the server suddenly answered with a web
  /// page or a different size). The list and the failure notification then
  /// offer "Refresh link". Cleared by a retry, a resume or a link refresh.
  bool linkExpired;

  // transient
  int speed = 0;
  int eta = -1;

  DownloadTask({
    required this.id,
    required this.url,
    required this.fileName,
    required this.saveDir,
    this.threads = 8,
    this.smart = false,
    this.parts = 0,
    this.status = TaskStatus.queued,
    this.kind = TaskKind.http,
    this.totalBytes = -1,
    this.downloadedBytes = 0,
    this.resumable = true,
    List<Segment>? segments,
    Map<String, String>? headers,
    this.cookies = '',
    this.userAgent = '',
    this.authUser = '',
    this.authPass = '',
    this.proxy,
    this.scheduledAt,
    DateTime? createdAt,
    this.startedAt,
    this.completedAt,
    this.error,
    this.etag,
    this.lastModified,
    this.hashAlgo = 'sha256',
    this.expectedHash = '',
    this.hashResult,
    this.hashOk,
    this.activeMs = 0,
    this.peakSpeed = 0,
    this.hlsTotal = 0,
    this.hlsDone = 0,
    this.hlsVariantUrl,
    this.hlsQuality = '',
    this.hlsSeparateAudio = false,
    this.torrentFile,
    this.magnet,
    List<int>? torrentSelected,
    this.retries = 0,
    this.linkExpired = false,
  })  : segments = segments ?? [],
        headers = headers ?? {},
        torrentSelected = torrentSelected ?? [],
        createdAt = createdAt ?? DateTime.now();

  String get filePath => '$saveDir/$fileName';
  double get progress => totalBytes > 0 ? (downloadedBytes / totalBytes).clamp(0, 1).toDouble() : (status == TaskStatus.completed ? 1 : 0);
  bool get isActive => status == TaskStatus.downloading || status == TaskStatus.merging || status == TaskStatus.verifying;
  bool get isFinished => status == TaskStatus.completed;

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'fileName': fileName,
        'saveDir': saveDir,
        'threads': threads,
        'smart': smart,
        'parts': parts,
        'status': status.name,
        'kind': kind.name,
        'total': totalBytes,
        'downloaded': downloadedBytes,
        'resumable': resumable,
        'segments': segments.map((s) => s.toJson()).toList(),
        'headers': headers,
        'cookies': cookies,
        'ua': userAgent,
        'authUser': authUser,
        'authPass': authPass,
        if (proxy != null) 'proxy': proxy!.toJson(),
        if (scheduledAt != null) 'scheduledAt': scheduledAt!.millisecondsSinceEpoch,
        'createdAt': createdAt.millisecondsSinceEpoch,
        if (startedAt != null) 'startedAt': startedAt!.millisecondsSinceEpoch,
        if (completedAt != null) 'completedAt': completedAt!.millisecondsSinceEpoch,
        if (error != null) 'error': error,
        if (etag != null) 'etag': etag,
        if (lastModified != null) 'lastModified': lastModified,
        'hashAlgo': hashAlgo,
        'expectedHash': expectedHash,
        if (hashResult != null) 'hashResult': hashResult,
        if (hashOk != null) 'hashOk': hashOk,
        'activeMs': activeMs,
        'peak': peakSpeed,
        'hlsTotal': hlsTotal,
        'hlsDone': hlsDone,
        if (hlsVariantUrl != null) 'hlsVariant': hlsVariantUrl,
        if (hlsQuality.isNotEmpty) 'hlsQuality': hlsQuality,
        if (hlsSeparateAudio) 'hlsSepAudio': true,
        if (torrentFile != null) 'torrentFile': torrentFile,
        if (magnet != null) 'magnet': magnet,
        'torrentSelected': torrentSelected,
        'retries': retries,
        if (linkExpired) 'expired': true,
      };

  static DateTime? _dt(dynamic v) => v == null ? null : DateTime.fromMillisecondsSinceEpoch(v as int);

  factory DownloadTask.fromJson(Map<String, dynamic> j) {
    var st = TaskStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => TaskStatus.paused);
    return DownloadTask(
      id: j['id'],
      url: j['url'],
      fileName: j['fileName'],
      saveDir: j['saveDir'],
      threads: j['threads'] ?? 8,
      smart: j['smart'] ?? false,
      parts: j['parts'] ?? 0,
      status: st,
      kind: TaskKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => TaskKind.http),
      totalBytes: j['total'] ?? -1,
      downloadedBytes: j['downloaded'] ?? 0,
      resumable: j['resumable'] ?? true,
      segments: ((j['segments'] ?? []) as List).map((e) => Segment.fromJson(Map<String, dynamic>.from(e))).toList(),
      headers: Map<String, String>.from(j['headers'] ?? {}),
      cookies: j['cookies'] ?? '',
      userAgent: j['ua'] ?? '',
      authUser: j['authUser'] ?? '',
      authPass: j['authPass'] ?? '',
      proxy: j['proxy'] == null ? null : ProxyConfig.fromJson(Map<String, dynamic>.from(j['proxy'])),
      scheduledAt: _dt(j['scheduledAt']),
      // Records saved before createdAt existed have no timestamp: keep
      // epoch (1970) so the Time filter counts them as All/Year only
      // instead of wrongly stamping them with the load time.
      createdAt: _dt(j['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      startedAt: _dt(j['startedAt']),
      completedAt: _dt(j['completedAt']),
      error: j['error'],
      etag: j['etag'],
      lastModified: j['lastModified'],
      hashAlgo: j['hashAlgo'] ?? 'sha256',
      expectedHash: j['expectedHash'] ?? '',
      hashResult: j['hashResult'],
      hashOk: j['hashOk'],
      activeMs: j['activeMs'] ?? 0,
      peakSpeed: j['peak'] ?? 0,
      hlsTotal: j['hlsTotal'] ?? 0,
      hlsDone: j['hlsDone'] ?? 0,
      hlsVariantUrl: j['hlsVariant'],
      hlsQuality: j['hlsQuality'] ?? '',
      hlsSeparateAudio: j['hlsSepAudio'] == true,
      torrentFile: j['torrentFile'],
      magnet: j['magnet'],
      torrentSelected: List<int>.from(j['torrentSelected'] ?? []),
      retries: j['retries'] ?? 0,
      linkExpired: j['expired'] == true,
    );
  }
}

/// Global time window during which downloads may run (e.g. nights only).
class TimeWindow {
  final bool enabled;
  final int startMinute; // minutes after midnight
  final int endMinute;
  const TimeWindow({this.enabled = false, this.startMinute = 1 * 60, this.endMinute = 7 * 60});
  Map<String, dynamic> toJson() => {'enabled': enabled, 'start': startMinute, 'end': endMinute};
  factory TimeWindow.fromJson(Map<String, dynamic>? j) => j == null
      ? const TimeWindow()
      : TimeWindow(enabled: j['enabled'] ?? false, startMinute: j['start'] ?? 60, endMinute: j['end'] ?? 420);
}

/// Legacy v1.0 theme setting (read only to migrate old settings files).
enum AppThemeMode { navy, amoled, light }

/// Visual style of the app.
enum AppStyle { neon, materialYou, glass }

class AppSettings {
  int defaultThreads;
  String saveDir;
  int maxConcurrent;
  int speedLimitKBs; // 0 = unlimited
  ProxyConfig proxy;
  TimeWindow window;
  AppStyle style;
  String background; // id from kBackgrounds (ui/theme.dart); 'auto' = style default
  String language; // fa | en | ar | zh
  bool clipboardMonitor;
  bool autoChecksum;
  String userAgent;
  int maxRetries;
  bool askedBattery;
  /// "Smart download" (v1.6, default on): parts chosen by file size, capped
  /// by [defaultThreads].
  bool smartParts;
  // Which network downloads may run on (any = no restriction).
  NetworkMode networkMode;
  // Notification settings (v1.6.0+notifications): completion sound on/off,
  // a user-picked sound file (SAF content:// URI; '' = default sound),
  // its display name, vibration on/off, and lock-screen visibility.
  bool notifSound;
  String notifSoundUri;
  String notifSoundName;
  bool notifVibrate;
  bool notifLockScreen;
  /// v1.8.5: when the automatic update check last ran (ms since epoch,
  /// 0 = never). Throttles the startup check to once a day.
  int lastUpdateCheckMs;
  /// v1.9: slow-part rescue in the multi-part HTTP engine (default on).
  bool slowRescue;
  /// v1.9: block ads / trackers in the built-in browser. Off by default since
  /// 1.9.1 (turned on in Settings → Browser). Saved as `adBlockOn`: the 1.9.0
  /// test build always wrote `adBlock: true`, which is ignored so those
  /// installs end up off too.
  bool adBlock;
  /// v1.9: dark version of light web pages in the built-in browser.
  bool browserDark;
  /// v1.9: DNS-over-HTTPS for downloads: off | cloudflare | google | adguard | custom.
  String dohMode;
  /// v1.9: resolver URL when [dohMode] is `custom` (RFC 8484 endpoint).
  String dohUrl;
  /// v1.9: floating window over other apps (Android, off by default).
  bool overlay;
  /// v2.0: torrent/magnet engine: 'builtin' (dtorrent) or 'aria2'.
  /// 'aria2' falls back to the built-in engine when the binary can't start.
  String engine;
  /// v2.0: aria2 seeding ratio (0 = seed until stopped) and time (minutes).
  double seedRatio;
  int seedTime;

  AppSettings({
    this.defaultThreads = 8,
    this.saveDir = '',
    this.maxConcurrent = 3,
    this.speedLimitKBs = 0,
    this.proxy = const ProxyConfig(),
    this.window = const TimeWindow(),
    this.style = AppStyle.neon,
    this.background = 'auto',
    // Fresh installs start in English (v1.6). A saved choice is kept.
    this.language = 'en',
    this.clipboardMonitor = true,
    this.autoChecksum = true,
    this.userAgent = kDefaultUA,
    this.maxRetries = 5,
    this.askedBattery = false,
    this.smartParts = true,
    this.networkMode = NetworkMode.any,
    this.notifSound = true,
    this.notifSoundUri = '',
    this.notifSoundName = '',
    this.notifVibrate = false,
    this.notifLockScreen = true,
    this.lastUpdateCheckMs = 0,
    this.slowRescue = true,
    this.adBlock = false,
    this.browserDark = false,
    this.dohMode = 'off',
    this.dohUrl = '',
    this.overlay = false,
    this.engine = 'builtin',
    this.seedRatio = 0,
    this.seedTime = 0,
  });

  Map<String, dynamic> toJson() => {
        'threads': defaultThreads,
        'saveDir': saveDir,
        'maxConcurrent': maxConcurrent,
        'speedLimit': speedLimitKBs,
        'proxy': proxy.toJson(),
        'window': window.toJson(),
        'style': style.name,
        'bg': background,
        'lang': language,
        'clipboard': clipboardMonitor,
        'autoChecksum': autoChecksum,
        'ua': userAgent,
        'maxRetries': maxRetries,
        'askedBattery': askedBattery,
        'smart': smartParts,
        'netMode': networkMode.name,
        'notifSound': notifSound,
        'notifSoundUri': notifSoundUri,
        'notifSoundName': notifSoundName,
        'notifVibrate': notifVibrate,
        'notifLock': notifLockScreen,
        'lastUpdateCheck': lastUpdateCheckMs,
        'slowRescue': slowRescue,
        'adBlockOn': adBlock,
        'browserDark': browserDark,
        'doh': dohMode,
        'dohUrl': dohUrl,
        'overlay': overlay,
        'engine': engine,
        'seedRatio': seedRatio,
        'seedTime': seedTime,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
        defaultThreads: j['threads'] ?? 8,
        saveDir: j['saveDir'] ?? '',
        maxConcurrent: j['maxConcurrent'] ?? 3,
        speedLimitKBs: j['speedLimit'] ?? 0,
        proxy: ProxyConfig.fromJson(j['proxy'] == null ? null : Map<String, dynamic>.from(j['proxy'])),
        window: TimeWindow.fromJson(j['window'] == null ? null : Map<String, dynamic>.from(j['window'])),
        style: AppStyle.values.firstWhere((t) => t.name == j['style'], orElse: () => AppStyle.neon),
        // v1.0 had only `theme` (navy | amoled | light)
        background: j['bg'] ?? switch (j['theme']) { 'amoled' => 'amoled', 'light' => 'light', _ => 'auto' },
        // Settings saved by v1.0 have no `lang`: that app was Persian-only, so keep it.
        language: j['lang'] ?? 'fa',
        clipboardMonitor: j['clipboard'] ?? true,
        autoChecksum: j['autoChecksum'] ?? true,
        // Old built-in defaults (NeonDL/1.0–1.5) migrate to the current one;
        // custom UAs are kept as typed.
        userAgent: (j['ua'] == null || RegExp(r'^NeonDL/1\.[0-5] \(Linux; Android\)$').hasMatch('${j['ua']}')) ? kDefaultUA : j['ua'],
        maxRetries: j['maxRetries'] ?? 5,
        askedBattery: j['askedBattery'] ?? false,
        smartParts: j['smart'] ?? true,
        networkMode: NetworkMode.values.firstWhere((m) => m.name == j['netMode'], orElse: () => NetworkMode.any),
        notifSound: j['notifSound'] ?? true,
        notifSoundUri: j['notifSoundUri'] ?? '',
        notifSoundName: j['notifSoundName'] ?? '',
        notifVibrate: j['notifVibrate'] ?? false,
        notifLockScreen: j['notifLock'] ?? true,
        lastUpdateCheckMs: j['lastUpdateCheck'] ?? 0,
        slowRescue: j['slowRescue'] ?? true,
        adBlock: j['adBlockOn'] == true,
        browserDark: j['browserDark'] ?? false,
        dohMode: const ['off', 'cloudflare', 'google', 'adguard', 'custom'].contains(j['doh']) ? j['doh'] as String : 'off',
        dohUrl: j['dohUrl'] ?? '',
        overlay: j['overlay'] ?? false,
        engine: j['engine'] == 'aria2' ? 'aria2' : 'builtin',
        seedRatio: (j['seedRatio'] is num) ? (j['seedRatio'] as num).toDouble() : 0.0,
        seedTime: j['seedTime'] ?? 0,
      );
}

const kDefaultUA = 'NeonDL/1.6 (Linux; Android)';

/// User-Agent presets (name -> UA string), grouped by browser. Used by the
/// Settings default and the per-download Advanced Options.
const kUaPresets = <String, String>{
  'NeonDL (default)': kDefaultUA,
  'Chrome · Android':
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Mobile Safari/537.36',
  'Chrome · Windows':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36',
  'Chrome · macOS':
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36',
  'Safari · iPhone':
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1',
  'Safari · iPad':
      'Mozilla/5.0 (iPad; CPU OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1',
  'Safari · macOS':
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15',
  'Firefox · Android': 'Mozilla/5.0 (Android 14; Mobile; rv:145.0) Gecko/145.0 Firefox/145.0',
  'Firefox · Windows': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:145.0) Gecko/20100101 Firefox/145.0',
  'Firefox · Linux': 'Mozilla/5.0 (X11; Linux x86_64; rv:145.0) Gecko/20100101 Firefox/145.0',
  'Edge · Windows':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36 Edg/142.0.0.0',
  'Opera · Windows':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36 OPR/125.0.0.0',
  'Samsung Internet':
      'Mozilla/5.0 (Linux; Android 14; SAMSUNG SM-S928B) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/28.0 Chrome/130.0.0.0 Mobile Safari/537.36',
};

/// Name of the preset matching [ua], or null for a custom value.
String? uaPresetName(String ua) {
  for (final e in kUaPresets.entries) {
    if (e.value == ua.trim()) return e.key;
  }
  return null;
}

/// One finished (or failed) download, kept for analytics.
class HistoryEntry {
  final String name;
  final String url;
  final int bytes;
  final DateTime startedAt;
  final DateTime endedAt;
  final int activeMs;
  final int peakSpeed;
  final bool success;
  final String kind;
  const HistoryEntry({
    required this.name,
    required this.url,
    required this.bytes,
    required this.startedAt,
    required this.endedAt,
    required this.activeMs,
    required this.peakSpeed,
    required this.success,
    this.kind = 'http',
  });
  int get avgSpeed => activeMs > 0 ? (bytes * 1000 ~/ activeMs) : 0;
  Map<String, dynamic> toJson() => {
        'n': name,
        'u': url,
        'b': bytes,
        's': startedAt.millisecondsSinceEpoch,
        'e': endedAt.millisecondsSinceEpoch,
        'a': activeMs,
        'p': peakSpeed,
        'ok': success,
        'k': kind,
      };
  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        name: j['n'] ?? '',
        url: j['u'] ?? '',
        bytes: j['b'] ?? 0,
        startedAt: DateTime.fromMillisecondsSinceEpoch(j['s']),
        endedAt: DateTime.fromMillisecondsSinceEpoch(j['e']),
        activeMs: j['a'] ?? 0,
        peakSpeed: j['p'] ?? 0,
        success: j['ok'] ?? false,
        kind: j['k'] ?? 'http',
      );
}

String encodePretty(Object o) => const JsonEncoder.withIndent(' ').convert(o);
