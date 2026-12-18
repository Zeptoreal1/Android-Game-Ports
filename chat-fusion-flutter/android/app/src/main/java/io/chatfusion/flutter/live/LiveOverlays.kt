// Adapted from Joyride's SkydiveOverlays (https://github.com/fundotinc/joyride), MIT License,
// Copyright (c) 2026 Thomas Dimson and contributors. See assets/licenses/joyride.txt.
// Changes for Chat Fusion: hosted by PhoneControlService, ink and messages are hidden for one
// capture (the pointer stays, so it does not flash), no end pill (Live Assist reports the end on its own controls), API 26+ guards.
package io.chatfusion.flutter.live

import android.accessibilityservice.AccessibilityService
import android.graphics.PixelFormat
import android.os.Build
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.WindowManager.LayoutParams.*
import android.widget.FrameLayout
import org.json.JSONObject
import kotlin.math.roundToInt

/** The pointer, ink and messages. They never intercept the person's touches. */
internal class LiveOverlays(private val ax: AccessibilityService, announcementMs: Long) : AutoCloseable {
    private val wm = ax.getSystemService(WindowManager::class.java)!!
    private fun dp(v: Int) = (v * ax.resources.displayMetrics.density).roundToInt()
    private fun layout(w: Int, h: Int, flags: Int) = WindowManager.LayoutParams(w, h, TYPE_ACCESSIBILITY_OVERLAY,
        FLAG_NOT_FOCUSABLE or FLAG_LAYOUT_IN_SCREEN or FLAG_LAYOUT_NO_LIMITS or flags, PixelFormat.TRANSLUCENT).apply {
        gravity = Gravity.TOP or Gravity.START
        if (Build.VERSION.SDK_INT >= 30) setFitInsetsTypes(0)
        if (Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        title = "Chat Fusion Live Assist"
    }
    private val topInset: Int = run {
        val id = ax.resources.getIdentifier("status_bar_height", "dimen", "android")
        if (id > 0) ax.resources.getDimensionPixelSize(id) else dp(24)
    }
    private val banner = LiveAnnouncement(ax, announcementMs)
    private val ink = LiveInk(ax)
    private val pointer = LivePointer(ax)
    private val layer = FrameLayout(ax).apply {
        clipChildren = false
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        addView(ink, MATCH_PARENT, MATCH_PARENT)
        addView(pointer, MATCH_PARENT, MATCH_PARENT)
        addView(banner, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.TOP or Gravity.CENTER_HORIZONTAL)
            .apply { setMargins(dp(16), topInset + dp(8), dp(16), dp(48)) })
    }
    init {
        pointer.connecting()
        wm.addView(layer, layout(MATCH_PARENT, MATCH_PARENT, FLAG_NOT_TOUCHABLE or FLAG_KEEP_SCREEN_ON))
    }

    fun connected(voice: Boolean) {
        pointer.targetChanged(true)
        if (voice) pointer.greet() else pointer.finishConnecting()
    }

    fun announce(value: String) = banner.show(value).also { if (it) pointer.dismissGreeting() }

    /** Picture coordinates: [width] x [height] is the size of the screenshots the AI sees. */
    fun draw(params: JSONObject, width: Int, height: Int): Boolean {
        if (!layer.isAttachedToWindow) return false
        if (params.optBoolean("clear")) {
            ink.clear()
            banner.dismiss()
            return true
        }
        return ink.add(params, width, height).also { if (it) pointer.dismissGreeting() }
    }

    fun point(x: Float, y: Float, press: Boolean, travelMs: Long = 100) = pointer.point(x, y, press, travelMs)
    fun travelMs(x: Float, y: Float) = pointer.travelMs(x, y)

    fun clear() {
        ink.clear()
        banner.dismiss()
    }

    /**
     * Hides the drawings for one screenshot, so the AI never reads its own
     * annotations. The pointer stays: hiding it for every frame made it flash several times a
     * second. The AI is told its cursor may appear in screenshots at the point it last used.
     */
    fun setHidden(hidden: Boolean) {
        ink.visibility = if (hidden) View.INVISIBLE else View.VISIBLE
    }

    override fun close() {
        ink.clear()
        pointer.targetChanged(false)
        banner.dismiss()
        if (layer.parent != null) wm.removeViewImmediate(layer)
    }
}
