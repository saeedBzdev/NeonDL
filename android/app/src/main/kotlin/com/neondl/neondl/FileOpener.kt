package com.neondl.neondl

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File

/**
 * "Open" for a finished download (v1.6). Replaces the open_filex plugin, whose
 * method channel stopped answering once the activity had been detached from
 * NeonDL's process-wide cached engine (its onDetachedFromActivity() clears the
 * channel handler and onAttachedToActivity() never sets it up again), so the
 * Open button silently did nothing after the first time the activity closed.
 *
 * Returns a status string for the Dart side:
 *  ok | missing | dir | unreadable | noapp | installPermission | error:<msg>
 */
object FileOpener {
    const val APK = "application/vnd.android.package-archive"
    const val ANY = "*/*"

    /** APK waiting for the "install unknown apps" permission (continued in onResume). */
    var pendingApk: String? = null

    fun authority(a: Activity) = "${a.packageName}.files"

    fun open(a: Activity, path: String?, mime: String?, chooserTitle: String?): String {
        if (path.isNullOrEmpty()) return "missing"
        val f = File(path)
        if (!f.exists()) return "missing"
        if (f.isDirectory) return "dir"
        if (!f.canRead()) return "unreadable"
        val type = mime?.trim()?.takeIf { it.isNotEmpty() && it.contains('/') } ?: ANY
        val uri: Uri = try {
            FileProvider.getUriForFile(a, authority(a), f)
        } catch (e: Exception) {
            return "error:${e.javaClass.simpleName}"
        }
        if (type == APK) return install(a, f, uri)

        val view = viewIntent(uri, type, f.name)
        if (type != ANY && resolves(a, view)) {
            // Plain ACTION_VIEW: the system shows its "Open with" picker when several apps
            // can open the type (and honours a default the user picked with "Always").
            return start(a, view)
        }
        // Unknown / unhandled type: let the user pick any app.
        val any = viewIntent(uri, ANY, f.name)
        if (!resolves(a, any)) return "noapp"
        val chooser = Intent.createChooser(any, chooserTitle ?: f.name)
        chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return start(a, chooser)
    }

    private fun viewIntent(uri: Uri, type: String, name: String): Intent =
        Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, type)
            clipData = ClipData.newRawUri(name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

    private fun install(a: Activity, f: File, uri: Uri): String {
        if (Build.VERSION.SDK_INT >= 26 && !a.packageManager.canRequestPackageInstalls()) {
            pendingApk = f.absolutePath
            val i = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${a.packageName}"))
            return if (start(a, i) == "ok") "installPermission" else { pendingApk = null; "noapp" }
        }
        pendingApk = null
        val i = viewIntent(uri, APK, f.name)
        return if (resolves(a, i)) start(a, i) else "noapp"
    }

    /** Called from MainActivity.onResume: continue an install once the permission was granted. */
    fun resumePendingInstall(a: Activity) {
        val p = pendingApk ?: return
        if (Build.VERSION.SDK_INT >= 26 && !a.packageManager.canRequestPackageInstalls()) return
        pendingApk = null
        val f = File(p)
        if (!f.isFile) return
        try { install(a, f, FileProvider.getUriForFile(a, authority(a), f)) } catch (e: Exception) {}
    }

    private fun resolves(a: Activity, i: Intent): Boolean = try {
        val pm = a.packageManager
        val list = if (Build.VERSION.SDK_INT >= 33)
            pm.queryIntentActivities(i, PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()))
        else @Suppress("DEPRECATION") pm.queryIntentActivities(i, PackageManager.MATCH_DEFAULT_ONLY)
        list.isNotEmpty()
    } catch (e: Exception) { true } // can't tell: try to start it and catch the failure

    private fun start(a: Activity, i: Intent): String = try {
        a.startActivity(i); "ok"
    } catch (e: android.content.ActivityNotFoundException) { "noapp" }
    catch (e: Exception) { "error:${e.javaClass.simpleName}" }
}
