// Backup & restore (v1.8.5): export tasks + settings + history to one JSON
// file the user can keep (new phone, reinstall) and import it back. The
// format wraps the exact toJson() shapes the store already persists, with a
// marker + format version so a wrong/foreign file is rejected before
// anything is touched.
import 'dart:convert';

import 'models.dart';
import 'version.dart';

const kBackupMarker = 'neondl-backup';
const kBackupFormat = 1;

class BackupData {
  final List<DownloadTask> tasks;
  final AppSettings settings;
  final List<HistoryEntry> history;
  final DateTime? exportedAt;
  final String appVersion;
  const BackupData({
    required this.tasks,
    required this.settings,
    this.history = const [],
    this.exportedAt,
    this.appVersion = '',
  });
}

/// Scrubs secrets out of a serialized settings map for a default backup
/// export: the proxy password (and any encrypted leftovers) are removed.
Map<String, dynamic> settingsJsonWithoutSecrets(AppSettings s) {
  final j = Map<String, dynamic>.from(s.toJson());
  final proxy = Map<String, dynamic>.from(j['proxy'] as Map? ?? {});
  proxy['pass'] = '';
  j['proxy'] = proxy;
  return j;
}

/// Serialises a backup. Pretty-printed so the file stays human-inspectable.
/// v2.0: passwords are excluded by default; [includeSecrets] (with an
/// [encryptSecret] callback, e.g. [encryptForBackup]) exports the proxy
/// password in Keystore-encrypted form (useless on another device, but not
/// plain text on disk).
String encodeBackup({
  required List<DownloadTask> tasks,
  required AppSettings settings,
  List<HistoryEntry> history = const [],
  DateTime? exportedAt,
  bool includeSecrets = false,
  Future<String> Function(String plain)? encryptSecret,
}) =>
    const JsonEncoder.withIndent('  ').convert({
      'app': kBackupMarker,
      'format': kBackupFormat,
      'appVersion': kAppVersion,
      'exportedAt': (exportedAt ?? DateTime.now()).millisecondsSinceEpoch,
      'settings': includeSecrets && encryptSecret != null
          ? _settingsJsonWithEncryptedSecrets(settings, encryptSecret)
          : settingsJsonWithoutSecrets(settings),
      'tasks': tasks.map((t) => t.toJson()).toList(),
      'history': history.map((h) => h.toJson()).toList(),
    });

Map<String, dynamic> _settingsJsonWithEncryptedSecrets(AppSettings settings, Future<String> Function(String) enc) {
  final j = Map<String, dynamic>.from(settings.toJson());
  final proxy = Map<String, dynamic>.from(j['proxy'] as Map? ?? {});
  // Secrets encryption is applied earlier in the async export path
  // (settings.exportBackupWithEncryptedSecrets in services.dart); a value
  // that is not already marked `enc:` is simply dropped here so no plain
  // password can reach the backup file.
  final pass = '${proxy['pass'] ?? ''}';
  proxy['pass'] = pass.startsWith('enc:') ? pass : '';
  j['proxy'] = proxy;
  return j;
}

/// Parses and validates a backup file's text. Throws [FormatException] with
/// a short reason for anything that is not a well-formed NeonDL backup —
/// callers must show the error and change nothing. Individual broken task /
/// history entries are skipped (same tolerance as the store loader), but a
/// missing marker, a newer format, or a non-object settings block rejects
/// the whole file.
BackupData decodeBackup(String text) {
  final Object? j;
  try {
    j = jsonDecode(text);
  } catch (_) {
    throw const FormatException('not-json');
  }
  if (j is! Map) throw const FormatException('not-an-object');
  final m = Map<String, dynamic>.from(j);
  if (m['app'] != kBackupMarker) throw const FormatException('not-a-neondl-backup');
  final format = m['format'];
  if (format is! int || format < 1) throw const FormatException('bad-format');
  if (format > kBackupFormat) throw const FormatException('format-too-new');
  final rawSettings = m['settings'];
  if (rawSettings is! Map) throw const FormatException('missing-settings');
  final rawTasks = m['tasks'];
  if (rawTasks is! List) throw const FormatException('missing-tasks');

  final tasks = <DownloadTask>[];
  for (final e in rawTasks) {
    if (e is! Map) continue;
    try {
      final t = DownloadTask.fromJson(Map<String, dynamic>.from(e));
      // A task without an id/url/name cannot be restored meaningfully.
      if (t.id.isEmpty || t.url.isEmpty || t.fileName.isEmpty) continue;
      tasks.add(t);
    } catch (_) {}
  }
  final history = <HistoryEntry>[];
  final rawHistory = m['history'];
  if (rawHistory is List) {
    for (final e in rawHistory) {
      if (e is! Map) continue;
      try {
        history.add(HistoryEntry.fromJson(Map<String, dynamic>.from(e)));
      } catch (_) {}
    }
  }
  final exportedMs = m['exportedAt'];
  return BackupData(
    tasks: tasks,
    settings: AppSettings.fromJson(Map<String, dynamic>.from(rawSettings)),
    history: history,
    exportedAt: exportedMs is int ? DateTime.fromMillisecondsSinceEpoch(exportedMs) : null,
    appVersion: m['appVersion'] is String ? m['appVersion'] as String : '',
  );
}

/// Prepares an imported task for this device: anything that was running (or
/// queued/waiting) on the old phone comes back paused — the partial files do
/// not travel with the backup, and silently auto-starting a restored list
/// would burn data. Completed/failed/scheduled keep their state.
DownloadTask restoredTask(DownloadTask t) {
  if (t.status == TaskStatus.downloading ||
      t.status == TaskStatus.merging ||
      t.status == TaskStatus.verifying ||
      t.status == TaskStatus.queued ||
      t.status == TaskStatus.waiting) {
    t.status = TaskStatus.paused;
  }
  t.speed = 0;
  t.eta = -1;
  return t;
}

/// Merge mode: existing tasks stay; imported ones are added unless a task
/// with the same id, or the same URL + file name, is already present.
/// Returns the merged list (existing first, then the new imports) and how
/// many imports were actually added.
({List<DownloadTask> tasks, int added}) mergeBackupTasks(List<DownloadTask> existing, List<DownloadTask> imported) {
  final ids = existing.map((t) => t.id).toSet();
  final keys = existing.map((t) => '${t.url}\n${t.fileName}').toSet();
  final out = [...existing];
  var added = 0;
  for (final t in imported) {
    if (ids.contains(t.id) || keys.contains('${t.url}\n${t.fileName}')) continue;
    ids.add(t.id);
    keys.add('${t.url}\n${t.fileName}');
    out.add(restoredTask(t));
    added++;
  }
  return (tasks: out, added: added);
}

/// Suggested backup file name, e.g. `NeonDL-backup-20261212-1730.json`.
String backupFileName(DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'NeonDL-backup-${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}.json';
}
