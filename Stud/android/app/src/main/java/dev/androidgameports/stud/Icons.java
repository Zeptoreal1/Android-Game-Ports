package dev.androidgameports.stud;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Handler;
import android.os.Looper;
import android.util.LruCache;
import android.widget.ImageView;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.security.MessageDigest;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Game icons from Roblox's CDN, kept in memory and in Stud's cache folder. */
public final class Icons {
    private static final LruCache<String, Bitmap> MEMORY = new LruCache<>(48);
    private static final ExecutorService POOL = Executors.newFixedThreadPool(3);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private Icons() {}

    public static void into(ImageView view, String url, File cacheDir) {
        view.setTag(url);
        if (url == null || url.isEmpty()) return;
        Bitmap hit = MEMORY.get(url);
        if (hit != null) {
            view.setImageBitmap(hit);
            return;
        }
        POOL.execute(() -> {
            Bitmap b = load(url, cacheDir);
            if (b == null) return;
            MEMORY.put(url, b);
            MAIN.post(() -> {
                if (url.equals(view.getTag())) view.setImageBitmap(b);
            });
        });
    }

    /** Blocking: for shortcuts. */
    public static Bitmap load(String url, File cacheDir) {
        if (url == null || !url.startsWith("https://")) return null;
        File f = new File(cacheDir, "icons/" + hash(url) + ".png");
        if (f.exists()) {
            Bitmap b = BitmapFactory.decodeFile(f.getPath());
            if (b != null) return b;
        }
        try {
            HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
            c.setConnectTimeout(8000);
            c.setReadTimeout(8000);
            byte[] data;
            try (InputStream in = c.getInputStream()) {
                data = in.readAllBytes();
            } finally {
                c.disconnect();
            }
            Bitmap b = BitmapFactory.decodeByteArray(data, 0, data.length);
            if (b == null) return null;
            //noinspection ResultOfMethodCallIgnored
            f.getParentFile().mkdirs();
            try (FileOutputStream out = new FileOutputStream(f)) {
                out.write(data);
            }
            return b;
        } catch (Exception e) {
            return null;
        }
    }

    private static String hash(String s) {
        try {
            StringBuilder b = new StringBuilder();
            for (byte x : MessageDigest.getInstance("SHA-1").digest(s.getBytes())) b.append(String.format("%02x", x));
            return b.toString();
        } catch (Exception e) {
            return Integer.toHexString(s.hashCode());
        }
    }
}
