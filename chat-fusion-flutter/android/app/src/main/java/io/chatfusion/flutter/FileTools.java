package io.chatfusion.flutter;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import android.provider.Settings;
import android.util.Base64;
import android.webkit.MimeTypeMap;

import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.security.MessageDigest;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Native file tools: download a direct URL to a file (progress, SHA-256 check), append bytes
 * imported from the ChatGPT page, and open a file with Android's own handler. Opening an APK
 * hands it to Android's package installer, which always shows its install confirmation.
 * Files are served to other apps through this provider, one random token per opened file.
 */
public final class FileTools extends ContentProvider {
    static final String AUTHORITY = "io.chatfusion.flutter.files";
    private static final Map<String, File> shared = new ConcurrentHashMap<>();

    interface Progress { void at(long done, long total); }

    /** Downloads [url] into [dest] (parent folders are made). Blocking: call off the main thread. */
    static JSONObject download(String url, File dest, String sha256, Progress progress) throws Exception {
        URL u = new URL(url);
        String scheme = u.getProtocol();
        if (!"https".equals(scheme) && !"http".equals(scheme)) throw new IllegalArgumentException("Only http(s) URLs can be downloaded");
        HttpURLConnection con = null;
        for (int hop = 0; hop < 6; hop++) {
            con = (HttpURLConnection) u.openConnection();
            con.setInstanceFollowRedirects(false);
            con.setConnectTimeout(20_000);
            con.setReadTimeout(60_000);
            con.setRequestProperty("User-Agent", "ChatFusion/5 (Android)");
            int code = con.getResponseCode();
            if (code >= 300 && code < 400 && con.getHeaderField("Location") != null) {
                u = new URL(u, con.getHeaderField("Location"));
                con.disconnect();
                continue;
            }
            if (code < 200 || code >= 300) { con.disconnect(); throw new java.io.IOException("HTTP " + code); }
            break;
        }
        if (con == null) throw new java.io.IOException("Too many redirects");
        long total = con.getContentLengthLong();
        File part = new File(dest.getPath() + ".part");
        //noinspection ResultOfMethodCallIgnored
        dest.getParentFile().mkdirs();
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        long done = 0, last = 0;
        try (InputStream in = con.getInputStream(); OutputStream out = new FileOutputStream(part)) {
            byte[] buf = new byte[64 * 1024];
            int n;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
                md.update(buf, 0, n);
                done += n;
                if (progress != null && (done - last > 256 * 1024 || done == total)) { last = done; progress.at(done, total); }
            }
        } finally { con.disconnect(); }
        String hash = hex(md.digest());
        if (sha256 != null && !sha256.isEmpty() && !sha256.equalsIgnoreCase(hash)) {
            //noinspection ResultOfMethodCallIgnored
            part.delete();
            return new JSONObject().put("ok", false).put("error", "Checksum mismatch: expected " + sha256.toLowerCase(Locale.ROOT) + ", got " + hash).put("sha256", hash);
        }
        if (dest.exists()) //noinspection ResultOfMethodCallIgnored
            dest.delete();
        if (!part.renameTo(dest)) throw new java.io.IOException("Could not save " + dest);
        return new JSONObject().put("ok", true).put("path", dest.getAbsolutePath()).put("bytes", done).put("sha256", hash)
                .put("mime", mimeOf(dest)).put("verified", sha256 != null && !sha256.isEmpty());
    }

    /** Appends base64 bytes to [dest] (first = start the file). */
    static JSONObject append(File dest, String b64, boolean first) throws Exception {
        //noinspection ResultOfMethodCallIgnored
        dest.getParentFile().mkdirs();
        try (OutputStream out = new FileOutputStream(dest, !first)) { out.write(Base64.decode(b64, Base64.DEFAULT)); }
        return new JSONObject().put("ok", true).put("bytes", dest.length());
    }

    static String sha256(File f) throws Exception {
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        try (InputStream in = new FileInputStream(f)) {
            byte[] buf = new byte[64 * 1024];
            int n;
            while ((n = in.read(buf)) > 0) md.update(buf, 0, n);
        }
        return hex(md.digest());
    }

    /** Opens [f] with the app Android picks for its type; an APK goes to the package installer. */
    static JSONObject open(Context c, File f) throws Exception {
        if (!f.isFile()) return new JSONObject().put("ok", false).put("error", "No such file: " + f);
        String mime = mimeOf(f);
        boolean apk = "application/vnd.android.package-archive".equals(mime);
        if (apk && Build.VERSION.SDK_INT >= 26 && !c.getPackageManager().canRequestPackageInstalls()) {
            Intent s = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + c.getPackageName()))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            c.startActivity(s);
            return new JSONObject().put("ok", false).put("needsPermission", true)
                    .put("error", "Android needs the user to allow Chat Fusion to install apps (the settings page is open). Try again after they turn it on.");
        }
        String token = java.util.UUID.randomUUID().toString();
        shared.put(token, f);
        Uri uri = Uri.parse("content://" + AUTHORITY + "/" + token + "/" + Uri.encode(f.getName()));
        Intent i = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
        if (!apk) i = Intent.createChooser(i, f.getName()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION);
        c.startActivity(i);
        JSONObject r = new JSONObject().put("ok", true).put("mime", mime).put("path", f.getAbsolutePath());
        if (apk) r.put("installer", true).put("note", "Android's installer is showing its confirmation; the user decides. Check with phone_state or phone_observe, then open the app with phone_open_app.");
        return r;
    }

    static String mimeOf(File f) {
        String n = f.getName().toLowerCase(Locale.ROOT);
        if (n.endsWith(".apk")) return "application/vnd.android.package-archive";
        int dot = n.lastIndexOf('.');
        String m = dot < 0 ? null : MimeTypeMap.getSingleton().getMimeTypeFromExtension(n.substring(dot + 1));
        return m == null ? "application/octet-stream" : m;
    }

    private static String hex(byte[] b) {
        StringBuilder s = new StringBuilder();
        for (byte x : b) s.append(String.format(Locale.ROOT, "%02x", x));
        return s.toString();
    }

    // ---- provider ----------------------------------------------------------------------

    private File fileOf(Uri uri) throws FileNotFoundException {
        java.util.List<String> seg = uri.getPathSegments();
        File f = seg.isEmpty() ? null : shared.get(seg.get(0));
        if (f == null) throw new FileNotFoundException(uri.toString());
        return f;
    }

    @Override public boolean onCreate() { return true; }
    @Override public String getType(Uri uri) {
        try { return mimeOf(fileOf(uri)); } catch (FileNotFoundException e) { return null; }
    }
    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        return ParcelFileDescriptor.open(fileOf(uri), ParcelFileDescriptor.MODE_READ_ONLY);
    }
    @Override public Cursor query(Uri uri, String[] projection, String sel, String[] args, String sort) {
        MatrixCursor c = new MatrixCursor(new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE});
        try { File f = fileOf(uri); c.addRow(new Object[]{f.getName(), f.length()}); } catch (FileNotFoundException ignored) {}
        return c;
    }
    @Override public Uri insert(Uri uri, ContentValues v) { return null; }
    @Override public int delete(Uri uri, String s, String[] a) { return 0; }
    @Override public int update(Uri uri, ContentValues v, String s, String[] a) { return 0; }
}
