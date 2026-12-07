// Download status in the Android notification shade (native side:
// android/app/src/main/kotlin/com/neondl/neondl/Notifs.kt, channel
// `neondl/notify`). ONE ongoing notification, not two (v3): while a download
// runs, the merged progress notification IS the foreground-service
// notification — posted with the service id (see [fgsNotificationId]) on the
// service channel, so it replaces the idle summary in place. When nothing
// downloads, the Dart side restores the idle summary through the
// foreground-task plugin (services.dart). Completion / failure notifications
// are separate transient rows. All texts are localized here with tr().
import 'dart:async';

import 'package:flutter/services.dart';

import 'core/fmt.dart';
import 'core/manager.dart';
import 'core/models.dart';
import 'l10n/l10n.dart';

class DownloadNotifications {
  /// The foreground-service notification id. flutter_foreground_task posts
  /// its foreground notification with the serviceId passed to startService
  /// (services.dart) — the merged progress notification reuses that id so it
  /// replaces the service notification in place. If the plugin ever changes
  /// that mapping, the merge breaks back into two notifications (visible on
  /// device immediately).
  static const int fgsNotificationId = 4242;

  final DownloadManager manager;
  final MethodChannel ch;
  DownloadNotifications(this.manager, {this.ch = const MethodChannel('neondl/notify')});

  final Map<String, String> _shown = {}; // task id -> last posted signature
  final Map<String, int> _lastPost = {};
  StreamSubscription? _evSub;
  bool _started = false;
  AppLang? _channelLang;
  /// Lock-screen visibility of download notifications (Settings → اعلان‌ها).
  bool _lockVisible = true;

  /// Task ids currently displayed inside the merged notification (single
  /// active task, or all actives in the aggregate). When the merged slot is
  /// given up, these seed [_shown] so a paused task keeps its own
  /// notification with Resume/Cancel.
  final Set<String> _mergedIds = {};
  String _mergedSig = '';
  int _mergedLastPost = 0;

  /// Trailing re-sync for a merged update dropped by the throttle, so the
  /// last state (e.g. a status change) is never left unposted.
  Timer? _mergedTrail;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    ch.setMethodCallHandler((call) async {
      if (call.method == 'action' && call.arguments is Map) {
        final m = Map<String, dynamic>.from(call.arguments as Map);
        await handleAction('${m['act']}', '${m['id']}');
      }
      return null;
    });
    await _initChannels();
    // Apply the saved notification settings (completion sound / vibration /
    // lock-screen visibility) on top of the freshly created channels.
    await applyNotifSettings(manager.settings);
    // Clear anything an older version left behind: the group summary and
    // per-task progress notifications (the merged slot replaces both).
    _call('summary', {'title': '', 'text': '', 'lines': <String>[], 'count': 0});
    for (final t in manager.tasks) {
      _call('cancelProgress', {'id': t.id});
    }
    manager.addListener(_sync);
    _evSub = manager.events.listen(_onEvent);
    _sync();
  }

  /// Forces the merged progress notification to be re-posted on the next
  /// sync (the foreground-task plugin just overwrote the slot with the idle
  /// summary when the service started). No-op when nothing downloads.
  void pokeMerged() {
    _mergedSig = '';
    _mergedLastPost = 0;
    _sync();
  }

  void dispose() {
    manager.removeListener(_sync);
    _evSub?.cancel();
    _mergedTrail?.cancel();
  }

  Future<void> _initChannels() async {
    _channelLang = L10n.lang;
    await _call('init', {'progress': tr('پیشرفت دانلود'), 'done': tr('دانلودهای تمام‌شده'), 'fgs': tr('دانلودها')});
  }

  /// Applies the notification settings (Settings → اعلان‌ها) to the native
  /// completion channel: sound on/off + custom sound, vibration on/off, and
  /// lock-screen visibility. Called at startup and whenever the settings
  /// change; the native side creates a new channel when the sound/vibration
  /// config changed (Android restores a deleted channel's settings when it
  /// is recreated with the same id, so the config gets a new channel id).
  Future<void> applyNotifSettings(AppSettings s) async {
    _lockVisible = s.notifLockScreen;
    await _call('applyNotifSettings', {
      'sound': s.notifSound,
      'vibrate': s.notifVibrate,
      'soundUri': s.notifSoundUri,
      'doneName': tr('دانلودهای تمام‌شده'),
      'lockVisible': s.notifLockScreen,
    });
  }

  Future<void> _call(String m, [Object? args]) async {
    try {
      await ch.invokeMethod(m, args);
    } catch (_) {}
  }

  /// True when the app may post notifications (Android notification
  /// permission, native `enabled` on channel `neondl/notify`).
  /// Fail-open: true when the check itself errors, so the in-app warning
  /// only shows when we positively know notifications are off.
  Future<bool> areEnabled() async {
    try {
      return await ch.invokeMethod<bool>('enabled') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Pause / Resume / Cancel / Retry pressed on a notification, plus the
  /// aggregate Pause All / Resume All (id 'all').
  Future<void> handleAction(String act, String id) async {
    switch (act) {
      case 'pauseAll':
        manager.pauseAll();
        _sync();
        return;
      case 'resumeAll':
        manager.resumeAll();
        _sync();
        return;
    }
    final t = manager.byId(id);
    if (t == null) {
      await _call('cancel', {'id': id});
      return;
    }
    switch (act) {
      case 'pause':
        manager.pause(id);
      case 'resume':
        manager.resume(id);
      case 'retry':
        manager.retry(id);
      case 'cancel':
        _shown.remove(id);
        await _call('cancel', {'id': id});
        // Cancelling an unfinished download removes it and its partial data.
        await manager.remove(id, deleteFile: t.status != TaskStatus.completed);
    }
    _sync();
  }

  /// Text line under the file name: "45% · 3.2 MB/s · 02:10 left".
  static String progressLine(DownloadTask t) {
    final parts = <String>[];
    switch (t.status) {
      case TaskStatus.paused:
        parts.add(tr('متوقف'));
      case TaskStatus.queued:
        parts.add(tr('در صف'));
      case TaskStatus.merging:
        parts.add(tr('ادغام قطعات…'));
      case TaskStatus.verifying:
        parts.add(tr('بررسی صحت…'));
      default:
        break;
    }
    if (t.totalBytes > 0) parts.add('${fa((t.progress * 100).toStringAsFixed(0))}$pct');
    if (t.status == TaskStatus.downloading && t.speed > 0) parts.add(fa(speedStr(t.speed)));
    if (t.status == TaskStatus.downloading && t.eta >= 0) parts.add(tr('{t} مانده', {'t': fa(durStr(t.eta))}));
    final size = t.totalBytes > 0 ? '${fa(sizeStr(t.downloadedBytes))} / ${fa(sizeStr(t.totalBytes))}' : fa(sizeStr(t.downloadedBytes));
    parts.add(size);
    return parts.join(' · ');
  }

  bool _wantsProgress(DownloadTask t) =>
      t.isActive || ((t.status == TaskStatus.paused || t.status == TaskStatus.queued) && _shown.containsKey(t.id));

  void _sync() {
    if (_channelLang != L10n.lang) {
      _initChannels();
      applyNotifSettings(manager.settings);
      _shown.updateAll((k, v) => ''); // re-post in the new language
      _mergedSig = '';
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final actives = manager.tasks.where((t) => t.isActive).toList();
    if (actives.isNotEmpty) {
      _syncMerged(actives, now);
      return;
    }
    // No active download: the merged slot is given up (the foreground-task
    // plugin restores the idle summary on the next tick, or stops the
    // service). Paused tasks that were shown merged keep their own
    // notification so they can be resumed from the shade.
    if (_mergedIds.isNotEmpty) {
      for (final id in _mergedIds) {
        final t = manager.byId(id);
        if (t != null && (t.status == TaskStatus.paused || t.status == TaskStatus.queued)) _shown[id] = '';
      }
      _mergedIds.clear();
      // If the foreground service is not running (start refused, or it already
      // stopped) the merged row would stay behind as a stuck ongoing
      // notification. Harmless while the service runs: the system ignores app
      // cancels of the foreground-service notification.
      _call('cancelSlot', {'id': fgsNotificationId});
    }
    _mergedTrail?.cancel();
    _mergedTrail = null;
    _mergedSig = '';
    final live = <String>{};
    var i = 0;
    for (final t in manager.tasks) {
      i++;
      if (!_wantsProgress(t)) continue;
      live.add(t.id);
      final paused = t.status == TaskStatus.paused || t.status == TaskStatus.queued;
      final line = progressLine(t);
      final sig = '${t.status.name}|$line';
      if (_shown[t.id] == sig) continue;
      // Throttle updates (Android drops notifications posted too often).
      if (_shown.containsKey(t.id) && _shown[t.id] != '' && !paused && now - (_lastPost[t.id] ?? 0) < 900) continue;
      _shown[t.id] = sig;
      _lastPost[t.id] = now;
      _call('progress', {
        'id': t.id,
        'title': t.fileName,
        'text': line,
        'percent': (t.progress * 100).round(),
        'indeterminate': t.totalBytes <= 0 || t.status == TaskStatus.merging,
        'paused': paused,
        'pause': tr('مکث'),
        'resume': tr('ادامه'),
        'cancel': tr('لغو'),
        'sort': i.toString().padLeft(5, '0'),
        'lockVisible': _lockVisible,
      });
    }
    for (final id in _shown.keys.where((k) => !live.contains(k)).toList()) {
      _shown.remove(id);
      final t = manager.byId(id);
      if (t == null || (t.status != TaskStatus.completed && t.status != TaskStatus.failed)) _call('cancelProgress', {'id': id});
    }
  }

  /// Exactly ONE ongoing notification: the foreground-service slot itself.
  /// One active download -> its own progress bar with Pause/Resume/Cancel;
  /// several actives -> aggregate progress with Pause All / Resume All.
  void _syncMerged(List<DownloadTask> actives, int now) {
    // Any per-task notification left from separate mode is cancelled first.
    if (_shown.isNotEmpty) {
      for (final id in _shown.keys.toList()) {
        _call('cancelProgress', {'id': id});
      }
      _shown.clear();
    }
    _mergedIds
      ..clear()
      ..addAll(actives.map((t) => t.id));
    final String title, text;
    final int percent;
    final bool indeterminate;
    final bool multi = actives.length > 1;
    String? pauseAll, resumeAll;
    if (!multi) {
      final t = actives.single;
      title = t.fileName;
      text = progressLine(t);
      percent = (t.progress * 100).round();
      indeterminate = t.totalBytes <= 0 || t.status == TaskStatus.merging;
      // Paused downloads lose their own rows while this one runs (one
      // ongoing notification), so offer Resume All here too.
      if (manager.tasks.any((x) => x.status == TaskStatus.paused)) resumeAll = tr('ادامه همه');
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
      text = summaryText(manager);
      percent = total > 0 ? done * 100 ~/ total : 0;
      indeterminate = unknown;
      pauseAll = tr('مکث همه');
      if (manager.tasks.any((t) => t.status == TaskStatus.paused)) resumeAll = tr('ادامه همه');
    }
    final sig = '$multi|$title|$text|$percent|$indeterminate|$pauseAll|$resumeAll|${L10n.lang.name}';
    if (sig == _mergedSig) return;
    // Throttle updates (Android drops notifications posted too often).
    if (_mergedSig != '' && now - _mergedLastPost < 900) {
      _mergedTrail ??= Timer(Duration(milliseconds: 900 - (now - _mergedLastPost) + 20), () {
        _mergedTrail = null;
        _sync();
      });
      return;
    }
    _mergedTrail?.cancel();
    _mergedTrail = null;
    _mergedSig = sig;
    _mergedLastPost = now;
    _call('progress', {
      'id': multi ? 'all' : actives.single.id,
      'title': title,
      'text': text,
      'percent': percent,
      'indeterminate': indeterminate,
      'paused': false,
      'pause': tr('مکث'),
      'resume': tr('ادامه'),
      'cancel': tr('لغو'),
      'sort': '',
      'merged': true,
      'fgsId': fgsNotificationId,
      'pauseAll': ?pauseAll,
      'resumeAll': ?resumeAll,
      'lockVisible': _lockVisible,
    });
  }

  /// Short status used by the foreground-service notification (idle text)
  /// and the merged aggregate notification.
  static String summaryText(DownloadManager m) {
    final active = m.tasks.where((t) => t.isActive).toList();
    if (active.isEmpty) {
      final w = m.tasks.where((t) => t.status == TaskStatus.waiting).length;
      final s = m.tasks.where((t) => t.status == TaskStatus.scheduled).length;
      final q = m.tasks.where((t) => t.status == TaskStatus.queued).length;
      if (w > 0) {
        return m.networkBlocked
            ? tr('منتظر شبکه‌ی مجاز ({n})', {'n': fa(w)})
            : tr('منتظر بازه‌ی زمانی ({n})', {'n': fa(w)});
      }
      if (s > 0) return tr('دانلودهای زمان‌بندی‌شده: {n}', {'n': fa(s)});
      if (q > 0) return tr('{n} در صف', {'n': fa(q)});
      return tr('آماده');
    }
    var done = 0, total = 0;
    for (final t in active) {
      if (t.totalBytes > 0) {
        done += t.downloadedBytes;
        total += t.totalBytes;
      }
    }
    final p = total > 0 ? ' · ${fa((done * 100 ~/ total))}$pct' : '';
    return '${tr('{n} دانلود فعال', {'n': fa(active.length)})} · ${fa(speedStr(m.totalSpeed))}$p';
  }

  void _onEvent(ManagerEvent e) {
    final t = e.task;
    if (t == null) return;
    if (e.kind == 'completed') {
      _shown.remove(t.id);
      final path = t.kind == TaskKind.torrent ? '${t.saveDir}/${t.fileName}' : t.filePath;
      _call('result', {
        'id': t.id,
        'title': t.hashOk == false ? tr('دانلود کامل شد — چک‌سام مطابقت ندارد!') : tr('دانلود کامل شد'),
        'text': '${t.fileName} · ${fa(sizeStr(t.totalBytes > 0 ? t.totalBytes : t.downloadedBytes))} — ${tr('برای باز کردن ضربه بزن')}',
        'success': true,
        'path': path,
      });
    } else if (e.kind == 'failed') {
      _shown.remove(t.id);
      _call('result', {
        'id': t.id,
        'title': t.linkExpired ? tr('لینک منقضی شده') : tr('دانلود ناموفق'),
        'text': '${t.fileName}${t.error != null ? ' — ${t.error}' : ''}',
        'success': false,
        'retry': tr('تلاش دوباره'),
        // v1.8: "Refresh link" opens the app's refresh sheet for this task.
        if (t.linkExpired) 'refresh': tr('تازه‌سازی لینک'),
      });
    } else if (e.kind == 'refreshed') {
      // The failure row (with its Refresh link button) is obsolete now.
      _call('cancel', {'id': t.id});
    }
    // No group summary anymore: _sync (via the manager listener) refreshes
    // the merged slot, and the idle summary is restored by services.dart.
  }
}
