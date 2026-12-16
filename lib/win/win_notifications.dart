// Download notifications on Windows: real toast notifications through
// flutter_local_notifications_windows (WinRT ToastNotificationManager, no
// MSIX needed) plus progress on the taskbar button (runner channel
// `neondl/win`).
//
// Mirrors the Android rules (notifications.dart): ONE progress toast while
// something downloads (single task -> its own bar, several -> aggregate with
// Pause all), updated in place via data binding (no re-popping), removed
// when nothing runs; separate completion / failure toasts. Clicking a
// completion toast opens the file; its "Open folder" button shows it in
// Explorer; a failure toast offers Retry (or Refresh link when expired).
import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_local_notifications_windows/flutter_local_notifications_windows.dart';

import '../core/fmt.dart';
import '../core/manager.dart';
import '../core/models.dart';
import '../l10n/l10n.dart';
import 'win_platform.dart';

class WinNotifications {
  WinNotifications(this.manager, {required this.onOpen});

  final DownloadManager manager;

  /// Same payload as the Android notification taps: {'id', 'path'?, 'refresh'?}.
  final void Function(Map<String, String?> req) onOpen;

  static const _progressId = 4242;
  static const _barId = 'neondl-progress';
  static const _aumid = 'NeonTeam.NeonDL';
  static const _guid = '6f0b7a1e-3c2d-4b8e-9a51-0e7d2c4f8a19';

  final FlutterLocalNotificationsWindows _plugin = FlutterLocalNotificationsWindows();
  bool _ready = false;
  StreamSubscription? _evSub;
  String _shownKey = ''; // which tasks the visible progress toast is about
  String _lastSig = '';
  int _lastPost = 0;
  Timer? _trail;
  String _taskbarSig = '';
  bool _sound = true;

  Future<void> start() async {
    try {
      final icon = _iconPath();
      _ready = await _plugin.initialize(
        settings: WindowsInitializationSettings(
          appName: 'Neon DL',
          appUserModelId: _aumid,
          guid: _guid,
          iconPath: icon,
          groupName: 'downloads',
        ),
        onDidReceiveNotificationResponse: _onResponse,
      );
    } catch (_) {
      _ready = false;
    }
    applySettings(manager.settings);
    manager.addListener(_sync);
    _evSub = manager.events.listen(_onEvent);
    _sync();
  }

  void dispose() {
    manager.removeListener(_sync);
    _evSub?.cancel();
    _trail?.cancel();
    WinPlatform.taskbarProgress(0);
  }

  /// Completion sound on/off (Settings → notifications).
  void applySettings(AppSettings s) => _sound = s.notifSound;

  /// The app icon shipped with the Flutter assets (absolute path for WinRT).
  static String? _iconPath() {
    try {
      final dir = File(Platform.resolvedExecutable).parent.path;
      final f = File('$dir\\data\\flutter_assets\\assets\\icons\\app-icon-glass-arrow.png');
      return f.existsSync() ? f.path : null;
    } catch (_) {
      return null;
    }
  }

  int _idFor(String taskId) => (taskId.hashCode & 0x3fffffff) + 1;

  // ---------------------------------------------------------------- progress
  void _sync() {
    final actives = manager.tasks.where((t) => t.isActive).toList();
    _syncTaskbar(actives);
    if (!_ready) return;
    if (actives.isEmpty) {
      if (_shownKey.isNotEmpty) {
        _shownKey = '';
        _lastSig = '';
        _trail?.cancel();
        _trail = null;
        _safe(() => _plugin.cancel(id: _progressId));
      }
      return;
    }
    final multi = actives.length > 1;
    final String title, status;
    double? value;
    if (!multi) {
      final t = actives.single;
      title = t.fileName;
      status = _line(t);
      value = t.totalBytes > 0 && t.status != TaskStatus.merging ? t.progress.clamp(0, 1).toDouble() : null;
    } else {
      var done = 0, total = 0;
      var unknown = false;
      for (final t in actives) {
        if (t.totalBytes > 0) {
          done += t.downloadedBytes;
          total += t.totalBytes;
        } else {
          unknown = true;
        }
      }
      title = tr('نئون دانلود');
      status = '${tr('{n} دانلود فعال', {'n': fa(actives.length)})} · ${fa(speedStr(manager.totalSpeed))}';
      value = total > 0 && !unknown ? (done / total).clamp(0, 1).toDouble() : null;
    }
    final label = value == null ? '…' : '${fa((value * 100).round())}$pct';
    final key = multi ? 'all:${L10n.lang.name}' : '${actives.single.id}:${L10n.lang.name}';
    final sig = '$key|$title|$status|$label';
    if (sig == _lastSig) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (key == _shownKey && now - _lastPost < 1000) {
      _trail ??= Timer(Duration(milliseconds: 1000 - (now - _lastPost) + 20), () {
        _trail = null;
        _sync();
      });
      return;
    }
    _lastSig = sig;
    _lastPost = now;
    final bar = WindowsProgressBar(id: _barId, status: status, value: value, title: title, label: label);
    if (key != _shownKey) {
      // New subject: (re)post the toast once, silently.
      _shownKey = key;
      final paused = manager.tasks.any((t) => t.status == TaskStatus.paused);
      _safe(() => _plugin.show(
            id: _progressId,
            title: multi ? tr('نئون دانلود') : tr('در حال دانلود'),
            payload: multi ? 'show|' : 'task|${actives.single.id}',
            notificationDetails: WindowsNotificationDetails(
              progressBars: [bar],
              audio: WindowsNotificationAudio.silent(),
              actions: [
                if (multi) WindowsAction(content: tr('مکث همه'), arguments: 'pauseAll|') else WindowsAction(content: tr('مکث'), arguments: 'pause|${actives.single.id}'),
                if (paused) WindowsAction(content: tr('ادامه همه'), arguments: 'resumeAll|'),
              ],
            ),
          ));
    } else {
      _safe(() => _plugin.updateProgressBar(notificationId: _progressId, progressBar: bar));
    }
  }

  String _line(DownloadTask t) {
    final parts = <String>[
      if (t.totalBytes > 0) '${fa(sizeStr(t.downloadedBytes))} / ${fa(sizeStr(t.totalBytes))}' else fa(sizeStr(t.downloadedBytes)),
      if (t.speed > 0) fa(speedStr(t.speed)),
      if (t.eta >= 0 && t.speed > 0) fa(durStr(t.eta)),
    ];
    return parts.join(' · ');
  }

  void _syncTaskbar(List<DownloadTask> actives) {
    int state;
    var value = 0.0;
    if (actives.isEmpty) {
      state = 0;
    } else {
      var done = 0, total = 0;
      var unknown = false;
      for (final t in actives) {
        if (t.totalBytes > 0) {
          done += t.downloadedBytes;
          total += t.totalBytes;
        } else {
          unknown = true;
        }
      }
      if (unknown || total <= 0) {
        state = 2;
      } else {
        state = 1;
        value = done / total;
      }
    }
    final sig = '$state|${(value * 200).round()}';
    if (sig == _taskbarSig) return;
    _taskbarSig = sig;
    WinPlatform.taskbarProgress(state, value);
  }

  // ---------------------------------------------------------------- results
  void _onEvent(ManagerEvent e) {
    final t = e.task;
    if (t == null || !_ready) return;
    if (e.kind == 'completed') {
      final size = t.totalBytes > 0 ? t.totalBytes : t.downloadedBytes;
      _safe(() => _plugin.show(
            id: _idFor(t.id),
            title: t.hashOk == false ? tr('دانلود کامل شد — چک‌سام مطابقت ندارد!') : tr('دانلود کامل شد'),
            body: '${t.fileName} · ${fa(sizeStr(size))}',
            payload: 'open|${t.id}',
            notificationDetails: WindowsNotificationDetails(
              audio: _sound ? null : WindowsNotificationAudio.silent(),
              actions: [
                WindowsAction(content: tr('باز کردن'), arguments: 'open|${t.id}'),
                WindowsAction(content: tr('نمایش در پوشه'), arguments: 'folder|${t.id}'),
              ],
            ),
          ));
    } else if (e.kind == 'failed') {
      _safe(() => _plugin.show(
            id: _idFor(t.id),
            title: t.linkExpired ? tr('لینک منقضی شده') : tr('دانلود ناموفق'),
            body: '${t.fileName}${t.error != null ? ' — ${t.error}' : ''}',
            payload: 'task|${t.id}',
            notificationDetails: WindowsNotificationDetails(
              actions: [
                if (t.linkExpired)
                  WindowsAction(content: tr('تازه‌سازی لینک'), arguments: 'refresh|${t.id}')
                else
                  WindowsAction(content: tr('تلاش دوباره'), arguments: 'retry|${t.id}'),
              ],
            ),
          ));
    } else if (e.kind == 'refreshed') {
      _safe(() => _plugin.cancel(id: _idFor(t.id)));
    }
  }

  void _onResponse(NotificationResponse r) {
    final raw = r.payload ?? r.actionId ?? '';
    final i = raw.indexOf('|');
    final act = i < 0 ? raw : raw.substring(0, i);
    final id = i < 0 ? '' : raw.substring(i + 1);
    final t = id.isEmpty ? null : manager.byId(id);
    switch (act) {
      case 'pauseAll':
        manager.pauseAll();
      case 'resumeAll':
        manager.resumeAll();
      case 'pause':
        if (t != null) manager.pause(t.id);
      case 'retry':
        if (t != null) manager.retry(t.id);
      case 'folder':
        if (t != null) WinPlatform.showInFolder(_pathOf(t));
      case 'open':
        WinPlatform.bringToFront();
        onOpen({'id': id, 'path': t == null ? null : _pathOf(t)});
      case 'refresh':
        WinPlatform.bringToFront();
        onOpen({'id': id, 'path': null, 'refresh': '1'});
      case 'task':
        WinPlatform.bringToFront();
        onOpen({'id': id, 'path': null});
      default:
        WinPlatform.bringToFront();
    }
  }

  static String _pathOf(DownloadTask t) => t.kind == TaskKind.torrent ? '${t.saveDir}/${t.fileName}' : t.filePath;

  static void _safe(Future<Object?> Function() f) {
    try {
      f().catchError((_) => null);
    } catch (_) {}
  }
}
