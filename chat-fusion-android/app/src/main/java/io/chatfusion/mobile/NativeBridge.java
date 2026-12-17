package io.chatfusion.mobile;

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

    NativeBridge(MainActivity act) {
        this.act = act;
        this.workspace = new File(act.getFilesDir(), "workspace");
        //noinspection ResultOfMethodCallIgnored
        workspace.mkdirs();
        this.prefs = act.getSharedPreferences("fusion", Context.MODE_PRIVATE);
    }

    // ---- storage ------------------------------------------------------------------

    @JavascriptInterface public String kvGet(String key) { return prefs.getString(key, null); }
    @JavascriptInterface public void kvSet(String key, String value) { prefs.edit().putString(key, value).apply(); }

    // ---- ChatGPT pages ------------------------------------------------------------

    @JavascriptInterface public void pageCall(String id, String js, String cb) { act.runOnMain(() -> act.pageCall(id, js, cb)); }
    @JavascriptInterface public void pageLoad(String id, String url) {
        if (!url.startsWith("https://chatgpt.com/")) return;
        act.runOnMain(() -> act.loadPage(id, url));
    }
    @JavascriptInterface public void pageShow(String id, String title) { act.runOnMain(() -> act.showPage(id, title)); }
    @JavascriptInterface public void pageHide() { act.runOnMain(act::hidePage); }
    @JavascriptInterface public void pageClose(String id) { act.runOnMain(() -> act.closePage(id)); }
    @JavascriptInterface public int pageLimit() { return MainActivity.MAX_PAGES; }

    /** Attaches saved screenshots (ids from phoneScreenshot) to a ChatGPT page's composer. */
    @JavascriptInterface public void pageAttach(String id, String imageIdsJson, String cb) {
        pool.execute(() -> {
            try {
                JSONArray ids = new JSONArray(imageIdsJson), files = new JSONArray();
                for (int i = 0; i < ids.length(); i++) {
                    String img = ids.getString(i);
                    if (img.matches("file-\\d+-\\d+")) {
                        File dir = new File(act.getCacheDir(), "attach");
                        File bin = new File(dir, img + ".bin"), meta = new File(dir, img + ".json");
                        if (!bin.exists() || !meta.exists()) continue;
                        JSONObject m = new JSONObject(new String(readBytes(meta, 65536), java.nio.charset.StandardCharsets.UTF_8));
                        files.put(new JSONObject().put("name", m.optString("name", img)).put("type", m.optString("type", "application/octet-stream"))
                                .put("data", android.util.Base64.encodeToString(readBytes(bin, 25 * 1024 * 1024), android.util.Base64.NO_WRAP)));
                        continue;
                    }
                    if (!img.matches("shot-\\d+")) continue;
                    File f = new File(new File(act.getCacheDir(), "shots"), img + ".jpg");
                    if (!f.exists()) continue;
                    files.put(new JSONObject().put("name", img + ".jpg").put("type", "image/jpeg")
                            .put("data", android.util.Base64.encodeToString(readBytes(f, 8 * 1024 * 1024), android.util.Base64.NO_WRAP)));
                }
                String json = files.toString();
                act.runOnMain(() -> act.pageAttach(id, json, cb));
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
    @JavascriptInterface public void signInWatch() { act.runOnMain(act::watchSignIn); }

    @JavascriptInterface public void pickFiles(String cb) { act.pickFiles(cb); }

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
    @JavascriptInterface public void phoneTap(double x, double y, int ms, String cb) { phoneAsync(cb, (p, d) -> p.tap(x, y, ms, d)); }
    @JavascriptInterface public void phoneSwipe(double x1, double y1, double x2, double y2, int ms, String cb) { phoneAsync(cb, (p, d) -> p.swipe(x1, y1, x2, y2, ms, d)); }
    @JavascriptInterface public void phoneClickText(String text, String cb) { phoneAsync(cb, (p, d) -> d.done(p.clickText(text))); }
    @JavascriptInterface public void phoneType(String text, boolean append, boolean enter, String cb) { phoneAsync(cb, (p, d) -> d.done(p.type(text, append, enter))); }
    @JavascriptInterface public void phoneKey(String key, String cb) { phoneAsync(cb, (p, d) -> d.done(p.key(key))); }
    @JavascriptInterface public void phoneListApps(String cb) { phoneAsync(cb, (p, d) -> d.done(p.listApps())); }
    @JavascriptInterface public void phoneOpenApp(String name, String cb) {
        if (name != null && (name.equalsIgnoreCase("chat fusion") || name.equals(act.getPackageName()))) {
            act.runOnMain(act::bringToFront);
            act.reply(cb, "{\"ok\":true,\"opened\":\"Chat Fusion\"}");
            return;
        }
        phoneAsync(cb, (p, d) -> d.done(p.openApp(name)));
    }
    @JavascriptInterface public void phoneAsk(String question, String cb) { phoneAsync(cb, (p, d) -> p.ask(question, d)); }
    @JavascriptInterface public void phoneBar(String text) { PhoneControlService p = PhoneControlService.instance; if (p != null) p.showBar(text); }
    @JavascriptInterface public void phoneBarHide() { PhoneControlService p = PhoneControlService.instance; if (p != null) p.hideBar(); }
    @JavascriptInterface public void appToFront() { act.runOnMain(act::bringToFront); }
    @JavascriptInterface public void appToBack() { act.runOnMain(() -> act.moveTaskToBack(true)); }

    // ---- files --------------------------------------------------------------------

    private File resolve(String rel) throws IOException {
        File f = new File(workspace, rel == null ? "" : rel).getCanonicalFile();
        String root = workspace.getCanonicalPath();
        if (!f.getPath().equals(root) && !f.getPath().startsWith(root + File.separator))
            throw new IOException("Path is outside the workspace: " + rel);
        return f;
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
                ProcessBuilder pb = new ProcessBuilder("/system/bin/sh", "-c", command).directory(cwd).redirectErrorStream(true);
                pb.environment().put("HOME", workspace.getAbsolutePath());
                pb.environment().put("TMPDIR", act.getCacheDir().getAbsolutePath());
                p = pb.start();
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
                if (!done) p.destroyForcibly();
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
            }
        });
    }

    @JavascriptInterface public void stopExec(String cb) {
        Process p = running.remove(cb);
        if (p != null) p.destroyForcibly();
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
                String token = prefs.getString("telegramToken", "");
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

    @JavascriptInterface public void setTelegramToken(String token) { prefs.edit().putString("telegramToken", token.trim()).apply(); }
    @JavascriptInterface public boolean hasTelegramToken() { return !prefs.getString("telegramToken", "").isEmpty(); }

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
