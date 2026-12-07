package com.neondl.neondl

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import java.io.File
import kotlin.math.abs

/**
 * Download notifications in the notification shade. Texts come already
 * localized from Dart (channel neondl/notify).
 *
 * ONE notification rule (v3): while a download runs there is exactly ONE
 * ongoing notification — the foreground-service notification itself. The
 * merged progress notification is posted with the SAME notification id as
 * the foreground service (serviceId 4242, see services.dart) on the service
 * channel (`neondl_downloads`), so it replaces the service summary in place
 * instead of adding a second row. When nothing downloads, the Dart side
 * restores the idle summary through the foreground-task plugin. Completion
 * / failure notifications are separate transient (non-ongoing) rows.
 */
object Notifs {
    const val CH_PROGRESS = "neondl_progress"
    const val CH_DONE = "neondl_done"
    /** Channel of the flutter_foreground_task service notification (must
     * match the channelId in Services.init / services.dart). */
    const val CH_FGS = "neondl_downloads"
    const val GROUP = "com.neondl.neondl.DOWNLOADS"
    const val ID_PROGRESS = 1
    const val ID_RESULT = 2
    const val ID_SUMMARY = 9000
    const val ACTION = "com.neondl.neondl.NOTIF_ACTION"
    const val OPEN_FILE = "com.neondl.neondl.OPEN_FILE"
    const val OPEN_TASK = "com.neondl.neondl.OPEN_TASK"
    private const val ACCENT = 0xFF22D3EE.toInt()

    /** Lock-screen visibility of download notifications (Settings →
     * اعلان‌ها). true = show details (VISIBILITY_PUBLIC), false = hide them
     * (VISIBILITY_PRIVATE: the row shows, content hidden). Updated by
     * [applySettings] and by every `progress` call from Dart. */
    @Volatile
    var lockVisible = true
        private set

    private const val PREFS = "neondl_notif"
    private const val KEY_DONE_CHANNEL = "done_channel"
    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Id of the completion channel currently in use (see [applySettings]).
     * The default config keeps the legacy [CH_DONE] id. */
    fun doneChannelId(ctx: Context): String = prefs(ctx).getString(KEY_DONE_CHANNEL, CH_DONE) ?: CH_DONE

    private fun nm(ctx: Context) = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    fun channels(ctx: Context, progressName: String, doneName: String, fgsName: String? = null) {
        if (Build.VERSION.SDK_INT < 26) return
        // The merged progress row is posted on the service channel. Normally
        // flutter_foreground_task creates it when the service starts; create it
        // here too (same id/importance) so the row is not dropped if the
        // service has not started yet or its start was refused. Left alone
        // when it exists, so the plugin's / user's settings win.
        if (fgsName != null && nm(ctx).getNotificationChannel(CH_FGS) == null) {
            val f = NotificationChannel(CH_FGS, fgsName, NotificationManager.IMPORTANCE_LOW).apply {
                description = "NeonDL download progress"; setShowBadge(false); enableVibration(false); setSound(null, null)
            }
            nm(ctx).createNotificationChannel(f)
        }
        val p = NotificationChannel(CH_PROGRESS, progressName, NotificationManager.IMPORTANCE_LOW).apply {
            setShowBadge(false); enableVibration(false); setSound(null, null)
        }
        nm(ctx).createNotificationChannel(p)
        // The completion channel id depends on the user's notification
        // settings (see applySettings): only create the legacy id when it
        // is the one in use, otherwise creating it would un-delete a
        // channel the user moved away from. applySettings (called from Dart
        // right after init) creates the right one.
        if (doneChannelId(ctx) == CH_DONE) {
            val d = NotificationChannel(CH_DONE, doneName, NotificationManager.IMPORTANCE_DEFAULT).apply {
                setShowBadge(true); lightColor = Color.CYAN
            }
            nm(ctx).createNotificationChannel(d)
        }
    }

    /**
     * Applies the notification settings (Settings → اعلان‌ها) to the
     * completion channel. Android restores a deleted channel's settings when
     * it is recreated with the same id, so a changed sound/vibration config
     * gets a NEW channel id (the previous one is deleted); the default
     * config keeps the legacy `neondl_done` id, so existing installs see no
     * churn. Completion AND failure notifications share this channel, so
     * they inherit the same sound/vibration.
     */
    fun applySettings(ctx: Context, sound: Boolean, vibrate: Boolean, soundUri: String?, doneName: String, lockVisible: Boolean) {
        this.lockVisible = lockVisible
        if (Build.VERSION.SDK_INT < 26) return
        val m = nm(ctx)
        val resolved = if (sound && !soundUri.isNullOrEmpty()) resolveCustomSound(ctx, soundUri) else null
        val id = when {
            !sound && !vibrate -> "${CH_DONE}_s0v0"
            !sound && vibrate -> "${CH_DONE}_s0v1"
            sound && vibrate && resolved == null -> "${CH_DONE}_s1v1"
            sound && !vibrate && resolved == null -> CH_DONE
            resolved != null -> "${CH_DONE}_c${abs(resolved.toString().hashCode())}${if (vibrate) "v1" else "v0"}"
            else -> CH_DONE
        }
        val ch = NotificationChannel(id, doneName, NotificationManager.IMPORTANCE_DEFAULT).apply {
            setShowBadge(true)
            lightColor = Color.CYAN
            enableVibration(vibrate)
            if (vibrate) vibrationPattern = longArrayOf(0, 300, 200, 300)
            if (!sound) {
                setSound(null, null)
            } else {
                val uri = resolved ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                setSound(uri, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
            }
        }
        m.createNotificationChannel(ch)
        val prev = doneChannelId(ctx)
        if (prev != id) {
            m.deleteNotificationChannel(prev)
            prefs(ctx).edit().putString(KEY_DONE_CHANNEL, id).apply()
        }
    }

    /**
     * Copies a user-picked audio file (SAF content:// URI from the Settings
     * picker) into the app's files dir and returns a FileProvider URI the
     * system notification player can read. Returns null on any failure —
     * the caller then falls back to the default sound (the stored URI is
     * kept, so a later apply retries the copy).
     */
    private fun resolveCustomSound(ctx: Context, safUri: String): Uri? {
        return try {
            val src = Uri.parse(safUri)
            val mime = ctx.contentResolver.getType(src)
            val ext = android.webkit.MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
                ?: src.lastPathSegment?.substringAfterLast('.', "")?.takeIf { it.isNotEmpty() } ?: "mp3"
            val dir = File(ctx.filesDir, "notif").apply { mkdirs() }
            dir.listFiles()?.forEach { if (it.name.startsWith("sound.")) it.delete() }
            val dst = File(dir, "sound.$ext")
            ctx.contentResolver.openInputStream(src)?.use { input ->
                dst.outputStream().use { input.copyTo(it) }
            } ?: return null
            val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.files", dst)
            try { ctx.grantUriPermission("com.android.systemui", uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Exception) {}
            try { ctx.grantUriPermission("android", uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Exception) {}
            uri
        } catch (_: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun builder(ctx: Context, ch: String): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, ch) else Notification.Builder(ctx)

    private fun flags() = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

    private fun actionIntent(ctx: Context, act: String, id: String): PendingIntent {
        val i = Intent(ctx, NotifActionReceiver::class.java).setAction(ACTION).putExtra("act", act).putExtra("id", id)
        return PendingIntent.getBroadcast(ctx, ("$act/$id").hashCode(), i, flags())
    }

    private fun openApp(ctx: Context, id: String, path: String?): PendingIntent {
        val i = Intent(ctx, MainActivity::class.java)
            .setAction(if (path != null) OPEN_FILE else OPEN_TASK)
            .putExtra("id", id)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        if (path != null) i.putExtra("path", path)
        return PendingIntent.getActivity(ctx, ("open/$id/${path != null}").hashCode(), i, flags())
    }

    /** Opens the app on the "Refresh link" sheet of task [id]. */
    private fun openRefresh(ctx: Context, id: String): PendingIntent {
        val i = Intent(ctx, MainActivity::class.java)
            .setAction(OPEN_TASK)
            .putExtra("id", id)
            .putExtra("refresh", "1")
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        return PendingIntent.getActivity(ctx, ("refresh/$id").hashCode(), i, flags())
    }

    private fun action(ctx: Context, icon: Int, label: String, act: String, id: String): Notification.Action =
        Notification.Action.Builder(Icon.createWithResource(ctx, icon), label, actionIntent(ctx, act, id)).build()

    /** Progress notification. Two slots:
     * - merged=true: the single foreground-service notification (id [fgsId]
     *   on [CH_FGS], no group). One active download -> its own progress bar
     *   with Pause/Resume/Cancel; several actives -> aggregate progress with
     *   Pause All / Resume All ([pauseAllLabel]/[resumeAllLabel]).
     * - merged=false: the old per-download slot (task id as tag, grouped),
     *   used only for paused tasks while the service is stopped. */
    fun progress(
        ctx: Context, id: String, title: String, text: String, percent: Int, indeterminate: Boolean,
        paused: Boolean, pauseLabel: String, resumeLabel: String, cancelLabel: String, sortKey: String,
        merged: Boolean = false, fgsId: Int = 4242, pauseAllLabel: String? = null, resumeAllLabel: String? = null,
        lockVisible: Boolean? = null,
    ) {
        if (lockVisible != null) this.lockVisible = lockVisible
        val vis = if (this.lockVisible) Notification.VISIBILITY_PUBLIC else Notification.VISIBILITY_PRIVATE
        if (merged) {
            val b = builder(ctx, CH_FGS)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setProgress(100, percent.coerceIn(0, 100), indeterminate)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setColor(ACCENT)
                .setVisibility(vis)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setContentIntent(openApp(ctx, id, null))
            if (pauseAllLabel != null) {
                // Aggregate (several actives): Pause All [+ Resume All].
                b.addAction(action(ctx, android.R.drawable.ic_media_pause, pauseAllLabel, "pauseAll", "all"))
            } else {
                // Single active download: its own Pause/Resume + Cancel.
                if (paused) b.addAction(action(ctx, android.R.drawable.ic_media_play, resumeLabel, "resume", id))
                else b.addAction(action(ctx, android.R.drawable.ic_media_pause, pauseLabel, "pause", id))
                b.addAction(action(ctx, android.R.drawable.ic_menu_close_clear_cancel, cancelLabel, "cancel", id))
            }
            // Resume All also in single mode when other downloads are paused
            // (their own rows are folded into this one while it runs).
            if (resumeAllLabel != null) b.addAction(action(ctx, android.R.drawable.ic_media_play, resumeAllLabel, "resumeAll", "all"))
            nm(ctx).cancel(id, ID_RESULT)
            nm(ctx).notify(fgsId, b.build())
            return
        }
        val b = builder(ctx, CH_PROGRESS)
            .setSmallIcon(if (paused) android.R.drawable.ic_media_pause else android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setProgress(100, percent.coerceIn(0, 100), indeterminate)
            .setOngoing(!paused)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setColor(ACCENT)
            .setVisibility(vis)
            .setGroup(GROUP)
            .setSortKey(sortKey)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setContentIntent(openApp(ctx, id, null))
        if (Build.VERSION.SDK_INT >= 26) b.setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
        if (paused) b.addAction(action(ctx, android.R.drawable.ic_media_play, resumeLabel, "resume", id))
        else b.addAction(action(ctx, android.R.drawable.ic_media_pause, pauseLabel, "pause", id))
        b.addAction(action(ctx, android.R.drawable.ic_menu_close_clear_cancel, cancelLabel, "cancel", id))
        nm(ctx).cancel(id, ID_RESULT)
        nm(ctx).notify(id, ID_PROGRESS, b.build())
    }

    /** Completion (tap opens the file) or failure (tap opens the app, with Retry).
     * Standalone (no group): the group summary no longer exists. */
    fun result(ctx: Context, id: String, title: String, text: String, success: Boolean, path: String?, retryLabel: String?,
               refreshLabel: String? = null) {
        val b = builder(ctx, doneChannelId(ctx))
            .setSmallIcon(if (success) android.R.drawable.stat_sys_download_done else android.R.drawable.stat_notify_error)
            .setContentTitle(title)
            .setContentText(text)
            .setAutoCancel(true)
            .setColor(if (success) 0xFF4ADE80.toInt() else 0xFFF87171.toInt())
            .setVisibility(if (lockVisible) Notification.VISIBILITY_PUBLIC else Notification.VISIBILITY_PRIVATE)
            .setCategory(if (success) Notification.CATEGORY_STATUS else Notification.CATEGORY_ERROR)
            .setContentIntent(openApp(ctx, id, if (success) path else null))
        if (!success && retryLabel != null) b.addAction(action(ctx, android.R.drawable.ic_popup_sync, retryLabel, "retry", id))
        // v1.8: link expired -> "Refresh link" opens the app on the task's refresh sheet.
        if (!success && refreshLabel != null) {
            b.addAction(Notification.Action.Builder(Icon.createWithResource(ctx, android.R.drawable.ic_menu_edit),
                refreshLabel, openRefresh(ctx, id)).build())
        }
        nm(ctx).cancel(id, ID_PROGRESS)
        nm(ctx).notify(id, ID_RESULT, b.build())
    }

    fun cancel(ctx: Context, id: String) {
        nm(ctx).cancel(id, ID_PROGRESS)
        nm(ctx).cancel(id, ID_RESULT)
    }

    fun cancelProgress(ctx: Context, id: String) = nm(ctx).cancel(id, ID_PROGRESS)

    /** Removes a merged progress notification left in the service slot when
     * the foreground service is not running (e.g. its start was refused in the
     * background). While the service runs the slot carries
     * FLAG_FOREGROUND_SERVICE and the system ignores app cancels, so this
     * never removes the live service notification. */
    fun cancelSlot(ctx: Context, slotId: Int) = nm(ctx).cancel(slotId)

    /** Group summary. No longer posted in normal operation (the merged
     * foreground-service notification is the summary now); kept so Dart can
     * cancel a stale one left by an older version (count 0). */
    fun summary(ctx: Context, title: String, text: String, lines: List<String>, count: Int) {
        if (count <= 0) { nm(ctx).cancel(ID_SUMMARY); return }
        val style = Notification.InboxStyle().setSummaryText(text)
        lines.take(6).forEach { style.addLine(it) }
        val b = builder(ctx, CH_PROGRESS)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(style)
            .setGroup(GROUP)
            .setGroupSummary(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setColor(ACCENT)
            .setContentIntent(openApp(ctx, "", null))
        if (Build.VERSION.SDK_INT >= 26) b.setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
        nm(ctx).notify(ID_SUMMARY, b.build())
    }

    /**
     * False when notifications are off for the whole app, or (Android 8+) when the
     * user blocked the service/progress channel or the per-download channel — either way progress is invisible.
     */
    fun enabled(ctx: Context): Boolean {
        val m = nm(ctx)
        if (!m.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 26) {
            // Progress now lives on the service channel (merged notification);
            // the per-download channel still carries paused rows.
            for (id in listOf(CH_FGS, CH_PROGRESS)) {
                val ch = m.getNotificationChannel(id)
                if (ch != null && ch.importance == NotificationManager.IMPORTANCE_NONE) return false
            }
        }
        return true
    }
}
