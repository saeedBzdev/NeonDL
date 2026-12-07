package com.neondl.neondl

import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * v1.8 — Quick Settings tile "NeonDL": tap = Pause all when something runs,
 * otherwise Resume all (same path as the notification / widget buttons).
 * Active state = something is downloading or queued. Long-press opens the
 * app (MainActivity handles QS_TILE_PREFERENCES).
 */
class NeonTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        update()
    }

    override fun onClick() {
        super.onClick()
        val s = WidgetState.read(this)
        val app = application as? NeonApp ?: return
        app.ensureEngine()
        app.sendNotifAction(if (s.running) "pauseAll" else "resumeAll", "all")
        update(optimisticRunning = !s.running && s.resumable)
    }

    private fun update(optimisticRunning: Boolean? = null) {
        val t = qsTile ?: return
        val s = WidgetState.read(this)
        val running = optimisticRunning ?: s.running
        t.state = if (running) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        t.icon = Icon.createWithResource(this, R.drawable.ic_tile_neondl)
        t.label = getString(R.string.tile_label)
        val sub = when {
            running && s.active > 0 -> "${s.label(this, "active", R.string.tile_label)} · ${s.speed}"
            running -> s.label(this, "pauseAll", R.string.widget_pause_all)
            s.resumable -> s.label(this, "resumeAll", R.string.widget_resume_all)
            else -> s.label(this, "idle", R.string.widget_idle)
        }
        if (Build.VERSION.SDK_INT >= 29) t.subtitle = sub
        t.contentDescription = "${t.label} · $sub"
        t.updateTile()
    }
}

/** v1.8 — optional second tile "Add from clipboard": opens the add sheet,
 * pre-filled with the link on the clipboard. */
class NeonAddTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.let {
            it.state = Tile.STATE_INACTIVE
            it.icon = Icon.createWithResource(this, R.drawable.ic_tile_add)
            it.label = getString(R.string.tile_add_label)
            it.updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        val i = NeonWidgetProvider.addIntent(this)
        val go = Runnable {
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(PendingIntent.getActivity(this, "tile/add".hashCode(), i,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            } else {
                @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated")
                startActivityAndCollapse(i)
            }
        }
        if (isLocked) unlockAndRun(go) else go.run()
    }
}
