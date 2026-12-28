package com.neondl.neondl

import android.annotation.SuppressLint
import android.content.ComponentName
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Use the process-wide engine created by NeonApp and keep it alive when the activity dies.
    override fun getCachedEngineId(): String {
        (application as NeonApp).ensureEngine()
        return NeonApp.ENGINE_ID
    }
    override fun shouldDestroyEngineWithHost(): Boolean = false

    private var pickResult: MethodChannel.Result? = null
    private var pickAudioResult: MethodChannel.Result? = null
    private var saveResult: MethodChannel.Result? = null
    private var pendingSaveText: String? = null

    companion object {
        private const val REQ_PICK_TXT = 4711; private const val MAX_TXT = 8 * 1024 * 1024
        private const val REQ_PICK_AUDIO = 4712
        private const val REQ_SAVE_TXT = 4713

        // Shares / notification taps are kept process-wide (not per activity instance) because
        // the Flutter engine outlives every activity. Until Dart has pulled once (takeShared /
        // takeOpen at startup) they wait here; afterwards each one is pushed to Dart right away.
        // v1.5.1 kept them in the activity and Dart pulled only once per process, so a share that
        // created a new activity instance (another app's task) was never delivered.
        private val pendingShared = ArrayList<String>()
        private val pendingOpen = ArrayList<Map<String, String?>>()
        @Volatile private var dartPulledShared = false
        @Volatile private var dartPulledOpen = false
        // v1.8: widget "Add" / "Add from clipboard" tile.
        @Volatile private var pendingAdd = false
        @Volatile private var dartPulledAdd = false
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Re-created after process death or relaunched from Recents: the intent is the old share
        // that was already handled — don't open it a second time.
        val fromHistory = ((intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        if (savedInstanceState == null && !fromHistory) handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        FileOpener.resumePendingInstall(this)
    }

    private fun systemChannel(): MethodChannel? =
        flutterEngine?.let { MethodChannel(it.dartExecutor.binaryMessenger, "neondl/system") }

    private fun handleIntent(i: Intent?) {
        val ch = systemChannel()
        extractShared(i)?.let { s ->
            if (dartPulledShared && ch != null) ch.invokeMethod("shared", s) else pendingShared.add(s)
        }
        extractOpen(i)?.let { o ->
            if (dartPulledOpen && ch != null) ch.invokeMethod("open", o) else pendingOpen.add(o)
        }
        if (i?.action == NeonWidgetProvider.ACTION_ADD) {
            if (dartPulledAdd && ch != null) ch.invokeMethod("add", null) else pendingAdd = true
        }
    }

    /** Tap on a download notification: open the finished file / the task. */
    private fun extractOpen(i: Intent?): Map<String, String?>? = when (i?.action) {
        Notifs.OPEN_FILE, Notifs.OPEN_TASK -> mapOf("id" to i.getStringExtra("id"), "path" to i.getStringExtra("path"),
            "refresh" to i.getStringExtra("refresh"))
        else -> null
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_AUDIO) {
            val r = pickAudioResult ?: return
            pickAudioResult = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) { r.success(null); return }
            try { contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Exception) {}
            val name = displayName(uri)
            r.success(mapOf("uri" to uri.toString(), "name" to name))
            return
        }
        if (requestCode == REQ_SAVE_TXT) {
            val r = saveResult ?: return
            saveResult = null
            val text = pendingSaveText ?: ""
            pendingSaveText = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) { r.success(false); return }
            Thread {
                val ok = try {
                    val out = contentResolver.openOutputStream(uri, "wt") ?: throw Exception("no output stream")
                    out.use { it.write(text.toByteArray(Charsets.UTF_8)) }
                    true
                } catch (e: Exception) { false }
                runOnUiThread { r.success(ok) }
            }.start()
            return
        }
        if (requestCode != REQ_PICK_TXT) return
        val r = pickResult ?: return
        pickResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) { r.success(null); return }
        Thread {
            val out = try {
                contentResolver.openInputStream(uri)?.use { input ->
                    val buf = java.io.ByteArrayOutputStream()
                    val chunk = ByteArray(64 * 1024)
                    while (buf.size() < MAX_TXT) {
                        val n = input.read(chunk)
                        if (n < 0) break
                        buf.write(chunk, 0, n)
                    }
                    decodeText(buf.toByteArray())
                }
            } catch (e: Exception) { null }
            runOnUiThread { if (out == null) r.error("read", "cannot read file", null) else r.success(out) }
        }.start()
    }

    /** UTF-8 by default; honours UTF-8 / UTF-16 byte-order marks. */
    private fun decodeText(b: ByteArray): String = when {
        b.size >= 3 && b[0] == 0xEF.toByte() && b[1] == 0xBB.toByte() && b[2] == 0xBF.toByte() ->
            String(b, 3, b.size - 3, Charsets.UTF_8)
        b.size >= 2 && b[0] == 0xFF.toByte() && b[1] == 0xFE.toByte() -> String(b, 2, b.size - 2, Charsets.UTF_16LE)
        b.size >= 2 && b[0] == 0xFE.toByte() && b[1] == 0xFF.toByte() -> String(b, 2, b.size - 2, Charsets.UTF_16BE)
        else -> String(b, Charsets.UTF_8)
    }

    @Suppress("DEPRECATION")
    private fun pickTextFile(result: MethodChannel.Result) {
        pickResult?.success(null)
        pickResult = result
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("text/plain")
            .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("text/plain"))
        try { startActivityForResult(i, REQ_PICK_TXT) } catch (e: Exception) {
            // Fallback for devices without a DocumentsUI handler for OPEN_DOCUMENT
            try {
                startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("text/plain"), REQ_PICK_TXT)
            } catch (e2: Exception) { pickResult = null; result.error("picker", "no file picker", null) }
        }
    }

    /** Backup picker (v1.8.5): like pickTextFile but also accepts JSON, so a
     * NeonDL backup (.json) is selectable. Reuses REQ_PICK_TXT / pickResult,
     * so the chosen file's text comes back the same way. */
    @Suppress("DEPRECATION")
    private fun pickBackupFile(result: MethodChannel.Result) {
        pickResult?.success(null)
        pickResult = result
        val types = arrayOf("application/json", "text/plain")
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, types)
        try { startActivityForResult(i, REQ_PICK_TXT) } catch (e: Exception) {
            try {
                startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                    .putExtra(Intent.EXTRA_MIME_TYPES, types), REQ_PICK_TXT)
            } catch (e2: Exception) { pickResult = null; result.error("picker", "no file picker", null) }
        }
    }

    /** Save-text dialog (v1.8.5, backup export): SAF ACTION_CREATE_DOCUMENT
     * with a suggested [name]; the user picks where the file goes and the
     * [text] is written there as UTF-8. Returns true when written, false
     * when cancelled or the write failed. */
    @Suppress("DEPRECATION")
    private fun saveTextFile(name: String?, text: String?, result: MethodChannel.Result) {
        saveResult?.success(false)
        saveResult = result
        pendingSaveText = text ?: ""
        val i = Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/json")
            .putExtra(Intent.EXTRA_TITLE, name ?: "NeonDL-backup.json")
        try { startActivityForResult(i, REQ_SAVE_TXT) } catch (e: Exception) {
            saveResult = null; pendingSaveText = null; result.success(false)
        }
    }

    /** Display name of a SAF document (OpenableColumns.DISPLAY_NAME), or the
     * last path segment as a fallback. Used for the custom notification
     * sound picker so Settings can show the chosen file's name. */
    private fun displayName(uri: android.net.Uri): String {
        try {
            contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val i = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                    if (i >= 0) return c.getString(i) ?: ""
                }
            }
        } catch (_: Exception) {}
        return uri.lastPathSegment ?: ""
    }

    /** Audio picker for the custom completion-notification sound (Settings →
     * اعلان‌ها). SAF ACTION_OPEN_DOCUMENT, "audio/ *" (any audio). Returns {'uri', 'name'}
     * (the SAF content:// URI is persisted in settings; the native side
     * copies the file when the channel is applied). Null when cancelled. */
    @Suppress("DEPRECATION")
    private fun pickAudioFile(result: MethodChannel.Result) {
        pickAudioResult?.success(null)
        pickAudioResult = result
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("audio/*")
        try { startActivityForResult(i, REQ_PICK_AUDIO) } catch (e: Exception) {
            // Fallback for devices without a DocumentsUI handler for OPEN_DOCUMENT
            try {
                startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("audio/*"), REQ_PICK_AUDIO)
            } catch (e2: Exception) { pickAudioResult = null; result.error("picker", "no file picker", null) }
        }
    }

    private fun extractShared(i: Intent?): String? = when (i?.action) {
        // EXTRA_TEXT may be a CharSequence (e.g. a Spanned from some apps): getStringExtra() is null then.
        Intent.ACTION_SEND -> (i.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            ?: i.getStringExtra(Intent.EXTRA_SUBJECT))?.takeIf { it.isNotBlank() }
        // v2.0: ACTION_VIEW is only accepted for magnet: links (the manifest
        // filter is magnet-only). A VIEW/SEND "open with" of a local file from
        // another app is ignored — NeonDL's private downloads must not be
        // readable through this activity.
        Intent.ACTION_VIEW -> i.dataString?.takeIf { it.startsWith("magnet:", ignoreCase = true) }
        else -> null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "neondl/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    "requestIgnoreBatteryOptimizations" -> result.success(openBatterySettings())
                    "openAutostart" -> result.success(openMiuiAutostart())
                    "openAppSettings" -> result.success(tryStart(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:$packageName"))))
                    "openNotificationSettings" -> result.success(openNotificationSettings())
                    "openUrl" -> result.success(openUrl(call.argument<String>("url")))
                    "appVersion" -> result.success(appVersion())
                    "takeShared" -> {
                        dartPulledShared = true
                        result.success(pendingShared.lastOrNull()); pendingShared.clear()
                    }
                    "takeOpen" -> {
                        dartPulledOpen = true
                        result.success(pendingOpen.lastOrNull()); pendingOpen.clear()
                    }
                    "takeAdd" -> {
                        dartPulledAdd = true
                        result.success(pendingAdd); pendingAdd = false
                    }
                    "widget" -> { WidgetState.save(applicationContext, call.argument<String>("json") ?: "{}"); result.success(true) }
                    "openFile" -> result.success(FileOpener.open(this, call.argument<String>("path"),
                        call.argument<String>("mime"), call.argument<String>("title")))
                    "pickTextFile" -> pickTextFile(result)
                    "pickBackupFile" -> pickBackupFile(result)
                    "saveTextFile" -> saveTextFile(call.argument<String>("name"), call.argument<String>("text"), result)
                    "pickAudioFile" -> pickAudioFile(result)
                    "networkType" -> result.success(networkType())
                    "manufacturer" -> result.success(Build.MANUFACTURER ?: "")
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    // v2.0: native library dir — where jniLibs libaria2.so (the aria2
                    // engine binary) was unpacked by the package manager.
                    "nativeLibDir" -> result.success(applicationInfo.nativeLibraryDir)
                    "publicDownloads" -> result.success(
                        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS).absolutePath)
                    // v1.9: floating window (SYSTEM_ALERT_WINDOW, opt-in).
                    "overlayCanDraw" -> result.success(OverlayController.canDraw(this))
                    "overlayRequest" -> result.success(requestOverlayPermission())
                    "overlaySet" -> {
                        val on = call.argument<Boolean>("enabled") ?: false
                        OverlayController.setEnabled(this, on)
                        result.success(OverlayController.canDraw(this))
                    }
                    // v1.9: built-in browser — ad blocking + desktop mode on the native WebView.
                    "adblockHosts" -> {
                        AdBlockWeb.setHosts(call.argument<List<String>>("hosts") ?: emptyList())
                        result.success(AdBlockWeb.hostCount())
                    }
                    // v1.9.1: the hooks never take the app down (Throwable, not just
                    // Exception); a failure means a working browser without blocking.
                    "browserAttach" -> result.success(try {
                        AdBlockWeb.attach(flutterEngine,
                            (call.argument<Number>("id") ?: -1).toLong(), call.argument<Boolean>("adblock") ?: false)
                    } catch (t: Throwable) { false })
                    "browserDesktop" -> result.success(try {
                        AdBlockWeb.setDesktop(flutterEngine,
                            (call.argument<Number>("id") ?: -1).toLong(), call.argument<Boolean>("desktop") ?: false)
                    } catch (t: Throwable) { false })
                    "adblockCount" -> result.success(AdBlockWeb.count((call.argument<Number>("id") ?: -1).toLong()))
                    "adblockReset" -> { AdBlockWeb.reset((call.argument<Number>("id") ?: -1).toLong()); result.success(true) }
                    "browserDetach" -> { AdBlockWeb.detach((call.argument<Number>("id") ?: -1).toLong()); result.success(true) }
                    "scanFile" -> {
                        val path = call.argument<String>("path")
                        if (path != null) MediaScannerConnection.scanFile(this, arrayOf(path), null, null)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Opens "Display over other apps" for NeonDL (Android 6+). */
    private fun requestOverlayPermission(): Boolean {
        if (OverlayController.canDraw(this)) return true
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return tryStart(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
    }

    /** Active network transport for the download network-mode setting. */
    private fun networkType(): String {
        return try {
            val cm = getSystemService(CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
            val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return "none"
            val t = transportOf(caps)
            if (t != "vpn") return t
            // A VPN (e.g. NeonVPN) is the active network: look through to the
            // physical network underneath. Android prefers Wi-Fi over cellular
            // for the default network, so Wi-Fi wins when both are up.
            var under = "vpn"
            @Suppress("DEPRECATION")
            for (n in cm.allNetworks) {
                val c = cm.getNetworkCapabilities(n) ?: continue
                if (c.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN)) continue
                if (!c.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET)) continue
                if (!c.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED)) continue
                val k = transportOf(c)
                if (k == "wifi" || k == "ethernet") return k
                if (k == "mobile") under = k
            }
            under
        } catch (e: Exception) {
            "other"
        }
    }

    private fun transportOf(caps: android.net.NetworkCapabilities): String = when {
        // A VPN's capabilities may also list its underlying transport; the
        // physical transport is what matters for Wi-Fi-only / data-only.
        caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
        caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
        caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
        caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
        else -> "other"
    }

    /** Opens an http(s) link with whatever handles it (e.g. Telegram for t.me, else the browser). */
    private fun openUrl(url: String?): Boolean {
        val u = url?.let { Uri.parse(it) } ?: return false
        if (u.scheme != "https" && u.scheme != "http") return false
        return tryStart(Intent(Intent.ACTION_VIEW, u).addCategory(Intent.CATEGORY_BROWSABLE))
    }

    private fun appVersion(): Map<String, Any>? = try {
        val pi = if (Build.VERSION.SDK_INT >= 33)
            packageManager.getPackageInfo(packageName, android.content.pm.PackageManager.PackageInfoFlags.of(0))
        else @Suppress("DEPRECATION") packageManager.getPackageInfo(packageName, 0)
        val code = if (Build.VERSION.SDK_INT >= 28) pi.longVersionCode.toInt() else @Suppress("DEPRECATION") pi.versionCode
        mapOf("name" to (pi.versionName ?: ""), "code" to code)
    } catch (e: Exception) { null }

    /** Per-app notification settings (Android 8+), falling back to the app details page. */
    private fun openNotificationSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= 26 &&
            tryStart(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))) return true
        return tryStart(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
    }

    private fun tryStart(i: Intent): Boolean = try {
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK); startActivity(i); true
    } catch (e: Exception) { false }

    private fun openMiuiAutostart(): Boolean {
        val i = Intent().setComponent(ComponentName("com.miui.securitycenter",
            "com.miui.permcenter.autostart.AutoStartManagementActivity"))
        return tryStart(i) || tryStart(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:$packageName")))
    }

    @SuppressLint("BatteryLife")
    private fun openBatterySettings(): Boolean =
        tryStart(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            || tryStart(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
}
