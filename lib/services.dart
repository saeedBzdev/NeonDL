// App-wide services: download manager, remote server, Android integration
// (foreground service, permissions, battery optimisation, media scanner).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'core/manager.dart';
import 'core/models.dart' show TaskStatus;
import 'core/remote_server.dart';
import 'core/store.dart';
import 'notifications.dart';
import 'widget_bridge.dart';
import 'l10n/l10n.dart';
import 'win/win_notifications.dart';
import 'win/win_platform.dart';

class Services {
  Services._();
  static final Services I = Services._();

  final DownloadManager manager = DownloadManager();
  late final RemoteServer remote = RemoteServer(
    onLinks: (urls, startNow) => manager.addUrls(urls, startNow: startNow),
    status: () => [
      for (final t in manager.tasks.take(50)) {'name': t.fileName, 'status': t.status.name, 'progress': t.progress}
    ],
  );
  String? remoteAddress;
  static const _ch = MethodChannel('neondl/system');
  final _shared = StreamController<String>.broadcast();
  Stream<String> get sharedLinks => _shared.stream;
  final _open = StreamController<Map<String, String?>>.broadcast();

  final _add = StreamController<void>.broadcast();

  /// v1.8: "Add" pressed on the home-screen widget or the "Add from clipboard"
  /// Quick Settings tile while the app runs (native method `add`).
  Stream<void> get addRequests => _add.stream;

  /// Test hook: what the native side sends for the widget's Add button.
  @visibleForTesting
  void debugDeliverAdd() => _add.add(null);

  /// Home-screen widget / Quick Settings tile bridge (v1.8).
  HomeWidgetBridge? widgetBridge;

  /// Taps on download notifications: {'id': task id, 'path': file to open or null}.
  Stream<Map<String, String?>> get openRequests => _open.stream;
  DownloadNotifications? notifications;

  /// Windows: toast notifications + taskbar progress (null elsewhere).
  WinNotifications? winNotifications;

  /// null = not checked yet; false = notifications disabled in system
  /// settings (the Downloads page shows a warning then). Updated at
  /// startup and whenever the app returns to the foreground.
  final ValueNotifier<bool?> notificationsEnabled = ValueNotifier<bool?>(null);

  /// Asks the native side (channel `neondl/notify`, method `enabled`)
  /// whether the app may post notifications. No-op off Android.
  Future<void> refreshNotificationsEnabled() async {
    final n = notifications;
    if (n == null) return;
    notificationsEnabled.value = await n.areEnabled();
  }

  /// Opens the app's page in Android system Settings (notification toggle).
  Future<void> openAppSettings() async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('openAppSettings');
    } catch (_) {}
  }

  /// Opens the app's notification settings (Android 8+: the per-app
  /// notification page with channel toggles; older: the app details page).
  Future<void> openNotificationSettings() async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('openNotificationSettings');
    } catch (_) {
      await openAppSettings();
    }
  }

  /// Opens [url] in the app that handles it (Telegram for t.me links when
  /// installed, otherwise the browser) via a plain ACTION_VIEW intent on
  /// channel `neondl/system`. Returns false if nothing could open it.
  Future<bool> openUrl(String url) async {
    if (isWindows) return WinPlatform.openUrl(url);
    if (!isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Test hook: what the native side sends for a share (method `shared`).
  @visibleForTesting
  void debugDeliverShared(String text) => _shared.add(text);

  /// Test hook: replaces the native `openFile` call.
  @visibleForTesting
  Future<String> Function(String path, String mime)? fileOpenerOverride;

  /// Opens a finished download with another app (channel `neondl/system`,
  /// method `openFile`, see FileOpener.kt). [mime] comes from `detectMime`.
  /// Returns `ok`, `missing`, `dir`, `unreadable`, `noapp`, `installPermission`,
  /// `unsupported` or `error:<detail>`.
  Future<String> openFile(String path, String mime, {String? title}) async {
    final o = fileOpenerOverride;
    if (o != null) return o(path, mime);
    if (isWindows) return WinPlatform.openFile(path);
    if (!isAndroid) return 'unsupported';
    try {
      return await _ch.invokeMethod<String>('openFile', {'path': path, 'mime': mime, 'title': title}) ?? 'error:null';
    } on PlatformException catch (e) {
      return 'error:${e.code}';
    } catch (e) {
      return 'error:$e';
    }
  }

  /// Installed package version as (name, code), or null off Android / on error.
  Future<(String, int)?> appVersion() async {
    if (!isAndroid) return null;
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('appVersion');
      final name = m?['name'], code = m?['code'];
      if (name is String && name.isNotEmpty && code is int) return (name, code);
    } catch (_) {}
    return null;
  }

  bool _fgsRunning = false;
  bool _fgsBusy = false;
  Timer? _fgsStopTimer;
  bool isAndroid = false;

  /// Windows desktop build (toasts, shell open, file dialogs).
  bool isWindows = false;
  String dataDir = '';
  String archiveDir = '';

  Future<void> init() async {
    isAndroid = Platform.isAndroid;
    isWindows = Platform.isWindows;
    final support = await getApplicationSupportDirectory();
    dataDir = support.path;
    try {
      L10n.lang = langFromCode((await Store(dataDir).loadSettings()).language);
    } catch (_) {}
    final saveDir = await defaultSaveDir();
    archiveDir = '$saveDir/Archive';
    if (isAndroid) {
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'shared' && call.arguments is String) _shared.add(call.arguments as String);
        if (call.method == 'open' && call.arguments is Map) _open.add(Map<String, String?>.from(call.arguments as Map));
        if (call.method == 'add') _add.add(null);
        return null;
      });
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'neondl_downloads',
          channelName: tr('دانلودها'),
          channelDescription: 'NeonDL download progress',
          onlyAlertOnce: true,
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          autoRunOnBoot: true,
          autoRunOnMyPackageReplaced: true,
          allowWakeLock: true,
          allowWifiLock: true,
          stopWithTask: false,
        ),
      );
      manager.onActivity = _onActivity;
      manager.onFileReady = (p) => _ch.invokeMethod('scanFile', {'path': p}).catchError((_) => null);
      // v2.0: light haptic feedback when a download completes (fire and forget).
      manager.events.listen((e) {
        if (e.kind == 'completed') HapticFeedback.mediumImpact().catchError((_) {});
      });
    }
    // Platform network-type probe for the download network-mode setting
    // (Wi-Fi only / mobile-data only). Set before manager.init so the first
    // tick already has it.
    manager.networkType = networkType;
    await manager.init(dataDir, defaultSaveDir: saveDir);
    L10n.lang = langFromCode(manager.settings.language);
    if (isAndroid) {
      notifications = DownloadNotifications(manager);
      await notifications!.start();
      // Home-screen widget + Quick Settings tile (v1.8): state is pushed over
      // `neondl/notify`, which lives in NeonApp and works without the UI.
      widgetBridge = HomeWidgetBridge(manager)..start();
      // v1.9: keep the native floating-window switch in step with the setting.
      unawaited(setOverlay(manager.settings.overlay));
    } else if (isWindows) {
      winNotifications = WinNotifications(manager, onOpen: _open.add);
      await winNotifications!.start();
    }
  }

  /// Widget "Add" / clipboard tile that launched the app (cold start).
  Future<bool> takeAddRequest() async {
    if (!isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>('takeAdd') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Notification tap that launched the app (cold start).
  Future<Map<String, String?>?> takeOpenRequest() async {
    if (!isAndroid) return null;
    try {
      final r = await _ch.invokeMethod<Map>('takeOpen');
      return r == null ? null : Map<String, String?>.from(r);
    } catch (_) {
      return null;
    }
  }

  /// System file picker (SAF ACTION_OPEN_DOCUMENT, text/plain). Returns the
  /// file's text, or null if the user cancelled. Throws if it can't be read.
  Future<String?> pickTextFile() async {
    if (isWindows) return WinPlatform.pickText(extensions: const ['txt', 'csv', 'lst']);
    if (!isAndroid) return null;
    return _ch.invokeMethod<String>('pickTextFile');
  }

  /// Backup picker (v1.8.5): SAF open-document accepting JSON + text.
  /// Returns the file's text, or null if cancelled. Throws if unreadable.
  Future<String?> pickBackupFile() async {
    if (isWindows) return WinPlatform.pickText(extensions: const ['json', 'txt'], label: 'Backup');
    if (!isAndroid) return null;
    return _ch.invokeMethod<String>('pickBackupFile');
  }

  /// Save dialog (v1.8.5, backup export): SAF create-document with the
  /// suggested [name]; writes [text] where the user chooses. Returns true
  /// when written, false when cancelled/failed or off Android.
  Future<bool> saveTextFile(String name, String text) async {
    if (isWindows) return WinPlatform.saveText(name, text);
    if (!isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>('saveTextFile', {'name': name, 'text': text}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// System audio picker (SAF ACTION_OPEN_DOCUMENT, audio/*) for the custom
  /// completion-notification sound (Settings → اعلان‌ها). Returns
  /// {'uri', 'name'} (the SAF content:// URI + display name), or null if
  /// the user cancelled. The URI is persisted in settings and copied into
  /// the app's files dir by the native side when the channel is applied.
  Future<Map<String, String?>?> pickAudioFile() async {
    if (!isAndroid) return null;
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('pickAudioFile');
      return m?.map((k, v) => MapEntry(k, v?.toString()));
    } catch (_) {
      return null;
    }
  }

  /// Default folder: public Download/NeonDL if writable, else app-specific.
  Future<String> defaultSaveDir() async {
    if (Platform.isWindows) return WinPlatform.defaultSaveDir();
    if (!Platform.isAndroid) return '${(await getApplicationDocumentsDirectory()).path}/NeonDL';
    try {
      final pub = await _ch.invokeMethod<String>('publicDownloads');
      if (pub != null) {
        final d = Directory('$pub/NeonDL');
        await d.create(recursive: true);
        final probe = File('${d.path}/.neondl_probe');
        await probe.writeAsString('ok');
        await probe.delete();
        return d.path;
      }
    } catch (_) {}
    final ext = await getExternalStorageDirectory();
    final d = Directory('${(ext ?? await getApplicationDocumentsDirectory()).path}/Download');
    await d.create(recursive: true);
    return d.path;
  }

  /// Folder picker for the save folder (Windows). Null when cancelled or
  /// unavailable (Android uses a typed path).
  Future<String?> pickFolder({String? initial}) async {
    if (!isWindows) return null;
    return WinPlatform.pickFolder(initial: initial);
  }

  /// Shows a finished download in Explorer (Windows only).
  Future<bool> showInFolder(String path) async {
    if (!isWindows) return false;
    return WinPlatform.showInFolder(path);
  }

  Future<bool> canWrite(String dir) async {
    try {
      final d = Directory(dir);
      await d.create(recursive: true);
      final f = File('${d.path}/.neondl_probe');
      await f.writeAsString('ok');
      await f.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------ foreground service
  /// ONE notification rule (v3): while a download runs, the merged native
  /// progress notification owns the foreground-service slot, so this method
  /// must NOT call updateService then (it would overwrite the progress bar
  /// with the summary text). It only updates the idle summary when nothing
  /// is downloading, and restores it after the service starts.
  void _onActivity(int active, int pending, String summary) async {
    final want = active > 0 || pending > 0;
    // v2.0: keep the FGS only while downloads are actually active — when the
    // last download finishes, stop after a 30 s grace period instead of
    // holding the service (Android 15's 6-hour FGS cap). Periodic work does
    // not need the service: resume-after-boot is handled by the scheduled
    // AlarmManager path in BootReceiver.kt.
    if (!want && _fgsRunning) {
      _fgsStopTimer ??= Timer(const Duration(seconds: 30), () async {
        _fgsStopTimer = null;
        if (_fgsBusy || !_fgsRunning) return;
        if (manager.tasks.any((t) => t.status == TaskStatus.downloading || t.status == TaskStatus.queued || t.status == TaskStatus.scheduled || t.status == TaskStatus.waiting)) {
          return; // something started again during the grace period
        }
        try {
          await FlutterForegroundTask.stopService();
        } catch (_) {}
        _fgsRunning = false;
        widgetBridge?.pushNow();
      });
      return;
    }
    if (want) {
      _fgsStopTimer?.cancel();
      _fgsStopTimer = null;
    }
    if (_fgsBusy) return;
    _fgsBusy = true;
    try {
      if (want && !_fgsRunning) {
        final r = await FlutterForegroundTask.startService(
          serviceId: DownloadNotifications.fgsNotificationId,
          serviceTypes: [ForegroundServiceTypes.dataSync],
          notificationTitle: tr('نئون دانلود'),
          notificationText: DownloadNotifications.summaryText(manager),
          // Monochrome status-bar icon (manifest meta-data -> @drawable/ic_stat_neondl);
          // null would use the colourful launcher bitmap, which Android shows as a blob.
          notificationIcon: const NotificationIcon(metaDataName: 'com.neondl.neondl.notification_icon'),
        );
        _fgsRunning = r is ServiceRequestSuccess || await FlutterForegroundTask.isRunningService;
        // startService just (re)posted the idle summary into the merged
        // slot; re-post the progress bar on top of it when downloads run.
        if (_fgsRunning && active > 0) notifications?.pokeMerged();
      } else if (want && _fgsRunning) {
        if (active == 0) {
          await FlutterForegroundTask.updateService(
              notificationTitle: tr('نئون دانلود'), notificationText: DownloadNotifications.summaryText(manager));
        }
      } else if (!want && _fgsRunning) {
        // (v2.0: handled by the 30 s grace timer above; kept out of the busy path.)
        await FlutterForegroundTask.stopService();
        _fgsRunning = false;
        widgetBridge?.pushNow();
      }
    } catch (_) {
    } finally {
      _fgsBusy = false;
    }
  }

  // ------------------------------------------------------------ permissions
  Future<void> requestStartupPermissions() async {
    if (!isAndroid) return;
    try {
      final np = await FlutterForegroundTask.checkNotificationPermission();
      if (np != NotificationPermission.granted) await FlutterForegroundTask.requestNotificationPermission();
    } catch (_) {}
    try {
      final sdk = await _ch.invokeMethod<int>('sdkInt') ?? 30;
      if (sdk <= 29) await Permission.storage.request();
    } catch (_) {}
  }

  Future<bool> requestAllFilesAccess() async {
    if (!isAndroid) return false;
    try {
      final s = await Permission.manageExternalStorage.request();
      return s.isGranted;
    } catch (_) {
      return false;
    }
  }

  Future<bool> isIgnoringBattery() async {
    if (!isAndroid) return true;
    try {
      return await _ch.invokeMethod<bool>('isIgnoringBatteryOptimizations') ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> requestIgnoreBattery() async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

  Future<void> openAutostart() async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('openAutostart');
    } catch (_) {}
  }

  Future<String> manufacturer() async {
    if (!isAndroid) return '';
    try {
      return (await _ch.invokeMethod<String>('manufacturer') ?? '').toLowerCase();
    } catch (_) {
      return '';
    }
  }

  /// Active network transport ('wifi' | 'mobile' | 'ethernet' | 'vpn' |
  /// 'other' | 'none'), or null when unknown / not on Android. Used by the
  /// download manager's network-mode setting.
  Future<String?> networkType() async {
    if (!isAndroid) return null;
    try {
      return await _ch.invokeMethod<String>('networkType');
    } catch (_) {
      return null;
    }
  }

  Future<String?> takeSharedLink() async {
    if (!isAndroid) return null;
    try {
      return await _ch.invokeMethod<String>('takeShared');
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------ v1.9 floating window
  /// True when NeonDL may draw over other apps (SYSTEM_ALERT_WINDOW).
  Future<bool> canDrawOverlays() async {
    if (!isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>('overlayCanDraw') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system "Display over other apps" page for NeonDL.
  Future<void> requestOverlayPermission() async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('overlayRequest');
    } catch (_) {}
  }

  /// Turns the floating window on/off on the native side. Uses the
  /// process-wide `neondl/notify` channel (NeonApp), so it also works at
  /// startup before / without the activity.
  Future<void> setOverlay(bool enabled) async {
    if (!isAndroid) return;
    try {
      await const MethodChannel('neondl/notify').invokeMethod('overlaySet', {'enabled': enabled});
    } catch (_) {}
    widgetBridge?.pushNow();
  }

  // ------------------------------------------------------------ v1.9 browser (native WebView)
  /// Sends the ad block host list to the native WebView filter.
  Future<void> adblockSetHosts(List<String> hosts) async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('adblockHosts', {'hosts': hosts});
    } catch (_) {}
  }

  /// Installs the native ad filter on a tab's WebView. True when active.
  Future<bool> browserAttach(int id, {required bool adblock}) async {
    if (!isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>('browserAttach', {'id': id, 'adblock': adblock}) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> browserDesktop(int id, bool desktop) async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('browserDesktop', {'id': id, 'desktop': desktop});
    } catch (_) {}
  }

  /// Requests blocked natively on a tab since its page started.
  Future<int> adblockCount(int id) async {
    if (!isAndroid) return 0;
    try {
      return await _ch.invokeMethod<int>('adblockCount', {'id': id}) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> adblockReset(int id) async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('adblockReset', {'id': id});
    } catch (_) {}
  }

  Future<void> browserDetach(int id) async {
    if (!isAndroid) return;
    try {
      await _ch.invokeMethod('browserDetach', {'id': id});
    } catch (_) {}
  }

  // ------------------------------------------------------------ remote server
  /// v2.0: fail-safe — when Wi-Fi is unavailable the server simply refuses
  /// to start (the UI shows the error); it never binds to 0.0.0.0 on data.
  Future<String> startRemote() async {
    remoteAddress = await remote.start();
    return remoteAddress!;
  }

  Future<void> stopRemote() async {
    await remote.stop();
    remoteAddress = null;
  }
}
