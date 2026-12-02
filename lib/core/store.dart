// Crash-safe JSON persistence (write temp file, fsync, atomic rename).
import 'dart:convert';
import 'dart:io';

import 'models.dart';

class Store {
  final String dir;
  Store(this.dir);

  File _f(String name) => File('$dir/$name');

  Future<dynamic> _read(String name) async {
    for (final n in [name, '$name.bak']) {
      final f = _f(n);
      if (!await f.exists()) continue;
      try {
        return jsonDecode(await f.readAsString());
      } catch (_) {}
    }
    return null;
  }

  Future<void> _write(String name, Object data) async {
    await Directory(dir).create(recursive: true);
    final tmp = _f('$name.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    final cur = _f(name);
    if (await cur.exists()) {
      try {
        await cur.copy(_f('$name.bak').path);
      } catch (_) {}
    }
    await tmp.rename(cur.path);
  }

  Future<List<DownloadTask>> loadTasks() async {
    final j = await _read('tasks.json');
    if (j is! List) return [];
    final out = <DownloadTask>[];
    for (final e in j) {
      try {
        out.add(DownloadTask.fromJson(Map<String, dynamic>.from(e)));
      } catch (_) {}
    }
    return out;
  }

  Future<void> saveTasks(List<DownloadTask> t) => _write('tasks.json', t.map((e) => e.toJson()).toList());

  Future<AppSettings> loadSettings() async {
    final j = await _read('settings.json');
    return j is Map ? AppSettings.fromJson(Map<String, dynamic>.from(j)) : AppSettings();
  }

  Future<void> saveSettings(AppSettings s) => _write('settings.json', s.toJson());

  Future<List<HistoryEntry>> loadHistory() async {
    final j = await _read('history.json');
    if (j is! List) return [];
    return [for (final e in j) HistoryEntry.fromJson(Map<String, dynamic>.from(e))];
  }

  Future<void> saveHistory(List<HistoryEntry> h) => _write('history.json', h.map((e) => e.toJson()).toList());
}
