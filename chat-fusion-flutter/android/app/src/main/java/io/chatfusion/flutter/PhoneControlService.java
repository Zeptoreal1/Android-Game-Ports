package io.chatfusion.flutter;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.GestureDescription;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.animation.ValueAnimator;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.util.DisplayMetrics;
import android.view.Display;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.Executors;

/**
 * Phone control for Chat Fusion. Enabled only by the person, in Android's accessibility
 * settings. All coordinates the app exchanges with ChatGPT are in "view space": the screen
 * scaled so its width is VIEW_WIDTH pixels, the same size as the screenshots it sends.
 * While a chat uses it, a small bar at the top of the screen says so and has a Stop button;
 * approvals that the settings ask for appear on that bar, over whatever app is in front.
 */
public class PhoneControlService extends AccessibilityService {
    static final int VIEW_WIDTH = 720;
    static PhoneControlService instance;
    private final Handler main = new Handler(Looper.getMainLooper());
    private String foregroundPackage = "";
    private LinearLayout bar;
    private TextView barText;
    private LinearLayout askRow;
    private TextView askText;
    private Callback pendingAsk;

    interface Callback { void done(String json); }

    final OverlayBubble bubble = new OverlayBubble(this);

    @Override protected void onServiceConnected() { instance = this; }
    @Override public boolean onUnbind(Intent i) { io.chatfusion.flutter.live.LiveSession.end("accessibility off"); bubble.hide(); hideBar(); instance = null; return super.onUnbind(i); }

    void runOnMain(Runnable r) { main.post(r); }

    /**
     * Views (the pill, the bubble, the cursor) may only be touched on the main thread. Calls
     * from the bridge's worker pool hop over here first; this returns true when it re-posted.
     */
    private boolean offMain(Runnable r) {
        if (Looper.myLooper() == Looper.getMainLooper()) return false;
        main.post(r);
        return true;
    }
    static void assertMain(String what) {
        if (Looper.myLooper() != Looper.getMainLooper()) android.util.Log.w("ChatFusion", what + " called off the main thread");
    }
    void runOnMainDelayed(Runnable r, long ms) { main.postDelayed(r, ms); }
    void cancelOnMain(Runnable r) { main.removeCallbacks(r); }
    @Override public void onInterrupt() { }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent e) {
        if (e.getEventType() == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED && e.getPackageName() != null)
            foregroundPackage = e.getPackageName().toString();
        io.chatfusion.flutter.live.LiveSession.onEvent(e);
    }

    // ---- geometry -----------------------------------------------------------------

    private DisplayMetrics metrics() {
        DisplayMetrics m = new DisplayMetrics();
        ((WindowManager) getSystemService(WINDOW_SERVICE)).getDefaultDisplay().getRealMetrics(m);
        return m;
    }
    private float scale() { return VIEW_WIDTH / (float) metrics().widthPixels; }
    private int toScreen(double v) { return (int) Math.round(v / scale()); }

    // ---- observe ------------------------------------------------------------------

    String observe(int maxNodes) {
        try {
            JSONArray nodes = new JSONArray();
            float s = scale();
            List<AccessibilityWindowInfo> windows = getWindows();
            for (AccessibilityWindowInfo w : windows) {
                AccessibilityNodeInfo r = w.getRoot();
                if (r == null) continue;
                CharSequence pkg = r.getPackageName();
                if (pkg != null && pkg.toString().equals(getPackageName()) && bar != null && w.getType() == AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY) continue;
                walk(r, 0, nodes, s, Math.max(50, Math.min(maxNodes, 600)));
            }
            DisplayMetrics m = metrics();
            return new JSONObject().put("ok", true).put("app", foregroundPackage)
                    .put("view", new JSONObject().put("width", VIEW_WIDTH).put("height", Math.round(m.heightPixels * s)))
                    .put("nodes", nodes).toString();
        } catch (Exception e) { return err(e); }
    }

    private void walk(AccessibilityNodeInfo n, int depth, JSONArray out, float s, int max) throws Exception {
        if (n == null || out.length() >= max) return;
        if (!n.isVisibleToUser()) return;
        CharSequence text = n.getText(), desc = n.getContentDescription();
        String id = n.getViewIdResourceName();
        boolean useful = n.isClickable() || n.isEditable() || n.isScrollable() || n.isCheckable()
                || (text != null && text.length() > 0) || (desc != null && desc.length() > 0);
        if (useful) {
            Rect b = new Rect();
            n.getBoundsInScreen(b);
            JSONObject o = new JSONObject();
            String cls = n.getClassName() == null ? "" : n.getClassName().toString();
            o.put("i", out.length()).put("d", depth).put("cls", cls.substring(cls.lastIndexOf('.') + 1));
            if (text != null && text.length() > 0) o.put("text", clip(text.toString(), 160));
            if (desc != null && desc.length() > 0) o.put("desc", clip(desc.toString(), 120));
            if (id != null) o.put("id", id.substring(id.indexOf('/') + 1));
            o.put("b", new JSONArray().put(Math.round(b.left * s)).put(Math.round(b.top * s)).put(Math.round(b.right * s)).put(Math.round(b.bottom * s)));
            if (n.isClickable()) o.put("click", true);
            if (n.isEditable()) o.put("edit", true);
            if (n.isScrollable()) o.put("scroll", true);
            if (n.isCheckable()) o.put("checked", n.isChecked());
            if (n.isFocused()) o.put("focus", true);
            out.put(o);
        }
        for (int i = 0; i < n.getChildCount(); i++) walk(n.getChild(i), depth + 1, out, s, max);
    }

    // ---- screenshot ---------------------------------------------------------------

    void screenshot(Callback cb) { screenshot(cb, false, 0); }

    /** One worker for every capture (the old path made a new thread per screenshot). */
    private final java.util.concurrent.ExecutorService shotPool = Executors.newSingleThreadExecutor();

    /**
     * legacy = the v3.x path, kept only so the in-app benchmark can compare before/after on the
     * same phone: a new executor per call, a 150 ms hide delay and no retry on Android's
     * one-screenshot-per-second limit. The optimised path reuses one executor, waits ~2 frames for
     * the overlays to hide, retries once when Android says "too soon" (code 3) and reports timings.
     */
    void screenshot(Callback cb, boolean legacy, int attempt) {
        if (Build.VERSION.SDK_INT < 30) { cb.done("{\"ok\":false,\"error\":\"Screenshots need Android 11 or newer\"}"); return; }
        // Hiding the pill touches views: that was the "Screenshot failed" from a worker thread.
        if (offMain(() -> screenshot(cb, legacy, attempt))) return;
        final long t0 = android.os.SystemClock.elapsedRealtime();
        final boolean hadBar = bar != null && bar.getVisibility() == View.VISIBLE;
        if (hadBar) bar.setVisibility(View.INVISIBLE);
        final boolean hadBubble = bubble.isShown();
        if (hadBubble) bubble.setVisible(false);
        int hideDelay = (hadBar || hadBubble) ? (legacy ? 150 : 40) : 0;
        // The benchmark's legacy path owns its own executor and shuts it down when done.
        final java.util.concurrent.ExecutorService exec = legacy ? Executors.newSingleThreadExecutor() : shotPool;
        final Runnable restore = () -> { if (hadBar && bar != null) bar.setVisibility(View.VISIBLE); if (hadBubble) bubble.setVisible(true); };
        main.postDelayed(() -> takeScreenshot(Display.DEFAULT_DISPLAY, exec, new TakeScreenshotCallback() {
            @Override public void onSuccess(ScreenshotResult r) {
                long t1 = android.os.SystemClock.elapsedRealtime();
                main.post(restore);
                Bitmap hw = null, sw = null, scaled = null, thumb = null;
                try {
                    hw = Bitmap.wrapHardwareBuffer(r.getHardwareBuffer(), r.getColorSpace());
                    if (hw == null) throw new java.io.IOException("Android returned an empty screenshot");
                    sw = hw.copy(Bitmap.Config.ARGB_8888, false);
                    int w = VIEW_WIDTH, h = Math.round(sw.getHeight() * (VIEW_WIDTH / (float) sw.getWidth()));
                    // createScaledBitmap returns the same object when the size already matches
                    // (a 720 px wide screen): only recycle what this code owns, once, at the end.
                    scaled = Bitmap.createScaledBitmap(sw, w, h, true);
                    String id = "shot-" + System.currentTimeMillis();
                    File dir = new File(getCacheDir(), "shots");
                    //noinspection ResultOfMethodCallIgnored
                    dir.mkdirs();
                    NativeUtil.evictShots(dir);
                    File out = new File(dir, id + ".jpg"), tmp = new File(dir, id + ".part");
                    try (FileOutputStream o = new FileOutputStream(tmp)) { scaled.compress(Bitmap.CompressFormat.JPEG, legacy ? 82 : 78, o); }
                    if (!tmp.renameTo(out)) throw new java.io.IOException("Could not save the screenshot");
                    thumb = Bitmap.createScaledBitmap(scaled, 180, Math.max(1, Math.round(h * 180f / w)), true);
                    ByteArrayOutputStream tb = new ByteArrayOutputStream();
                    thumb.compress(Bitmap.CompressFormat.JPEG, 70, tb);
                    long t2 = android.os.SystemClock.elapsedRealtime();
                    DisplayMetrics m = metrics();
                    cb.done(new JSONObject().put("ok", true).put("image", id).put("width", w).put("height", h).put("app", foregroundPackage)
                            .put("screen", new JSONObject().put("width", m.widthPixels).put("height", m.heightPixels))
                            .put("mode", "accessibility")
                            .put("ms", t2 - t0).put("captureMs", t1 - t0).put("encodeMs", t2 - t1).put("legacy", legacy).put("attempt", attempt)
                            .put("thumb", "data:image/jpeg;base64," + Base64.encodeToString(tb.toByteArray(), Base64.NO_WRAP)).toString());
                } catch (Exception e) {
                    cb.done(err(e));
                } finally {
                    try { r.getHardwareBuffer().close(); } catch (Exception ignored) { }
                    recycle(thumb, scaled, sw, hw);
                    if (legacy) exec.shutdown();
                }
            }
            @Override public void onFailure(int code) {
                main.post(restore);
                if (legacy) exec.shutdown();
                // 3 = ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT: Android allows about one per second.
                if (!legacy && code == 3 && attempt == 0) { main.postDelayed(() -> screenshot(cb, false, 1), 1000); return; }
                String why = code == 3 ? "Android allows about one screenshot per second; try again in a moment"
                        : code == 2 ? "This screen is protected (the app blocks screenshots)"
                        : code == 1 ? "Android had an internal error taking the screenshot"
                        : code == 4 ? "The screen is not available (it may be off or locked)"
                        : "Android refused the screenshot";
                cb.done("{\"ok\":false,\"code\":" + code + ",\"error\":" + JSONObject.quote("Screenshot failed: " + why + " (code " + code + ")") + "}");
            }
        }), hideDelay);
    }

    /** Recycles each distinct bitmap once (createScaledBitmap may hand back its input). */
    private static void recycle(Bitmap... all) {
        java.util.Set<Bitmap> seen = java.util.Collections.newSetFromMap(new java.util.IdentityHashMap<>());
        for (Bitmap b : all) if (b != null && seen.add(b) && !b.isRecycled()) b.recycle();
    }


    // ---- actions ------------------------------------------------------------------

    // One cursor on screen: Live Assist's pointer while a Live session runs, else the tap cursor.
    private void cursorTo(float x, float y, Runnable arrived) {
        if (!io.chatfusion.flutter.live.LiveSession.glide(x, y, arrived)) bubble.cursor.moveTo(x, y, arrived);
    }
    private void cursorPress(float x, float y) {
        if (!io.chatfusion.flutter.live.LiveSession.press(x, y)) bubble.cursor.press(x, y);
    }
    private void cursorDrag(float x, float y, long ms) {
        if (!io.chatfusion.flutter.live.LiveSession.follow(x, y, ms)) bubble.cursor.drag(x, y, ms);
    }

    /** The cursor glides to the point first (at most ~300 ms), then the touch happens there. */
    void tap(double x, double y, long ms, Callback cb) {
        if (offMain(() -> tap(x, y, ms, cb))) return;
        int sx = toScreen(x), sy = toScreen(y);
        cursorTo(sx, sy, () -> {
            cursorPress(sx, sy);
            Path p = new Path();
            p.moveTo(sx, sy);
            gesture(new GestureDescription.StrokeDescription(p, 0, Math.max(1, ms)), cb);
        });
    }

    void swipe(double x1, double y1, double x2, double y2, long ms, Callback cb) {
        if (offMain(() -> swipe(x1, y1, x2, y2, ms, cb))) return;
        int ax = toScreen(x1), ay = toScreen(y1), bx = toScreen(x2), by = toScreen(y2);
        long dur = Math.max(50, Math.min(ms, 5000));
        cursorTo(ax, ay, () -> {
            Path p = new Path();
            p.moveTo(ax, ay);
            p.lineTo(bx, by);
            cursorDrag(bx, by, dur);
            gesture(new GestureDescription.StrokeDescription(p, 0, dur), cb);
        });
    }

    private void gesture(GestureDescription.StrokeDescription s, Callback cb) {
        assertMain("gesture");
        GestureDescription g = new GestureDescription.Builder().addStroke(s).build();
        final boolean hadBubble = bubble.isShown();
        if (hadBubble) bubble.setVisible(false); // never tap our own bubble
        boolean sent = dispatchGesture(g, new GestureResultCallback() {
            @Override public void onCompleted(GestureDescription d) { if (hadBubble) bubble.setVisible(true); cb.done("{\"ok\":true}"); }
            @Override public void onCancelled(GestureDescription d) { if (hadBubble) bubble.setVisible(true); cb.done("{\"ok\":false,\"error\":\"gesture cancelled\"}"); }
        }, main);
        if (!sent) { if (hadBubble) bubble.setVisible(true); cb.done("{\"ok\":false,\"error\":\"gesture rejected\"}"); }
    }

    void doubleTap(double x, double y, Callback cb) {
        if (offMain(() -> doubleTap(x, y, cb))) return;
        int sx = toScreen(x), sy = toScreen(y);
        cursorTo(sx, sy, () -> {
            cursorPress(sx, sy);
            main.postDelayed(() -> cursorPress(sx, sy), 140);
            Path a = new Path(); a.moveTo(sx, sy);
            Path b = new Path(); b.moveTo(sx, sy);
            GestureDescription g = new GestureDescription.Builder()
                    .addStroke(new GestureDescription.StrokeDescription(a, 0, 40))
                    .addStroke(new GestureDescription.StrokeDescription(b, 140, 40)).build();
            run(g, cb);
        });
    }

    /** Long-press at the start, then move to the end (drag and drop, rearranging icons, sliders). */
    void drag(double x1, double y1, double x2, double y2, long holdMs, long moveMs, Callback cb) {
        if (offMain(() -> drag(x1, y1, x2, y2, holdMs, moveMs, cb))) return;
        int ax = toScreen(x1), ay = toScreen(y1), bx = toScreen(x2), by = toScreen(y2);
        long hold = Math.max(100, Math.min(holdMs, 3000)), move = Math.max(100, Math.min(moveMs, 5000));
        cursorTo(ax, ay, () -> {
            cursorPress(ax, ay);
            main.postDelayed(() -> cursorDrag(bx, by, move), hold);
            dragNow(ax, ay, bx, by, hold, move, cb);
        });
    }

    private void dragNow(int ax, int ay, int bx, int by, long hold, long move, Callback cb) {
        if (Build.VERSION.SDK_INT >= 26) {
            Path p1 = new Path(); p1.moveTo(ax, ay); p1.lineTo(ax + 1, ay);
            GestureDescription.StrokeDescription s1 = new GestureDescription.StrokeDescription(p1, 0, hold, true);
            Path p2 = new Path(); p2.moveTo(ax + 1, ay); p2.lineTo(bx, by);
            GestureDescription.StrokeDescription s2 = s1.continueStroke(p2, 0, move, false);
            run(new GestureDescription.Builder().addStroke(s1).build(), json -> {
                if (!json.contains("\"ok\":true")) { cb.done(json); return; }
                run(new GestureDescription.Builder().addStroke(s2).build(), cb);
            });
        } else {
            Path p = new Path(); p.moveTo(ax, ay); p.lineTo(bx, by);
            run(new GestureDescription.Builder().addStroke(new GestureDescription.StrokeDescription(p, 0, hold + move)).build(), cb);
        }
    }

    /** Cancels any gesture in flight by dispatching a 1 ms touch off to the side. */
    void interrupt() {
        if (offMain(this::interrupt)) return;
        Path p = new Path(); p.moveTo(1, 1);
        dispatchGesture(new GestureDescription.Builder().addStroke(new GestureDescription.StrokeDescription(p, 0, 1)).build(), null, main);
    }

    private void run(GestureDescription g, Callback cb) {
        assertMain("run");
        final boolean hadBubble = bubble.isShown();
        if (hadBubble) bubble.setVisible(false);
        boolean sent = dispatchGesture(g, new GestureResultCallback() {
            @Override public void onCompleted(GestureDescription d) { if (hadBubble) bubble.setVisible(true); cb.done("{\"ok\":true}"); }
            @Override public void onCancelled(GestureDescription d) { if (hadBubble) bubble.setVisible(true); cb.done("{\"ok\":false,\"error\":\"gesture cancelled\"}"); }
        }, main);
        if (!sent) { if (hadBubble) bubble.setVisible(true); cb.done("{\"ok\":false,\"error\":\"gesture rejected\"}"); }
    }

    /** Finds on-screen elements whose text, description or view id contains the query. */
    String findElements(String query, int limit) {
        try {
            String w = query == null ? "" : query.toLowerCase(Locale.ROOT);
            JSONArray out = new JSONArray();
            float s = scale();
            for (AccessibilityWindowInfo win : getWindows()) collect(win.getRoot(), w, out, s, Math.max(1, Math.min(limit, 50)));
            return new JSONObject().put("ok", true).put("query", query).put("count", out.length()).put("matches", out).toString();
        } catch (Exception e) { return err(e); }
    }

    private void collect(AccessibilityNodeInfo n, String w, JSONArray out, float s, int max) throws Exception {
        if (n == null || out.length() >= max || !n.isVisibleToUser()) return;
        String l = label(n), id = n.getViewIdResourceName();
        if ((!l.isEmpty() && l.toLowerCase(Locale.ROOT).contains(w)) || (id != null && id.toLowerCase(Locale.ROOT).contains(w))) {
            Rect b = new Rect();
            n.getBoundsInScreen(b);
            AccessibilityNodeInfo c = n;
            while (c != null && !c.isClickable()) c = c.getParent();
            JSONObject o = new JSONObject().put("text", clip(l, 160))
                    .put("b", new JSONArray().put(Math.round(b.left * s)).put(Math.round(b.top * s)).put(Math.round(b.right * s)).put(Math.round(b.bottom * s)))
                    .put("center", new JSONArray().put(Math.round(b.centerX() * s)).put(Math.round(b.centerY() * s)))
                    .put("clickable", c != null);
            if (id != null) o.put("id", id.substring(id.indexOf('/') + 1));
            if (n.isEditable()) o.put("edit", true);
            out.put(o);
        }
        for (int i = 0; i < n.getChildCount(); i++) collect(n.getChild(i), w, out, s, max);
    }

    /** Polls the accessibility tree until an element matching the text appears (or disappears). */
    void waitFor(String text, boolean gone, long timeoutMs, Callback cb) {
        final long end = System.currentTimeMillis() + Math.max(200, Math.min(timeoutMs, 30000));
        final String w = text.toLowerCase(Locale.ROOT);
        final long start = System.currentTimeMillis();
        Runnable[] tick = new Runnable[1];
        tick[0] = () -> {
            boolean present = false;
            try { for (AccessibilityWindowInfo win : getWindows()) if (find(win.getRoot(), w) != null) { present = true; break; } } catch (Exception ignored) { }
            if (present != gone) { cb.done("{\"ok\":true,\"ms\":" + (System.currentTimeMillis() - start) + "}"); return; }
            if (System.currentTimeMillis() > end) { cb.done("{\"ok\":false,\"error\":\"Timed out waiting for " + (gone ? "it to disappear" : "it to appear") + "\"}"); return; }
            main.postDelayed(tick[0], 250);
        };
        main.post(tick[0]);
    }

    /** Device facts: foreground app, screen, orientation, battery, network, storage. */
    String state() {
        try {
            DisplayMetrics m = metrics();
            float s = scale();
            JSONObject o = new JSONObject().put("ok", true).put("app", foregroundPackage)
                    .put("screen", new JSONObject().put("width", m.widthPixels).put("height", m.heightPixels).put("dpi", m.densityDpi))
                    .put("view", new JSONObject().put("width", VIEW_WIDTH).put("height", Math.round(m.heightPixels * s)))
                    .put("orientation", m.widthPixels > m.heightPixels ? "landscape" : "portrait")
                    .put("android", Build.VERSION.RELEASE).put("sdk", Build.VERSION.SDK_INT).put("model", Build.MANUFACTURER + " " + Build.MODEL);
            android.os.BatteryManager bm = (android.os.BatteryManager) getSystemService(BATTERY_SERVICE);
            if (bm != null) o.put("battery", new JSONObject().put("percent", bm.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)).put("charging", bm.isCharging()));
            try {
                android.net.ConnectivityManager cm = (android.net.ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
                android.net.NetworkCapabilities nc = cm.getNetworkCapabilities(cm.getActiveNetwork());
                String net = nc == null ? "offline" : nc.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) ? "wifi"
                        : nc.hasTransport(android.net.NetworkCapabilities.TRANSPORT_CELLULAR) ? "cellular" : "other";
                o.put("network", net);
            } catch (Exception ignored) { o.put("network", "unknown"); }
            android.os.StatFs fs = new android.os.StatFs(android.os.Environment.getDataDirectory().getPath());
            o.put("storage", new JSONObject().put("freeGB", Math.round(fs.getAvailableBytes() / 1e8) / 10.0).put("totalGB", Math.round(fs.getTotalBytes() / 1e8) / 10.0));
            o.put("time", System.currentTimeMillis());
            return o.toString();
        } catch (Exception e) { return err(e); }
    }

    /** Taps the element showing [want]: the cursor glides to it and presses, then it is clicked. */
    void clickTextVisibly(String want, Callback cb) {
        if (offMain(() -> clickTextVisibly(want, cb))) return;
        try {
            String w = want.toLowerCase(Locale.ROOT);
            for (AccessibilityWindowInfo win : getWindows()) {
                AccessibilityNodeInfo root = win.getRoot();
                if (root != null && root.getPackageName() != null && getPackageName().contentEquals(root.getPackageName())
                        && win.getType() == AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY) continue;
                AccessibilityNodeInfo found = find(root, w);
                if (found == null) continue;
                Rect b = new Rect();
                found.getBoundsInScreen(b);
                String name = label(found);
                cursorTo(b.centerX(), b.centerY(), () -> {
                    cursorPress(b.centerX(), b.centerY());
                    AccessibilityNodeInfo c = found;
                    while (c != null && !c.isClickable()) c = c.getParent();
                    try {
                        if (c != null && c.performAction(AccessibilityNodeInfo.ACTION_CLICK)) { cb.done(new JSONObject().put("ok", true).put("clicked", name).toString()); return; }
                        Path p = new Path();
                        p.moveTo(b.centerX(), b.centerY());
                        gesture(new GestureDescription.StrokeDescription(p, 0, 60), r -> {
                            try { cb.done(new JSONObject().put("ok", r.contains("true")).put("tapped", name).toString()); } catch (Exception e) { cb.done(err(e)); }
                        });
                    } catch (Exception e) { cb.done(err(e)); }
                });
                return;
            }
            cb.done("{\"ok\":false,\"error\":\"Nothing on screen matches that text\"}");
        } catch (Exception e) { cb.done(err(e)); }
    }

    String clickText(String want) {
        try {
            String w = want.toLowerCase(Locale.ROOT);
            for (AccessibilityWindowInfo win : getWindows()) {
                AccessibilityNodeInfo found = find(win.getRoot(), w);
                if (found == null) continue;
                AccessibilityNodeInfo c = found;
                while (c != null && !c.isClickable()) c = c.getParent();
                if (c != null && c.performAction(AccessibilityNodeInfo.ACTION_CLICK))
                    return new JSONObject().put("ok", true).put("clicked", label(found)).toString();
                Rect b = new Rect();
                found.getBoundsInScreen(b);
                Path p = new Path();
                p.moveTo(b.centerX(), b.centerY());
                dispatchGesture(new GestureDescription.Builder().addStroke(new GestureDescription.StrokeDescription(p, 0, 60)).build(), null, main);
                return new JSONObject().put("ok", true).put("tapped", label(found)).toString();
            }
            return "{\"ok\":false,\"error\":\"Nothing on screen matches that text\"}";
        } catch (Exception e) { return err(e); }
    }

    private AccessibilityNodeInfo find(AccessibilityNodeInfo n, String w) {
        if (n == null || !n.isVisibleToUser()) return null;
        String l = label(n).toLowerCase(Locale.ROOT);
        if (!l.isEmpty() && l.contains(w)) return n;
        for (int i = 0; i < n.getChildCount(); i++) {
            AccessibilityNodeInfo r = find(n.getChild(i), w);
            if (r != null) return r;
        }
        return null;
    }

    private static String label(AccessibilityNodeInfo n) {
        CharSequence t = n.getText(), d = n.getContentDescription();
        return t != null && t.length() > 0 ? t.toString() : d != null ? d.toString() : "";
    }

    String type(String text, boolean append, boolean enter) {
        try {
            AccessibilityNodeInfo f = findFocus(AccessibilityNodeInfo.FOCUS_INPUT);
            if (f == null || !f.isEditable()) {
                AccessibilityNodeInfo r = getRootInActiveWindow();
                f = firstEditable(r);
                if (f != null) f.performAction(AccessibilityNodeInfo.ACTION_FOCUS);
            }
            if (f == null) return "{\"ok\":false,\"error\":\"No text field is focused. Tap one first.\"}";
            String value = text;
            if (append && f.getText() != null) value = f.getText().toString() + text;
            Bundle a = new Bundle();
            a.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value);
            boolean ok = f.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, a);
            if (ok && enter && Build.VERSION.SDK_INT >= 30)
                f.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.getId());
            return ok ? "{\"ok\":true}" : "{\"ok\":false,\"error\":\"The field refused the text\"}";
        } catch (Exception e) { return err(e); }
    }

    private AccessibilityNodeInfo firstEditable(AccessibilityNodeInfo n) {
        if (n == null) return null;
        if (n.isEditable() && n.isVisibleToUser()) return n;
        for (int i = 0; i < n.getChildCount(); i++) {
            AccessibilityNodeInfo r = firstEditable(n.getChild(i));
            if (r != null) return r;
        }
        return null;
    }

    String key(String k) {
        int action;
        switch (k == null ? "" : k.toLowerCase(Locale.ROOT)) {
            case "back": action = GLOBAL_ACTION_BACK; break;
            case "home": action = GLOBAL_ACTION_HOME; break;
            case "recents": action = GLOBAL_ACTION_RECENTS; break;
            case "notifications": action = GLOBAL_ACTION_NOTIFICATIONS; break;
            case "quick_settings": action = GLOBAL_ACTION_QUICK_SETTINGS; break;
            case "enter": {
                AccessibilityNodeInfo f = findFocus(AccessibilityNodeInfo.FOCUS_INPUT);
                boolean ok = f != null && Build.VERSION.SDK_INT >= 30 && f.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.getId());
                return ok ? "{\"ok\":true}" : "{\"ok\":false,\"error\":\"No focused field to press Enter in\"}";
            }
            default: return "{\"ok\":false,\"error\":\"key must be back, home, recents, notifications, quick_settings or enter\"}";
        }
        return performGlobalAction(action) ? "{\"ok\":true}" : "{\"ok\":false,\"error\":\"Android refused " + k + "\"}";
    }

    String listApps() {
        try {
            PackageManager pm = getPackageManager();
            Intent i = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
            JSONArray out = new JSONArray();
            for (ResolveInfo r : pm.queryIntentActivities(i, 0))
                out.put(new JSONObject().put("name", r.loadLabel(pm).toString()).put("package", r.activityInfo.packageName));
            return new JSONObject().put("ok", true).put("apps", out).toString();
        } catch (Exception e) { return err(e); }
    }

    /** The launcher entry that best matches [want]: a package name, an exact label, then a label
     *  that starts with or contains it. Null when nothing matches. */
    private ResolveInfo findApp(String want) {
        PackageManager pm = getPackageManager();
        Intent i = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
        String w = want.trim().toLowerCase(Locale.ROOT);
        ResolveInfo starts = null, contains = null;
        for (ResolveInfo r : pm.queryIntentActivities(i, 0)) {
            String label = r.loadLabel(pm).toString().toLowerCase(Locale.ROOT).trim();
            if (r.activityInfo.packageName.equalsIgnoreCase(w) || label.equals(w)) return r;
            if (starts == null && label.startsWith(w)) starts = r;
            if (contains == null && label.contains(w)) contains = r;
        }
        return starts != null ? starts : contains;
    }

    /** True when the node's text or description names the app: "Discord", "Discord, 1 notification". */
    private static boolean namesApp(AccessibilityNodeInfo n, String label) {
        for (CharSequence cs : new CharSequence[]{n.getText(), n.getContentDescription()}) {
            if (cs == null) continue;
            String t = cs.toString().trim().toLowerCase(Locale.ROOT);
            if (t.equals(label) || t.startsWith(label + ",") || t.startsWith(label + " (") || t.startsWith(label + ".")) return true;
        }
        return false;
    }

    /** The on-screen launcher icon for [label], as screen bounds, or null. */
    private Rect findIcon(String label) {
        DisplayMetrics m = new DisplayMetrics();
        ((WindowManager) getSystemService(WINDOW_SERVICE)).getDefaultDisplay().getRealMetrics(m);
        Rect screen = new Rect(0, dp(28), m.widthPixels, m.heightPixels - dp(8));
        try {
            for (AccessibilityWindowInfo win : getWindows()) {
                AccessibilityNodeInfo root = win.getRoot();
                if (root == null || getPackageName().contentEquals(root.getPackageName() == null ? "" : root.getPackageName())) continue;
                java.util.ArrayDeque<AccessibilityNodeInfo> q = new java.util.ArrayDeque<>();
                q.add(root);
                int seen = 0;
                while (!q.isEmpty() && seen++ < 3000) {
                    AccessibilityNodeInfo n = q.poll();
                    if (n == null) continue;
                    if (n.isVisibleToUser() && namesApp(n, label)) {
                        Rect r = new Rect();
                        n.getBoundsInScreen(r);
                        if (!r.isEmpty() && screen.contains(r.centerX(), r.centerY())) return r;
                    }
                    for (int k = 0; k < n.getChildCount(); k++) q.add(n.getChild(k));
                }
            }
        } catch (Exception ignored) { }
        return null;
    }

    /** A tap at screen pixels with the gliding cursor. */
    private void tapPx(int sx, int sy, Callback cb) {
        cursorTo(sx, sy, () -> {
            cursorPress(sx, sy);
            Path p = new Path();
            p.moveTo(sx, sy);
            gesture(new GestureDescription.StrokeDescription(p, 0, 45), cb);
        });
    }

    /**
     * Opens an app the way a person would, so it can be followed on screen: Home, then the cursor
     * glides to the app's icon and taps it. When the icon is not on the home screen it looks in
     * the app drawer (swipe up). If the icon cannot be found or the tap did not open the app, the
     * app is launched directly. The result says which happened.
     */
    void openAppVisibly(String want, Callback cb) {
        if (offMain(() -> openAppVisibly(want, cb))) return;
        ResolveInfo app = findApp(want);
        if (app == null) { cb.done("{\"ok\":false,\"error\":\"No installed app matches " + JSONObject.quote(want).replace("\"", "") + "\"}"); return; }
        String pkg = app.activityInfo.packageName;
        String label = app.loadLabel(getPackageManager()).toString().trim().toLowerCase(Locale.ROOT);
        if (pkg.equals(foregroundPackage)) { cb.done(result(true, pkg, "already open")); return; }
        performGlobalAction(GLOBAL_ACTION_HOME);
        // Go on the moment the home screen shows the icon (checked every 40 ms), not after a
        // fixed wait; at most 700 ms.
        final String home = launcherPackage();
        waitUntil(() -> home != null && home.equals(foregroundPackage) && findIcon(label) != null, 700, () -> tryIcon(pkg, label, cb, false));
    }

    /** The home screen app's package, or null. */
    private String launcherPackage() {
        try {
            ResolveInfo ri = getPackageManager().resolveActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), android.content.pm.PackageManager.MATCH_DEFAULT_ONLY);
            return ri == null || ri.activityInfo == null ? null : ri.activityInfo.packageName;
        } catch (Exception e) { return null; }
    }

    /** Runs [then] as soon as [ok] holds (checked every 40 ms on the main thread), or after [maxMs]. */
    void waitUntil(java.util.function.BooleanSupplier ok, long maxMs, Runnable then) {
        final long end = android.os.SystemClock.uptimeMillis() + maxMs;
        main.post(new Runnable() {
            @Override public void run() {
                boolean done;
                try { done = ok.getAsBoolean(); } catch (Exception e) { done = false; }
                if (done || android.os.SystemClock.uptimeMillis() >= end) then.run();
                else main.postDelayed(this, 40);
            }
        });
    }

    private void tryIcon(String pkg, String label, Callback cb, boolean inDrawer) {
        Rect icon = findIcon(label);
        if (icon != null) {
            // Done the moment the app is in front (checked every 40 ms), at most 1.5 s.
            tapPx(icon.centerX(), icon.centerY(), r -> waitUntil(() -> pkg.equals(foregroundPackage), 1500, () -> {
                if (pkg.equals(foregroundPackage)) cb.done(result(true, pkg, inDrawer ? "tapped its icon in the app drawer" : "tapped its icon on the home screen"));
                else launchDirect(pkg, cb, "tapped its icon, then launched it because it did not open");
            }));
            return;
        }
        if (inDrawer) { launchDirect(pkg, cb, "icon not found on the home screen or the first page of the app drawer, so launched directly"); return; }
        // Not on this home page: open the app drawer with a swipe up, following it with the cursor.
        DisplayMetrics m = new DisplayMetrics();
        ((WindowManager) getSystemService(WINDOW_SERVICE)).getDefaultDisplay().getRealMetrics(m);
        int x = m.widthPixels / 2, y1 = (int) (m.heightPixels * .82f), y2 = (int) (m.heightPixels * .3f);
        cursorTo(x, y1, () -> {
            Path p = new Path();
            p.moveTo(x, y1);
            p.lineTo(x, y2);
            cursorDrag(x, y2, 260);
            gesture(new GestureDescription.StrokeDescription(p, 0, 260), r -> waitUntil(() -> findIcon(label) != null, 900, () -> tryIcon(pkg, label, cb, true)));
        });
    }

    private void launchDirect(String pkg, Callback cb, String how) {
        try {
            Intent launch = getPackageManager().getLaunchIntentForPackage(pkg);
            if (launch == null) { cb.done("{\"ok\":false,\"error\":\"The app has no launch screen\"}"); return; }
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(launch);
            cb.done(result(true, pkg, how));
        } catch (Exception e) { cb.done(err(e)); }
    }

    private static String result(boolean ok, String pkg, String how) {
        try { return new JSONObject().put("ok", ok).put("opened", pkg).put("how", how).toString(); }
        catch (Exception e) { return "{\"ok\":" + ok + "}"; }
    }

    String openApp(String want) {
        try {
            PackageManager pm = getPackageManager();
            Intent launch = pm.getLaunchIntentForPackage(want);
            if (launch == null) {
                Intent i = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
                String w = want.toLowerCase(Locale.ROOT);
                for (ResolveInfo r : pm.queryIntentActivities(i, 0)) {
                    if (r.loadLabel(pm).toString().toLowerCase(Locale.ROOT).contains(w)) {
                        launch = pm.getLaunchIntentForPackage(r.activityInfo.packageName);
                        break;
                    }
                }
            }
            if (launch == null) return "{\"ok\":false,\"error\":\"No installed app matches " + JSONObject.quote(want).replace("\"", "") + "\"}";
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(launch);
            return new JSONObject().put("ok", true).put("opened", launch.getPackage() == null ? want : launch.getPackage()).toString();
        } catch (Exception e) { return err(e); }
    }

    // ---- status bar overlay -------------------------------------------------------

    void showBar(String text) {
        main.post(() -> {
            // Live Assist has its own pill: never show two.
            if (io.chatfusion.flutter.live.LiveSession.getActive()) { io.chatfusion.flutter.live.LiveSession.status(text); return; }
            boolean fresh = bar == null;
            if (fresh) buildBar();
            setBarText(text);
            bar.setVisibility(View.VISIBLE);
            if (fresh) enter();
        });
    }

    void hideBar() {
        main.post(() -> {
            if (bar == null) return;
            final View v = bar;
            bar = null;
            main.removeCallbacks(barCollapse);
            if (barAnim != null) barAnim.cancel();
            barDetail = null;
            barOpen = false;
            bubble.cursor.hide();
            if (pendingAsk != null) { pendingAsk.done("{\"ok\":true,\"allowed\":false}"); pendingAsk = null; }
            v.animate().alpha(0f).scaleX(.9f).scaleY(.9f).translationY(-dp(10)).setDuration(200).withEndAction(() -> {
                try { ((WindowManager) getSystemService(WINDOW_SERVICE)).removeView(v); } catch (Exception ignored) { }
            }).start();
        });
    }

    /** Shows Allow / Deny on the pill, over any app. */
    void ask(String question, Callback cb) {
        main.post(() -> {
            boolean fresh = bar == null;
            if (fresh) buildBar();
            if (pendingAsk != null) pendingAsk.done("{\"ok\":true,\"allowed\":false}");
            pendingAsk = cb;
            askText.setText(question);
            askRow.setVisibility(View.VISIBLE);
            bar.setVisibility(View.VISIBLE);
            if (fresh) enter();
        });
    }

    private void answer(boolean allowed) {
        askRow.setVisibility(View.GONE);
        Callback cb = pendingAsk;
        pendingAsk = null;
        if (cb != null) cb.done("{\"ok\":true,\"allowed\":" + allowed + "}");
    }

    /** Opens Chat Fusion from here: the accessibility service may start activities from the background. */
    void openSelf() {
        main.post(() -> {
            try {
                Intent i = getPackageManager().getLaunchIntentForPackage(getPackageName());
                if (i == null) i = new Intent(this, MainActivity.class);
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT | Intent.FLAG_ACTIVITY_SINGLE_TOP);
                startActivity(i);
            } catch (Exception e) {
                if (MainActivity.current != null) MainActivity.current.bringToFront();
            }
        });
    }

    private int dp(float v) { return Math.round(v * getResources().getDisplayMetrics().density); }

    // ---- the pill: M3 Expressive, expands to show what ChatGPT is doing ---------------

    private TextView barDetail;
    private GradientDrawable barBg;
    private View barDot;
    private ValueAnimator barAnim;
    private boolean barOpen;
    private final Runnable barCollapse = () -> setExpanded(false);

    /** The step line ("Tapping Send"): one line in the pill, crossfaded when it changes. */
    private void setBarText(String text) {
        String t = text == null ? "" : text.replaceFirst("^Chat Fusion · ", "");
        if (t.contentEquals(barText.getText())) return;
        barText.animate().cancel();
        barText.animate().alpha(0f).translationY(-dp(4)).setDuration(90).withEndAction(() -> {
            barText.setText(t);
            barText.setTranslationY(dp(4));
            barText.animate().alpha(1f).translationY(0).setDuration(160)
                    .setInterpolator(new android.view.animation.DecelerateInterpolator()).start();
        }).start();
        // A long step opens the pill so the whole line can be read.
        if (barText.getPaint().measureText(t) > dp(190)) live(t);
    }

    /** The live text (reasoning, the reply as it is written): the pill grows to show it, then settles. */
    void barLive(String text) {
        main.post(() -> {
            if (text == null || text.trim().isEmpty()) return;
            if (io.chatfusion.flutter.live.LiveSession.getActive()) { io.chatfusion.flutter.live.LiveSession.caption(text.trim()); return; }
            if (bar == null) return;
            live(text.trim());
        });
    }

    private void live(String t) {
        if (barDetail == null) return;
        if (!t.contentEquals(barDetail.getText())) {
            barDetail.animate().cancel();
            barDetail.setAlpha(barOpen ? .4f : 0f);
            barDetail.setText(t);
            barDetail.animate().alpha(1f).setDuration(200).start();
        }
        setExpanded(true);
        main.removeCallbacks(barCollapse);
        main.postDelayed(barCollapse, 4500);
    }

    /** Springs the detail area open or closed; the pill's corners morph from round to 26 dp. */
    private void setExpanded(boolean open) {
        if (bar == null || barDetail == null || open == barOpen) return;
        barOpen = open;
        if (barAnim != null) barAnim.cancel();
        int fromH = barDetail.getVisibility() == View.VISIBLE ? barDetail.getHeight() : 0;
        barDetail.setVisibility(View.VISIBLE);
        int targetW = dp(280);
        barDetail.measure(View.MeasureSpec.makeMeasureSpec(targetW, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        int toH = open ? barDetail.getMeasuredHeight() : 0;
        int fromW = barDetail.getLayoutParams().width > 0 ? barDetail.getLayoutParams().width : bar.getWidth() - bar.getPaddingLeft() - bar.getPaddingRight();
        int toW = open ? Math.max(targetW, fromW) : Math.max(1, fromW);
        float fromR = barBg.getCornerRadius(), toR = open ? dp(26) : dp(28);
        barAnim = ValueAnimator.ofFloat(0f, 1f);
        barAnim.setDuration(open ? 420 : 300);
        barAnim.setInterpolator(open ? new android.view.animation.OvershootInterpolator(.9f) : new android.view.animation.DecelerateInterpolator());
        barAnim.addUpdateListener(an -> {
            float f = (float) an.getAnimatedValue();
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) barDetail.getLayoutParams();
            lp.height = Math.max(0, Math.round(fromH + (toH - fromH) * f));
            lp.width = Math.max(1, Math.round(fromW + (toW - fromW) * Math.min(1f, f)));
            barDetail.setLayoutParams(lp);
            barBg.setCornerRadius(fromR + (toR - fromR) * Math.min(1f, f));
        });
        barAnim.addListener(new android.animation.AnimatorListenerAdapter() {
            @Override public void onAnimationEnd(android.animation.Animator a) {
                if (!barOpen && barDetail != null) {
                    barDetail.setVisibility(View.GONE);
                    LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) barDetail.getLayoutParams();
                    lp.width = LinearLayout.LayoutParams.WRAP_CONTENT;
                    lp.height = LinearLayout.LayoutParams.WRAP_CONTENT;
                    barDetail.setLayoutParams(lp);
                }
            }
        });
        barAnim.start();
    }

    private void enter() {
        bar.setAlpha(0f);
        bar.setScaleX(.86f);
        bar.setScaleY(.86f);
        bar.setTranslationY(-dp(14));
        bar.animate().alpha(1f).scaleX(1f).scaleY(1f).translationY(0).setDuration(380)
                .setInterpolator(new android.view.animation.OvershootInterpolator(1.1f)).start();
    }

    /** Colours the app's look chose for the pill; null = the default M3 look. */
    private static volatile Integer barBgColor, barAccentColor;
    static void setBarColors(String bg, String accent) {
        barBgColor = parseColor(bg);
        barAccentColor = parseColor(accent);
        PhoneControlService p = instance;
        if (p != null) p.main.post(() -> { if (p.barBg != null) { p.barBg.setColor(p.barBgNow()); p.barBg.setStroke(p.dp(1), withAlpha(p.accent(), 0x40)); }
            if (p.barText != null) p.barText.setTextColor(p.barLight() ? Color.parseColor("#1D1B20") : Color.parseColor("#E6E0E9"));
            if (p.barDetail != null) p.barDetail.setTextColor(p.barLight() ? Color.parseColor("#49454F") : Color.parseColor("#CAC4D0")); });
    }
    private static Integer parseColor(String s) {
        if (s == null || s.isEmpty()) return null;
        try { return Color.parseColor(s); } catch (IllegalArgumentException e) { return null; }
    }
    /** A light pill background needs dark text. */
    private boolean barLight() {
        int c = barBgNow();
        double l = (0.299 * Color.red(c) + 0.587 * Color.green(c) + 0.114 * Color.blue(c)) / 255.0;
        return l > 0.6;
    }
    private int barBgNow() { Integer c = barBgColor; return c != null ? c : Color.parseColor("#F21D1B20"); }

    private int accent() {
        Integer o = barAccentColor;
        if (o != null) return o;
        if (Build.VERSION.SDK_INT >= 31) return getColor(android.R.color.system_accent1_200);
        return Color.parseColor("#B9D3F5");
    }
    private int onAccent() {
        if (Build.VERSION.SDK_INT >= 31) return getColor(android.R.color.system_accent1_800);
        return Color.parseColor("#0C1A2B");
    }
    private static int withAlpha(int c, int a) { return (c & 0x00FFFFFF) | (a << 24); }

    /**
     * The floating status pill shown while ChatGPT works in other apps: a breathing indicator,
     * what it is doing, a button back to Chat Fusion and Stop. It grows to show the live text
     * and Allow / Deny when asked, then settles back into a pill.
     */
    private void buildBar() {
        int acc = accent();
        bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.VERTICAL);
        barBg = new GradientDrawable();
        barBg.setColor(barBgNow()); // M3 dark surface container unless the look sets one
        barBg.setCornerRadius(dp(28));
        barBg.setStroke(dp(1), withAlpha(acc, 0x40));
        bar.setBackground(barBg);
        bar.setElevation(dp(12));
        bar.setPadding(dp(12), dp(6), dp(6), dp(6));

        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER_VERTICAL);
        // A breathing dot in the accent colour (scale, not a hard blink).
        barDot = new View(this);
        GradientDrawable dg = new GradientDrawable();
        dg.setShape(GradientDrawable.OVAL);
        dg.setColor(acc);
        barDot.setBackground(dg);
        row.addView(barDot, new LinearLayout.LayoutParams(dp(10), dp(10)));
        ValueAnimator breathe = ValueAnimator.ofFloat(.65f, 1f);
        breathe.setDuration(900);
        breathe.setRepeatMode(ValueAnimator.REVERSE);
        breathe.setRepeatCount(ValueAnimator.INFINITE);
        breathe.setInterpolator(new android.view.animation.AccelerateDecelerateInterpolator());
        breathe.addUpdateListener(an -> { float v = (float) an.getAnimatedValue(); barDot.setScaleX(v); barDot.setScaleY(v); barDot.setAlpha(.55f + .45f * v); });
        breathe.start();

        LinearLayout texts = new LinearLayout(this);
        texts.setOrientation(LinearLayout.VERTICAL);
        texts.setPadding(dp(10), 0, dp(8), 0);
        TextView title = new TextView(this);
        title.setText("Chat Fusion");
        title.setTextColor(withAlpha(acc, 0xD0));
        title.setTextSize(11);
        title.setTypeface(android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL));
        title.setLetterSpacing(.03f);
        texts.addView(title);
        barText = new TextView(this);
        barText.setTextColor(barLight() ? Color.parseColor("#1D1B20") : Color.parseColor("#E6E0E9"));
        barText.setTextSize(14);
        barText.setTypeface(android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL));
        barText.setSingleLine(true);
        barText.setEllipsize(android.text.TextUtils.TruncateAt.END);
        barText.setMaxWidth(dp(190));
        texts.addView(barText);
        texts.setOnClickListener(v -> { if (barOpen) setExpanded(false); else if (barDetail.getText().length() > 0) live(barDetail.getText().toString()); });
        row.addView(texts, new LinearLayout.LayoutParams(-2, -2));
        row.addView(round("↩", String.format("#%08X", withAlpha(acc, 0x33)), "#E6E0E9", v -> openSelf()));
        View gap = new View(this);
        row.addView(gap, new LinearLayout.LayoutParams(dp(6), 1));
        row.addView(round("■", "#4D8C1D18", "#FFB4AB", v -> {
            if (pendingAsk != null) answer(false);
            if (MainActivity.current != null) MainActivity.current.emit("phoneStop", "{}");
            setBarText("Stopped");
        }));
        bar.addView(row);

        barDetail = new TextView(this);
        barDetail.setTextColor(barLight() ? Color.parseColor("#49454F") : Color.parseColor("#CAC4D0"));
        barDetail.setTextSize(13);
        barDetail.setLineSpacing(dp(2), 1f);
        barDetail.setMaxLines(4);
        barDetail.setEllipsize(android.text.TextUtils.TruncateAt.START);
        barDetail.setPadding(dp(4), dp(8), dp(8), dp(6));
        barDetail.setVisibility(View.GONE);
        barDetail.setOnClickListener(v -> setExpanded(false));
        bar.addView(barDetail, new LinearLayout.LayoutParams(-2, -2));
        barOpen = false;

        askRow = new LinearLayout(this);
        askRow.setOrientation(LinearLayout.VERTICAL);
        askRow.setPadding(dp(2), dp(8), dp(4), dp(4));
        askText = new TextView(this);
        askText.setTextColor(Color.parseColor("#F1D49A"));
        askText.setTextSize(13.5f);
        askText.setMaxWidth(dp(260));
        askRow.addView(askText);
        LinearLayout btns = new LinearLayout(this);
        btns.setPadding(0, dp(8), 0, 0);
        btns.addView(pill("Allow", String.format("#%08X", acc), String.format("#%08X", onAccent()), v -> answer(true)));
        View g2 = new View(this);
        btns.addView(g2, new LinearLayout.LayoutParams(dp(8), 1));
        btns.addView(pill("Deny", "#2AFFFFFF", "#FFFFFF", v -> answer(false)));
        askRow.addView(btns);
        askRow.setVisibility(View.GONE);
        bar.addView(askRow);
        // Asking and answering resize the pill smoothly.
        android.animation.LayoutTransition lt = new android.animation.LayoutTransition();
        lt.enableTransitionType(android.animation.LayoutTransition.CHANGING);
        lt.setDuration(260);
        bar.setLayoutTransition(lt);

        int top = 0;
        int res = getResources().getIdentifier("status_bar_height", "dimen", "android");
        if (res > 0) top = getResources().getDimensionPixelSize(res);
        WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT);
        lp.gravity = Gravity.TOP | Gravity.CENTER_HORIZONTAL;
        lp.y = top + dp(6);
        ((WindowManager) getSystemService(WINDOW_SERVICE)).addView(bar, lp);
    }

    private TextView round(String glyph, String bgColor, String fg, View.OnClickListener l) {
        TextView b = new TextView(this);
        b.setText(glyph);
        b.setGravity(Gravity.CENTER);
        b.setTextColor(Color.parseColor(fg));
        b.setTextSize(15);
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.OVAL);
        g.setColor(Color.parseColor(bgColor));
        b.setBackground(g);
        b.setLayoutParams(new LinearLayout.LayoutParams(dp(38), dp(38)));
        b.setOnClickListener(l);
        return b;
    }

    private TextView pill(String label, String bgColor, String fg, View.OnClickListener l) {
        TextView b = new TextView(this);
        b.setText(label);
        b.setGravity(Gravity.CENTER);
        b.setTextColor(Color.parseColor(fg));
        b.setTextSize(14);
        b.setTypeface(android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL));
        GradientDrawable g = new GradientDrawable();
        g.setColor(Color.parseColor(bgColor));
        g.setCornerRadius(dp(20));
        b.setBackground(g);
        b.setPadding(dp(18), dp(8), dp(18), dp(8));
        b.setOnClickListener(l);
        return b;
    }

    private static String clip(String s, int n) { return s.length() > n ? s.substring(0, n) + "…" : s; }
    private static String err(Exception e) {
        try { return new JSONObject().put("ok", false).put("error", String.valueOf(e.getMessage())).toString(); }
        catch (Exception x) { return "{\"ok\":false}"; }
    }
}
