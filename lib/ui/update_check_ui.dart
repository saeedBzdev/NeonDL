// Update-check UI (v1.8.5): the "new version" dialog and the shared
// check flow used by the automatic startup check and the manual
// Settings/About entries. The Download button opens the Neon Team
// Telegram channel, where the new APK is posted.
import 'package:material_ui/material_ui.dart';

import '../core/update_check.dart';
import '../l10n/l10n.dart';
import '../services.dart';

/// Test hook: replaces the GitHub fetch.
Future<UpdateInfo?> Function(Services s)? updateFetcherOverride;

/// Runs one update check.
///
/// Automatic (startup): throttled to once a day via
/// `settings.lastUpdateCheckMs`, completely silent on failure and when
/// already up to date; only a newer version shows the dialog.
/// Manual: always checks, and reports "up to date" / errors with a snackbar.
Future<void> checkForUpdates(BuildContext context, Services s, {bool manual = false}) async {
  final st = s.manager.settings;
  final now = DateTime.now();
  if (!manual && !updateCheckDue(st.lastUpdateCheckMs, now)) return;
  // Record the attempt up front so a failing network does not retry on
  // every launch; manual checks do not move the automatic schedule.
  if (!manual) {
    st.lastUpdateCheckMs = now.millisecondsSinceEpoch;
    await s.manager.updateSettings(st);
  }
  UpdateInfo? info;
  try {
    info = await (updateFetcherOverride?.call(s) ??
        fetchLatestRelease(proxy: st.proxy, userAgent: st.userAgent));
  } catch (_) {
    if (manual && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('بررسی آپدیت ممکن نشد؛ اتصال اینترنت را بررسی کن.'))));
    }
    return;
  }
  if (!context.mounted) return;
  final current = currentVersionOf(await s.appVersion());
  if (!context.mounted) return;
  if (info != null && isNewerVersion(info.tag, current)) {
    await showUpdateDialog(context, s, info, current);
  } else if (manual && info == null) {
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('بررسی آپدیت ممکن نشد؛ اتصال اینترنت را بررسی کن.'))));
  } else if (manual) {
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('برنامه به‌روز است (نسخه {v}).', {'v': current}))));
  }
}

/// "New version available" dialog. Download opens the Neon Team channel.
Future<void> showUpdateDialog(BuildContext context, Services s, UpdateInfo info, String current) {
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      key: const ValueKey('update-dialog'),
      title: Text(tr('نسخه جدید موجود است')),
      content: Text(tr(
          'نسخه {v} نئون دانلود منتشر شده است (نسخه فعلی تو {c} است).\nبرای دانلود، کانال تیم نئون را باز کن.',
          {'v': info.version, 'c': current})),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('بعداً'))),
        FilledButton.icon(
          key: const ValueKey('update-download'),
          onPressed: () async {
            Navigator.pop(c);
            final ok = await s.openUrl(kUpdateChannelUrl);
            if (!ok && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('باز کردن کانال ممکن نشد: {u}', {'u': kUpdateChannelUrl}))));
            }
          },
          icon: const Icon(Icons.download_rounded),
          label: Text(tr('دانلود از کانال')),
        ),
      ],
    ),
  );
}
