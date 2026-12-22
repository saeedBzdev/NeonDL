// "Open" for a finished download (v1.6): details sheet button, the open
// icon on a completed list item, and a tap on the completion notification all
// go through [openTaskFile] / [openPathWithFeedback].
//
// The file's type comes from its extension, or from its first bytes when it
// has none (e.g. a file saved as "view"); the native side (FileOpener.kt) then
// starts ACTION_VIEW through a FileProvider content:// URI, the package
// installer for an .apk, or the system chooser for an unknown type. Whenever
// nothing opens, a snackbar says why.
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/mime.dart';
import '../core/models.dart';
import '../l10n/l10n.dart';
import '../services.dart';

/// Where a finished task's data is (a torrent's name may be a folder).
String taskFilePath(DownloadTask t) => t.kind == TaskKind.torrent ? '${t.saveDir}/${t.fileName}' : t.filePath;

/// User-facing reason for an open result, or null when it worked.
String? openFailureMessage(String result, {String path = '', String mime = ''}) {
  if (result == 'ok') return null;
  if (result.startsWith('error')) {
    final d = result.length > 6 ? result.substring(6) : '';
    return tr('باز کردن فایل ناموفق بود: {e}', {'e': d.isEmpty ? '?' : d});
  }
  return switch (result) {
    'missing' => tr('فایل پیدا نشد؛ ممکن است جابه‌جا یا حذف شده باشد.'),
    'dir' => tr('این مورد یک پوشه است: {path}', {'path': path}),
    'unreadable' => tr('اجازه‌ی خواندن این فایل وجود ندارد.'),
    'noapp' => tr('هیچ برنامه‌ای برای باز کردن این نوع فایل پیدا نشد ({type}).', {'type': mime.isEmpty ? kMimeAny : mime}),
    'installPermission' =>
      tr('اجازه‌ی «نصب برنامه‌های ناشناس» را برای NeonDL روشن کن؛ بعد از برگشت، نصب خودش ادامه پیدا می‌کند.'),
    'unsupported' => tr('باز کردن فایل فقط در اندروید پشتیبانی می‌شود.'),
    _ => tr('باز کردن فایل ناموفق بود: {e}', {'e': result}),
  };
}

/// Opens [path] with another app and shows a snackbar when that fails.
/// Returns the result code (see [Services.openFile]).
Future<String> openPathWithFeedback(BuildContext context, Services s, String path) async {
  final kind = await FileSystemEntity.type(path);
  var mime = '';
  String r;
  if (kind == FileSystemEntityType.notFound) {
    r = 'missing';
  } else if (kind == FileSystemEntityType.directory) {
    // Windows: a folder (e.g. a multi-file torrent) opens in Explorer.
    r = s.isWindows ? (await s.showInFolder(path) ? 'ok' : 'dir') : 'dir';
  } else {
    mime = await detectMime(path);
    r = await s.openFile(path, mime, title: tr('باز کردن با'));
  }
  final msg = openFailureMessage(r, path: path, mime: mime);
  if (msg != null && context.mounted) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), duration: Duration(seconds: r == 'installPermission' ? 6 : 4)));
  }
  return r;
}

/// Opens a completed task's file.
Future<String> openTaskFile(BuildContext context, Services s, DownloadTask t) =>
    openPathWithFeedback(context, s, taskFilePath(t));
