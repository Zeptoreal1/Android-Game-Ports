package io.chatfusion.flutter;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.webkit.JavascriptInterface;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

/**
 * Native capabilities for the app UI only (never attached to a ChatGPT page).
 * Every file path is resolved inside the app's private workspace; a path that escapes it
 * is refused. Shell commands run as the app's own sandboxed Android user.
 */
public class NativeBridge {
    private static final int MAX_READ = 256 * 1024;   // Same per-file default as the desktop read tool.
    private static final int MAX_OUTPUT = 64 * 1024;
    private final MainActivity act;
    private final File workspace;
    private final SharedPreferences prefs;
    private final ExecutorService pool = Executors.newCachedThreadPool();
    private final Map<String, Process> running = new ConcurrentHashMap<>();
    private final Map<String, File> pids = new ConcurrentHashMap<>();

    NativeBridge(MainActivity act) {
        this.act = act;
        this.workspace = new File(act.getDir("flutter", Context.MODE_PRIVATE), "workspace"); // = Dart's documents dir
        //noinspection ResultOfMethodCallIgnored
        workspace.mkdirs();
        this.prefs = act.getSharedPreferences("fusion", Context.MODE_PRIVATE);
    }

    // ---- storage ------------------------------------------------------------------

    @JavascriptInterface public String kvGet(String key) { return prefs.getString(key, null); }
    @JavascriptInterface public void kvSet(String key, String value) { prefs.edit().putString(key, value).apply(); }

    /** Saved screenshots / picked files (ids) as [{name,type,data}] for a ChatGPT page's composer. */
    @JavascriptInterface public void attachData(String imageIdsJson, String cb) {
        pool.execute(() -> {
            try {
                JSONArray ids = new JSONArray(imageIdsJson), files = new JSONArray(), missing = new JSONArray();
                for (int i = 0; i < ids.length(); i++) {
                    String img = ids.getString(i);
                    try {
                        if (img.matches("file-\\d+-\\d+")) {
                            File dir = new File(act.getCacheDir(), "attach");
                            File bin = new File(dir, img + ".bin"), meta = new File(dir, img + ".json");
                            if (!bin.exists() || !meta.exists()) { missing.put(img); continue; }
                            JSONObject m = new JSONObject(new String(readBytes(meta, 65536), java.nio.charset.StandardCharsets.UTF_8));
                            files.put(new JSONObject().put("id", img).put("name", m.optString("name", img)).put("type", m.optString("type", "application/octet-stream"))
                                    .put("data", android.util.Base64.encodeToString(readBytes(bin, 25 * 1024 * 1024), android.util.Base64.NO_WRAP)));
                            // Touch it so eviction keeps a file that is being sent.
                            //noinspection ResultOfMethodCallIgnored
                            bin.setLastModified(System.currentTimeMillis());
                            continue;
                        }
                        if (!img.matches("shot-\\d+")) { missing.put(img); continue; }
                        File f = new File(new File(act.getCacheDir(), "shots"), img + ".jpg");
                        if (!f.exists()) { missing.put(img); continue; }
                        files.put(new JSONObject().put("id", img).put("name", img + ".jpg").put("type", "image/jpeg")
                                .put("data", android.util.Base64.encodeToString(readBytes(f, 8 * 1024 * 1024), android.util.Base64.NO_WRAP)));
                    } catch (Exception e) { missing.put(img); }
                }
                // An array (as before) when everything was found, so older callers keep working.
                act.reply(cb, missing.length() == 0 ? files.toString() : new JSONObject().put("ok", true).put("files", files).put("missing", missing).toString());
            } catch (Exception e) { act.reply(cb, err(e)); }
        });
    }

    // ---- sign-in ------------------------------------------------------------------

    /** Copies a ChatGPT session from a computer: the Cookie header value for chatgpt.com. */
    @JavascriptInterface public String importCookies(String header) {
        try {
            android.webkit.CookieManager cm = android.webkit.CookieManager.getInstance();
            int n = 0;
            for (String part : header.replaceFirst("(?i)^\\s*cookie:\\s*", "").split(";")) {
                String kv = part.trim();
                int eq = kv.indexOf('=');
                if (eq <= 0) continue;
                cm.setCookie("https://chatgpt.com", kv + "; Domain=.chatgpt.com; Path=/; Secure");
                n++;
            }
            cm.flush();
            return ok(new JSONObject().put("count", n));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public void signOut() {
        act.runOnMain(() -> {
            android.webkit.CookieManager.getInstance().removeAllCookies(null);
            android.webkit.CookieManager.getInstance().flush();
            android.webkit.WebStorage.getInstance().deleteAllData();
        });
    }

    @JavascriptInterface public boolean hasSession() { return MainActivity.hasSession(); }

    @JavascriptInterface public void pickFiles(String cb) { act.pickFiles(cb); }
    /** One photo or video (kind: image | video | any), copied into the app's media folder. */
    @JavascriptInterface public void pickMedia(String kind, String cb) { act.pickMedia(kind, cb); }
    /** The phone's newest photos / videos (needs the media permission). */
    @JavascriptInterface public void mediaList(String kind, int limit, String query, String cb) { pool.execute(() -> act.reply(cb, MediaAccess.list(act, kind, limit, query))); }
    /** Opens the camera; the photo comes back attached like a picked file. */
    @JavascriptInterface public void takePhoto(String cb) { act.takePhoto(cb); }
    @JavascriptInterface public void mediaThumb(String id, int px, String cb) { pool.execute(() -> act.reply(cb, MediaAccess.thumb(act, id, px))); }
    @JavascriptInterface public void mediaAttach(String idsJson, String cb) {
        pool.execute(() -> {
            try { act.reply(cb, act.attachMedia(new org.json.JSONArray(idsJson))); }
            catch (Exception e) { act.reply(cb, "{\"ok\":false,\"error\":\"bad ids\"}"); }
        });
    }
    /** Copies one photo / video ("image:123") into a folder inside the app's storage. */
    @JavascriptInterface public void mediaCopy(String id, String dest, String cb) { pool.execute(() -> act.reply(cb, MediaAccess.copy(act, id, dest))); }

    // ---- voice and the floating bubble
    @JavascriptInterface public void listen(String cb) { act.listen(cb); }
    @JavascriptInterface public void stopListening() { act.stopListening(); }
    @JavascriptInterface public void speak(String text) { act.speak(text, null); }
    @JavascriptInterface public void stopSpeaking() { act.stopSpeaking(); }
    @JavascriptInterface public void bubble(boolean on) {
        PhoneControlService p = PhoneControlService.instance;
        if (p == null) return;
        act.runOnMain(() -> { if (on) p.bubble.show(); else p.bubble.hide(); });
    }
    @JavascriptInterface public void bubbleReply(String text, String state) {
        PhoneControlService p = PhoneControlService.instance;
        if (p != null) p.bubble.setReply(text, state);
    }

    /** Name and version of the installed package, for Settings → About. */
    @JavascriptInterface public String appInfo() {
        try {
            android.content.pm.PackageInfo pi = act.getPackageManager().getPackageInfo(act.getPackageName(), 0);
            long code = android.os.Build.VERSION.SDK_INT >= 28 ? pi.getLongVersionCode() : pi.versionCode;
            return new JSONObject().put("ok", true).put("version", pi.versionName).put("build", code).put("package", act.getPackageName()).toString();
        } catch (Exception e) { return err(e); }
    }

    /** Stops a phone action in flight (a timed-out tool): cancels the gesture and hides the cursor. */
    @JavascriptInterface public void phoneCancel() {
        PhoneControlService p = PhoneControlService.instance;
        if (p != null) p.interrupt();
    }

    void shutdown() {
        pool.shutdown();
        for (Process pr : running.values()) { try { pr.destroyForcibly(); } catch (Exception ignored) { } }
    }

    @JavascriptInterface public String lastCrash() { return CrashLog.takeLast(act); }

    // ---- phone control (accessibility) ---------------------------------------------

    private PhoneControlService phone() throws IOException {
        PhoneControlService p = PhoneControlService.instance;
        if (p == null) throw new IOException("Phone control is off. Turn on Chat Fusion in Android Settings → Accessibility.");
        return p;
    }
    private void phoneAsync(String cb, PhoneTask t) {
        pool.execute(() -> { try { t.run(phone(), json -> act.reply(cb, json)); } catch (Exception e) { act.reply(cb, err(e)); } });
    }
    interface PhoneTask { void run(PhoneControlService p, PhoneControlService.Callback done) throws Exception; }

    // ---- Live Assist (io.chatfusion.flutter.live) ---------------------------------------

    private io.chatfusion.flutter.live.LiveSession.Reply liveReply(String cb) { return json -> act.reply(cb, json); }
    @JavascriptInterface public void liveStart(String optsJson, String cb) {
        PhoneControlService p = PhoneControlService.instance;
        if (p == null) { act.reply(cb, "{\"ok\":false,\"error\":\"Turn on Chat Fusion in Android Settings → Accessibility first.\"}"); return; }
        io.chatfusion.flutter.live.LiveSession.setEmitter((t, j) -> act.emit(t, j));
        io.chatfusion.flutter.live.LiveSession.start(p, optsJson, liveReply(cb));
    }
    @JavascriptInterface public void liveShare(String cb) { act.shareScreen(cb); }
    @JavascriptInterface public void fileDownload(String url, String path, String sha, String cb) {
        pool.execute(() -> {
            try {
                final long[] t0 = {0};
                act.reply(cb, FileTools.download(url, new java.io.File(path), sha, (done, total) -> {
                    long now = System.currentTimeMillis();
                    if (now - t0[0] < 300 && done != total) return;
                    t0[0] = now;
                    try { act.emit("fileProgress", new JSONObject().put("path", path).put("done", done).put("total", total).toString()); } catch (Exception ignored) {}
                }).toString());
            } catch (Exception e) { act.reply(cb, err(e)); }
        });
    }
    @JavascriptInterface public void fileAppend(String path, String b64, boolean first, String cb) {
        pool.execute(() -> { try { act.reply(cb, FileTools.append(new java.io.File(path), b64, first).toString()); } catch (Exception e) { act.reply(cb, err(e)); } });
    }
    @JavascriptInterface public void fileSha(String path, String cb) {
        pool.execute(() -> { try { act.reply(cb, new JSONObject().put("ok", true).put("sha256", FileTools.sha256(new java.io.File(path))).put("bytes", new java.io.File(path).length()).toString()); } catch (Exception e) { act.reply(cb, err(e)); } });
    }
    @JavascriptInterface public void fileOpen(String path, String cb) {
        act.runOnUiThread(() -> { try { act.reply(cb, FileTools.open(act, new java.io.File(path)).toString()); } catch (Exception e) { act.reply(cb, err(e)); } });
    }
    @JavascriptInterface public void liveShareStop() { io.chatfusion.flutter.live.ScreenShare.stop(false); }
    @JavascriptInterface public void liveEnd() { io.chatfusion.flutter.live.LiveSession.end("app"); }
    @JavascriptInterface public void liveSet(String key, boolean on) { io.chatfusion.flutter.live.LiveSession.set(key, on); }
    @JavascriptInterface public void liveFrame(boolean force, String cb) { io.chatfusion.flutter.live.LiveSession.frame(force, liveReply(cb)); }
    @JavascriptInterface public void liveSettle(int quietMs, int idleMs, int maxMs, String cb) { io.chatfusion.flutter.live.LiveSession.settle(quietMs, idleMs, maxMs, liveReply(cb)); }
    @JavascriptInterface public void liveAct(String method, String paramsJson, String cb) { io.chatfusion.flutter.live.LiveSession.act(method, paramsJson, liveReply(cb)); }
    @JavascriptInterface public void liveType(String text, boolean replaceAll, String cb) { io.chatfusion.flutter.live.LiveSession.type(text, replaceAll, liveReply(cb)); }
    @JavascriptInterface public void liveKey(String key, String cb) { io.chatfusion.flutter.live.LiveSession.key(key, liveReply(cb)); }
    @JavascriptInterface public void liveDraw(String json, String cb) { io.chatfusion.flutter.live.LiveSession.draw(json, liveReply(cb)); }
    @JavascriptInterface public void livePoint(double x, double y) { io.chatfusion.flutter.live.LiveSession.point(x, y); }
    @JavascriptInterface public void liveAnnounce(String text) { io.chatfusion.flutter.live.LiveSession.announce(text); }
    @JavascriptInterface public void liveClear() { io.chatfusion.flutter.live.LiveSession.clear(); }
    @JavascriptInterface public void liveStatusText(String text) { io.chatfusion.flutter.live.LiveSession.status(text); }
    @JavascriptInterface public void liveSay(String text) { io.chatfusion.flutter.live.LiveSession.say(text); }
    @JavascriptInterface public void liveCaption(String text) { io.chatfusion.flutter.live.LiveSession.caption(text); }
    @JavascriptInterface public void liveStopSpeaking() { io.chatfusion.flutter.live.LiveSession.stopSpeaking(); }
    @JavascriptInterface public void liveConfirm(String question, int seconds, String cb) { io.chatfusion.flutter.live.LiveSession.confirm(question, seconds, liveReply(cb)); }
    @JavascriptInterface public String liveStats() { return io.chatfusion.flutter.live.LiveSession.stats(); }

    @JavascriptInterface public String phoneStatus() {
        try {
            return new JSONObject().put("enabled", PhoneControlService.instance != null)
                    .put("screenshots", android.os.Build.VERSION.SDK_INT >= 30).toString();
        } catch (Exception e) { return "{}"; }
    }
    @JavascriptInterface public void openAccessibilitySettings() {
        act.runOnMain(() -> act.startActivity(new android.content.Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS)
                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)));
    }
    @JavascriptInterface public void phoneObserve(int max, String cb) { phoneAsync(cb, (p, d) -> d.done(p.observe(max))); }
    @JavascriptInterface public void phoneScreenshot(String cb) { phoneAsync(cb, (p, d) -> p.screenshot(d)); }
    /** The pre-4.1 capture path, for the before/after screenshot benchmark only. */
    @JavascriptInterface public void phoneScreenshotLegacy(String cb) { phoneAsync(cb, (p, d) -> p.screenshot(d, true, 0)); }
    @JavascriptInterface public void phoneTap(double x, double y, int ms, String cb) { phoneAsync(cb, (p, d) -> p.tap(x, y, ms, d)); }
    @JavascriptInterface public void phoneSwipe(double x1, double y1, double x2, double y2, int ms, String cb) { phoneAsync(cb, (p, d) -> p.swipe(x1, y1, x2, y2, ms, d)); }
    @JavascriptInterface public void phoneClickText(String text, String cb) { phoneAsync(cb, (p, d) -> p.clickTextVisibly(text, d)); }
    @JavascriptInterface public void phoneType(String text, boolean append, boolean enter, String cb) { phoneAsync(cb, (p, d) -> d.done(p.type(text, append, enter))); }
    @JavascriptInterface public void phoneKey(String key, String cb) { phoneAsync(cb, (p, d) -> d.done(p.key(key))); }
    @JavascriptInterface public void phoneListApps(String cb) { phoneAsync(cb, (p, d) -> d.done(p.listApps())); }
    @JavascriptInterface public void phoneOpenApp(String name, String cb) {
        if (name != null && (name.equalsIgnoreCase("chat fusion") || name.equals(act.getPackageName()))) {
            act.runOnMain(act::bringToFront);
            act.reply(cb, "{\"ok\":true,\"opened\":\"Chat Fusion\"}");
            return;
        }
        phoneAsync(cb, (p, d) -> p.openAppVisibly(name, d));
    }
    /** Launches an app at once, without going through its icon. */
    @JavascriptInterface public void phoneOpenAppDirect(String name, String cb) { phoneAsync(cb, (p, d) -> d.done(p.openApp(name))); }
    @JavascriptInterface public void phoneDoubleTap(double x, double y, String cb) { phoneAsync(cb, (p, d) -> p.doubleTap(x, y, d)); }
    @JavascriptInterface public void phoneDrag(double x1, double y1, double x2, double y2, int hold, int move, String cb) { phoneAsync(cb, (p, d) -> p.drag(x1, y1, x2, y2, hold, move, d)); }
    @JavascriptInterface public void phoneFind(String query, int limit, String cb) { phoneAsync(cb, (p, d) -> d.done(p.findElements(query, limit))); }
    @JavascriptInterface public void phoneWaitFor(String text, boolean gone, int ms, String cb) { phoneAsync(cb, (p, d) -> p.waitFor(text, gone, ms, d)); }
    @JavascriptInterface public void phoneState(String cb) { phoneAsync(cb, (p, d) -> d.done(p.state())); }
    @JavascriptInterface public void phoneInterrupt() { PhoneControlService p = PhoneControlService.instance; if (p != null) p.interrupt(); }
    @JavascriptInterface public void phoneAsk(String question, String cb) { phoneAsync(cb, (p, d) -> p.ask(question, d)); }
    @JavascriptInterface public void phoneBar(String text) { PhoneControlService p = PhoneControlService.instance; if (p != null) p.showBar(text); }
    @JavascriptInterface public void phoneBarLive(String text) { PhoneControlService p = PhoneControlService.instance; if (p != null) p.barLive(text); }
    /** The pill's colours from the app's look ("" = default): background and accent, #AARRGGBB. */
    @JavascriptInterface public void phoneBarColors(String bg, String accent) { PhoneControlService.setBarColors(bg, accent); }
    @JavascriptInterface public void phoneBarHide() { PhoneControlService p = PhoneControlService.instance; if (p != null) p.hideBar(); }
    /** Back to Chat Fusion. Through the accessibility service when it is on: Android lets it open
     *  activities from the background, which a plain app may not do on Android 10+. */
    @JavascriptInterface public void appToFront() {
        PhoneControlService p = PhoneControlService.instance;
        if (p != null) p.openSelf(); else act.runOnMain(act::bringToFront);
    }
    @JavascriptInterface public void appToBack() { act.runOnMain(() -> act.moveTaskToBack(true)); }

    // ---- persistent mode + MCP server ------------------------------------------------

    @JavascriptInterface public void persistent(boolean on) { KeepAliveService.start(act, on); }
    @JavascriptInterface public boolean persistentOn() { return KeepAliveService.running; }

    @JavascriptInterface public String mcpStart(int port, String toolsJson) {
        String token = Secrets.get(prefs, "mcpToken");
        if (token.isEmpty()) { token = McpServer.newToken(); Secrets.put(prefs, "mcpToken", token); }
        return McpServer.start(act, port <= 0 ? 8765 : port, token, toolsJson);
    }
    /** A saved screenshot as base64 JPEG (for MCP image content). */
    @JavascriptInterface public String shotBase64(String id) {
        try {
            if (id == null || !id.matches("shot-\\d+")) throw new IOException("bad screenshot id");
            File f = new File(new File(act.getCacheDir(), "shots"), id + ".jpg");
            return android.util.Base64.encodeToString(readBytes(f, 8 * 1024 * 1024), android.util.Base64.NO_WRAP);
        } catch (Exception e) { return ""; }
    }
    @JavascriptInterface public void mcpStop() { McpServer.stop(); }
    @JavascriptInterface public String mcpStatus() {
        McpServer m = McpServer.get();
        return m == null ? "{\"ok\":true,\"running\":false}" : m.status();
    }
    @JavascriptInterface public String mcpToken() { return Secrets.get(prefs, "mcpToken"); }
    @JavascriptInterface public String mcpNewToken() {
        String t = McpServer.newToken();
        Secrets.put(prefs, "mcpToken", t);
        return t;
    }
    @JavascriptInterface public void mcpTools(String json) { McpServer m = McpServer.get(); if (m != null) m.setTools(json); }
    @JavascriptInterface public void mcpReply(String id, String resultJson) { McpServer m = McpServer.get(); if (m != null) m.finish(id, resultJson); }

    // ---- public tunnel (cloudflared in Termux) ---------------------------------------

    @JavascriptInterface public String termuxStatus() {
        try {
            boolean installed;
            try { act.getPackageManager().getPackageInfo("com.termux", 0); installed = true; } catch (Exception e) { installed = false; }
            boolean perm = act.checkSelfPermission("com.termux.permission.RUN_COMMAND") == android.content.pm.PackageManager.PERMISSION_GRANTED;
            return ok(new JSONObject().put("installed", installed).put("permission", perm));
        } catch (Exception e) { return err(e); }
    }

    /**
     * Asks for Termux's RUN_COMMAND permission. Android shows no dialog when the permission isn't
     * defined (old Play Store Termux) and sometimes when Chat Fusion was installed before Termux;
     * a denied result then opens App info, where it is listed under "Additional permissions".
     */
    @JavascriptInterface public String termuxPermission() {
        try {
            try { act.getPackageManager().getPackageInfo("com.termux", 0); }
            catch (Exception e) { return err(new IOException("Termux is not installed.")); }
            try { act.getPackageManager().getPermissionInfo("com.termux.permission.RUN_COMMAND", 0); }
            catch (Exception e) { return err(new IOException("This Termux doesn't let other apps run commands (old Play Store build). Install Termux from F-Droid or GitHub instead.")); }
            if (act.checkSelfPermission("com.termux.permission.RUN_COMMAND") == android.content.pm.PackageManager.PERMISSION_GRANTED)
                return ok(new JSONObject().put("granted", true));
            act.runOnMain(() -> act.requestPermissions(new String[]{"com.termux.permission.RUN_COMMAND"}, 14));
            return ok(new JSONObject().put("asked", true));
        } catch (Exception e) { return err(e); }
    }

    /** Opens an installed app's launcher screen (e.g. com.termux). */
    @JavascriptInterface public String openPackage(String pkg) {
        try {
            Intent i = act.getPackageManager().getLaunchIntentForPackage(pkg);
            if (i == null) return err(new IOException(pkg + " is not installed"));
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            act.runOnMain(() -> act.startActivity(i));
            return ok(new JSONObject());
        } catch (Exception e) { return err(e); }
    }

    /** Opens a Termux session that installs cloudflared if needed and starts a quick tunnel to the MCP port. */
    @JavascriptInterface public String termuxTunnel(int port) {
        try {
            int p = port <= 0 ? 8765 : port;
            String script = "command -v cloudflared >/dev/null 2>&1 || pkg install -y cloudflared\n"
                    + "command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock\n"
                    + "echo 'Chat Fusion: starting a public tunnel to the MCP server on port " + p + ". Keep this session open.'\n"
                    + "while true; do sent=\n"
                    + "cloudflared tunnel --no-autoupdate --protocol http2 --url http://127.0.0.1:" + p + " 2>&1 | while IFS= read -r l; do\n"
                    + "  echo \"$l\"\n"
                    + "  if [ -z \"$sent\" ]; then u=$(printf '%s' \"$l\" | grep -o 'https://[a-z0-9-]*\\.trycloudflare\\.com' | grep -v '://api\\.' | head -n1)\n"
                    + "    if [ -n \"$u\" ]; then sent=1; am start -a android.intent.action.VIEW -d \"chatfusion://tunnel?url=$u\" >/dev/null 2>&1; echo \"Chat Fusion: sent $u to the app\"; fi; fi\n"
                    + "done\n"
                    + "echo 'Chat Fusion: tunnel stopped, restarting in 3 s (the URL changes: the app updates itself; update the ChatGPT connector URL)'; sleep 3\n"
                    + "done\n";
            Intent i = new Intent("com.termux.RUN_COMMAND");
            i.setClassName("com.termux", "com.termux.app.RunCommandService");
            i.putExtra("com.termux.RUN_COMMAND_PATH", "/data/data/com.termux/files/usr/bin/bash");
            i.putExtra("com.termux.RUN_COMMAND_ARGUMENTS", new String[]{"-c", script});
            i.putExtra("com.termux.RUN_COMMAND_WORKDIR", "/data/data/com.termux/files/home");
            i.putExtra("com.termux.RUN_COMMAND_BACKGROUND", false);
            i.putExtra("com.termux.RUN_COMMAND_SESSION_ACTION", "0");
            if (android.os.Build.VERSION.SDK_INT >= 26) act.startForegroundService(i); else act.startService(i);
            return ok(new JSONObject().put("started", true));
        } catch (SecurityException e) {
            return err(new IOException("Termux refused. In Termux run: echo allow-external-apps=true >> ~/.termux/termux.properties, then allow Chat Fusion's Termux permission."));
        } catch (Exception e) { return err(e); }
    }

    /**
     * Checks a public URL reaches this phone's server WITHOUT sending the token: an unauthenticated
     * POST gets 401, and the X-Chat-Fusion-Instance header must match this server's random id.
     */
    @JavascriptInterface public void mcpCheckTunnel(String base, String cb) {
        pool.execute(() -> {
            long t0 = System.currentTimeMillis();
            try {
                McpServer m = McpServer.get();
                if (m == null) throw new IOException("Turn the MCP server on first");
                if (!base.matches("https://[a-z0-9.-]+(:\\d+)?")) throw new IOException("Not an https base URL");
                HttpURLConnection c = (HttpURLConnection) new URL(base + "/mcp").openConnection();
                c.setConnectTimeout(15000); c.setReadTimeout(20000);
                c.setRequestMethod("POST"); c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "application/json");
                c.setRequestProperty("Accept", "application/json, text/event-stream");
                try (OutputStream o = c.getOutputStream()) {
                    o.write("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}".getBytes(StandardCharsets.UTF_8));
                }
                int code = c.getResponseCode();
                String inst = c.getHeaderField("X-Chat-Fusion-Instance");
                boolean mine = m.instance().equals(inst);
                act.reply(cb, new JSONObject().put("ok", code == 401 && mine).put("status", code).put("mine", mine).put("ms", System.currentTimeMillis() - t0)
                        .put("error", mine ? JSONObject.NULL : code == 401 || code == 200 ? "That URL answers, but not from this phone's server" : "HTTP " + code)
                        .toString());
            } catch (Exception e) { act.reply(cb, err(e)); }
        });
    }

    // ---- permission overview -----------------------------------------------------------

    @JavascriptInterface public String permStatus() {
        try {
            android.os.PowerManager pm = (android.os.PowerManager) act.getSystemService(Context.POWER_SERVICE);
            int g = android.content.pm.PackageManager.PERMISSION_GRANTED;
            return ok(new JSONObject()
                    .put("mic", act.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == g)
                    .put("notifications", android.os.Build.VERSION.SDK_INT < 33 || act.checkSelfPermission("android.permission.POST_NOTIFICATIONS") == g)
                    .put("files", android.os.Build.VERSION.SDK_INT >= 30 && android.os.Environment.isExternalStorageManager())
                    .put("battery", pm != null && pm.isIgnoringBatteryOptimizations(act.getPackageName()))
                    .put("termux", act.checkSelfPermission("com.termux.permission.RUN_COMMAND") == g)
                    .put("media", MediaAccess.granted(act, "any")));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public void permRequest(String which) {
        act.runOnMain(() -> {
            try {
                switch (which) {
                    case "mic": act.requestPermissions(new String[]{android.Manifest.permission.RECORD_AUDIO}, 8); break;
                    case "media": act.requestPermissions(MediaAccess.permissions(), 16); break;
                    case "notifications": if (android.os.Build.VERSION.SDK_INT >= 33) act.requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 15); break;
                    case "battery":
                        act.startActivity(new Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, android.net.Uri.parse("package:" + act.getPackageName())));
                        break;
                    default:
                        act.startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + act.getPackageName())));
                }
            } catch (Exception e) {
                act.startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + act.getPackageName())));
            }
        });
    }

    // ---- Shizuku ------------------------------------------------------------------

    @JavascriptInterface public String shizukuStatus() { return ShizukuBridge.status(act); }
    @JavascriptInterface public void shizukuRequest() { act.runOnMain(() -> ShizukuBridge.request(act)); }
    @JavascriptInterface public void shizukuExec(String command, int timeoutSec, String cb) {
        pool.execute(() -> act.reply(cb, ShizukuBridge.exec(command, timeoutSec <= 0 ? 60 : timeoutSec)));
    }
    /** Screenshot through Shizuku, saved like the accessibility screenshots (shots/<id>.jpg + thumb). */
    @JavascriptInterface public void shizukuScreenshot(String cb) {
        pool.execute(() -> {
            long t0 = android.os.SystemClock.elapsedRealtime();
            try {
                byte[] png = ShizukuBridge.screencap();
                android.graphics.Bitmap src = android.graphics.BitmapFactory.decodeByteArray(png, 0, png.length);
                if (src == null) throw new IOException("The screenshot could not be decoded");
                int w = 720, h = Math.round(src.getHeight() * (720f / src.getWidth()));
                android.graphics.Bitmap scaled = android.graphics.Bitmap.createScaledBitmap(src, w, h, true);
                src.recycle();
                String id = "shot-" + System.currentTimeMillis();
                File dir = new File(act.getCacheDir(), "shots");
                //noinspection ResultOfMethodCallIgnored
                dir.mkdirs();
                try (java.io.FileOutputStream o = new java.io.FileOutputStream(new File(dir, id + ".jpg"))) { scaled.compress(android.graphics.Bitmap.CompressFormat.JPEG, 78, o); }
                android.graphics.Bitmap thumb = android.graphics.Bitmap.createScaledBitmap(scaled, 180, Math.round(h * 180f / w), true);
                java.io.ByteArrayOutputStream tb = new java.io.ByteArrayOutputStream();
                thumb.compress(android.graphics.Bitmap.CompressFormat.JPEG, 70, tb);
                scaled.recycle(); thumb.recycle();
                act.reply(cb, new JSONObject().put("ok", true).put("image", id).put("width", w).put("height", h).put("via", "shizuku")
                        .put("ms", android.os.SystemClock.elapsedRealtime() - t0)
                        .put("thumb", "data:image/jpeg;base64," + android.util.Base64.encodeToString(tb.toByteArray(), android.util.Base64.NO_WRAP)).toString());
            } catch (Throwable e) {
                Throwable c = e.getCause() != null ? e.getCause() : e;
                act.reply(cb, "{\"ok\":false,\"error\":" + JSONObject.quote("Shizuku screenshot failed: " + c.getMessage()) + "}");
            }
        });
    }
    @JavascriptInterface public String packageName() { return act.getPackageName(); }

    // ---- phone storage (shared storage, opt-in "All files access") ------------------

    private static File sdRoot() { return android.os.Environment.getExternalStorageDirectory(); }

    private static boolean sdAllowed() {
        return android.os.Build.VERSION.SDK_INT >= 30 && android.os.Environment.isExternalStorageManager();
    }

    /** Resolves a phone path ("/sdcard/...", "Download/x" or an absolute shared-storage path). */
    private static File sd(String path) throws IOException {
        if (!sdAllowed()) throw new IOException("Full file access is off. Turn it on in Chat Fusion → Settings → Phone files.");
        String p = path == null ? "" : path.trim();
        if (p.startsWith("/sdcard")) p = p.substring(7);
        File root = sdRoot().getCanonicalFile();
        File f = (p.startsWith("/storage/") ? new File(p) : new File(root, p)).getCanonicalFile();
        if (!f.getPath().equals(root.getPath()) && !f.getPath().startsWith(root.getPath() + File.separator))
            throw new IOException("Only shared storage (/sdcard) is reachable: " + path);
        String low = f.getPath().toLowerCase(java.util.Locale.ROOT);
        if (low.startsWith(new File(root, "Android/data").getPath().toLowerCase(java.util.Locale.ROOT))
                || low.startsWith(new File(root, "Android/obb").getPath().toLowerCase(java.util.Locale.ROOT)))
            throw new IOException("Android/data and Android/obb belong to other apps and are refused");
        return f;
    }

    private static String sdRel(File f) throws IOException {
        String root = sdRoot().getCanonicalPath();
        String c = f.getCanonicalPath();
        return "/sdcard" + (c.length() > root.length() ? c.substring(root.length()) : "");
    }

    @JavascriptInterface public String sdStatus() {
        try {
            return ok(new JSONObject().put("granted", sdAllowed()).put("supported", android.os.Build.VERSION.SDK_INT >= 30).put("root", "/sdcard"));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public void sdGrant() {
        act.runOnMain(() -> {
            try {
                act.startActivity(new Intent(android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        android.net.Uri.parse("package:" + act.getPackageName())));
            } catch (Exception e) {
                act.startActivity(new Intent(android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION));
            }
        });
    }

    @JavascriptInterface public String sdList(String path) {
        try {
            File d = sd(path);
            if (!d.isDirectory()) throw new IOException("Not a folder: " + path);
            File[] kids = d.listFiles();
            JSONArray out = new JSONArray();
            if (kids != null) {
                java.util.Arrays.sort(kids, (a, b) -> a.isDirectory() != b.isDirectory() ? (a.isDirectory() ? -1 : 1) : a.getName().compareToIgnoreCase(b.getName()));
                for (int i = 0; i < kids.length && i < 500; i++) {
                    File k = kids[i];
                    out.put(new JSONObject().put("name", k.getName()).put("dir", k.isDirectory()).put("size", k.isDirectory() ? 0 : k.length()).put("modified", k.lastModified()));
                }
            }
            return ok(new JSONObject().put("path", sdRel(d)).put("count", kids == null ? 0 : kids.length).put("entries", out));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String sdMkdir(String path) {
        try {
            File d = sd(path);
            boolean existed = d.isDirectory();
            if (!existed && !d.mkdirs()) throw new IOException("Could not create " + path);
            return ok(new JSONObject().put("path", sdRel(d)).put("created", !existed));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String sdRead(String path) {
        try {
            File f = sd(path);
            if (f.isDirectory()) return sdList(path);
            byte[] data = readBytes(f, MAX_READ + 1);
            return ok(new JSONObject().put("path", sdRel(f)).put("text", new String(data, 0, Math.min(data.length, MAX_READ), StandardCharsets.UTF_8))
                    .put("truncated", data.length > MAX_READ).put("bytes", f.length()));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String sdWrite(String path, String text) {
        try {
            File f = sd(path);
            File parent = f.getParentFile();
            if (parent != null) parent.mkdirs();
            boolean existed = f.exists();
            try (OutputStream o = new FileOutputStream(f)) { o.write(text.getBytes(StandardCharsets.UTF_8)); }
            return ok(new JSONObject().put("path", sdRel(f)).put("created", !existed).put("bytes", f.length()));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String sdMove(String from, String to) {
        try {
            File a = sd(from), b = sd(to);
            if (!a.exists()) throw new IOException("Not found: " + from);
            if (b.exists()) throw new IOException("Already exists: " + to);
            File parent = b.getParentFile();
            if (parent != null) parent.mkdirs();
            if (!a.renameTo(b)) throw new IOException("Could not move " + from);
            return ok(new JSONObject().put("from", sdRel(a)).put("to", sdRel(b)));
        } catch (Exception e) { return err(e); }
    }

    /** Counts what a delete would remove, so the user sees it before approving. */
    @JavascriptInterface public String sdInfo(String path) {
        try {
            File f = sd(path);
            if (!f.exists()) throw new IOException("Not found: " + path);
            long[] n = new long[2];
            count(f, n);
            return ok(new JSONObject().put("path", sdRel(f)).put("dir", f.isDirectory()).put("files", n[0]).put("bytes", n[1]));
        } catch (Exception e) { return err(e); }
    }

    private static void count(File f, long[] n) {
        if (f.isDirectory()) { File[] k = f.listFiles(); if (k != null) for (File x : k) count(x, n); }
        else { n[0]++; n[1] += f.length(); }
    }

    @JavascriptInterface public String sdDelete(String path) {
        try {
            File f = sd(path);
            File root = sdRoot().getCanonicalFile();
            if (f.getPath().equals(root.getPath())) throw new IOException("Refusing to delete the whole of shared storage");
            for (String top : new String[]{"DCIM", "Download", "Documents", "Pictures", "Music", "Movies", "Android"})
                if (f.getPath().equals(new File(root, top).getPath())) throw new IOException("Refusing to delete the standard folder " + top);
            if (!f.exists()) throw new IOException("Not found: " + path);
            long[] n = new long[2];
            count(f, n);
            deleteTree(f);
            return ok(new JSONObject().put("path", sdRel(f)).put("deletedFiles", n[0]).put("bytes", n[1]));
        } catch (Exception e) { return err(e); }
    }

    /** Searches shared storage by file name (glob) and, for small text files, content (regex). */
    @JavascriptInterface public void sdSearch(String path, String namePattern, String textPattern, String cb) {
        pool.execute(() -> {
            try {
                File root = sd(path == null || path.isEmpty() ? "/sdcard" : path);
                Pattern name = namePattern == null || namePattern.isEmpty() ? null : globToRegex(namePattern.toLowerCase(java.util.Locale.ROOT));
                Pattern text = textPattern == null || textPattern.isEmpty() ? null : Pattern.compile(textPattern, Pattern.CASE_INSENSITIVE);
                JSONArray hits = new JSONArray();
                List<File> stack = new ArrayList<>();
                stack.add(root);
                long seen = 0, until = System.currentTimeMillis() + 20000;
                while (!stack.isEmpty() && hits.length() < 200 && System.currentTimeMillis() < until) {
                    File cur = stack.remove(stack.size() - 1);
                    File[] kids = cur.listFiles();
                    if (kids == null) continue;
                    for (File k : kids) {
                        seen++;
                        if (k.isDirectory()) {
                            String n = k.getName();
                            if (n.startsWith(".") || (cur.equals(sdRoot().getCanonicalFile()) && n.equals("Android"))) continue;
                            if (name != null && text == null && name.matcher(n.toLowerCase(java.util.Locale.ROOT)).matches())
                                hits.put(new JSONObject().put("path", sdRel(k)).put("dir", true));
                            stack.add(k);
                            continue;
                        }
                        if (name != null && !name.matcher(k.getName().toLowerCase(java.util.Locale.ROOT)).matches()) continue;
                        if (text != null) {
                            if (k.length() > 1024 * 1024) continue;
                            String body = new String(readBytes(k, 1024 * 1024), StandardCharsets.UTF_8);
                            java.util.regex.Matcher m = text.matcher(body);
                            if (!m.find()) continue;
                            int a = Math.max(0, m.start() - 60), b = Math.min(body.length(), m.end() + 60);
                            hits.put(new JSONObject().put("path", sdRel(k)).put("size", k.length()).put("match", body.substring(a, b).replace('\n', ' ')));
                        } else hits.put(new JSONObject().put("path", sdRel(k)).put("size", k.length()).put("modified", k.lastModified()));
                        if (hits.length() >= 200) break;
                    }
                }
                act.reply(cb, ok(new JSONObject().put("hits", hits).put("scanned", seen).put("complete", stack.isEmpty())));
            } catch (Exception e) { act.reply(cb, err(e)); }
        });
    }

    // ---- files --------------------------------------------------------------------

    private File resolve(String rel) throws IOException {
        File f = new File(workspace, rel == null ? "" : rel).getCanonicalFile();
        String root = workspace.getCanonicalPath();
        if (!f.getPath().equals(root) && !f.getPath().startsWith(root + File.separator))
            throw new IOException("Path is outside the workspace: " + rel);
        return f;
    }

    /** Opens the system share sheet with some text. */
    /** Opens an http(s) or mailto link in the phone's browser or mail app. Other schemes are refused. */
    @JavascriptInterface public String openUrl(String url) {
        try {
            android.net.Uri u = android.net.Uri.parse(url == null ? "" : url.trim());
            String scheme = u.getScheme() == null ? "" : u.getScheme().toLowerCase(java.util.Locale.ROOT);
            if (!scheme.equals("https") && !scheme.equals("http") && !scheme.equals("mailto")) throw new IOException("Only web and mail links can be opened");
            act.runOnMain(() -> {
                try { act.startActivity(new android.content.Intent(android.content.Intent.ACTION_VIEW, u).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)); }
                catch (Exception e) { act.emit("toast", "{\"text\":\"No app can open this link\"}"); }
            });
            return "{\"ok\":true}";
        } catch (Exception e) { return err(e); }
    }
    @JavascriptInterface public String shareText(String text, String subject) {
        try {
            Intent i = new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text);
            if (subject != null && !subject.isEmpty()) i.putExtra(Intent.EXTRA_SUBJECT, subject);
            Intent chooser = Intent.createChooser(i, subject == null || subject.isEmpty() ? "Share" : subject);
            act.runOnUiThread(() -> act.startActivity(chooser));
            return ok(new JSONObject());
        } catch (Exception e) { return err(e); }
    }

    /** Copies a workspace file into the phone's public Downloads folder (MediaStore on 10+, no permission). */
    @JavascriptInterface public String saveToDownloads(String path) {
        try {
            File src = new File(path).getCanonicalFile();
            String root = workspace.getCanonicalPath();
            if (!src.getPath().startsWith(root + File.separator)) throw new IOException("Only workspace files can be saved");
            if (!src.isFile()) throw new IOException("Not a file: " + src.getName());
            String name = src.getName();
            String mime = java.net.URLConnection.guessContentTypeFromName(name);
            if (mime == null) mime = "application/octet-stream";
            if (android.os.Build.VERSION.SDK_INT >= 29) {
                android.content.ContentValues v = new android.content.ContentValues();
                v.put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, name);
                v.put(android.provider.MediaStore.MediaColumns.MIME_TYPE, mime);
                v.put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH, android.os.Environment.DIRECTORY_DOWNLOADS);
                // Pending until the copy is complete: other apps never see a half-written file,
                // and a failed copy is deleted.
                v.put(android.provider.MediaStore.MediaColumns.IS_PENDING, 1);
                android.content.ContentResolver cr = act.getContentResolver();
                android.net.Uri uri = cr.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
                if (uri == null) throw new IOException("Downloads refused the file");
                try {
                    try (InputStream in = new FileInputStream(src); OutputStream out = cr.openOutputStream(uri)) {
                        if (out == null) throw new IOException("Could not open Downloads");
                        byte[] b = new byte[65536]; int n;
                        while ((n = in.read(b)) > 0) out.write(b, 0, n);
                    }
                    android.content.ContentValues done = new android.content.ContentValues();
                    done.put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0);
                    cr.update(uri, done, null, null);
                } catch (Exception e) {
                    try { cr.delete(uri, null, null); } catch (Exception ignored) { }
                    throw e;
                }
                return ok(new JSONObject().put("name", name));
            }
            // Android 8–9: the public folder needs the storage permission, asked for here.
            if (act.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                act.runOnMain(() -> act.requestPermissions(new String[]{android.Manifest.permission.WRITE_EXTERNAL_STORAGE}, 15));
                return new JSONObject().put("ok", false).put("needsPermission", true)
                        .put("error", "Allow storage access for Chat Fusion, then save again").toString();
            }
            File dir = android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS);
            //noinspection ResultOfMethodCallIgnored
            dir.mkdirs();
            File dst = new File(dir, name);
            for (int i = 1; dst.exists(); i++) {
                int dot = name.lastIndexOf('.');
                dst = new File(dir, dot > 0 ? name.substring(0, dot) + " (" + i + ")" + name.substring(dot) : name + " (" + i + ")");
            }
            File tmp = new File(dir, "." + dst.getName() + ".part");
            try {
                try (InputStream in = new FileInputStream(src); OutputStream out = new FileOutputStream(tmp)) {
                    byte[] b = new byte[65536]; int n;
                    while ((n = in.read(b)) > 0) out.write(b, 0, n);
                }
                if (!tmp.renameTo(dst)) throw new IOException("Could not finish saving to Downloads");
            } catch (Exception e) {
                //noinspection ResultOfMethodCallIgnored
                tmp.delete();
                throw e;
            }
            return ok(new JSONObject().put("name", dst.getName()));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String workspaceRoot() { return workspace.getAbsolutePath(); }

    @JavascriptInterface public String mkdir(String rel) {
        try { File f = resolve(rel); f.mkdirs(); return ok(new JSONObject().put("path", rel)); }
        catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String list(String rel) {
        try {
            File d = resolve(rel);
            JSONArray out = new JSONArray();
            File[] kids = d.listFiles();
            if (kids != null) for (File k : kids) {
                out.put(new JSONObject().put("name", k.getName()).put("dir", k.isDirectory()).put("size", k.length()));
            }
            return ok(new JSONObject().put("entries", out));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String read(String rel, int fromLine, int toLine) {
        try {
            File f = resolve(rel);
            if (f.isDirectory()) return list(rel);
            byte[] data = readBytes(f, MAX_READ + 1);
            boolean cut = data.length > MAX_READ;
            String text = new String(data, 0, Math.min(data.length, MAX_READ), StandardCharsets.UTF_8);
            if (fromLine > 0) {
                String[] lines = text.split("\n", -1);
                int a = Math.max(1, fromLine), b = toLine > 0 ? Math.min(lines.length, toLine) : lines.length;
                StringBuilder sb = new StringBuilder();
                for (int i = a; i <= b; i++) sb.append(i).append('\t').append(lines[i - 1]).append('\n');
                text = sb.toString();
            }
            return ok(new JSONObject().put("text", text).put("truncated", cut).put("bytes", f.length()));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String write(String rel, String text) {
        try {
            File f = resolve(rel);
            File parent = f.getParentFile();
            if (parent != null) parent.mkdirs();
            boolean existed = f.exists();
            File tmp = new File(f.getPath() + ".fusion-tmp");
            try (OutputStream o = new FileOutputStream(tmp)) { o.write(text.getBytes(StandardCharsets.UTF_8)); }
            if (!tmp.renameTo(f)) throw new IOException("Could not replace " + rel);
            return ok(new JSONObject().put("path", rel).put("created", !existed).put("bytes", f.length()));
        } catch (Exception e) { return err(e); }
    }

    /** Exact-text replacement edit: old text must occur exactly once. */
    @JavascriptInterface public String edit(String rel, String oldText, String newText) {
        try {
            File f = resolve(rel);
            String text = new String(readBytes(f, 8 * 1024 * 1024), StandardCharsets.UTF_8);
            int at = text.indexOf(oldText);
            if (oldText.isEmpty() || at < 0) return err(new IOException("old text not found in " + rel));
            if (text.indexOf(oldText, at + 1) >= 0) return err(new IOException("old text occurs more than once in " + rel));
            return write(rel, text.substring(0, at) + newText + text.substring(at + oldText.length()));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String remove(String rel) {
        try {
            File f = resolve(rel);
            if (f.getCanonicalPath().equals(workspace.getCanonicalPath())) throw new IOException("Refusing to delete the workspace root");
            deleteTree(f);
            return ok(new JSONObject().put("path", rel));
        } catch (Exception e) { return err(e); }
    }

    @JavascriptInterface public String find(String rel, String namePattern, String textPattern) {
        try {
            File root = resolve(rel);
            Pattern name = namePattern == null || namePattern.isEmpty() ? null : globToRegex(namePattern);
            Pattern text = textPattern == null || textPattern.isEmpty() ? null : Pattern.compile(textPattern);
            JSONArray hits = new JSONArray();
            List<File> stack = new ArrayList<>();
            stack.add(root);
            String base = workspace.getCanonicalPath();
            while (!stack.isEmpty() && hits.length() < 200) {
                File cur = stack.remove(stack.size() - 1);
                File[] kids = cur.isDirectory() ? cur.listFiles() : new File[]{cur};
                if (kids == null) continue;
                for (File k : kids) {
                    if (k.isDirectory()) { if (!k.getName().equals(".git")) stack.add(k); continue; }
                    String relPath = k.getCanonicalPath().substring(base.length() + 1);
                    if (name != null && !name.matcher(k.getName()).matches()) continue;
                    if (text == null) { hits.put(relPath); continue; }
                    if (k.length() > 2 * 1024 * 1024) continue;
                    String[] lines = new String(readBytes(k, 2 * 1024 * 1024), StandardCharsets.UTF_8).split("\n");
                    for (int i = 0; i < lines.length && hits.length() < 200; i++)
                        if (text.matcher(lines[i]).find()) hits.put(relPath + ":" + (i + 1) + ": " + clip(lines[i], 240));
                }
            }
            return ok(new JSONObject().put("matches", hits));
        } catch (Exception e) { return err(e); }
    }

    // ---- commands -----------------------------------------------------------------

    /** Runs `sh -c` in a workspace folder; the result arrives through Fusion.reply(cb). */
    @JavascriptInterface public void exec(String cwdRel, String command, int timeoutSec, String cb) {
        pool.execute(() -> {
            long t0 = System.currentTimeMillis();
            Process p = null;
            try {
                File cwd = resolve(cwdRel);
                cwd.mkdirs();
                // The wrapper records its PID (kept by `exec`) so Stop and timeouts can kill the whole tree.
                File pidFile = new File(act.getCacheDir(), "exec-" + cb + ".pid");
                ProcessBuilder pb = new ProcessBuilder("/system/bin/sh", "-c", "echo $$ > \"$FUSION_PID\"; exec /system/bin/sh -c \"$FUSION_CMD\"")
                        .directory(cwd).redirectErrorStream(true);
                pb.environment().put("FUSION_CMD", command);
                pb.environment().put("FUSION_PID", pidFile.getAbsolutePath());
                pids.put(cb, pidFile);
                pb.environment().put("HOME", workspace.getAbsolutePath());
                pb.environment().put("TMPDIR", act.getCacheDir().getAbsolutePath());
                p = pb.start();
                // No one types into these commands: close stdin so `read`, `cat` or a pager can't wait forever.
                try { p.getOutputStream().close(); } catch (Exception ignored) { }
                running.put(cb, p);
                final Process proc = p;
                ByteArrayOutputStream out = new ByteArrayOutputStream();
                Thread pump = new Thread(() -> {
                    try (InputStream in = proc.getInputStream()) {
                        byte[] buf = new byte[4096];
                        int n;
                        while ((n = in.read(buf)) > 0) {
                            synchronized (out) { if (out.size() < MAX_OUTPUT) out.write(buf, 0, Math.min(n, MAX_OUTPUT - out.size())); }
                            act.emit("execOutput", new JSONObject().put("id", cb).put("chunk", new String(buf, 0, n, StandardCharsets.UTF_8)).toString());
                        }
                    } catch (Exception ignored) { }
                });
                pump.start();
                boolean done = p.waitFor(Math.max(1, Math.min(timeoutSec, 600)), TimeUnit.SECONDS);
                if (!done) killTree(p, pidFile);
                pump.join(2000);
                String text;
                synchronized (out) { text = out.toString(StandardCharsets.UTF_8.name()); }
                act.reply(cb, ok(new JSONObject().put("output", text).put("exitCode", done ? p.exitValue() : -1)
                        .put("timedOut", !done).put("truncated", text.length() >= MAX_OUTPUT)
                        .put("ms", System.currentTimeMillis() - t0)));
            } catch (Exception e) {
                act.reply(cb, err(e));
            } finally {
                running.remove(cb);
                File pf = pids.remove(cb);
                if (pf != null) //noinspection ResultOfMethodCallIgnored
                    pf.delete();
            }
        });
    }

    @JavascriptInterface public void stopExec(String cb) {
        Process p = running.remove(cb);
        if (p != null) killTree(p, pids.get(cb));
    }

    /** Kills the shell and everything it started (find, du, sort…), not just the outer sh. */
    private static void killTree(Process p, File pidFile) {
        int pid = -1;
        try { if (pidFile != null) pid = Integer.parseInt(new String(readBytes(pidFile, 32), StandardCharsets.UTF_8).trim()); }
        catch (Throwable ignored) { }
        if (pid > 0) {
            try {
                Process k = new ProcessBuilder("/system/bin/sh", "-c",
                        "kt(){ echo $1; for c in $(pgrep -P $1 2>/dev/null); do kt $c; done; }; kill -9 $(kt " + pid + ") 2>/dev/null").start();
                k.waitFor(3, TimeUnit.SECONDS);
            } catch (Throwable ignored) { }
        }
        p.destroyForcibly();
    }

    // ---- notifications ------------------------------------------------------------

    @JavascriptInterface public void notify(String title, String body) {
        NotificationManager nm = (NotificationManager) act.getSystemService(Context.NOTIFICATION_SERVICE);
        nm.createNotificationChannel(new NotificationChannel("turns", "Chat updates", NotificationManager.IMPORTANCE_DEFAULT));
        Intent open = new Intent(act, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent pi = PendingIntent.getActivity(act, 0, open, PendingIntent.FLAG_IMMUTABLE);
        Notification n = new Notification.Builder(act, "turns").setSmallIcon(android.R.drawable.stat_notify_chat)
                .setContentTitle(title).setContentText(body).setContentIntent(pi).setAutoCancel(true).build();
        nm.notify((int) (System.currentTimeMillis() & 0xffff), n);
    }

    /** POST to an ntfy topic (https only). */
    @JavascriptInterface public void ntfy(String server, String topic, String title, String body, String cb) {
        pool.execute(() -> {
            try {
                String base = server == null || server.isEmpty() ? "https://ntfy.sh" : server.replaceAll("/+$", "");
                if (!base.startsWith("https://")) throw new IOException("ntfy server must use https");
                HttpURLConnection c = (HttpURLConnection) new URL(base + "/" + URLEncoder.encode(topic, "UTF-8")).openConnection();
                c.setRequestMethod("POST");
                c.setDoOutput(true);
                c.setRequestProperty("Title", title.replaceAll("[\\r\\n]", " "));
                try (OutputStream o = c.getOutputStream()) { o.write(body.getBytes(StandardCharsets.UTF_8)); }
                int code = c.getResponseCode();
                act.reply(cb, code < 300 ? ok(new JSONObject().put("status", code)) : err(new IOException("ntfy HTTP " + code)));
            } catch (Exception e) { act.reply(cb, err(e)); }
        });
    }

    /** Telegram Bot API call with the user's own bot token, which never leaves this device except to Telegram. */
    @JavascriptInterface public void telegram(String method, String paramsJson, String cb) {
        pool.execute(() -> {
            try {
                String token = Secrets.get(prefs, "telegramToken");
                if (token.isEmpty()) throw new IOException("No Telegram bot token saved");
                if (!method.matches("getMe|getUpdates|sendMessage")) throw new IOException("Method not allowed");
                HttpURLConnection c = (HttpURLConnection) new URL("https://api.telegram.org/bot" + token + "/" + method).openConnection();
                c.setRequestMethod("POST");
                c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "application/json");
                try (OutputStream o = c.getOutputStream()) { o.write(paramsJson.getBytes(StandardCharsets.UTF_8)); }
                int code = c.getResponseCode();
                InputStream in = code < 400 ? c.getInputStream() : c.getErrorStream();
                String body = new String(readAll(in, 512 * 1024), StandardCharsets.UTF_8);
                act.reply(cb, body);
            } catch (Exception e) { act.reply(cb, err(e)); }
        });
    }

    @JavascriptInterface public void setTelegramToken(String token) { Secrets.put(prefs, "telegramToken", token.trim()); }
    /** The user's GitHub token (they paste it in Tools → GitHub), sealed with the Keystore key. */
    /** The key for the person's own AI provider (Settings → AI provider), encrypted at rest. */
    @JavascriptInterface public String apiKey() { return Secrets.get(prefs, "apiKey"); }
    @JavascriptInterface public void setApiKey(String key) {
        String k = key == null ? "" : key.trim();
        if (k.isEmpty()) prefs.edit().remove("sec.apiKey").remove("apiKey").apply();
        else Secrets.put(prefs, "apiKey", k);
    }
    @JavascriptInterface public String githubToken() { return Secrets.get(prefs, "githubToken"); }
    @JavascriptInterface public void setGithubToken(String token) {
        String t = token == null ? "" : token.trim();
        if (t.isEmpty()) prefs.edit().remove("sec.githubToken").remove("githubToken").apply();
        else Secrets.put(prefs, "githubToken", t);
    }
    @JavascriptInterface public boolean hasTelegramToken() { return !Secrets.get(prefs, "telegramToken").isEmpty(); }

    @JavascriptInterface public void copy(String text) {
        act.runOnMain(() -> {
            ClipboardManager cm = (ClipboardManager) act.getSystemService(Context.CLIPBOARD_SERVICE);
            cm.setPrimaryClip(ClipData.newPlainText("Chat Fusion", text));
        });
    }

    @JavascriptInterface public String paste() {
        ClipboardManager cm = (ClipboardManager) act.getSystemService(Context.CLIPBOARD_SERVICE);
        if (!cm.hasPrimaryClip() || cm.getPrimaryClip().getItemCount() == 0) return "";
        CharSequence t = cm.getPrimaryClip().getItemAt(0).coerceToText(act);
        return t == null ? "" : t.toString();
    }

    @JavascriptInterface public String platform() {
        try {
            return new JSONObject().put("android", android.os.Build.VERSION.RELEASE).put("sdk", android.os.Build.VERSION.SDK_INT)
                    .put("device", android.os.Build.MODEL).put("abi", android.os.Build.SUPPORTED_ABIS[0]).toString();
        } catch (Exception e) { return "{}"; }
    }

    // ---- helpers ------------------------------------------------------------------

    private static String ok(JSONObject o) { try { return o.put("ok", true).toString(); } catch (Exception e) { return "{\"ok\":true}"; } }
    private static String err(Exception e) {
        try { return new JSONObject().put("ok", false).put("error", String.valueOf(e.getMessage())).toString(); }
        catch (Exception x) { return "{\"ok\":false}"; }
    }
    private static String clip(String s, int n) { return s.length() > n ? s.substring(0, n) + "…" : s; }
    private static Pattern globToRegex(String g) {
        StringBuilder sb = new StringBuilder();
        for (char c : g.toCharArray()) {
            if (c == '*') sb.append(".*"); else if (c == '?') sb.append('.');
            else if ("\\.[]{}()+-^$|".indexOf(c) >= 0) sb.append('\\').append(c); else sb.append(c);
        }
        return Pattern.compile(sb.toString(), Pattern.CASE_INSENSITIVE);
    }
    private static byte[] readBytes(File f, int max) throws IOException {
        try (InputStream in = new FileInputStream(f)) { return readAll(in, max); }
    }
    private static byte[] readAll(InputStream in, int max) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while (out.size() < max && (n = in.read(buf)) > 0) out.write(buf, 0, Math.min(n, max - out.size()));
        return out.toByteArray();
    }
    private static void deleteTree(File f) {
        File[] kids = f.listFiles();
        if (kids != null) for (File k : kids) deleteTree(k);
        //noinspection ResultOfMethodCallIgnored
        f.delete();
    }
}
