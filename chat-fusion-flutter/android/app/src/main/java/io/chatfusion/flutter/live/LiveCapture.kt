package io.chatfusion.flutter.live

import android.accessibilityservice.AccessibilityService
import android.graphics.Bitmap
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Display
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Watches the screen for Live Assist without streaming video.
 *
 * - Event driven: accessibility events mark the screen dirty; nothing is captured while it is
 *   clean, so a still screen costs no screenshots at all.
 * - Adaptive rate: right after a change the watcher checks every 500 ms, then backs off to
 *   1.2 s and 2.5 s while the screen stays quiet.
 * - Deduplication: each capture is reduced to a grey 24-column fingerprint (30 px cells); a frame
 *   where no cell changed by more than 8 levels is dropped, since events can fire without any
 *   visible change.
 * - Compression: kept frames are scaled to 720 px wide and saved as JPEG quality 65.
 * - The person's view is never captured once the session ends: [stop] cancels the watcher and
 *   every capture checks [running] first.
 */
internal class LiveCapture(
    private val ax: AccessibilityService,
    private val hideOverlays: (Boolean) -> Unit,
    private val onFrame: (JSONObject) -> Unit,
) {
    @Volatile var running = false
        private set
    @Volatile var observing = true
    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newSingleThreadExecutor()
    @Volatile private var dirty = true
    @Volatile private var capturing = false
    private var lastChange = 0L
    private var lastShot = 0L
    private var lastPrint: IntArray? = null
    var version = 0
        private set
    var latest: JSONObject? = null
        private set
    private val waiting = mutableListOf<(JSONObject) -> Unit>()

    // Measurements, reported by stats().
    private var shots = 0
    private var kept = 0
    private var duplicates = 0
    private var idleTicks = 0
    private var captureMsTotal = 0L
    private var encodeMsTotal = 0L
    private var bytesTotal = 0L

    private val tick = object : Runnable {
        override fun run() {
            if (!running) return
            val now = SystemClock.uptimeMillis()
            if (observing && dirty && !capturing && now - lastShot >= MIN_INTERVAL_MS) capture(false)
            else if (!dirty) idleTicks++
            val quiet = now - lastChange
            main.postDelayed(this, when {
                quiet < 3_000 -> 500L
                quiet < 15_000 -> 1_200L
                else -> 2_500L
            })
        }
    }

    fun start() {
        running = true
        dirty = true
        lastChange = SystemClock.uptimeMillis()
        main.post(tick)
    }

    fun stop() {
        running = false
        main.removeCallbacks(tick)
        pool.shutdown()
        synchronized(waiting) { waiting.forEach { it(JSONObject().put("ok", false).put("error", "Live Assist ended")) }; waiting.clear() }
        latest = null
    }

    /** The screen was already changing when the newest action started (a game or video). */
    @Volatile private var animating = false

    /** A Live action starts now ([at], uptime ms). */
    fun actStarted(at: Long) { animating = at - lastChange < 300 }

    /** Something on screen changed (an accessibility event or a shared-screen frame). */
    fun markDirty() {
        dirty = true
        lastChange = SystemClock.uptimeMillis()
    }

    /**
     * Waits for the screen to settle after an action that started at [since] (uptime ms):
     * returns [quietMs] after the last change once something changed, or after [idleMs] when
     * nothing changed at all, and never later than [maxMs]. Replaces a fixed wait, so a quick
     * app answers in a fraction of the time and a slow one still gets to finish.
     */
    fun settle(since: Long, quietMs: Long, idleMs: Long, maxMs: Long, done: (JSONObject) -> Unit) {
        val t0 = SystemClock.uptimeMillis()
        main.post(object : Runnable {
            override fun run() {
                val now = SystemClock.uptimeMillis()
                val changed = lastChange > since
                // A screen that never stops moving (games, video) cannot "settle": give the app
                // a short moment to react instead of waiting for the maximum.
                val settled = when {
                    animating -> now - t0 >= maxOf(idleMs, 400L)
                    changed -> now - lastChange >= quietMs
                    else -> now - t0 >= idleMs
                }
                if (settled || now - t0 >= maxMs || !running) {
                    done(JSONObject().put("ok", true).put("changed", changed).put("waited", now - t0))
                } else main.postDelayed(this, 16)
            }
        })
    }

    /** The newest frame; captures first when the screen changed since, or when [force]. */
    fun frame(force: Boolean, done: (JSONObject) -> Unit) {
        if (!running) return done(JSONObject().put("ok", false).put("error", "Live Assist is not running"))
        if (!observing) return done(JSONObject().put("ok", false).put("paused", true)
            .put("error", "The person paused screen sharing. Ask them to resume it, or work without the screen."))
        val have = latest
        if (have != null && !dirty && !force) return done(JSONObject(have.toString()).put("fresh", false))
        synchronized(waiting) { waiting.add(done) }
        main.post { if (!capturing) capture(true) }
    }

    private fun capture(forced: Boolean) {
        if (running && observing && ScreenShare.active) return captureShared(forced)
        if (!running || !observing || Build.VERSION.SDK_INT < 30) {
            if (Build.VERSION.SDK_INT < 30) finishWaiting(JSONObject().put("ok", false).put("error", "Live Assist needs Android 11 or newer to see the screen"))
            return
        }
        capturing = true
        dirty = false
        val t0 = SystemClock.uptimeMillis()
        hideOverlays(true)
        // Wait about two frames so the pointer, drawings and controls are off screen.
        main.postDelayed({
            if (!running) { hideOverlays(false); capturing = false; return@postDelayed }
            ax.takeScreenshot(Display.DEFAULT_DISPLAY, pool, object : AccessibilityService.TakeScreenshotCallback {
                override fun onSuccess(r: AccessibilityService.ScreenshotResult) {
                    main.post { hideOverlays(false) }
                    val t1 = SystemClock.uptimeMillis()
                    try { process(r, t0, t1, forced) } catch (e: Exception) {
                        finishWaiting(JSONObject().put("ok", false).put("error", "Screenshot failed: ${e.message}"))
                    } finally { capturing = false; lastShot = SystemClock.uptimeMillis() }
                }
                override fun onFailure(code: Int) {
                    main.post { hideOverlays(false) }
                    capturing = false
                    lastShot = SystemClock.uptimeMillis()
                    dirty = true
                    // 3 = too soon (Android allows about one screenshot per 333 ms to 1 s).
                    if (code == 3) { main.postDelayed({ if (running && synchronized(waiting) { waiting.isNotEmpty() }) capture(true) }, 400); return }
                    finishWaiting(JSONObject().put("ok", false).put("error", "Android refused the screenshot (code $code). Some apps block screenshots."))
                }
            })
        }, 40)
    }

    /** Screen sharing: the frame is already there; only wait for the one without our overlays. */
    private fun captureShared(forced: Boolean) {
        capturing = true
        dirty = false
        val t0 = SystemClock.uptimeMillis()
        hideOverlays(true)
        ScreenShare.grab(t0 + 24, 140) { bmp ->
            main.post { hideOverlays(false) }
            val t1 = SystemClock.uptimeMillis()
            try {
                if (bmp == null) { capturing = false; dirty = true; main.post { capture(forced) }; return@grab }
                pool.execute {
                    try { processBitmap(bmp, t0, t1, forced) } catch (e: Exception) {
                        finishWaiting(JSONObject().put("ok", false).put("error", "Screen frame failed: ${e.message}"))
                    } finally { capturing = false; lastShot = SystemClock.uptimeMillis() }
                }
            } catch (e: Exception) { capturing = false; finishWaiting(JSONObject().put("ok", false).put("error", "Live Assist ended")) }
        }
    }

    private fun process(r: AccessibilityService.ScreenshotResult, t0: Long, t1: Long, forced: Boolean) {
        val hw = Bitmap.wrapHardwareBuffer(r.hardwareBuffer, r.colorSpace) ?: error("no bitmap")
        val sw = hw.copy(Bitmap.Config.ARGB_8888, false)
        hw.recycle()
        r.hardwareBuffer.close()
        processBitmap(sw, t0, t1, forced)
    }

    private fun processBitmap(sw: Bitmap, t0: Long, t1: Long, forced: Boolean) {
        shots++
        val w = VIEW_WIDTH
        val h = Math.round(sw.height * (VIEW_WIDTH / sw.width.toFloat()))
        val scaled = if (sw.width == w && sw.height == h) sw else Bitmap.createScaledBitmap(sw, w, h, true).also { sw.recycle() }
        val print = Fingerprint.of(scaled)
        val same = Fingerprint.same(lastPrint, print)
        val prev = latest
        if (same && prev != null) {
            duplicates++
            scaled.recycle()
            captureMsTotal += t1 - t0
            finishWaiting(JSONObject(prev.toString()).put("fresh", false).put("duplicate", true))
            return
        }
        lastPrint = print
        val id = "shot-" + System.currentTimeMillis()
        val dir = File(ax.cacheDir, "shots").apply { mkdirs() }
        dir.listFiles()?.let { old -> if (old.size > 40) old.sortedBy { it.lastModified() }.take(old.size - 20).forEach { it.delete() } }
        val file = File(dir, "$id.jpg")
        FileOutputStream(file).use { scaled.compress(Bitmap.CompressFormat.JPEG, 65, it) }
        scaled.recycle()
        val t2 = SystemClock.uptimeMillis()
        kept++
        version++
        captureMsTotal += t1 - t0
        encodeMsTotal += t2 - t1
        bytesTotal += file.length()
        val frame = JSONObject().put("ok", true).put("image", id).put("width", w).put("height", h)
            .put("version", version).put("bytes", file.length()).put("captureMs", t1 - t0).put("encodeMs", t2 - t1)
            .put("at", System.currentTimeMillis()).put("fresh", true).put("shared", ScreenShare.active)
        latest = frame
        finishWaiting(frame)
        if (!forced) onFrame(frame)
    }

    private fun finishWaiting(result: JSONObject) {
        val list = synchronized(waiting) { waiting.toList().also { waiting.clear() } }
        list.forEach { it(result) }
    }

    fun stats(): JSONObject = JSONObject().put("screenshots", shots).put("kept", kept).put("duplicates", duplicates)
        .put("idleChecks", idleTicks)
        .put("avgCaptureMs", if (shots == 0) 0 else captureMsTotal / shots)
        .put("avgEncodeMs", if (kept == 0) 0 else encodeMsTotal / kept)
        .put("avgKB", if (kept == 0) 0 else bytesTotal / kept / 1024)

    companion object {
        const val VIEW_WIDTH = 720
        const val MIN_INTERVAL_MS = 450L

    }
}

/** A coarse grey picture of the screen for telling real changes from repeats. */
internal object Fingerprint {
    const val COLUMNS = 24
    const val THRESHOLD = 8

    fun of(b: Bitmap): IntArray {
        val px = IntArray(b.width * b.height)
        b.getPixels(px, 0, b.width, 0, 0, b.width, b.height)
        return of(px, b.width, b.height)
    }

    /**
     * The mean grey level of each cell of a [COLUMNS]-wide grid (cells are square), sampling
     * every second pixel. Averaging every cell, unlike a filtered downscale, cannot skip a
     * small change such as one typed letter or a new badge.
     */
    fun of(px: IntArray, width: Int, height: Int): IntArray {
        val cell = maxOf(1, width / COLUMNS)
        val rows = maxOf(1, (height + cell - 1) / cell)
        val sum = LongArray(COLUMNS * rows)
        val count = IntArray(COLUMNS * rows)
        var y = 0
        while (y < height) {
            val row = minOf(rows - 1, y / cell) * COLUMNS
            var x = 0
            while (x < width) {
                val i = row + minOf(COLUMNS - 1, x / cell)
                sum[i] += grey(px[y * width + x]).toLong()
                count[i]++
                x += 2
            }
            y += 2
        }
        return IntArray(sum.size) { if (count[it] == 0) 0 else (sum[it] / count[it]).toInt() }
    }

    fun grey(c: Int) = (((c shr 16) and 255) * 299 + ((c shr 8) and 255) * 587 + (c and 255) * 114) / 1000

    /** True when no cell changed by more than [THRESHOLD] grey levels. */
    fun same(a: IntArray?, b: IntArray): Boolean {
        if (a == null || a.size != b.size) return false
        for (i in a.indices) if (Math.abs(a[i] - b[i]) > THRESHOLD) return false
        return true
    }
}
