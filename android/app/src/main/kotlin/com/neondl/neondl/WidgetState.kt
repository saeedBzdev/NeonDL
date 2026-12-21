package com.neondl.neondl

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.service.quicksettings.TileService
import org.json.JSONObject

/**
 * v1.8 — state shared by the home-screen widget ([NeonWidgetProvider]) and
 * the Quick Settings tiles ([NeonTileService], [NeonAddTileService]).
 *
 * Dart (lib/widget_bridge.dart) pushes a JSON snapshot over `neondl/notify`
 * (method `widget`, NeonApp) — throttled to ≈1 s while downloads run and at
 * once on every state change. It is kept in SharedPreferences so the widget
 * and the tile can draw while the Flutter engine / process is gone.
 */
object WidgetState {
    private const val PREFS = "neondl_widget"
    private const val KEY = "state"
    /** A snapshot that still shows running downloads but is older than this
     * was left by a process that died: shown as idle. Dart heartbeats every 30 s. */
    private const val STALE_MS = 120_000L

    data class Item(val name: String, val pct: Int, val indeterminate: Boolean, val line: String)

    data class State(
        val active: Int,
        val speed: String,
        val running: Boolean,
        val resumable: Boolean,
        val items: List<Item>,
        val more: Int,
        val rtl: Boolean,
        val labels: Map<String, String>,
    ) {
        fun label(ctx: Context, key: String, fallbackRes: Int): String =
            labels[key]?.takeIf { it.isNotEmpty() } ?: ctx.getString(fallbackRes)
    }

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Stores a snapshot from Dart and redraws the widgets and the tile. */
    fun save(ctx: Context, json: String) {
        prefs(ctx).edit().putString(KEY, json).putLong("saved", System.currentTimeMillis()).apply()
        refreshAll(ctx)
    }

    /** Called when the process starts: whatever the last snapshot said was
     * running died with the previous process, so drop the live part until
     * Dart pushes a fresh one. */
    fun markProcessStart(ctx: Context) {
        val raw = prefs(ctx).getString(KEY, null) ?: return
        try {
            val o = JSONObject(raw)
            if (o.optInt("active", 0) > 0 || o.optBoolean("running", false)) {
                o.put("active", 0); o.put("running", false); o.put("items", org.json.JSONArray()); o.put("more", 0)
                prefs(ctx).edit().putString(KEY, o.toString()).apply()
                refreshAll(ctx)
            }
        } catch (_: Exception) {}
    }

    fun read(ctx: Context): State {
        val p = prefs(ctx)
        val raw = p.getString(KEY, null)
        val saved = p.getLong("saved", 0L)
        if (raw == null) return State(0, "", false, false, emptyList(), 0, false, emptyMap())
        return try {
            val o = JSONObject(raw)
            val labels = HashMap<String, String>()
            o.optJSONObject("labels")?.let { l -> l.keys().forEach { k -> labels[k] = l.optString(k) } }
            val stale = System.currentTimeMillis() - saved > STALE_MS
            val arr = o.optJSONArray("items")
            val items = ArrayList<Item>()
            if (arr != null && !stale) for (i in 0 until arr.length()) {
                val it = arr.optJSONObject(i) ?: continue
                items.add(Item(it.optString("name"), it.optInt("pct", 0).coerceIn(0, 100), it.optBoolean("ind", false), it.optString("line")))
            }
            State(
                active = if (stale) 0 else o.optInt("active", 0),
                speed = o.optString("speed", ""),
                running = !stale && o.optBoolean("running", false),
                resumable = o.optBoolean("resumable", false),
                items = items,
                more = if (stale) 0 else o.optInt("more", 0),
                rtl = o.optBoolean("rtl", false),
                labels = labels,
            )
        } catch (_: Exception) {
            State(0, "", false, false, emptyList(), 0, false, emptyMap())
        }
    }

    /** Redraws every placed widget and asks the system to refresh the tiles. */
    fun refreshAll(ctx: Context) {
        try {
            val mgr = AppWidgetManager.getInstance(ctx)
            val ids = mgr.getAppWidgetIds(ComponentName(ctx, NeonWidgetProvider::class.java))
            if (ids.isNotEmpty()) NeonWidgetProvider.render(ctx, mgr, ids)
        } catch (_: Exception) {}
        try {
            TileService.requestListeningState(ctx, ComponentName(ctx, NeonTileService::class.java))
        } catch (_: Exception) {}
        // v1.9: the floating window draws the same snapshot.
        try { OverlayController.update(ctx.applicationContext) } catch (_: Exception) {}
    }
}
