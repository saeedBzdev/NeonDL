package com.neondl.neondl

import android.app.Activity
import android.app.Application
import android.os.Bundle
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps one Flutter engine for the whole process. The download manager runs in
 * this engine's Dart isolate, so downloads keep running (under the foreground
 * service) after the activity is closed or swiped away from recents, and the
 * manager auto-resumes saved downloads whenever the process starts (e.g. boot).
 *
 * The `neondl/notify` channel lives here (not in the activity) so download
 * notifications and their action buttons work while no activity exists.
 */
class NeonApp : Application() {
    companion object { const val ENGINE_ID = "neondl_main" }

    private var notify: MethodChannel? = null
    private val pendingActions = mutableListOf<Pair<String, String>>()
    private var dartReady = false

    override fun onCreate() {
        super.onCreate()
        // A widget / tile snapshot that still says "running" belongs to a dead process.
        WidgetState.markProcessStart(this)
        ensureEngine()
        // v1.9: the floating window shows only while no app screen is visible.
        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            private var started = 0
            override fun onActivityStarted(a: Activity) { started++; OverlayController.setAppVisible(this@NeonApp, true) }
            override fun onActivityStopped(a: Activity) {
                started = (started - 1).coerceAtLeast(0)
                if (started == 0) OverlayController.setAppVisible(this@NeonApp, false)
            }
            override fun onActivityCreated(a: Activity, b: Bundle?) {}
            override fun onActivityResumed(a: Activity) {}
            override fun onActivityPaused(a: Activity) {}
            override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
            override fun onActivityDestroyed(a: Activity) {}
        })
        OverlayController.update(this)
    }

    fun ensureEngine(): FlutterEngine {
        FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { return it }
        val engine = FlutterEngine(this)
        // v2.0: Keystore crypto for stored secrets (see Crypto.kt). Registered
        // on the process-wide engine so the manager can encrypt/decrypt while
        // no activity exists; a failure here just leaves secrets in plain text.
        try {
            MethodChannel(engine.dartExecutor.binaryMessenger, "neondl/crypto").setMethodCallHandler(Crypto.handler)
        } catch (_: Exception) {}
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, "neondl/notify")
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "init" -> {
                        Notifs.channels(this, call.argument<String>("progress") ?: "Downloads",
                            call.argument<String>("done") ?: "Finished downloads", call.argument<String>("fgs"))
                        dartReady = true
                        pendingActions.forEach { (a, i) -> ch.invokeMethod("action", mapOf("act" to a, "id" to i)) }
                        pendingActions.clear()
                        result.success(true)
                    }
                    "progress" -> {
                        Notifs.progress(this, call.argument<String>("id")!!, call.argument<String>("title") ?: "",
                            call.argument<String>("text") ?: "", call.argument<Int>("percent") ?: 0,
                            call.argument<Boolean>("indeterminate") ?: false, call.argument<Boolean>("paused") ?: false,
                            call.argument<String>("pause") ?: "Pause", call.argument<String>("resume") ?: "Resume",
                            call.argument<String>("cancel") ?: "Cancel", call.argument<String>("sort") ?: "",
                            merged = call.argument<Boolean>("merged") ?: false,
                            fgsId = call.argument<Int>("fgsId") ?: 4242,
                            pauseAllLabel = call.argument<String>("pauseAll"),
                            resumeAllLabel = call.argument<String>("resumeAll"),
                            lockVisible = call.argument<Boolean>("lockVisible"))
                        result.success(true)
                    }
                    "applyNotifSettings" -> {
                        Notifs.applySettings(this, call.argument<Boolean>("sound") ?: true,
                            call.argument<Boolean>("vibrate") ?: false, call.argument<String>("soundUri"),
                            call.argument<String>("doneName") ?: "Finished downloads",
                            call.argument<Boolean>("lockVisible") ?: true)
                        result.success(true)
                    }
                    "result" -> {
                        Notifs.result(this, call.argument<String>("id")!!, call.argument<String>("title") ?: "",
                            call.argument<String>("text") ?: "", call.argument<Boolean>("success") ?: true,
                            call.argument<String>("path"), call.argument<String>("retry"),
                            call.argument<String>("refresh"))
                        result.success(true)
                    }
                    "cancel" -> { Notifs.cancel(this, call.argument<String>("id")!!); result.success(true) }
                    "cancelSlot" -> { Notifs.cancelSlot(this, call.argument<Int>("id") ?: 4242); result.success(true) }
                    "cancelProgress" -> { Notifs.cancelProgress(this, call.argument<String>("id")!!); result.success(true) }
                    "summary" -> {
                        Notifs.summary(this, call.argument<String>("title") ?: "", call.argument<String>("text") ?: "",
                            call.argument<List<String>>("lines") ?: emptyList(), call.argument<Int>("count") ?: 0)
                        result.success(true)
                    }
                    "enabled" -> result.success(Notifs.enabled(this))
                    // v1.8: home-screen widget + Quick Settings tile snapshot (lib/widget_bridge.dart).
                    "widget" -> { WidgetState.save(this, call.argument<String>("json") ?: "{}"); result.success(true) }
                    // v1.9: floating window switch (Settings / startup sync).
                    "overlaySet" -> {
                        OverlayController.setEnabled(this, call.argument<Boolean>("enabled") ?: false)
                        result.success(OverlayController.canDraw(this))
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("notify", e.message, null)
            }
        }
        notify = ch
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
        return engine
    }

    /** Forwards a notification button press to the download manager in Dart. */
    fun sendNotifAction(act: String, id: String) {
        val ch = notify
        if (ch == null || !dartReady) { pendingActions.add(act to id); return }
        ch.invokeMethod("action", mapOf("act" to act, "id" to id))
    }
}
