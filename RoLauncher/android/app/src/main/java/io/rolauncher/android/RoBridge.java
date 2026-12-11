package io.rolauncher.android;

import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import android.util.Log;
import android.webkit.CookieManager;

import androidx.core.content.pm.ShortcutInfoCompat;
import androidx.core.content.pm.ShortcutManagerCompat;
import androidx.core.graphics.drawable.IconCompat;

import java.lang.ref.WeakReference;
import java.security.KeyStore;
import java.security.SecureRandom;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** Static methods the Python backend calls through Chaquopy (see webview.py, mapping/*.py). */
public final class RoBridge {
    private static final String TAG = "RoLauncher";
    static final String ROBLOX_PACKAGE = "com.roblox.client";
    static final String ROBLOX_ORIGIN = "https://www.roblox.com";
    private static final String KEY_ALIAS = "rolauncher_db_key";
    private static final String PREFS = "rolauncher_keys";

    private static Context appContext;
    private static WeakReference<MainActivity> mainActivity = new WeakReference<>(null);
    private static final Handler ui = new Handler(Looper.getMainLooper());

    static final AtomicBoolean loginOpen = new AtomicBoolean(false);
    static volatile String loginCookie;
    static volatile WeakReference<LoginActivity> loginActivity = new WeakReference<>(null);

    private RoBridge() {}

    static void init(Context context) {
        appContext = context.getApplicationContext();
    }

    static void attach(MainActivity activity) {
        mainActivity = new WeakReference<>(activity);
    }

    // ---- Encrypted account storage key -------------------------------------------------

    /**
     * Fernet key (url-safe base64 of 32 random bytes) for mapping/database.py. The key is
     * generated once, encrypted with a non-exportable Android Keystore AES key and kept in
     * app-private preferences. Replaces the desktop machine-fingerprint key.
     */
    public static synchronized String fernetKey() throws Exception {
        SharedPreferences prefs = appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        SecretKey wrapKey = keystoreKey();
        String stored = prefs.getString("fernet", null);
        if (stored != null) {
            byte[] blob = Base64.decode(stored, Base64.NO_WRAP);
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.DECRYPT_MODE, wrapKey, new GCMParameterSpec(128, blob, 0, 12));
            byte[] raw = c.doFinal(blob, 12, blob.length - 12);
            return Base64.encodeToString(raw, Base64.URL_SAFE | Base64.NO_WRAP);
        }
        byte[] raw = new byte[32];
        new SecureRandom().nextBytes(raw);
        Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.ENCRYPT_MODE, wrapKey);
        byte[] iv = c.getIV();
        byte[] ct = c.doFinal(raw);
        byte[] blob = new byte[iv.length + ct.length];
        System.arraycopy(iv, 0, blob, 0, iv.length);
        System.arraycopy(ct, 0, blob, iv.length, ct.length);
        prefs.edit().putString("fernet", Base64.encodeToString(blob, Base64.NO_WRAP)).commit();
        return Base64.encodeToString(raw, Base64.URL_SAFE | Base64.NO_WRAP);
    }

    private static SecretKey keystoreKey() throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        if (ks.containsAlias(KEY_ALIAS)) {
            return ((KeyStore.SecretKeyEntry) ks.getEntry(KEY_ALIAS, null)).getSecretKey();
        }
        KeyGenerator gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        gen.init(new KeyGenParameterSpec.Builder(KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build());
        return gen.generateKey();
    }

    // ---- Login window (pywebview create_window / get_cookies / destroy) ----------------

    public static void openLogin(String url) {
        loginCookie = null;
        loginOpen.set(true);
        CountDownLatch cleared = new CountDownLatch(1);
        // CookieManager callbacks need a Looper thread; Python calls this from a worker.
        ui.post(() -> CookieManager.getInstance().removeAllCookies(v -> cleared.countDown()));
        try { cleared.await(5, TimeUnit.SECONDS); } catch (InterruptedException ignored) {}
        Context ctx = mainActivity.get() != null ? mainActivity.get() : appContext;
        Intent i = new Intent(ctx, LoginActivity.class).putExtra(LoginActivity.EXTRA_URL, url);
        if (!(ctx instanceof MainActivity)) i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        ctx.startActivity(i);
    }

    /** Cookie header for roblox.com once .ROBLOSECURITY is present, else null. */
    public static String loginCookies() {
        String c = loginCookie;
        if (c == null) c = CookieManager.getInstance().getCookie(ROBLOX_ORIGIN);
        return c != null && c.contains(".ROBLOSECURITY=") ? c : null;
    }

    public static boolean isLoginOpen() {
        return loginOpen.get();
    }

    public static void closeLogin() {
        loginOpen.set(false);
        loginCookie = null;
        ui.post(() -> {
            LoginActivity a = loginActivity.get();
            if (a != null) a.finish();
            // The session is now stored encrypted by the backend; do not leave it in WebView storage.
            CookieManager.getInstance().removeAllCookies(null);
            CookieManager.getInstance().flush();
        });
    }

    // ---- Main window -------------------------------------------------------------------

    public static void evaluateJs(String script) {
        MainActivity a = mainActivity.get();
        if (a != null) a.evaluateJs(script);
    }

    // ---- Launching Roblox --------------------------------------------------------------

    /** Opens a roblox:// deep link in the Roblox app; opens its store page if it is missing. */
    public static boolean launchRoblox(String uri) {
        Context ctx = mainActivity.get() != null ? mainActivity.get() : appContext;
        Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse(uri));
        i.setPackage(ROBLOX_PACKAGE);
        if (!(ctx instanceof MainActivity)) i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            ctx.startActivity(i);
            return true;
        } catch (ActivityNotFoundException e) {
            Log.w(TAG, "Roblox app not installed", e);
            Intent store = new Intent(Intent.ACTION_VIEW,
                    Uri.parse("market://details?id=" + ROBLOX_PACKAGE)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            try {
                ctx.startActivity(store);
            } catch (ActivityNotFoundException e2) {
                ctx.startActivity(new Intent(Intent.ACTION_VIEW,
                        Uri.parse("https://play.google.com/store/apps/details?id=" + ROBLOX_PACKAGE))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            }
            return false;
        }
    }

    // ---- Home-screen shortcuts (desktop: .lnk with --cli --account-id --place-id) -------

    public static boolean pinShortcut(String label, long placeId, long accountId, byte[] icon) {
        if (!ShortcutManagerCompat.isRequestPinShortcutSupported(appContext)) return false;
        Intent launch = new Intent(appContext, MainActivity.class)
                .setAction(MainActivity.ACTION_LAUNCH_SHORTCUT)
                .putExtra(MainActivity.EXTRA_PLACE_ID, placeId)
                .putExtra(MainActivity.EXTRA_ACCOUNT_ID, accountId);
        IconCompat iconCompat = null;
        if (icon != null) {
            Bitmap bmp = BitmapFactory.decodeByteArray(icon, 0, icon.length);
            if (bmp != null) iconCompat = IconCompat.createWithAdaptiveBitmap(padForAdaptive(bmp));
        }
        if (iconCompat == null) iconCompat = IconCompat.createWithResource(appContext, R.mipmap.ic_launcher);
        ShortcutInfoCompat info = new ShortcutInfoCompat.Builder(appContext, "place-" + placeId + "-acct-" + accountId)
                .setShortLabel(label.length() > 25 ? label.substring(0, 25) : label)
                .setLongLabel(label)
                .setIcon(iconCompat)
                .setIntent(launch)
                .build();
        return ShortcutManagerCompat.requestPinShortcut(appContext, info, null);
    }

    private static Bitmap padForAdaptive(Bitmap src) {
        // Adaptive icons crop to the inner 72/108; scale the art into that safe zone.
        int size = 432;
        Bitmap out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        android.graphics.Canvas c = new android.graphics.Canvas(out);
        c.drawColor(0xFF171717);
        int inset = size * 18 / 108;
        c.drawBitmap(src, null, new android.graphics.Rect(inset, inset, size - inset, size - inset),
                new android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG));
        return out;
    }
}
