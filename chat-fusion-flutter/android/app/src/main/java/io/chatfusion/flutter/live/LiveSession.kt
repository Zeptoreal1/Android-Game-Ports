package io.chatfusion.flutter.live

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.DisplayMetrics
import android.util.Log
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import org.json.JSONObject
import kotlin.math.roundToInt

/**
 * One Live Assist session: the single source of truth for whether the screen is shared, whether
 * the AI may act, and whether the microphone is on. Everything is hosted by Chat Fusion's
 * accessibility service, so the overlays need no "draw over other apps" permission and the
 * person keeps using the phone normally (only the small control pill takes touches).
 *
 * Coordinates from the AI are in picture space: the screenshots are [LiveCapture.VIEW_WIDTH]
 * pixels wide, the same space as the accessibility tree from PhoneControlService.observe.
 *
 * All state changes happen on the main thread. Public entry points may be called from any thread.
 */
object LiveSession {
    fun interface Emitter { fun emit(type: String, json: String) }
    fun interface Reply { fun done(json: String) }

    private const val TAG = "ChatFusion"
    /** After the person touches the screen the AI waits this long before acting again. */
    private const val USER_PRIORITY_MS = 1_500L

    @JvmStatic @Volatile var emitter: Emitter? = null
    private val main = Handler(Looper.getMainLooper())

    private var ax: AccessibilityService? = null
    private var overlays: LiveOverlays? = null
    private var controls: LiveControls? = null
    private var gesture: LiveGesture? = null
    private var capture: LiveCapture? = null
    /** When the newest Live action started (uptime ms); changes after it are its effect. */
    @Volatile private var lastActAt = 0L
    private var voice: LiveVoice? = null
    private var screenOff: BroadcastReceiver? = null
    private var pendingConfirm: Reply? = null
    private var startedAt = 0L
    private var gestures = 0
    private var refusedForUser = 0
    private var gestureMsTotal = 0L
    @Volatile private var ourActionUntil = 0L
    @Volatile private var userTouchAt = 0L

    @JvmStatic @Volatile var active = false
        private set
    @JvmStatic @Volatile var observing = true
        private set
    @JvmStatic @Volatile var interactive = true
        private set
    @JvmStatic @Volatile var muted = false
        private set

    private fun emit(type: String, json: JSONObject = JSONObject()) {
        try { emitter?.emit(type, json.toString()) } catch (e: Exception) { Log.w(TAG, "live emit", e) }
    }

    private fun ok() = JSONObject().put("ok", true)
    private fun fail(why: String) = JSONObject().put("ok", false).put("error", why)

    private fun picture(a: AccessibilityService): Pair<Rect, Int> {
        val m = DisplayMetrics()
        @Suppress("DEPRECATION")
        a.getSystemService(WindowManager::class.java)!!.defaultDisplay.getRealMetrics(m)
        val h = (m.heightPixels * (LiveCapture.VIEW_WIDTH / m.widthPixels.toFloat())).roundToInt()
        return Rect(0, 0, m.widthPixels, m.heightPixels) to h
    }

    // ---- lifecycle -----------------------------------------------------------------------

    /** opts: {voice: bool, interactive: bool, maxMinutes: int}. */
    @JvmStatic fun start(service: AccessibilityService, optsJson: String?, reply: Reply) = main.post {
        val opts = runCatching { JSONObject(optsJson ?: "{}") }.getOrDefault(JSONObject())
        if (active) end("restart")
        if (Build.VERSION.SDK_INT < 30) return@post reply.done(fail("Live Assist needs Android 11 or newer to see the screen.").toString())
        try {
            ax = service
            val ov = LiveOverlays(service, 4_000)
            overlays = ov
            val (screen, _) = picture(service)
            gesture = LiveGesture(service, screen, ov, 30_000)
            interactive = opts.optBoolean("interactive", true)
            observing = true
            muted = !opts.optBoolean("voice", true)
            controls = LiveControls(service, object : LiveControls.Listener {
                override fun onToggle(what: String) {
                    when (what) {
                        "observe" -> set("observe", !observing)
                        "interact" -> set("interact", !interactive)
                        "mute" -> set("mute", !muted)
                    }
                }
                override fun onEnd() = end("person")
                override fun onConfirm(allowed: Boolean) = answer(allowed)
            })
            // Only the pointer and ink are hidden for a capture; the pill stays put so it never flickers.
            capture = LiveCapture(service, { hidden -> main.post { overlays?.setHidden(hidden) } }) { frame ->
                emit("liveFrame", frame)
            }.also { it.start() }
            ScreenShare.onChange = { capture?.markDirty() }
            ScreenShare.onStopped = { main.post { emit("liveShare", JSONObject().put("on", false)) } }
            voice = LiveVoice(service, object : LiveVoice.Events {
                override fun heard(text: String, final: Boolean) = this@LiveSession.heard(text, final)
                override fun speaking(on: Boolean) = emit("liveSpeaking", JSONObject().put("on", on))
                override fun interrupted() = emit("liveInterrupted")
                override fun level(bands: DoubleArray) { controls?.bars?.level(bands) }
                override fun state(text: String) { controls?.setStatus(text) }
            }).also { it.start(); it.setMuted(muted) }
            screenOff = object : BroadcastReceiver() {
                override fun onReceive(c: Context, i: Intent) = end("screen off")
            }.also { service.registerReceiver(it, IntentFilter(Intent.ACTION_SCREEN_OFF)) }
            val maxMinutes = opts.optInt("maxMinutes", 0)
            if (maxMinutes > 0) main.postDelayed(timeLimit, maxMinutes * 60_000L)
            active = true
            startedAt = SystemClock.uptimeMillis()
            gestures = 0; refusedForUser = 0; gestureMsTotal = 0
            ov.connected(!muted)
            controls?.setState(observing, interactive, muted)
            LiveService.start(service, true)
            val state = state()
            emit("liveStarted", state)
            reply.done(state.put("ok", true).put("voiceAvailable", voice?.available == true).toString())
        } catch (e: Exception) {
            Log.e(TAG, "live start", e)
            end("error")
            reply.done(fail("Live Assist could not start: ${e.message}").toString())
        }
    }

    private val timeLimit = Runnable { end("time limit") }

    /** Ends at once: capture stops before anything else, then mic, gestures and overlays. */
    @JvmStatic fun end(reason: String) {
        if (Looper.myLooper() != Looper.getMainLooper()) { capture?.stop(); main.post { end(reason) }; return }
        if (!active && overlays == null && capture == null) return
        val wasActive = active
        active = false
        capture?.stop(); capture = null
        ScreenShare.onChange = null; ScreenShare.onStopped = null
        // A restart keeps the share the person just allowed for the new session.
        if (reason != "restart") ScreenShare.stop(false)
        main.removeCallbacks(timeLimit)
        pendingConfirm?.done(fail("Live Assist ended").put("allowed", false).toString()); pendingConfirm = null
        runCatching { voice?.close() }; voice = null
        runCatching { gesture?.cancel() }; gesture = null
        runCatching { controls?.close() }; controls = null
        runCatching { overlays?.close() }; overlays = null
        screenOff?.let { r -> runCatching { ax?.unregisterReceiver(r) } }; screenOff = null
        if (reason != "restart") ax?.let { LiveService.start(it, false) }
        ax = null
        if (wasActive) emit("liveEnded", JSONObject().put("reason", reason)
            .put("seconds", (SystemClock.uptimeMillis() - startedAt) / 1000))
    }

    /** observe / interact / mute. */
    @JvmStatic fun set(key: String, on: Boolean) = main.post {
        if (!active) return@post
        when (key) {
            "observe" -> { observing = on; capture?.observing = on; if (on) capture?.markDirty() else overlays?.clear() }
            "interact" -> { interactive = on; if (!on) gesture?.cancel() }
            "mute" -> { muted = on; voice?.setMuted(on) }
            else -> return@post
        }
        controls?.setState(observing, interactive, muted)
        emit("liveState", state())
    }

    private fun state() = JSONObject().put("active", active).put("observing", observing)
        .put("interactive", interactive).put("muted", muted).put("shared", ScreenShare.active)

    // ---- accessibility events --------------------------------------------------------------

    @JvmStatic fun onEvent(e: AccessibilityEvent) {
        if (!active) return
        val ours = e.packageName?.toString() == ax?.packageName && e.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED
        when (e.eventType) {
            AccessibilityEvent.TYPE_TOUCH_INTERACTION_START -> userTouched()
            AccessibilityEvent.TYPE_VIEW_CLICKED, AccessibilityEvent.TYPE_VIEW_LONG_CLICKED,
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> {
                // Only the person can cause these while no Live action is in flight.
                if (!ours && SystemClock.uptimeMillis() > ourActionUntil) userTouched()
                capture?.markDirty()
            }
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED, AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED,
            AccessibilityEvent.TYPE_WINDOWS_CHANGED, AccessibilityEvent.TYPE_VIEW_SCROLLED,
            AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED, AccessibilityEvent.TYPE_VIEW_FOCUSED ->
                if (!ours) capture?.markDirty()
        }
    }

    private fun userTouched() {
        val now = SystemClock.uptimeMillis()
        val first = now - userTouchAt > USER_PRIORITY_MS
        userTouchAt = now
        // The person always comes first: drop any held stroke at once.
        main.post { gesture?.cancel() }
        if (first) emit("liveUserTouch")
    }

    // ---- what the AI sees ------------------------------------------------------------------

    @JvmStatic fun frame(force: Boolean, reply: Reply) {
        val c = capture ?: return reply.done(fail("Live Assist is not running").toString())
        c.frame(force) { reply.done(it.toString()) }
    }

    /** Waits until the screen settles after the last Live action (see LiveCapture.settle). */
    @JvmStatic fun settle(quietMs: Long, idleMs: Long, maxMs: Long, reply: Reply) {
        val c = capture ?: return reply.done(fail("Live Assist is not running").toString())
        c.settle(lastActAt, quietMs, idleMs, maxMs) { reply.done(it.toString()) }
    }

    @JvmStatic fun stats(): String {
        val s = capture?.stats() ?: JSONObject()
        return state().put("seconds", if (active) (SystemClock.uptimeMillis() - startedAt) / 1000 else 0)
            .put("capture", s).put("gestures", gestures).put("refusedForUser", refusedForUser)
            .put("avgGestureMs", if (gestures == 0) 0 else gestureMsTotal / gestures).toString()
    }

    // ---- acting -----------------------------------------------------------------------------

    private fun refuse(): String? = when {
        !active -> "Live Assist is not running."
        !interactive -> "The person turned off phone control. Describe or point instead."
        SystemClock.uptimeMillis() - userTouchAt < USER_PRIORITY_MS -> {
            refusedForUser++
            "The person is using the phone right now. Wait, look at the screen again, then continue."
        }
        else -> null
    }

    /**
     * method: tap {x,y} · long_press {x,y} · double_tap {x,y} · swipe {from_x,from_y,to_x,to_y,ms}
     * · drag {phase: down|move|up, gesture_id, x, y} for held strokes. Picture coordinates.
     */
    @JvmStatic fun act(method: String, paramsJson: String, reply: Reply) = main.post {
        refuse()?.let { return@post reply.done(fail(it).toString()) }
        val a = ax ?: return@post reply.done(fail("Live Assist is not running.").toString())
        val g = gesture ?: return@post reply.done(fail("Live Assist is not running.").toString())
        val p = runCatching { JSONObject(paramsJson) }.getOrElse { return@post reply.done(fail("Bad arguments").toString()) }
        val (_, height) = picture(a)
        val width = LiveCapture.VIEW_WIDTH
        val t0 = SystemClock.uptimeMillis()
        lastActAt = t0
        capture?.actStarted(t0)
        ourActionUntil = t0 + 5_000
        val finish: (Boolean) -> Unit = { done ->
            ourActionUntil = SystemClock.uptimeMillis() + 700
            gestures++
            gestureMsTotal += SystemClock.uptimeMillis() - t0
            capture?.markDirty()
            reply.done((if (done) ok() else fail(if (SystemClock.uptimeMillis() - userTouchAt < USER_PRIORITY_MS)
                "Stopped because the person touched the screen." else "Android cancelled the gesture, or it was off screen."))
                .put("ms", SystemClock.uptimeMillis() - t0).toString())
        }
        when (method) {
            "tap" -> g.apply("click", p, width, height, finish)
            "long_press" -> g.apply("click", JSONObject(p.toString()).put("mouse_button", "right"), width, height, finish)
            "double_tap" -> g.apply("click", p, width, height) { first ->
                if (!first) finish(false) else main.postDelayed({ gesture?.apply("click", p, width, height, finish) ?: finish(false) }, 90)
            }
            "swipe" -> g.apply("drag", JSONObject(p.toString()).apply { remove("phase") }, width, height, finish)
            "drag" -> g.apply("drag", p, width, height, finish)
            "move" -> g.apply("skydive_cursor", p, width, height, finish)
            else -> reply.done(fail("Unknown action $method").toString())
        }
    }

    /** Types into the focused field. Refuses password and PIN fields. */
    @JvmStatic fun type(text: String, replaceAll: Boolean, reply: Reply) = main.post {
        refuse()?.let { return@post reply.done(fail(it).toString()) }
        val a = ax ?: return@post reply.done(fail("Live Assist is not running.").toString())
        lastActAt = SystemClock.uptimeMillis()
        capture?.actStarted(lastActAt)
        ourActionUntil = lastActAt + 1_500
        val r = LiveEditor.type(a, text, replaceAll)
        capture?.markDirty()
        reply.done(r.toString())
    }

    @JvmStatic fun key(k: String, reply: Reply) = main.post {
        refuse()?.let { return@post reply.done(fail(it).toString()) }
        val a = ax ?: return@post reply.done(fail("Live Assist is not running.").toString())
        lastActAt = SystemClock.uptimeMillis()
        capture?.actStarted(lastActAt)
        ourActionUntil = lastActAt + 1_500
        val r = when (k.lowercase()) {
            "back" -> JSONObject().put("ok", a.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK))
            "home" -> JSONObject().put("ok", a.performGlobalAction(AccessibilityService.GLOBAL_ACTION_HOME))
            "recents" -> JSONObject().put("ok", a.performGlobalAction(AccessibilityService.GLOBAL_ACTION_RECENTS))
            "notifications" -> JSONObject().put("ok", a.performGlobalAction(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS))
            else -> LiveEditor.key(a, k)
        }
        capture?.markDirty()
        reply.done(r.toString())
    }

    // ---- guidance overlays -------------------------------------------------------------------

    /** Joyride ink: {xy:[x,y,...], size, color?, text?} or {clear:true}. Picture coordinates. */
    @JvmStatic fun draw(json: String, reply: Reply) = main.post {
        val a = ax; val o = overlays
        if (!active || a == null || o == null) return@post reply.done(fail("Live Assist is not running.").toString())
        val p = runCatching { JSONObject(json) }.getOrElse { return@post reply.done(fail("Bad drawing").toString()) }
        val done = runCatching { o.draw(p, LiveCapture.VIEW_WIDTH, picture(a).second) }.getOrDefault(false)
        reply.done((if (done) ok() else fail("Nothing drawn: points must be inside the picture, below the status bar.")).toString())
    }

    @JvmStatic fun point(x: Double, y: Double) = main.post {
        val a = ax ?: return@post
        val (screen, h) = picture(a)
        overlays?.point((x * screen.width() / LiveCapture.VIEW_WIDTH).toFloat(), (y * screen.height() / h).toFloat(), false, 260)
    }

    // Phone-control gestures (phone_tap and friends) use this pointer while Live runs, so there is
    // only ever one cursor. Screen pixels; main thread. False when Live Assist is not running.
    @JvmStatic fun glide(x: Float, y: Float, arrived: Runnable): Boolean {
        val o = overlays ?: return false
        if (!active) return false
        o.point(x, y, false, o.travelMs(x, y))
        arrived.run() // the touch is instant; the pointer catches up visibly
        return true
    }
    @JvmStatic fun press(x: Float, y: Float): Boolean {
        val o = overlays ?: return false
        if (!active) return false
        o.point(x, y, true, 0)
        return true
    }
    @JvmStatic fun follow(x: Float, y: Float, ms: Long): Boolean {
        val o = overlays ?: return false
        if (!active) return false
        o.point(x, y, false, ms)
        return true
    }

    @JvmStatic fun announce(text: String) = main.post { overlays?.announce(text) }
    @JvmStatic fun clear() = main.post { overlays?.clear() }
    @JvmStatic fun status(text: String) = main.post { controls?.setStatus(text) }

    // ---- voice ------------------------------------------------------------------------------

    @JvmStatic fun say(text: String) = main.post { if (active) { voice?.speak(text); controls?.caption(text); bubble(text) } }
    /** Shows text on the pill as a caption without speaking it (when muted, or for long replies). */
    @JvmStatic fun caption(text: String) = main.post { if (active) { controls?.caption(text); bubble(text) } }

    /** A short reply also appears as a dark caption bubble on screen, by the pointer. */
    private fun bubble(text: String) {
        val t = text.trim()
        if (t.isNotEmpty() && t.length <= 160 && observing) overlays?.announce(t)
    }
    @JvmStatic fun stopSpeaking() = main.post { voice?.stopSpeaking() }

    private fun heard(text: String, final: Boolean) {
        if (final && pendingConfirm != null) {
            val t = text.lowercase().trim()
            when {
                Regex("\\b(yes|yeah|allow|ok|okay|go ahead|do it|send it|confirm)\\b").containsMatchIn(t) -> { answer(true); return }
                Regex("\\b(no|stop|cancel|don't|do not|wait)\\b").containsMatchIn(t) -> { answer(false); return }
            }
        }
        if (final) controls?.caption(text, "You")
        emit("liveHeard", JSONObject().put("text", text).put("final", final))
    }

    // ---- confirmation for sensitive actions --------------------------------------------------

    /**
     * Shows the question on the controls. seconds > 0: a review pause that goes ahead unless the
     * person stops it; seconds = 0: waits for an explicit answer (by button or by voice).
     */
    @JvmStatic fun confirm(question: String, seconds: Int, reply: Reply) = main.post {
        val c = controls
        if (!active || c == null) return@post reply.done(fail("Live Assist is not running.").put("allowed", false).toString())
        pendingConfirm?.done(JSONObject().put("ok", true).put("allowed", false).put("why", "replaced").toString())
        pendingConfirm = reply
        c.ask(question, seconds)
        if (!muted) voice?.speak(question)
    }

    private fun answer(allowed: Boolean) {
        val r = pendingConfirm ?: return
        pendingConfirm = null
        controls?.cancelAsk()
        r.done(JSONObject().put("ok", true).put("allowed", allowed).toString())
        emit("liveConfirm", JSONObject().put("allowed", allowed))
    }
}
