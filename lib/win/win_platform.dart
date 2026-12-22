// Windows replacements for the Android `neondl/system` channel methods:
// opening files / folders / links through the shell, and the system file
// dialogs (file_selector_windows, used directly so Android gets no new
// plugin). Every call is wrapped so a failure never crashes the app.
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:file_selector_windows/file_selector_windows.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Backslash form of a path (Dart accepts '/' on Windows, Explorer does not).
String winPath(String p) => p.replaceAll('/', '\\');

class WinPlatform {
  WinPlatform._();

  static const _win = MethodChannel('neondl/win');
  static final FileSelectorPlatform _fs = FileSelectorWindows();

  /// Opens [path] with its default app (Explorer's file association).
  /// Returns the same codes as the Android opener: ok / missing / error:x.
  static Future<String> openFile(String path) async {
    try {
      final p = winPath(path);
      final type = await FileSystemEntity.type(p);
      if (type == FileSystemEntityType.notFound) return 'missing';
      // explorer.exe <file> uses the shell association (like a double-click)
      // and, unlike `cmd /c start`, needs no quoting of odd file names.
      await Process.start('explorer.exe', [p], mode: ProcessStartMode.detached);
      return 'ok';
    } catch (e) {
      return 'error:$e';
    }
  }

  /// Opens the folder of [path] in Explorer with the item selected (or the
  /// folder itself when [path] is a directory).
  static Future<bool> showInFolder(String path) async {
    try {
      final p = winPath(path);
      final type = await FileSystemEntity.type(p);
      if (type == FileSystemEntityType.directory) {
        await Process.start('explorer.exe', [p], mode: ProcessStartMode.detached);
      } else if (type == FileSystemEntityType.file) {
        await Process.start('explorer.exe', ['/select,', p], mode: ProcessStartMode.detached);
      } else {
        final parent = File(p).parent;
        if (!await parent.exists()) return false;
        await Process.start('explorer.exe', [parent.path], mode: ProcessStartMode.detached);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Opens an http(s) / tg / mailto link in the default handler.
  static Future<bool> openUrl(String url) async {
    try {
      final u = Uri.tryParse(url);
      if (u == null || !(u.isScheme('http') || u.isScheme('https') || u.isScheme('tg') || u.isScheme('mailto'))) {
        return false;
      }
      await Process.start('rundll32.exe', ['url.dll,FileProtocolHandler', u.toString()], mode: ProcessStartMode.detached);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The user's Downloads folder + NeonDL (falls back to Documents).
  static Future<String> defaultSaveDir() async {
    Directory? base;
    try {
      base = await getDownloadsDirectory();
    } catch (_) {}
    base ??= await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}\\NeonDL');
    try {
      await d.create(recursive: true);
    } catch (_) {}
    return d.path;
  }

  /// Folder picker for the save folder. Null when cancelled.
  static Future<String?> pickFolder({String? initial}) async {
    try {
      return await _fs.getDirectoryPathWithOptions(FileDialogOptions(
          initialDirectory: initial != null && Directory(winPath(initial)).existsSync() ? winPath(initial) : null,
          canCreateDirectories: true));
    } catch (_) {
      return null;
    }
  }

  /// Opens a text-like file and returns its contents (null when cancelled).
  static Future<String?> pickText({required List<String> extensions, String label = 'Text'}) async {
    final f = await _fs.openFile(acceptedTypeGroups: [
      XTypeGroup(label: label, extensions: extensions),
      const XTypeGroup(label: 'All files', extensions: ['*']),
    ]);
    if (f == null) return null;
    return File(f.path).readAsString();
  }

  /// Save dialog; writes [text] where the user chooses.
  static Future<bool> saveText(String name, String text) async {
    try {
      final ext = name.contains('.') ? name.split('.').last : 'json';
      final loc = await _fs.getSaveLocation(
        options: SaveDialogOptions(suggestedName: name),
        acceptedTypeGroups: [XTypeGroup(label: ext.toUpperCase(), extensions: [ext])],
      );
      if (loc == null) return false;
      var path = loc.path;
      if (!path.toLowerCase().endsWith('.$ext')) path = '$path.$ext';
      await File(path).writeAsString(text, flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Taskbar button progress (native runner, ITaskbarList3).
  /// state: 0 none, 1 normal, 2 indeterminate, 3 paused, 4 error.
  static Future<void> taskbarProgress(int state, [double value = 0]) async {
    try {
      await _win.invokeMethod('taskbarProgress', {'state': state, 'value': value});
    } catch (_) {}
  }

  /// Restores and focuses the main window (toast clicks).
  static Future<void> bringToFront() async {
    try {
      await _win.invokeMethod('bringToFront');
    } catch (_) {}
  }
}
