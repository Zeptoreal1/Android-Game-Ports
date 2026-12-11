package dev.androidgameports.stud;

import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.provider.Settings;
import android.util.Log;

/**
 * The official Roblox app, which does the playing on Android: its own sign-in,
 * rendering, physics, sound, networking and updates. Desktop Stud downloads and
 * runs Roblox's macOS client; on a phone the Android client is the real one.
 */
public final class RobloxClient {
    public static final String PACKAGE = "com.roblox.client";
    static final String TAG = "Stud";

    private RobloxClient() {}

    /** The installed version, or null when the Roblox app is not installed or is turned off. */
    public static String version(Context c) {
        try {
            PackageInfo info = c.getPackageManager().getPackageInfo(PACKAGE, 0);
            if (info.applicationInfo != null && !info.applicationInfo.enabled) return null;
            return info.versionName == null ? "?" : info.versionName;
        } catch (PackageManager.NameNotFoundException e) {
            return null;
        }
    }

    public static boolean installed(Context c) {
        return version(c) != null;
    }

    /** Opens the Roblox app on its home page. */
    public static boolean open(Context c) {
        Intent i = c.getPackageManager().getLaunchIntentForPackage(PACKAGE);
        if (i == null) {
            openStore(c);
            return false;
        }
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        c.startActivity(i);
        Log.i(TAG, "Opened Roblox " + version(c));
        return true;
    }

    /**
     * Hands a deep link or roblox.com link to the Roblox app, and only to it.
     * Returns false, after opening Google Play, when the Roblox app is missing.
     */
    public static boolean handOff(Context c, String link, String forLog) {
        if (!installed(c)) {
            openStore(c);
            return false;
        }
        Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse(link)).setPackage(PACKAGE)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            c.startActivity(i);
            Log.i(TAG, "Handed off to Roblox " + version(c) + ": " + forLog);
            return true;
        } catch (ActivityNotFoundException e) {
            // Too old a Roblox app for this kind of link: its home page, at least.
            Log.w(TAG, "Roblox " + version(c) + " does not take " + forLog);
            return open(c);
        }
    }

    public static void openStore(Context c) {
        Intent market = new Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=" + PACKAGE))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            c.startActivity(market);
        } catch (ActivityNotFoundException e) {
            Ui.openUrl(c, "https://play.google.com/store/apps/details?id=" + PACKAGE);
        }
    }

    /** Android's page for the Roblox app: storage, cache, permissions, force stop. */
    public static void openAppInfo(Context c) {
        c.startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + PACKAGE))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }
}
