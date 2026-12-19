package io.chatfusion.flutter.live

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.DisplayMetrics
import android.util.Log
import android.view.WindowManager
import kotlin.math.roundToInt

/**
 * Real screen sharing for Live Assist (Android's "Share your screen" consent, MediaProjection):
 * the whole screen is mirrored into a 720 px wide virtual display, so the newest frame is always
 * ready (no per-shot screenshot request, no rate limit) and changes are seen even in games and
 * video, which send no accessibility events.
 *
 * - Frames arrive only when the screen changes; each one is fingerprinted (at most every 90 ms)
 *   and a real change calls [onChange].
 * - [grab] returns a copy of the newest frame that arrived after a given time, so a capture can
 *   wait for the frame in which the pointer and drawings are hidden.
 * - Android shows its own "sharing" indicator for as long as this runs; the person can stop it
 *   there, and [onStopped] then tells Live Assist to fall back to accessibility screenshots.
 */
object ScreenShare {
    private const val TAG = "ChatFusion"
    const val REQUEST = 7301

    private var projection: MediaProjection? = null
    private var display: VirtualDisplay? = null
    private var reader: ImageReader? = null
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private val lock = Object()
    private var latest: Bitmap? = null
    @Volatile private var latestAt = 0L
    private var lastPrintAt = 0L
    private var lastPrint: IntArray? = null
    private var width = 0
    private var height = 0

    /** Consent result waiting for the foreground service (Android 14 needs the service first). */
    @Volatile private var pendingCode = 0
    @Volatile private var pendingData: Intent? = null
    @Volatile private var pendingDone: ((Boolean, String) -> Unit)? = null

    @JvmStatic @Volatile var active = false
        private set
    @Volatile var onChange: (() -> Unit)? = null
    @Volatile var onStopped: (() -> Unit)? = null

    /** The consent prompt, set to the entire screen where Android lets apps ask for that. */
    @JvmStatic fun consentIntent(c: Context): Intent {
        val m = c.getSystemService(MediaProjectionManager::class.java)
        return if (Build.VERSION.SDK_INT >= 34) m.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
        else m.createScreenCaptureIntent()
    }

    /** Called with the consent result; starts the foreground service, which calls [begin]. */
    @JvmStatic fun consented(c: Context, code: Int, data: Intent?, done: (Boolean, String) -> Unit) {
        if (data == null || code != android.app.Activity.RESULT_OK) return done(false, "Screen sharing was not allowed")
        pendingCode = code
        pendingData = data
        pendingDone = done
        LiveService.startSharing(c)
    }

    /** From LiveService once it runs in the foreground with the media projection type. */
    internal fun begin(c: Context) {
        val data = pendingData ?: return
        val done = pendingDone
        pendingData = null; pendingDone = null
        try {
            stop(false)
            val mpm = c.getSystemService(MediaProjectionManager::class.java)
            val p = mpm.getMediaProjection(pendingCode, data) ?: error("Android gave no projection")
            val t = HandlerThread("live-share").also { it.start() }
            val h = Handler(t.looper)
            p.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() { stop(true) }
            }, h)
            val m = DisplayMetrics()
            @Suppress("DEPRECATION")
            c.getSystemService(WindowManager::class.java)!!.defaultDisplay.getRealMetrics(m)
            width = LiveCapture.VIEW_WIDTH
            height = (m.heightPixels * (width / m.widthPixels.toFloat())).roundToInt()
            val dpi = (m.densityDpi * (width / m.widthPixels.toFloat())).roundToInt().coerceAtLeast(120)
            val r = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 3)
            r.setOnImageAvailableListener({ onImage(it) }, h)
            display = p.createVirtualDisplay("chat-fusion-live", width, height, dpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, r.surface, null, h)
            projection = p; reader = r; thread = t; handler = h
            active = true
            done?.invoke(true, "")
        } catch (e: Exception) {
            Log.w(TAG, "screen share", e)
            stop(false)
            done?.invoke(false, "Screen sharing could not start: ${e.message}")
        }
    }

    private fun onImage(r: ImageReader) {
        val img = try { r.acquireLatestImage() } catch (e: Exception) { null } ?: return
        try {
            val plane = img.planes[0]
            val px = plane.pixelStride
            val rowPx = plane.rowStride / px
            val full = Bitmap.createBitmap(rowPx, img.height, Bitmap.Config.ARGB_8888)
            full.copyPixelsFromBuffer(plane.buffer)
            val bmp = if (rowPx == img.width) full else Bitmap.createBitmap(full, 0, 0, img.width, img.height).also { full.recycle() }
            val now = SystemClock.uptimeMillis()
            synchronized(lock) { latest?.recycle(); latest = bmp; latestAt = now }
            if (now - lastPrintAt >= 90) {
                lastPrintAt = now
                val print = Fingerprint.of(bmp)
                if (!Fingerprint.same(lastPrint, print)) { lastPrint = print; onChange?.invoke() }
            }
        } catch (e: Exception) {
            Log.w(TAG, "share frame", e)
        } finally { img.close() }
    }

    /**
     * A copy of the newest frame that arrived after [after] (uptime ms). The virtual display
     * only sends frames on change, so after [maxWaitMs] the newest frame is used anyway.
     */
    fun grab(after: Long, maxWaitMs: Long, done: (Bitmap?) -> Unit) {
        val h = handler ?: return done(null)
        val t0 = SystemClock.uptimeMillis()
        h.post(object : Runnable {
            override fun run() {
                val fresh = latestAt > after
                if (!fresh && SystemClock.uptimeMillis() - t0 < maxWaitMs && active) { h.postDelayed(this, 8); return }
                val copy = synchronized(lock) { latest?.let { if (it.isRecycled) null else it.copy(Bitmap.Config.ARGB_8888, false) } }
                done(copy)
            }
        })
    }

    @JvmStatic fun stop(byAndroid: Boolean) {
        val wasActive = active
        active = false
        runCatching { display?.release() }
        runCatching { reader?.close() }
        runCatching { projection?.stop() }
        display = null; reader = null; projection = null
        thread?.quitSafely()
        thread = null; handler = null
        synchronized(lock) { latest?.recycle(); latest = null; latestAt = 0 }
        lastPrint = null
        if (wasActive && byAndroid) onStopped?.invoke()
    }
}
