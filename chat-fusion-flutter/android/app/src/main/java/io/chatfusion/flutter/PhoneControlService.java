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
    void runOnMainDelayed(Runnable r, long ms) { main.postDelayed(r, ms); }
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
        final long t0 = android.os.SystemClock.elapsedRealtime();
        final boolean hadBar = bar != null && bar.getVisibility() == View.VISIBLE;
        if (hadBar) bar.setVisibility(View.INVISIBLE);
        final boolean hadBubble = bubble.isShown();
        if (hadBubble) bubble.setVisible(false);
        int hideDelay = (hadBar || hadBubble) ? (legacy ? 150 : 40) : 0;
        main.postDelayed(() -> takeScreenshot(Display.DEFAULT_DISPLAY, legacy ? Executors.newSingleThreadExecutor() : shotPool, new TakeScreenshotCallback() {
            @Override public void onSuccess(ScreenshotResult r) {
                long t1 = android.os.SystemClock.elapsedRealtime();
                main.post(() -> { if (hadBar && bar != null) bar.setVisibility(View.VISIBLE); if (hadBubble) bubble.setVisible(true); });
                try {
                    Bitmap hw = Bitmap.wrapHardwareBuffer(r.getHardwareBuffer(), r.getColorSpace());
                    Bitmap sw = hw.copy(Bitmap.Config.ARGB_8888, false);
                    hw.recycle();
                    r.getHardwareBuffer().close();
                    int w = VIEW_WIDTH, h = Math.round(sw.getHeight() * (VIEW_WIDTH / (float) sw.getWidth()));
                    Bitmap scaled = Bitmap.createScaledBitmap(sw, w, h, true);
                    sw.recycle();
                    String id = "shot-" + System.currentTimeMillis();
                    File dir = new File(getCacheDir(), "shots");
                    //noinspection ResultOfMethodCallIgnored
                    dir.mkdirs();
                    File[] old = dir.listFiles();
                    if (old != null && old.length > 30) for (File f : old) //noinspection ResultOfMethodCallIgnored
                        f.delete();
                    try (FileOutputStream o = new FileOutputStream(new File(dir, id + ".jpg"))) { scaled.compress(Bitmap.CompressFormat.JPEG, legacy ? 82 : 78, o); }
                    Bitmap thumb = Bitmap.createScaledBitmap(scaled, 180, Math.round(h * 180f / w), legacy);
                    ByteArrayOutputStream tb = new ByteArrayOutputStream();
                    thumb.compress(Bitmap.CompressFormat.JPEG, 70, tb);
                    scaled.recycle(); thumb.recycle();
                    long t2 = android.os.SystemClock.elapsedRealtime();
                    cb.done(new JSONObject().put("ok", true).put("image", id).put("width", w).put("height", h).put("app", foregroundPackage)
                            .put("ms", t2 - t0).put("captureMs", t1 - t0).put("encodeMs", t2 - t1).put("legacy", legacy).put("attempt", attempt)
                            .put("thumb", "data:image/jpeg;base64," + Base64.encodeToString(tb.toByteArray(), Base64.NO_WRAP)).toString());
                } catch (Exception e) { cb.done(err(e)); }
            }
            @Override public void onFailure(int code) {
                main.post(() -> { if (hadBar && bar != null) bar.setVisibility(View.VISIBLE); if (hadBubble) bubble.setVisible(true); });
                // 3 = ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT: Android allows about one per second.
                if (!legacy && code == 3 && attempt == 0) { main.postDelayed(() -> screenshot(cb, false, 1), 1000); return; }
                cb.done("{\"ok\":false,\"error\":\"Screenshot failed (code " + code + "). Some apps block screenshots.\"}");
            }
        }), hideDelay);
    }

    // ---- actions ------------------------------------------------------------------

    void tap(double x, double y, long ms, Callback cb) {
        Path p = new Path();
        p.moveTo(toScreen(x), toScreen(y));
        bubble.marker(toScreen(x), toScreen(y), toScreen(x), toScreen(y), ms);
        gesture(new GestureDescription.StrokeDescription(p, 0, Math.max(1, ms)), cb);
    }

    void swipe(double x1, double y1, double x2, double y2, long ms, Callback cb) {
        Path p = new Path();
        p.moveTo(toScreen(x1), toScreen(y1));
        p.lineTo(toScreen(x2), toScreen(y2));
        bubble.marker(toScreen(x1), toScreen(y1), toScreen(x2), toScreen(y2), ms);
        gesture(new GestureDescription.StrokeDescription(p, 0, Math.max(50, Math.min(ms, 5000))), cb);
    }

    private void gesture(GestureDescription.StrokeDescription s, Callback cb) {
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
        int sx = toScreen(x), sy = toScreen(y);
        Path a = new Path(); a.moveTo(sx, sy);
        Path b = new Path(); b.moveTo(sx, sy);
        bubble.marker(sx, sy, sx, sy, 200);
        GestureDescription g = new GestureDescription.Builder()
                .addStroke(new GestureDescription.StrokeDescription(a, 0, 40))
                .addStroke(new GestureDescription.StrokeDescription(b, 140, 40)).build();
        run(g, cb);
    }

    /** Long-press at the start, then move to the end (drag and drop, rearranging icons, sliders). */
    void drag(double x1, double y1, double x2, double y2, long holdMs, long moveMs, Callback cb) {
        int ax = toScreen(x1), ay = toScreen(y1), bx = toScreen(x2), by = toScreen(y2);
        long hold = Math.max(100, Math.min(holdMs, 3000)), move = Math.max(100, Math.min(moveMs, 5000));
        bubble.marker(ax, ay, bx, by, hold + move);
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
        Path p = new Path(); p.moveTo(1, 1);
        dispatchGesture(new GestureDescription.Builder().addStroke(new GestureDescription.StrokeDescription(p, 0, 1)).build(), null, main);
    }

    private void run(GestureDescription g, Callback cb) {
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
            if (pendingAsk != null) { pendingAsk.done("{\"ok\":true,\"allowed\":false}"); pendingAsk = null; }
            v.animate().alpha(0f).translationY(-dp(10)).setDuration(160).withEndAction(() -> {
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

    private void setBarText(String text) {
        String t = text == null ? "" : text.replaceFirst("^Chat Fusion · ", "");
        if (t.contentEquals(barText.getText())) return;
        barText.animate().cancel();
        barText.animate().alpha(0f).setDuration(80).withEndAction(() -> {
            barText.setText(t);
            barText.animate().alpha(1f).setDuration(120).start();
        }).start();
    }

    private void enter() {
        bar.setAlpha(0f);
        bar.setTranslationY(-dp(12));
        bar.animate().alpha(1f).translationY(0).setDuration(220).setInterpolator(new android.view.animation.DecelerateInterpolator()).start();
    }

    /**
     * The floating status pill shown while ChatGPT works in other apps: a pulsing dot, what it is
     * doing, a button back to Chat Fusion and Stop. Allow / Deny appear under it when asked.
     */
    private void buildBar() {
        bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.parseColor("#F2151619"));
        bg.setCornerRadius(dp(28));
        bg.setStroke(dp(1), Color.parseColor("#2EFFFFFF"));
        bar.setBackground(bg);
        bar.setElevation(dp(10));
        bar.setPadding(dp(14), dp(6), dp(6), dp(6));

        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER_VERTICAL);
        View dot = new View(this);
        GradientDrawable dg = new GradientDrawable();
        dg.setShape(GradientDrawable.OVAL);
        dg.setColor(Color.parseColor("#7EE2A8"));
        dot.setBackground(dg);
        row.addView(dot, new LinearLayout.LayoutParams(dp(8), dp(8)));
        android.animation.ObjectAnimator pulse = android.animation.ObjectAnimator.ofFloat(dot, "alpha", 1f, .25f);
        pulse.setDuration(700);
        pulse.setRepeatMode(android.animation.ValueAnimator.REVERSE);
        pulse.setRepeatCount(android.animation.ValueAnimator.INFINITE);
        pulse.start();

        LinearLayout texts = new LinearLayout(this);
        texts.setOrientation(LinearLayout.VERTICAL);
        texts.setPadding(dp(10), 0, dp(8), 0);
        TextView title = new TextView(this);
        title.setText("Chat Fusion");
        title.setTextColor(Color.parseColor("#99FFFFFF"));
        title.setTextSize(11);
        title.setLetterSpacing(.02f);
        texts.addView(title);
        barText = new TextView(this);
        barText.setTextColor(Color.WHITE);
        barText.setTextSize(14);
        barText.setTypeface(android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL));
        barText.setSingleLine(true);
        barText.setEllipsize(android.text.TextUtils.TruncateAt.END);
        barText.setMaxWidth(dp(190));
        texts.addView(barText);
        texts.setOnClickListener(v -> openSelf());
        row.addView(texts, new LinearLayout.LayoutParams(-2, -2));
        row.addView(round("↩", "#2AFFFFFF", "#FFFFFF", v -> openSelf()));
        View gap = new View(this);
        row.addView(gap, new LinearLayout.LayoutParams(dp(6), 1));
        row.addView(round("■", "#33FF6B6B", "#FF8A8A", v -> {
            if (pendingAsk != null) answer(false);
            if (MainActivity.current != null) MainActivity.current.emit("phoneStop", "{}");
            setBarText("Stopped");
        }));
        bar.addView(row);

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
        btns.addView(pill("Allow", "#B9D3F5", "#0C1A2B", v -> answer(true)));
        View g2 = new View(this);
        btns.addView(g2, new LinearLayout.LayoutParams(dp(8), 1));
        btns.addView(pill("Deny", "#2AFFFFFF", "#FFFFFF", v -> answer(false)));
        askRow.addView(btns);
        askRow.setVisibility(View.GONE);
        bar.addView(askRow);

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
