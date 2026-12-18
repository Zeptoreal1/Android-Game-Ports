package io.chatfusion.flutter;

import android.content.pm.PackageManager;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;

import rikka.shizuku.Shizuku;

/**
 * Shizuku: runs shell commands as the ADB shell user (or root, if Shizuku was started as root)
 * through the user's own Shizuku app. Nothing works until the user installs and starts Shizuku
 * and grants Chat Fusion permission in its dialog. Commands are always started from the app's
 * tool executor, which applies the Shizuku permission setting (Ask by default).
 */
final class ShizukuBridge {
    static final String PKG = "moe.shizuku.privileged.api";
    private static final int REQUEST = 4242;
    private static final int MAX_OUTPUT = 64 * 1024;
    private static boolean listening;

    private ShizukuBridge() { }

    static String status(MainActivity act) {
        try {
            boolean installed;
            try { act.getPackageManager().getPackageInfo(PKG, 0); installed = true; }
            catch (PackageManager.NameNotFoundException e) { installed = false; }
            boolean running = false, granted = false;
            int uid = -1, version = -1;
            try {
                running = Shizuku.pingBinder();
                if (running) {
                    version = Shizuku.getVersion();
                    uid = Shizuku.getUid();
                    granted = !Shizuku.isPreV11() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED;
                }
            } catch (Throwable ignored) { }
            return new JSONObject().put("ok", true).put("installed", installed).put("running", running).put("granted", granted)
                    .put("version", version).put("uid", uid).put("as", uid == 0 ? "root" : uid == 2000 ? "shell" : uid < 0 ? "" : "uid " + uid).toString();
        } catch (Exception e) { return "{\"ok\":false,\"error\":" + JSONObject.quote(String.valueOf(e.getMessage())) + "}"; }
    }

    static void request(MainActivity act) {
        try {
            if (!Shizuku.pingBinder()) { act.emit("shizukuPermission", "{\"granted\":false,\"error\":\"Shizuku is not running. Open the Shizuku app and start it first.\"}"); return; }
            if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) { act.emit("shizukuPermission", "{\"granted\":true}"); return; }
            if (!listening) {
                listening = true;
                Shizuku.addRequestPermissionResultListener((code, result) -> {
                    if (code == REQUEST) act.emit("shizukuPermission", "{\"granted\":" + (result == PackageManager.PERMISSION_GRANTED) + "}");
                });
            }
            Shizuku.requestPermission(REQUEST);
        } catch (Throwable e) {
            act.emit("shizukuPermission", "{\"granted\":false,\"error\":" + JSONObject.quote(String.valueOf(e.getMessage())) + "}");
        }
    }

    /** Runs `sh -c command` through Shizuku. Blocks; call off the main thread. */
    static String exec(String command, int timeoutSec) {
        long t0 = System.currentTimeMillis();
        try {
            if (!Shizuku.pingBinder()) return err("Shizuku is not running. Open the Shizuku app and start it.");
            if (Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED) return err("Chat Fusion has no Shizuku permission yet. Settings → Shizuku → Allow.");
            // Shizuku.newProcess is private in API 13; it is still the supported remote-process call underneath.
            Method m = Shizuku.class.getDeclaredMethod("newProcess", String[].class, String[].class, String.class);
            m.setAccessible(true);
            Process p = (Process) m.invoke(null, new String[]{"sh", "-c", command}, null, null);
            p.getOutputStream().close();
            final ByteArrayOutputStream out = new ByteArrayOutputStream(), errb = new ByteArrayOutputStream();
            Thread a = pump(p.getInputStream(), out), b = pump(p.getErrorStream(), errb);
            // Shizuku's remote process can't do a timed wait: Process.waitFor(timeout) polls
            // exitValue(), whose "hasn't exited" error comes back over binder as an
            // IllegalArgumentException that the poll doesn't catch. Wait without a timeout on
            // a worker thread instead, and bound that thread.
            final int[] code = {Integer.MIN_VALUE};
            Thread w = new Thread(() -> { try { code[0] = p.waitFor(); } catch (Throwable ignored) { } });
            w.start();
            w.join(Math.max(1, Math.min(timeoutSec, 300)) * 1000L);
            boolean done = code[0] != Integer.MIN_VALUE;
            if (!done) { try { p.destroy(); } catch (Throwable ignored) { } w.interrupt(); }
            a.join(1000); b.join(1000);
            int exit = done ? code[0] : -1;
            JSONObject o = new JSONObject().put("ok", done && exit == 0).put("exitCode", exit)
                    .put("stdout", clip(out)).put("stderr", clip(errb)).put("ms", System.currentTimeMillis() - t0);
            if (!done) o.put("error", "Timed out after " + timeoutSec + " s");
            else if (exit != 0) o.put("error", "exit code " + exit);
            return o.toString();
        } catch (Throwable e) {
            Throwable c = e.getCause() != null ? e.getCause() : e;
            return err(c.getClass().getSimpleName() + ": " + c.getMessage());
        }
    }

    /**
     * A screenshot through Shizuku (`screencap -p` as the shell user): works without the
     * accessibility service and on Android 10. Returns the PNG bytes; throws with a readable reason.
     */
    static byte[] screencap() throws Exception {
        if (!Shizuku.pingBinder()) throw new IllegalStateException("Shizuku is not running");
        if (Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED) throw new IllegalStateException("Chat Fusion has no Shizuku permission");
        Method m = Shizuku.class.getDeclaredMethod("newProcess", String[].class, String[].class, String.class);
        m.setAccessible(true);
        Process p = (Process) m.invoke(null, new String[]{"screencap", "-p"}, null, null);
        p.getOutputStream().close();
        final ByteArrayOutputStream out = new ByteArrayOutputStream(4 * 1024 * 1024);
        Thread r = new Thread(() -> {
            byte[] buf = new byte[65536];
            int n;
            try (InputStream in = p.getInputStream()) { while ((n = in.read(buf)) > 0 && out.size() < 40 * 1024 * 1024) out.write(buf, 0, n); }
            catch (Exception ignored) { }
        });
        r.start();
        r.join(15000);
        if (r.isAlive()) { try { p.destroy(); } catch (Throwable ignored) { } throw new IllegalStateException("screencap timed out"); }
        byte[] b = out.toByteArray();
        if (b.length < 8 || (b[0] & 0xff) != 0x89 || b[1] != 'P') throw new IllegalStateException("screencap returned no image");
        return b;
    }

    private static Thread pump(InputStream in, ByteArrayOutputStream to) {
        Thread t = new Thread(() -> {
            byte[] buf = new byte[8192];
            int n;
            try { while ((n = in.read(buf)) > 0) synchronized (to) { if (to.size() < MAX_OUTPUT * 2) to.write(buf, 0, n); } }
            catch (Exception ignored) { }
        });
        t.start();
        return t;
    }

    private static String clip(ByteArrayOutputStream b) {
        String s = new String(b.toByteArray(), StandardCharsets.UTF_8);
        return s.length() > MAX_OUTPUT ? s.substring(0, MAX_OUTPUT) + "\n…[cut]" : s;
    }

    private static String err(String m) { return "{\"ok\":false,\"error\":" + JSONObject.quote(m) + "}"; }
}
