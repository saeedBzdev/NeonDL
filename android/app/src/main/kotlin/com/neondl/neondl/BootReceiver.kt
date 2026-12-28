package com.neondl.neondl

import android.app.AlarmManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import java.io.File

/**
 * Boot / package-replace: resumes saved downloads after a reboot.
 *
 * v2.0 fail-safe behaviour:
 *  - The engine (and with it the download manager) only starts when the
 *    persisted task list actually has pending downloads (queued / scheduled /
 *    downloading / waiting). After a clean finish there is nothing to resume,
 *    so we never hold a foreground service slot (Android 15's 6-hour FGS cap).
 *  - If starting the engine here is not permitted (some OEMs block receivers
 *    from long work), an exact-and-allow-while-idle AlarmManager alarm is set
 *    a few seconds out: starting the process from an alarm is allowed, so the
 *    resume still happens.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != Intent.ACTION_BOOT_COMPLETED && action != Intent.ACTION_MY_PACKAGE_REPLACED &&
            action != BOOT_RESUME_ACTION) return
        val app = context.applicationContext as? NeonApp ?: return
        if (hasPendingDownloads(context)) {
            // Starting the process boots the Flutter engine, which resumes the
            // saved queue (DownloadManager.init re-queues interrupted tasks).
            try {
                app.ensureEngine()
            } catch (_: Exception) {
                scheduleResume(context)
            }
        } else {
            // Nothing to resume: schedule nothing, start nothing.
            WidgetState.markProcessStart(context)
        }
    }

    /** True when the persisted task list still has work to do. The store's
     *  tasks.json lives in the app's private support dir (path_provider's
     *  getApplicationSupportDirectory). Any read failure is treated as
     *  "unknown" → resume anyway (fail-open for a working app). */
    private fun hasPendingDownloads(context: Context): Boolean = try {
        val supportDirs = listOfNotNull(
            context.getExternalFilesDir(null)?.parentFile,
            File(context.filesDir, "app_support"),
            File(context.filesDir.parentFile, "files/app_support"),
        )
        val tasks = supportDirs.map { File(it, "tasks.json") }.firstOrNull { it.exists() }
            ?: return true // cannot tell → assume there are pending downloads
        val j = tasks.readText()
        j.contains("\"status\":\"queued\"") || j.contains("\"status\": \"queued\"") ||
            j.contains("\"status\":\"scheduled\"") || j.contains("\"status\": \"scheduled\"") ||
            j.contains("\"status\":\"downloading\"") || j.contains("\"status\": \"downloading\"") ||
            j.contains("\"status\":\"waiting\"") || j.contains("\"status\": \"waiting\"")
    } catch (_: Exception) {
        true
    }

    /** Belt and braces: exact alarm a few seconds out restarts the process if
     *  the receiver's direct engine start was not allowed. */
    private fun scheduleResume(context: Context) {
        try {
            val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val pi = android.app.PendingIntent.getBroadcast(
                context, 1011,
                Intent(context, BootReceiver::class.java).setAction(BOOT_RESUME_ACTION),
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) android.app.PendingIntent.FLAG_IMMUTABLE else 0),
            )
            val trigger = android.os.SystemClock.elapsedRealtime() + 5_000
            if (Build.VERSION.SDK_INT >= 23) {
                am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, trigger, pi)
            } else {
                am.setExact(AlarmManager.ELAPSED_REALTIME_WAKEUP, trigger, pi)
            }
        } catch (_: Exception) {}
    }

    companion object { const val BOOT_RESUME_ACTION = "com.neondl.neondl.BOOT_RESUME" }
}
