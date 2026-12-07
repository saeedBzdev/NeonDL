package com.neondl.neondl

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews

/**
 * v1.8 — home-screen widget (RemoteViews, resizable, dark neon glass):
 * number of active downloads, total speed, up to 3 active items with
 * name + progress bar + percent, and Pause all / Resume all / Add buttons.
 *
 * Pause all / Resume all go through the same path as the merged
 * notification's buttons: [NeonApp.sendNotifAction] → Dart
 * DownloadNotifications.handleAction, on the cached engine that lives as
 * long as the process (started here when needed) — no Flutter UI needed.
 * Add opens MainActivity with [ACTION_ADD] (add sheet, link from clipboard).
 */
class NeonWidgetProvider : AppWidgetProvider() {
    companion object {
        const val ACTION_WIDGET = "com.neondl.neondl.WIDGET_ACTION"
        const val ACTION_ADD = "com.neondl.neondl.ADD"

        private val ITEM = intArrayOf(R.id.w_item0, R.id.w_item1, R.id.w_item2)
        private val NAME = intArrayOf(R.id.w_name0, R.id.w_name1, R.id.w_name2)
        private val PCT = intArrayOf(R.id.w_pct0, R.id.w_pct1, R.id.w_pct2)
        private val BAR = intArrayOf(R.id.w_bar0, R.id.w_bar1, R.id.w_bar2)

        private fun flags() = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

        fun addIntent(ctx: Context): Intent = Intent(ctx, MainActivity::class.java)
            .setAction(ACTION_ADD)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

        private fun actionPi(ctx: Context, act: String): PendingIntent {
            val i = Intent(ctx, NeonWidgetProvider::class.java).setAction(ACTION_WIDGET).putExtra("act", act)
            return PendingIntent.getBroadcast(ctx, "widget/$act".hashCode(), i, flags())
        }

        /** How many item rows fit the widget's current height. */
        private fun maxItems(mgr: AppWidgetManager, id: Int): Int {
            val h = try { mgr.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 180) } catch (_: Exception) { 180 }
            return when {
                h < 120 -> 1
                h < 170 -> 2
                else -> 3
            }
        }

        fun render(ctx: Context, mgr: AppWidgetManager, ids: IntArray) {
            val s = WidgetState.read(ctx)
            for (id in ids) {
                try { mgr.updateAppWidget(id, build(ctx, s, maxItems(mgr, id))) } catch (_: Exception) {}
            }
        }

        private fun build(ctx: Context, s: WidgetState.State, max: Int): RemoteViews {
            // Two copies of the layout instead of setLayoutDirection(): the app's
            // own language decides RTL (fa/ar), not the system locale.
            val v = RemoteViews(ctx.packageName, if (s.rtl) R.layout.neondl_widget_rtl else R.layout.neondl_widget)
            v.setTextViewText(R.id.w_title, s.label(ctx, "title", R.string.widget_title))
            v.setTextViewText(R.id.w_sub,
                if (s.active > 0) "${s.label(ctx, "active", R.string.widget_title)} · ${s.speed}"
                else if (s.resumable) s.label(ctx, "paused", R.string.widget_paused)
                else s.label(ctx, "idle", R.string.widget_idle))
            v.setViewVisibility(R.id.w_empty, if (s.items.isEmpty()) View.VISIBLE else View.GONE)
            v.setTextViewText(R.id.w_empty, s.label(ctx, "none", R.string.widget_none))
            for (i in 0 until 3) {
                val item = s.items.getOrNull(i)
                if (item == null || i >= max) { v.setViewVisibility(ITEM[i], View.GONE); continue }
                v.setViewVisibility(ITEM[i], View.VISIBLE)
                v.setTextViewText(NAME[i], item.name)
                v.setTextViewText(PCT[i], item.line)
                v.setProgressBar(BAR[i], 100, item.pct, item.indeterminate)
            }
            val hidden = (s.items.size - max).coerceAtLeast(0) + s.more
            v.setViewVisibility(R.id.w_more, if (hidden > 0) View.VISIBLE else View.GONE)
            if (hidden > 0) v.setTextViewText(R.id.w_more, "+$hidden")
            // Pause all while something runs, Resume all when something is paused / failed.
            v.setViewVisibility(R.id.w_pause, if (s.running) View.VISIBLE else View.GONE)
            v.setViewVisibility(R.id.w_resume, if (s.resumable) View.VISIBLE else View.GONE)
            v.setContentDescription(R.id.w_pause, s.label(ctx, "pauseAll", R.string.widget_pause_all))
            v.setContentDescription(R.id.w_resume, s.label(ctx, "resumeAll", R.string.widget_resume_all))
            v.setContentDescription(R.id.w_add, s.label(ctx, "add", R.string.widget_add))
            v.setOnClickPendingIntent(R.id.w_pause, actionPi(ctx, "pauseAll"))
            v.setOnClickPendingIntent(R.id.w_resume, actionPi(ctx, "resumeAll"))
            v.setOnClickPendingIntent(R.id.w_add,
                PendingIntent.getActivity(ctx, "widget/add".hashCode(), addIntent(ctx), flags()))
            val open = Intent(ctx, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            v.setOnClickPendingIntent(R.id.root, PendingIntent.getActivity(ctx, "widget/open".hashCode(), open, flags()))
            return v
        }
    }

    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray) = render(ctx, mgr, ids)

    override fun onAppWidgetOptionsChanged(ctx: Context, mgr: AppWidgetManager, id: Int, newOptions: Bundle?) =
        render(ctx, mgr, intArrayOf(id))

    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action == ACTION_WIDGET) {
            val act = intent.getStringExtra("act") ?: return
            if (act != "pauseAll" && act != "resumeAll") return
            val app = ctx.applicationContext as? NeonApp ?: return
            app.ensureEngine()
            app.sendNotifAction(act, "all")
            return
        }
        super.onReceive(ctx, intent)
    }
}
