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
 * The Live Assist pill, Material 3 Expressive: a dark tonal surface with an accent outline, a
 * breathing status dot, what is happening (never cut off: the full text opens below when it does
 * not fit), live captions of what the AI says and what it heard, the voice bars, and tonal round
 * buttons for pause watching, actions on/off and mute, with End as a red squircle. It opens with
 * a spring when there is something to read and settles back after a few seconds. A confirmation
 * row appears on it before consequential actions. Drag it up or down to keep it off an app's
 * controls. Only this pill takes touches; everything else Live Assist draws lets touches through.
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
    private val accent: Int = if (Build.VERSION.SDK_INT >= 31) ax.getColor(android.R.color.system_accent1_200) else 0xFFB9D3F5.toInt()
    private fun alpha(c: Int, a: Int) = (c and 0x00FFFFFF) or (a shl 24)
    private val spring = android.view.animation.OvershootInterpolator(1.15f)

    private val dot = View(ax).apply {
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(0xFF34C759.toInt()) }
    }
    private val breathe = ValueAnimator.ofFloat(1f, .55f).apply {
        duration = 1100; repeatMode = ValueAnimator.REVERSE; repeatCount = ValueAnimator.INFINITE
        addUpdateListener { val v = it.animatedValue as Float; dot.alpha = v; dot.scaleX = .8f + v * .3f; dot.scaleY = dot.scaleX }
    }
    private val title = TextView(ax).apply {
        text = "Live Assist"; textSize = 11.5f; setTextColor(alpha(accent, 0xE6)); letterSpacing = .02f
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL); includeFontPadding = false
        maxLines = 1; ellipsize = TextUtils.TruncateAt.END
    }
    private val status = TextSwitcher(ax).apply {
        setFactory {
            TextView(ax).apply {
                textSize = 15f; setTextColor(0xFFE6E0E9.toInt()); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
                typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL); includeFontPadding = false
            }
        }
        inAnimation = android.view.animation.AnimationUtils.loadAnimation(ax, android.R.anim.fade_in).apply { duration = 180 }
        outAnimation = android.view.animation.AnimationUtils.loadAnimation(ax, android.R.anim.fade_out).apply { duration = 140 }
    }
    private var statusText = ""
    val bars = VoiceBarsView(ax).apply { tint = accent }
    private val eye = button(R.drawable.live_eye, "Pause watching") { listener.onToggle("observe") }
    private val hand = button(R.drawable.live_hand, "Turn actions off") { listener.onToggle("interact") }
    private val mic = button(R.drawable.live_mic, "Mute microphone") { listener.onToggle("mute") }
    private val end = ImageButton(ax).apply {
        setImageResource(R.drawable.live_stop)
        contentDescription = "End Live Assist"
        scaleType = ImageView.ScaleType.CENTER
        setColorFilter(0xFFFFDAD6.toInt())
        background = GradientDrawable().apply { setColor(0xFFB3261E.toInt()); cornerRadius = dp(15f).toFloat() }
        layoutParams = LinearLayout.LayoutParams(dp(44f), dp(44f)).apply { marginStart = dp(6f) }
        setOnClickListener { performHapticFeedback(HapticFeedbackConstants.LONG_PRESS); listener.onEnd() }
    }

    // The open part: the full status when it did not fit, and live captions.
    private val detail = TextView(ax).apply {
        textSize = 14.5f; setTextColor(0xFFCAC4D0.toInt()); setLineSpacing(dp(2f).toFloat(), 1f)
    }
    // The whole text, scrollable, kept at the newest line (no cut-off).
    private val detailScroll = ScrollView(ax).apply {
        isVerticalScrollBarEnabled = false; isVerticalFadingEdgeEnabled = true; setFadingEdgeLength(dp(16f))
        addView(detail)
    }
    private val detailBox = LinearLayout(ax).apply {
        orientation = LinearLayout.VERTICAL; visibility = View.GONE
        setPadding(dp(20f), 0, dp(18f), dp(12f))
        addView(detailScroll, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))
    }
    private fun fitDetail() {
        detail.post {
            val cap = (ax.resources.displayMetrics.heightPixels * 0.4f).toInt()
            val lp = detailScroll.layoutParams
            val want = if (detail.height > cap) cap else LinearLayout.LayoutParams.WRAP_CONTENT
            if (lp.height != want) { lp.height = want; detailScroll.layoutParams = lp }
            detailScroll.post { detailScroll.fullScroll(View.FOCUS_DOWN) }
        }
    }
    private var open = false
    private val collapse = Runnable { setOpen(false) }

    private val askText = TextView(ax).apply {
        textSize = 15f; setTextColor(0xFFF1D49A.toInt()); maxLines = 4; ellipsize = TextUtils.TruncateAt.END
    }
    private val allow = pill("Allow", accent, 0xFF0C1A2B.toInt()) { answer(true) }
    private val deny = pill("Stop", 0x33FFFFFF, Color.WHITE) { answer(false) }
    private val askRow = LinearLayout(ax).apply {
        orientation = LinearLayout.VERTICAL; visibility = View.GONE
        setPadding(dp(20f), dp(2f), dp(14f), dp(14f))
        addView(askText)
        addView(LinearLayout(ax).apply {
            gravity = Gravity.END
            setPadding(0, dp(10f), 0, 0)
            addView(deny); addView(View(ax), dp(8f), 1); addView(allow)
        })
    }
    private var countdown: Runnable? = null

    private val bg = GradientDrawable().apply {
        setColor(0xF21D1B20.toInt()); cornerRadius = dp(30f).toFloat(); setStroke(dp(1f), alpha(accent, 0x55))
    }
    private val textCol = LinearLayout(ax).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(dp(10f), 0, dp(8f), 0)
        addView(title); addView(status)
        setOnClickListener { setOpen(!open, sticky = true) }
    }
    private val root = LinearLayout(ax).apply {
        orientation = LinearLayout.VERTICAL
        background = bg
        elevation = dp(12f).toFloat()
        layoutTransition = android.animation.LayoutTransition().apply { setDuration(260); enableTransitionType(android.animation.LayoutTransition.CHANGING) }
        val row = LinearLayout(ax).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16f), dp(7f), dp(7f), dp(7f))
            addView(dot, dp(10f), dp(10f))
            addView(textCol, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(bars, dp(26f), dp(22f))
            addView(View(ax), dp(4f), 1)
            addView(eye); addView(hand); addView(mic); addView(end)
        }
        addView(row)
        addView(detailBox)
        addView(askRow)
    }
    private val params = WindowManager.LayoutParams(
        (ax.resources.displayMetrics.widthPixels - dp(24f)).coerceAtMost(dp(560f)), WRAP_CONTENT, TYPE_ACCESSIBILITY_OVERLAY,
        FLAG_NOT_FOCUSABLE or FLAG_LAYOUT_IN_SCREEN, PixelFormat.TRANSLUCENT).apply {
        gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
        y = dp(96f)
        title = "Chat Fusion Live Assist controls"
    }

    init {
        dragToMove()
        wm.addView(root, params)
        root.alpha = 0f
        root.scaleX = .86f; root.scaleY = .86f
        root.translationY = dp(16f).toFloat()
        root.animate().alpha(1f).scaleX(1f).scaleY(1f).translationY(0f).setDuration(420).setInterpolator(spring).start()
        breathe.start()
        setState(observing = true, interactive = true, muted = false)
        setStatus("Starting…")
    }

    private fun button(icon: Int, label: String, onTap: () -> Unit) = ImageButton(ax).apply {
        setImageResource(icon)
        contentDescription = label
        scaleType = ImageView.ScaleType.CENTER
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(0x24FFFFFF) }
        layoutParams = LinearLayout.LayoutParams(dp(44f), dp(44f)).apply { marginStart = dp(4f) }
        setOnClickListener {
            performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
            animate().scaleX(.86f).scaleY(.86f).setDuration(90).withEndAction {
                animate().scaleX(1f).scaleY(1f).setDuration(260).setInterpolator(android.view.animation.OvershootInterpolator(3f)).start()
            }.start()
            onTap()
        }
    }

    private fun pill(label: String, color: Int, ink: Int, onTap: () -> Unit) = TextView(ax).apply {
        text = label; textSize = 14.5f; setTextColor(ink)
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        setPadding(dp(20f), dp(10f), dp(20f), dp(10f))
        background = GradientDrawable().apply { setColor(color); cornerRadius = dp(22f).toFloat() }
        setOnClickListener { onTap() }
    }

    /** Tonal fill for a toggle: accent while on its normal state, grey when switched off. */
    private fun tone(b: ImageButton, on: Boolean) {
        (b.background as GradientDrawable).setColor(if (on) 0x24FFFFFF else alpha(0xFFFFB4AB.toInt(), 0x40))
        b.setColorFilter(if (on) 0xFFE6E0E9.toInt() else 0xFFFFB4AB.toInt())
    }

    /** The dot is green while the screen is watched, amber while paused. */
    fun setState(observing: Boolean, interactive: Boolean, muted: Boolean) {
        (dot.background as GradientDrawable).setColor(if (observing) 0xFF34C759.toInt() else 0xFFFFB020.toInt())
        if (observing) { if (!breathe.isStarted) breathe.start() } else { breathe.cancel(); dot.alpha = 1f; dot.scaleX = 1f; dot.scaleY = 1f }
        title.text = listOfNotNull(if (observing) "Live · watching" else "Live · paused", if (!interactive) "actions off" else null,
            if (muted) "mic off" else null).joinToString(" · ")
        eye.setImageResource(if (observing) R.drawable.live_eye else R.drawable.live_eye_off)
        eye.contentDescription = if (observing) "Pause watching" else "Resume watching"
        tone(eye, observing)
        hand.setImageResource(if (interactive) R.drawable.live_hand else R.drawable.live_hand_off)
        hand.contentDescription = if (interactive) "Turn actions off" else "Turn actions on"
        tone(hand, interactive)
        mic.setImageResource(if (muted) R.drawable.live_mic_off else R.drawable.live_mic)
        mic.contentDescription = if (muted) "Unmute microphone" else "Mute microphone"
        tone(mic, !muted)
        bars.alpha = if (muted) .3f else 1f
    }

    /** What is happening. When it does not fit on the pill, the pill opens to show all of it. */
    fun setStatus(text: String) {
        val t = text.trim().ifEmpty { "Listening" }
        if (t == statusText) return
        statusText = t
        status.setText(t)
        status.post {
            val tv = status.currentView as? TextView ?: return@post
            val cut = tv.layout?.let { it.lineCount > 0 && it.getEllipsisCount(0) > 0 } == true
            if (cut) caption(t)
        }
    }

    /** Live captions: what the AI says ([who] = "") or what it heard ("You"). Opens the pill for a
     *  few seconds, longer for longer text. */
    fun caption(text: String, who: String = "") {
        val t = text.trim()
        if (t.isEmpty()) return
        detail.text = if (who.isEmpty()) t else "$who: $t"
        fitDetail()
        setOpen(true)
        root.removeCallbacks(collapse)
        root.postDelayed(collapse, (4000L + t.length * 45L).coerceAtMost(20_000L))
    }

    private fun setOpen(value: Boolean, sticky: Boolean = false) {
        if (value && detail.text.isNullOrBlank()) detail.text = statusText
        if (open == value) return
        open = value
        root.removeCallbacks(collapse)
        if (value) {
            detailBox.alpha = 0f
            detailBox.visibility = View.VISIBLE
            detailBox.animate().alpha(1f).setDuration(220).start()
            bg.cornerRadius = dp(26f).toFloat()
            if (!sticky) root.postDelayed(collapse, 6_000)
        } else {
            detailBox.visibility = View.GONE
            bg.cornerRadius = dp(30f).toFloat()
        }
        root.animate().scaleX(1.015f).scaleY(1.015f).setDuration(120).withEndAction {
            root.animate().scaleX(1f).scaleY(1f).setDuration(320).setInterpolator(spring).start()
        }.start()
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
        breathe.cancel()
        root.removeCallbacks(collapse)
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
