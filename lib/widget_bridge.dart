// v1.8.0 — Home-screen widget + Quick Settings tile bridge.
//
// The download state is pushed from Dart to the native side (method `widget`
// on channel `neondl/notify`, handled in NeonApp.kt → WidgetState.kt), which
// stores it in SharedPreferences and redraws the AppWidget (RemoteViews) and
// the Quick Settings tile. `neondl/notify` is registered on the process-wide
// cached engine in NeonApp, so this works while no activity / Flutter UI
// exists (the activity-scoped `neondl/system` channel would not).
//
// Throttling: a change of the task set / statuses / language is pushed at
// once; progress / speed changes at most every [minInterval] (≈1 s) with a
// trailing push so the last state is never dropped; a heartbeat every
// [heartbeat] while something runs lets the native side tell a live state
// from a stale one (process killed).
//
// Widget / tile buttons come back through the same path as the merged
// notification's Pause all / Resume all (NeonApp.sendNotifAction →
// DownloadNotifications.handleAction).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'core/fmt.dart';
import 'core/manager.dart';
import 'core/models.dart';
import 'l10n/l10n.dart';

class HomeWidgetBridge {
  final DownloadManager manager;
  final MethodChannel ch;
  final Duration minInterval;
  final Duration heartbeat;
  final int Function() _now;

  HomeWidgetBridge(this.manager,
      {this.ch = const MethodChannel('neondl/notify'),
      this.minInterval = const Duration(milliseconds: 1000),
      this.heartbeat = const Duration(seconds: 30),
      int Function()? now})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  String _structSig = '';
  String _fullSig = '';
  int _lastPush = 0;
  Timer? _trail;
  bool _started = false;

  /// Number of pushes so far (tests).
  int pushes = 0;

  void start() {
    if (_started) return;
    _started = true;
    manager.addListener(_onChange);
    pushNow();
  }

  void dispose() {
    manager.removeListener(_onChange);
    _trail?.cancel();
  }

  /// Anything that should reach the widget right away (not throttled).
  static String structureSignature(DownloadManager m) =>
      '${L10n.lang.name}|${m.tasks.map((t) => '${t.id}:${t.status.name}:${t.linkExpired}').join(',')}';

  void _onChange() {
    final struct = structureSignature(manager);
    if (struct != _structSig) {
      pushNow();
      return;
    }
    final payload = buildPayload(manager);
    final sig = _sigOf(payload);
    final now = _now();
    final since = now - _lastPush;
    final running = payload['running'] == true;
    if (sig == _fullSig && !(running && since >= heartbeat.inMilliseconds)) return;
    if (since >= minInterval.inMilliseconds) {
      _push(payload, struct);
      return;
    }
    _trail ??= Timer(Duration(milliseconds: minInterval.inMilliseconds - since + 20), () {
      _trail = null;
      _onChange();
    });
  }

  /// Pushes the current state immediately (state change, service stopped).
  void pushNow() => _push(buildPayload(manager), structureSignature(manager));

  static String _sigOf(Map<String, Object?> p) {
    final c = Map<String, Object?>.from(p)..remove('updated');
    return jsonEncode(c);
  }

  void _push(Map<String, Object?> payload, String struct) {
    _trail?.cancel();
    _trail = null;
    _structSig = struct;
    _fullSig = _sigOf(payload);
    _lastPush = _now();
    payload['updated'] = _lastPush;
    pushes++;
    ch.invokeMethod('widget', {'json': jsonEncode(payload)}).catchError((_) => null);
  }

  /// What the widget and the tile show. Texts are already localized.
  static Map<String, Object?> buildPayload(DownloadManager m) {
    final actives = m.tasks.where((t) => t.isActive).toList();
    final running = m.tasks.any((t) =>
        t.isActive || t.status == TaskStatus.queued || t.status == TaskStatus.waiting);
    final resumable = m.tasks.any((t) => t.status == TaskStatus.paused || t.status == TaskStatus.failed);
    final items = <Map<String, Object?>>[];
    for (final t in actives.take(3)) {
      final pctVal = t.totalBytes > 0 ? (t.progress * 100).floor() : 0;
      final parts = <String>[
        if (t.totalBytes > 0) '${fa(pctVal)}$pct',
        if (t.speed > 0) fa(speedStr(t.speed)),
      ];
      items.add({
        'name': t.fileName,
        'pct': pctVal,
        'ind': t.totalBytes <= 0 || t.status == TaskStatus.merging,
        'line': parts.join(' · '),
      });
    }
    return {
      'v': 1,
      'active': actives.length,
      'speed': fa(speedStr(actives.isEmpty ? 0 : m.totalSpeed)),
      'running': running,
      'resumable': resumable,
      'items': items,
      'more': actives.length > 3 ? actives.length - 3 : 0,
      'rtl': L10n.rtl,
      'labels': {
        'title': tr('نئون دانلود'),
        'none': tr('دانلود فعالی نیست'),
        'active': tr('{n} دانلود فعال', {'n': fa(actives.length)}),
        'more': tr('+{n} دانلود دیگر', {'n': fa(actives.length > 3 ? actives.length - 3 : 0)}),
        'pauseAll': tr('مکث همه'),
        'resumeAll': tr('ادامه همه'),
        'add': tr('افزودن'),
        'paused': tr('متوقف'),
        'idle': tr('آماده'),
        // v1.9 floating window
        'addClip': tr('افزودن از کلیپ‌بورد'),
        'minimize': tr('کوچک کردن'),
      },
    };
  }
}
