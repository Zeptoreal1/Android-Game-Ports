package io.chatfusion.flutter;

import android.content.ContentUris;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.webkit.MimeTypeMap;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.Locale;

/**
 * Direct access to the phone's photos and videos (MediaStore) for the app and the AI: list the
 * newest ones and copy one into the app (a project folder, or the media folder used for
 * backgrounds). Needs READ_MEDIA_IMAGES / READ_MEDIA_VIDEO (Android 13+) or
 * READ_EXTERNAL_STORAGE (older); the picker needs no permission.
 */
final class MediaAccess {
    static final long MAX_COPY = 500L * 1024 * 1024;

    private MediaAccess() { }

    static File mediaDir(Context c) {
        File d = new File(c.getDataDir(), "app_flutter/media");
        //noinspection ResultOfMethodCallIgnored
        d.mkdirs();
        return d;
    }

    static boolean granted(Context c, String kind) {
        int g = android.content.pm.PackageManager.PERMISSION_GRANTED;
        if (Build.VERSION.SDK_INT >= 33) {
            boolean img = c.checkSelfPermission("android.permission.READ_MEDIA_IMAGES") == g;
            boolean vid = c.checkSelfPermission("android.permission.READ_MEDIA_VIDEO") == g;
            return "image".equals(kind) ? img : "video".equals(kind) ? vid : img && vid;
        }
        return c.checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) == g;
    }

    static String[] permissions() {
        return Build.VERSION.SDK_INT >= 33
                ? new String[]{"android.permission.READ_MEDIA_IMAGES", "android.permission.READ_MEDIA_VIDEO"}
                : new String[]{android.Manifest.permission.READ_EXTERNAL_STORAGE};
    }

    private static Uri collection(String kind) {
        return "video".equals(kind) ? MediaStore.Video.Media.EXTERNAL_CONTENT_URI : MediaStore.Images.Media.EXTERNAL_CONTENT_URI;
    }

    /** The newest photos and/or videos: id, kind, name, size, date, width, height, duration (ms, videos). */
    static String list(Context c, String kind, int limit, String query) {
        try {
            if (!granted(c, kind)) return "{\"ok\":false,\"needs\":\"media\",\"error\":\"Chat Fusion is not allowed to see photos and videos yet. Ask the user to allow it (Settings → Permissions → Photos and videos).\"}";
            JSONArray out = new JSONArray();
            String[] kinds = "any".equals(kind) || kind == null || kind.isEmpty() ? new String[]{"image", "video"} : new String[]{kind};
            int n = Math.max(1, Math.min(limit, 200));
            String q = query == null ? "" : query.trim().toLowerCase(Locale.ROOT);
            for (String k : kinds) {
                String[] cols = "video".equals(k)
                        ? new String[]{MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_MODIFIED, MediaStore.MediaColumns.WIDTH, MediaStore.MediaColumns.HEIGHT, MediaStore.Video.VideoColumns.DURATION, MediaStore.MediaColumns.MIME_TYPE}
                        : new String[]{MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_MODIFIED, MediaStore.MediaColumns.WIDTH, MediaStore.MediaColumns.HEIGHT, MediaStore.MediaColumns.MIME_TYPE};
                try (Cursor cur = c.getContentResolver().query(collection(k), cols, null, null, MediaStore.MediaColumns.DATE_MODIFIED + " DESC")) {
                    int got = 0;
                    while (cur != null && cur.moveToNext() && got < n) {
                        String name = cur.getString(1);
                        if (!q.isEmpty() && (name == null || !name.toLowerCase(Locale.ROOT).contains(q))) continue;
                        JSONObject o = new JSONObject().put("id", k + ":" + cur.getLong(0)).put("kind", k).put("name", name)
                                .put("size", cur.getLong(2)).put("modified", cur.getLong(3) * 1000).put("width", cur.getInt(4)).put("height", cur.getInt(5));
                        if ("video".equals(k)) o.put("duration_ms", cur.getLong(6)).put("type", cur.getString(7));
                        else o.put("type", cur.getString(6));
                        out.put(o);
                        got++;
                    }
                }
            }
            return new JSONObject().put("ok", true).put("items", out).toString();
        } catch (Exception e) { return NativeUtilErr.of(e); }
    }

    static Uri uriOf(String id) {
        String[] p = id.split(":", 2);
        return ContentUris.withAppendedId(collection(p[0]), Long.parseLong(p[1]));
    }

    /** A small JPEG thumbnail (base64) of "image:123" / "video:45", [px] on the long side. */
    static String thumb(Context c, String id, int px) {
        try {
            Uri u = uriOf(id);
            int size = Math.max(64, Math.min(px, 512));
            android.graphics.Bitmap b;
            if (Build.VERSION.SDK_INT >= 29) {
                b = c.getContentResolver().loadThumbnail(u, new android.util.Size(size, size), null);
            } else {
                long n = Long.parseLong(id.split(":", 2)[1]);
                //noinspection deprecation
                b = id.startsWith("video")
                        ? MediaStore.Video.Thumbnails.getThumbnail(c.getContentResolver(), n, MediaStore.Video.Thumbnails.MINI_KIND, null)
                        : MediaStore.Images.Thumbnails.getThumbnail(c.getContentResolver(), n, MediaStore.Images.Thumbnails.MINI_KIND, null);
            }
            if (b == null) return "{\"ok\":false,\"error\":\"no thumbnail\"}";
            java.io.ByteArrayOutputStream o = new java.io.ByteArrayOutputStream();
            b.compress(android.graphics.Bitmap.CompressFormat.JPEG, 78, o);
            b.recycle();
            return new JSONObject().put("ok", true).put("data", android.util.Base64.encodeToString(o.toByteArray(), android.util.Base64.NO_WRAP)).toString();
        } catch (Exception e) { return NativeUtilErr.of(e); }
    }

    /** Copies "image:123" / "video:45" into [dest] (a folder inside the app's own storage). */
    static String copy(Context c, String id, String dest) {
        try {
            String[] p = id.split(":", 2);
            if (p.length != 2) return "{\"ok\":false,\"error\":\"id must look like image:123 or video:45 (from the list)\"}";
            if (!granted(c, p[0])) return "{\"ok\":false,\"needs\":\"media\",\"error\":\"Chat Fusion is not allowed to see photos and videos yet.\"}";
            Uri u = ContentUris.withAppendedId(collection(p[0]), Long.parseLong(p[1]));
            File dir = inside(c, dest);
            if (dir == null) return "{\"ok\":false,\"error\":\"The destination must be inside the app's workspace\"}";
            return copyUri(c, u, dir);
        } catch (Exception e) { return NativeUtilErr.of(e); }
    }

    private static File inside(Context c, String dest) throws IOException {
        File base = c.getDataDir().getCanonicalFile();
        File d = (dest == null || dest.isEmpty() ? mediaDir(c) : new File(dest)).getCanonicalFile();
        if (!d.getPath().startsWith(base.getPath() + File.separator)) return null;
        //noinspection ResultOfMethodCallIgnored
        d.mkdirs();
        return d;
    }

    /** Copies a content URI into [dir] under its own name (made unique), through a .part file. */
    static String copyUri(Context c, Uri u, File dir) {
        File tmp = null;
        try {
            String name = "media", mime = c.getContentResolver().getType(u);
            long size = -1;
            try (Cursor cur = c.getContentResolver().query(u, null, null, null, null)) {
                if (cur != null && cur.moveToFirst()) {
                    int ni = cur.getColumnIndex(OpenableColumns.DISPLAY_NAME), si = cur.getColumnIndex(OpenableColumns.SIZE);
                    if (ni >= 0 && cur.getString(ni) != null) name = cur.getString(ni);
                    if (si >= 0) size = cur.getLong(si);
                }
            }
            if (size > MAX_COPY) throw new IOException("larger than 500 MB");
            name = name.replaceAll("[\\\\/:*?\"<>|]", "_");
            if (!name.contains(".") && mime != null) {
                String ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime);
                if (ext != null) name += "." + ext;
            }
            File f = new File(dir, name);
            int dot = name.lastIndexOf('.');
            for (int k = 2; f.exists(); k++) f = new File(dir, (dot > 0 ? name.substring(0, dot) : name) + "-" + k + (dot > 0 ? name.substring(dot) : ""));
            tmp = new File(dir, f.getName() + ".part");
            try (InputStream in = c.getContentResolver().openInputStream(u); OutputStream o = new FileOutputStream(tmp)) {
                if (in == null) throw new IOException("could not be opened");
                byte[] buf = new byte[1 << 16]; int r; long total = 0;
                while ((r = in.read(buf)) > 0) { total += r; if (total > MAX_COPY) throw new IOException("larger than 500 MB"); o.write(buf, 0, r); }
            }
            if (!tmp.renameTo(f)) throw new IOException("could not be saved");
            return new JSONObject().put("ok", true).put("path", f.getAbsolutePath()).put("name", f.getName())
                    .put("type", mime == null ? "application/octet-stream" : mime).put("size", f.length()).toString();
        } catch (Exception e) {
            if (tmp != null) //noinspection ResultOfMethodCallIgnored
                tmp.delete();
            return NativeUtilErr.of(e);
        }
    }
}

final class NativeUtilErr {
    private NativeUtilErr() { }
    static String of(Exception e) {
        try { return new JSONObject().put("ok", false).put("error", String.valueOf(e.getMessage())).toString(); }
        catch (Exception x) { return "{\"ok\":false}"; }
    }
}
