package io.chatfusion.flutter.live

import android.accessibilityservice.AccessibilityService
import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.*
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.SystemClock
import android.text.TextUtils
import android.view.*
import android.view.WindowManager.LayoutParams.*
import android.widget.*
import io.chatfusion.flutter.R
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * The small Live Assist pill. It shows that the screen and the microphone are shared, the voice
 * level and what is happening, and has pause, actions on/off, mute and end. A confirmation row
 * appears on it before consequential actions. Drag it up or down to keep it off an app's controls.
 * Only this pill takes touches; everything else Live Assist draws lets touches through.
 */
internal class LiveControls(private val ax: AccessibilityService, private val listener: Listener) : AutoCloseable {
    interface Listener {
        fun onToggle(what: String)
        fun onEnd()
        fun onConfirm(allowed: Boolean)
    }

    private val wm = ax.getSystemService(WindowManager::class.java)!!
    private val d = ax.resources.displayMetrics.density
    private fun dp(v: Float) = (v * d).roundToInt()

    private val dot = View(ax).apply {
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(0xFF34C759.toInt()) }
    }
    private val pulse = ObjectAnimator.ofFloat(dot, View.ALPHA, 1f, .35f).apply {
        duration = 900; repeatMode = ValueAnimator.REVERSE; repeatCount = ValueAnimator.INFINITE
    }
    private val title = TextView(ax).apply {
        text = "Live Assist"; textSize = 11f; setTextColor(0xB3FFFFFF.toInt())
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL); includeFontPadding = false
    }
    private val status = TextView(ax).apply {
        textSize = 14f; setTextColor(Color.WHITE); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
        maxWidth = dp(150f); typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL); includeFontPadding = false
    }
    val bars = VoiceBarsView(ax)
    private val eye = button(R.drawable.live_eye, "Pause watching") { listener.onToggle("observe") }
    private val hand = button(R.drawable.live_hand, "Turn actions off") { listener.onToggle("interact") }
    private val mic = button(R.drawable.live_mic, "Mute microphone") { listener.onToggle("mute") }
    private val end = button(R.drawable.live_stop, "End Live Assist", 0xFFE5484D.toInt()) { listener.onEnd() }

    private val askText = TextView(ax).apply {
        textSize = 14f; setTextColor(Color.WHITE); maxLines = 3; ellipsize = TextUtils.TruncateAt.END
    }
    private val allow = pill("Allow", 0xFF4F7BD8.toInt()) { answer(true) }
    private val deny = pill("Stop", 0x33FFFFFF) { answer(false) }
    private val askRow = LinearLayout(ax).apply {
        orientation = LinearLayout.VERTICAL; visibility = View.GONE
        setPadding(dp(14f), dp(4f), dp(14f), dp(10f))
        addView(askText)
        addView(LinearLayout(ax).apply {
            gravity = Gravity.END
            setPadding(0, dp(8f), 0, 0)
            addView(deny); addView(View(ax), dp(8f), 1); addView(allow)
        })
    }
    private var countdown: Runnable? = null

    private val root = LinearLayout(ax).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply {
            setColor(0xF2151619.toInt()); cornerRadius = dp(28f).toFloat(); setStroke(dp(1f), 0x2EFFFFFF)
        }
        elevation = dp(10f).toFloat()
        val row = LinearLayout(ax).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14f), dp(6f), dp(6f), dp(6f))
            addView(dot, dp(9f), dp(9f))
            addView(LinearLayout(ax).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(9f), 0, dp(8f), 0)
                addView(title); addView(status)
            })
            addView(bars, dp(30f), dp(24f))
            addView(View(ax), dp(6f), 1)
            addView(eye); addView(hand); addView(mic); addView(end)
        }
        addView(row)
        addView(askRow)
    }
    private val params = WindowManager.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, TYPE_ACCESSIBILITY_OVERLAY,
        FLAG_NOT_FOCUSABLE or FLAG_LAYOUT_IN_SCREEN, PixelFormat.TRANSLUCENT).apply {
        gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
        y = dp(96f)
        title = "Chat Fusion Live Assist controls"
    }

    init {
        dragToMove()
        wm.addView(root, params)
        root.alpha = 0f
        root.translationY = dp(12f).toFloat()
        root.animate().alpha(1f).translationY(0f).setDuration(220).start()
        pulse.start()
        setState(observing = true, interactive = true, muted = false)
        setStatus("Starting…")
    }

    private fun button(icon: Int, label: String, tint: Int = 0x26FFFFFF, onTap: () -> Unit) = ImageButton(ax).apply {
        setImageResource(icon)
        contentDescription = label
        scaleType = ImageView.ScaleType.CENTER
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(tint) }
        layoutParams = LinearLayout.LayoutParams(dp(40f), dp(40f)).apply { marginStart = dp(4f) }
        setOnClickListener { performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); onTap() }
    }

    private fun pill(label: String, color: Int, onTap: () -> Unit) = TextView(ax).apply {
        text = label; textSize = 14f; setTextColor(Color.WHITE)
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        setPadding(dp(18f), dp(9f), dp(18f), dp(9f))
        background = GradientDrawable().apply { setColor(color); cornerRadius = dp(20f).toFloat() }
        setOnClickListener { onTap() }
    }

    /** The dot is green while the screen is watched, amber while paused. */
    fun setState(observing: Boolean, interactive: Boolean, muted: Boolean) {
        (dot.background as GradientDrawable).setColor(if (observing) 0xFF34C759.toInt() else 0xFFFFB020.toInt())
        if (observing) { if (!pulse.isStarted) pulse.start() } else { pulse.cancel(); dot.alpha = 1f }
        title.text = if (observing) "Live Assist · sharing screen" else "Live Assist · paused"
        eye.setImageResource(if (observing) R.drawable.live_eye else R.drawable.live_eye_off)
        eye.contentDescription = if (observing) "Pause watching" else "Resume watching"
        hand.setImageResource(if (interactive) R.drawable.live_hand else R.drawable.live_hand_off)
        hand.contentDescription = if (interactive) "Turn actions off" else "Turn actions on"
        mic.setImageResource(if (muted) R.drawable.live_mic_off else R.drawable.live_mic)
        mic.contentDescription = if (muted) "Unmute microphone" else "Mute microphone"
        bars.alpha = if (muted) .3f else 1f
    }

    fun setStatus(text: String) {
        val t = text.trim().ifEmpty { "Listening" }
        if (t == status.text.toString()) return
        status.text = t
    }

    /** Asks before a consequential action. With [seconds] > 0 it is allowed when the time runs out
     *  unless the person taps Stop (like a pause for review); with 0 it waits for an answer. */
    fun ask(question: String, seconds: Int) {
        countdown?.let { root.removeCallbacks(it) }
        askText.text = question
        askRow.visibility = View.VISIBLE
        if (seconds <= 0) { allow.text = "Allow"; return }
        val until = SystemClock.uptimeMillis() + seconds * 1000L
        val tick = object : Runnable {
            override fun run() {
                val left = ((until - SystemClock.uptimeMillis() + 999) / 1000).toInt()
                if (left <= 0) { answer(true); return }
                allow.text = "Allow ($left)"
                root.postDelayed(this, 250)
            }
        }
        countdown = tick
        tick.run()
    }

    private fun answer(allowed: Boolean) {
        countdown?.let { root.removeCallbacks(it) }
        countdown = null
        if (askRow.visibility != View.VISIBLE) return
        askRow.visibility = View.GONE
        listener.onConfirm(allowed)
    }

    fun cancelAsk() {
        countdown?.let { root.removeCallbacks(it) }
        countdown = null
        askRow.visibility = View.GONE
    }

    fun setHidden(hidden: Boolean) { root.visibility = if (hidden) View.INVISIBLE else View.VISIBLE }

    private fun dragToMove() {
        var startY = 0f
        var startParam = 0
        var moved = false
        root.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { startY = e.rawY; startParam = params.y; moved = false; true }
                MotionEvent.ACTION_MOVE -> {
                    val dy = e.rawY - startY
                    if (abs(dy) > dp(6f)) moved = true
                    if (moved) {
                        val max = v.resources.displayMetrics.heightPixels - v.height - dp(40f)
                        params.y = (startParam - dy).roundToInt().coerceIn(dp(16f), max.coerceAtLeast(dp(16f)))
                        runCatching { wm.updateViewLayout(root, params) }
                    }
                    moved
                }
                else -> moved
            }
        }
    }

    override fun close() {
        cancelAsk()
        pulse.cancel()
        if (root.parent != null) runCatching { wm.removeViewImmediate(root) }
    }
}

/** Five bars driven by Joyride's VoiceBars springs (from VoiceSpectrum bands or the mic level). */
internal class VoiceBarsView(context: Context) : View(context) {
    private val springs = VoiceBars()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val d = resources.displayMetrics.density
    private val box = RectF()
    var tint: Int
        get() = paint.color
        set(v) { paint.color = v; invalidate() }

    init { importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO }

    fun level(bands: DoubleArray) {
        if (springs.level(bands, SystemClock.uptimeMillis())) postInvalidateOnAnimation()
    }

    override fun onDraw(canvas: Canvas) {
        val moving = springs.advance(SystemClock.uptimeMillis())
        val n = springs.heights.size
        val gap = 2.5f * d
        val w = (width - gap * (n - 1)) / n
        val minH = w
        for (i in 0 until n) {
            val h = minH + (height - minH) * springs.heights[i].coerceIn(0f, 1f)
            val left = i * (w + gap)
            box.set(left, (height - h) / 2f, left + w, (height + h) / 2f)
            canvas.drawRoundRect(box, w / 2f, w / 2f, paint)
        }
        if (moving) postInvalidateOnAnimation()
    }
}
