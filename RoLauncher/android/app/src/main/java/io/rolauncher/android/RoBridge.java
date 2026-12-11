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

    /** Installed Roblox client, as JSON: {"installed", "versionName", "versionCode", "enabled"}. */
    public static String robloxClientInfo() {
        org.json.JSONObject o = new org.json.JSONObject();
        try {
            o.put("package", ROBLOX_PACKAGE);
            try {
                android.content.pm.PackageInfo pi = appContext.getPackageManager().getPackageInfo(ROBLOX_PACKAGE, 0);
                o.put("installed", true);
                o.put("versionName", pi.versionName);
                o.put("versionCode", android.os.Build.VERSION.SDK_INT >= 28 ? pi.getLongVersionCode() : pi.versionCode);
                o.put("enabled", pi.applicationInfo != null && pi.applicationInfo.enabled);
                o.put("lastUpdateTime", pi.lastUpdateTime);
            } catch (android.content.pm.PackageManager.NameNotFoundException e) {
                o.put("installed", false);
            }
        } catch (org.json.JSONException ignored) {}
        return o.toString();
    }

    private static String robloxVersion() {
        try {
            return appContext.getPackageManager().getPackageInfo(ROBLOX_PACKAGE, 0).versionName;
        } catch (android.content.pm.PackageManager.NameNotFoundException e) {
            return null;
        }
    }

    static void toast(String message) {
        ui.post(() -> android.widget.Toast.makeText(appContext, message, android.widget.Toast.LENGTH_LONG).show());
    }

    /**
     * Opens a roblox:// deep link in the official Roblox app (documented "direct to app"
     * format). Returns "ok:<roblox version>", "not_installed" (and opens its store page) or
     * "error:<reason>".
     */
    public static String launchRoblox(String uri) {
        String version = robloxVersion();
        if (version == null) {
            Log.w(TAG, "Roblox app not installed");
            toast("Roblox isn't installed. Opening Google Play.");
            openStorePage();
            return "not_installed";
        }
        Context ctx = mainActivity.get() != null ? mainActivity.get() : appContext;
        Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse(uri));
        i.setPackage(ROBLOX_PACKAGE);
        if (!(ctx instanceof MainActivity)) i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            ctx.startActivity(i);
            Log.i(TAG, "Handed off to Roblox " + version + ": " + uri.replaceAll("(accessCode|linkCode)=[^&]+", "$1=***"));
            toast("Opening Roblox " + version + "…");
            return "ok:" + version;
        } catch (ActivityNotFoundException e) {
            Log.w(TAG, "Roblox " + version + " did not accept the deep link", e);
            return "error:Roblox " + version + " did not accept the join link. Update Roblox and try again.";
        } catch (RuntimeException e) {
            Log.e(TAG, "Deep link failed", e);
            return "error:" + e.getMessage();
        }
    }

    /** roblox.com/share links: Roblox's app verifies these links itself, so give it the https URL. */
    public static String openShareLink(String url) {
        Context ctx = mainActivity.get() != null ? mainActivity.get() : appContext;
        Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        if (robloxVersion() != null) i.setPackage(ROBLOX_PACKAGE);
        try {
            ctx.startActivity(i);
            return "ok";
        } catch (ActivityNotFoundException e) {
            try {
                ctx.startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                return "ok:browser";
            } catch (ActivityNotFoundException e2) {
                return "error:No app can open " + url;
            }
        }
    }

    private static void openStorePage() {
        Context ctx = appContext;
        try {
            ctx.startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=" + ROBLOX_PACKAGE))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        } catch (ActivityNotFoundException e) {
            ctx.startActivity(new Intent(Intent.ACTION_VIEW,
                    Uri.parse("https://play.google.com/store/apps/details?id=" + ROBLOX_PACKAGE))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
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
