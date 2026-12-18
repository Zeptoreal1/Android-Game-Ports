// Adapted from Joyride's SkydiveGesture (https://github.com/fundotinc/joyride), MIT License,
// Copyright (c) 2026 Thomas Dimson and contributors. See assets/licenses/joyride.txt.
// Changes for Chat Fusion: package and class names, any AccessibilityService dispatches, the
// overlay is LiveOverlays, and "drag" without a phase takes an optional duration.
package io.chatfusion.flutter.live

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.accessibilityservice.GestureDescription.StrokeDescription
import android.graphics.Path
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.util.Log
import org.json.JSONObject

/** A continued stroke keeps one Android pointer down across separate commands. Main thread only. */
internal class LiveGesture(private val ax: AccessibilityService, private val screen: Rect,
    private val overlay: LiveOverlays, private val holdLimitMs: Long) {
    private val main = Handler(Looper.getMainLooper())
    private var held: Touch? = null
    private var lastId = 0L

    private inner class Touch(val id: Long, var x: Float, var y: Float) {
        var stroke = StrokeDescription(at(x, y), 0, 16, true)
        var pending = false
        var cancelled = false
        val expiry = Runnable { if (held === this) cancel() }

        fun send(done: (Boolean) -> Unit) {
            pending = true
            dispatch(stroke) { ok ->
                pending = false
                if (!ok) clear()
                if (cancelled && ok) release {}
                done(ok && !cancelled)
            }
        }

        fun clear() {
            main.removeCallbacks(expiry)
            if (held === this) held = null
        }

        fun release(done: (Boolean) -> Unit) {
            clear()
            // Only continue the original pointer. Never retry a failed release as a new tap.
            dispatch(stroke.continueStroke(at(x, y), 0, 1, false), done)
        }
    }

    fun cancel(id: Long? = null) {
        // A cancel may arrive before its down, or after a later gesture has begun.
        if (id != null) {
            if (id < lastId) return
            lastId = id
        }
        val touch = held ?: return
        if (touch.cancelled) return
        touch.cancelled = true
        main.removeCallbacks(touch.expiry)
        if (!touch.pending) touch.release {}
    }

    private fun at(x: Float, y: Float) = Path().apply { moveTo(x, y) }

    fun apply(method: String, p: JSONObject, width: Int, height: Int, done: (Boolean) -> Unit) {
        val sx = screen.width().toFloat() / width
        val sy = screen.height().toFloat() / height
        val x = p.optInt("x", p.optInt("from_x", -1)) * sx
        val y = p.optInt("y", p.optInt("from_y", -1)) * sy
        if (!screen.contains(x.toInt(), y.toInt())) return done(false)
        val phase = p.optString("phase")
        val id = p.optLong("gesture_id", -1)
        val touch = held
        if (touch != null && (touch.pending || touch.cancelled || method != "drag" ||
                id != touch.id || id <= 0 || (phase != "move" && phase != "up"))) return done(false)
        if (phase == "down" && id <= lastId) return done(false)
        // Chat Fusion: taps, swipes and pointer moves glide visibly to the point first (0.28 to
        // 0.75 s), then press there. Held strokes (phase down/move/up) act at once.
        // A held stroke's "down" is not delayed: its "move" may follow at once.
        val glide = method == "click" || method == "skydive_cursor" || (method == "drag" && phase.isEmpty())
        val travel = if (glide) overlay.travelMs(x, y) else 0L
        if (glide) overlay.point(x, y, false, travel)
        val pressNow = method == "click" || phase == "down" || (method == "drag" && phase.isEmpty())
        if (travel > 0) {
            main.postDelayed({ if (pressNow) overlay.point(x, y, true, 0); act(method, phase, p, x, y, sx, sy, id, touch, done) }, travel + 40)
        } else {
            if (pressNow) overlay.point(x, y, true, 0)
            act(method, phase, p, x, y, sx, sy, id, touch, done)
        }
    }

    private fun act(method: String, phase: String, p: JSONObject, x: Float, y: Float, sx: Float, sy: Float,
                    id: Long, touch: Touch?, done: (Boolean) -> Unit) {
        when (method) {
            "skydive_cursor" -> done(true)
            "click" -> dispatch(StrokeDescription(at(x, y), 0,
                if (p.optString("mouse_button") == "right") 600 else 45), done)
            "drag" -> when (phase) {
                "down" -> {
                    lastId = id
                    val next = Touch(id, x, y)
                    held = next
                    main.postDelayed(next.expiry, holdLimitMs)
                    next.send(done)
                }
                "move" -> {
                    if (touch == null) return done(false)
                    // Android rejects an empty continuation. Keep the existing pointer instead.
                    if (x == touch.x && y == touch.y) return done(true)
                    val path = at(touch.x, touch.y).apply { lineTo(x, y) }
                    touch.stroke = touch.stroke.continueStroke(path, 0, 32, true)
                    touch.x = x
                    touch.y = y
                    touch.send(done)
                }
                "up" -> if (touch != null && touch.x == x && touch.y == y) touch.release(done) else done(false)
                "" -> {
                    val endX = p.getInt("to_x") * sx
                    val endY = p.getInt("to_y") * sy
                    val path = at(x, y).apply { lineTo(endX, endY) }
                    overlay.point(endX, endY, false, p.optLong("ms", 200).coerceIn(50, 5000))
                    dispatch(StrokeDescription(path, 0, p.optLong("ms", 200).coerceIn(50, 5000)), done)
                }
                else -> done(false)
            }
            else -> done(false)
        }
    }

    private fun dispatch(stroke: StrokeDescription, done: (Boolean) -> Unit) {
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        val callback = object : AccessibilityService.GestureResultCallback() {
            override fun onCompleted(description: GestureDescription) = done(true)
            override fun onCancelled(description: GestureDescription) = done(false)
        }
        val accepted = try { ax.dispatchGesture(gesture, callback, main) }
        catch (e: RuntimeException) {
            Log.w("ChatFusion", "Touch dispatch failed", e)
            false
        }
        if (!accepted) done(false)
    }
}
