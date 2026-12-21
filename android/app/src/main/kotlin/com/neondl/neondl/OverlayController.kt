package com.neondl.neondl

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.provider.Settings
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import kotlin.math.abs

/**
 * v1.9 — floating window over other apps (opt-in, Settings → Floating window).
 *
 * A compact draggable card with the active downloads (name, progress, speed),
 * Pause all / Resume all and Add from clipboard; the "–" button shrinks it to
 * a small neon dot (tap the dot to expand again, drag either to move). Tapping
 * the card's title or a download opens the app. It shows only while the app
 * itself is not on screen and needs the "Display over other apps" permission
 * (SYSTEM_ALERT_WINDOW), which the app asks for with an explanation only when
 * the user turns the option on.
 *
 * Data: the same snapshot the home-screen widget draws ([WidgetState], pushed
 * from Dart by lib/widget_bridge.dart); buttons go through the same path as
 * the widget's ([NeonApp.sendNotifAction], [NeonWidgetProvider.addIntent]).
 * The window lives in the app process (kept alive by the download foreground
 * service while something downloads), so no extra service or notification.
 */
object OverlayController {
    private const val PREFS = "neondl_overlay"

    private var wm: WindowManager? = null
    private var root: FrameLayout? = null
    private var params: WindowManager.LayoutParams? = null
    private var appVisible = false
    private var minimized = false

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun canDraw(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(ctx)

    fun isEnabled(ctx: Context): Boolean = prefs(ctx).getBoolean("enabled", false)

    fun setEnabled(ctx: Context, on: Boolean) {
        prefs(ctx).edit().putBoolean("enabled", on).apply()
        update(ctx.applicationContext)
    }

    /** Called by NeonApp when the app's UI comes to / leaves the screen. */
    fun setAppVisible(ctx: Context, visible: Boolean) {
        appVisible = visible
        update(ctx.applicationContext)
    }

    /** New download snapshot ([WidgetState.save]) or a visibility change. */
    fun update(ctx: Context) {
        val want = isEnabled(ctx) && !appVisible && canDraw(ctx)
        if (!want) { hide(); return }
        try {
            if (root == null) show(ctx)
            render(ctx)
        } catch (_: Exception) {
            hide()
        }
    }

    private fun hide() {
        val r = root ?: return
        try { wm?.removeView(r) } catch (_: Exception) {}
        root = null
    }

    private fun dp(ctx: Context, v: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, ctx.resources.displayMetrics).toInt()

    @Suppress("DEPRECATION")
    private fun show(ctx: Context) {
        val w = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        wm = w
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else WindowManager.LayoutParams.TYPE_PHONE
        val p = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT, type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT)
        p.gravity = Gravity.TOP or Gravity.START
        val pr = prefs(ctx)
        p.x = pr.getInt("x", dp(ctx, 12f))
        p.y = pr.getInt("y", dp(ctx, 160f))
        minimized = pr.getBoolean("min", false)
        params = p
        val r = FrameLayout(ctx)
        root = r
        w.addView(r, p)
    }

    private fun openApp(ctx: Context) {
        val i = Intent(ctx, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try { ctx.startActivity(i) } catch (_: Exception) {}
    }

    private fun action(ctx: Context, act: String) {
        val app = ctx.applicationContext as? NeonApp ?: return
        app.ensureEngine()
        app.sendNotifAction(act, "all")
    }

    private fun setMinimized(ctx: Context, v: Boolean) {
        minimized = v
        prefs(ctx).edit().putBoolean("min", v).apply()
        render(ctx)
    }

    /** Drag to move; a touch that did not move is a click ([onClick]). */
    @SuppressLint("ClickableViewAccessibility")
    private fun draggable(ctx: Context, v: View, onClick: () -> Unit) {
        val slop = ViewConfiguration.get(ctx).scaledTouchSlop
        var sx = 0f; var sy = 0f; var px = 0; var py = 0; var moved = false
        v.setOnTouchListener { _, e ->
            val p = params ?: return@setOnTouchListener false
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { sx = e.rawX; sy = e.rawY; px = p.x; py = p.y; moved = false; true }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - sx; val dy = e.rawY - sy
                    if (moved || abs(dx) > slop || abs(dy) > slop) {
                        moved = true
                        p.x = (px + dx).toInt().coerceAtLeast(0); p.y = (py + dy).toInt().coerceAtLeast(0)
                        try { wm?.updateViewLayout(root, p) } catch (_: Exception) {}
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (moved) prefs(ctx).edit().putInt("x", p.x).putInt("y", p.y).apply() else onClick()
                    true
                }
                else -> false
            }
        }
    }

    private fun neonBg(ctx: Context, radius: Float, fill: Int, stroke: Int): GradientDrawable =
        GradientDrawable().apply {
            cornerRadius = dp(ctx, radius).toFloat()
            setColor(fill)
            setStroke(dp(ctx, 1.2f), stroke)
        }

    private fun text(ctx: Context, s: String, size: Float, color: Int, bold: Boolean = false): TextView =
        TextView(ctx).apply {
            text = s
            setTextColor(color)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, size)
            if (bold) typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }

    private fun button(ctx: Context, label: String, color: Int, onClick: () -> Unit): TextView =
        text(ctx, label, 12f, color, bold = true).apply {
            gravity = Gravity.CENTER
            setPadding(dp(ctx, 10f), dp(ctx, 7f), dp(ctx, 10f), dp(ctx, 7f))
            background = neonBg(ctx, 14f, Color.argb(40, Color.red(color), Color.green(color), Color.blue(color)), color)
            setOnClickListener { onClick() }
        }

    private const val CYAN = 0xFF22D3EE.toInt()
    private const val PURPLE = 0xFFA78BFA.toInt()
    private const val GREEN = 0xFF4ADE80.toInt()
    private const val TEXT = 0xFFE6ECFF.toInt()
    private const val MUTED = 0xFF8B97B8.toInt()

    private fun render(ctx: Context) {
        val r = root ?: return
        val s = WidgetState.read(ctx)
        r.removeAllViews()
        if (minimized) {
            val dot = TextView(ctx).apply {
                val size = dp(ctx, 46f)
                layoutParams = FrameLayout.LayoutParams(size, size)
                gravity = Gravity.CENTER
                text = if (s.active > 0) "${s.active}" else "↓"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                typeface = Typeface.DEFAULT_BOLD
                background = GradientDrawable(GradientDrawable.Orientation.TL_BR, intArrayOf(CYAN, PURPLE)).apply {
                    shape = GradientDrawable.OVAL
                    setStroke(dp(ctx, 2f), if (s.active > 0) Color.WHITE else 0x66FFFFFF)
                }
                elevation = dp(ctx, 6f).toFloat()
                contentDescription = s.label(ctx, "title", R.string.widget_title)
            }
            draggable(ctx, dot) { setMinimized(ctx, false) }
            r.addView(dot)
            return
        }
        val card = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = FrameLayout.LayoutParams(dp(ctx, 268f), FrameLayout.LayoutParams.WRAP_CONTENT)
            setPadding(dp(ctx, 12f), dp(ctx, 10f), dp(ctx, 12f), dp(ctx, 12f))
            background = neonBg(ctx, 20f, 0xEE0F1630.toInt(), 0x9922D3EE.toInt())
            elevation = dp(ctx, 8f).toFloat()
            layoutDirection = if (s.rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR
        }
        // Header: title + status (drag handle, tap opens the app) and the minimize button.
        val header = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val titles = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        titles.addView(text(ctx, s.label(ctx, "title", R.string.widget_title), 14f, TEXT, bold = true))
        val sub = if (s.active > 0) "${s.label(ctx, "active", R.string.widget_title)} · ${s.speed}"
            else if (s.resumable) s.label(ctx, "paused", R.string.widget_paused) else s.label(ctx, "idle", R.string.widget_idle)
        titles.addView(text(ctx, sub, 11.5f, CYAN))
        header.addView(titles)
        val min = text(ctx, "–", 20f, TEXT, bold = true).apply {
            gravity = Gravity.CENTER
            val sz = dp(ctx, 34f)
            layoutParams = LinearLayout.LayoutParams(sz, sz)
            contentDescription = s.labels["minimize"] ?: "Minimize"
            setOnClickListener { setMinimized(ctx, true) }
        }
        header.addView(min)
        draggable(ctx, titles) { openApp(ctx) }
        card.addView(header)
        if (s.items.isEmpty()) {
            card.addView(text(ctx, s.label(ctx, "none", R.string.widget_none), 12.5f, MUTED).apply {
                setPadding(0, dp(ctx, 8f), 0, dp(ctx, 4f))
            })
        }
        for (item in s.items) {
            val row = LinearLayout(ctx).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(0, dp(ctx, 8f), 0, 0)
                setOnClickListener { openApp(ctx) }
            }
            row.addView(text(ctx, item.name, 12.5f, TEXT, bold = true))
            val bar = ProgressBar(ctx, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 100
                progress = item.pct
                isIndeterminate = item.indeterminate
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(ctx, 6f)).apply {
                    topMargin = dp(ctx, 4f)
                }
                progressTintList = android.content.res.ColorStateList.valueOf(CYAN)
                progressBackgroundTintList = android.content.res.ColorStateList.valueOf(0xFF1E2848.toInt())
            }
            row.addView(bar)
            if (item.line.isNotEmpty()) row.addView(text(ctx, item.line, 11f, MUTED))
            card.addView(row)
        }
        if (s.more > 0) card.addView(text(ctx, s.label(ctx, "more", R.string.widget_title), 11f, MUTED))
        val buttons = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(0, dp(ctx, 10f), 0, 0)
        }
        fun lp() = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(ctx, 3f); marginEnd = dp(ctx, 3f)
        }
        if (s.running) buttons.addView(button(ctx, s.label(ctx, "pauseAll", R.string.widget_pause_all), PURPLE) { action(ctx, "pauseAll") }, lp())
        if (s.resumable) buttons.addView(button(ctx, s.label(ctx, "resumeAll", R.string.widget_resume_all), GREEN) { action(ctx, "resumeAll") }, lp())
        buttons.addView(button(ctx, s.labels["addClip"]?.takeIf { it.isNotEmpty() } ?: s.label(ctx, "add", R.string.widget_add), CYAN) {
            try { ctx.startActivity(NeonWidgetProvider.addIntent(ctx)) } catch (_: Exception) {}
        }, lp())
        card.addView(buttons)
        r.addView(card)
    }
}
