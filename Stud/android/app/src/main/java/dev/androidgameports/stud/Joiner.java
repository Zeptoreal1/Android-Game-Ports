package dev.androidgameports.stud;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.io.File;
import java.io.IOException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Takes what was typed, shared or tapped to the Roblox app: works out a bare
 * number, records the place in History, and hands the deep link over.
 */
public final class Joiner {
    public interface Listener {
        void status(String text);
        /** `ok` false: nothing was opened, and `text` says why. */
        void done(boolean ok, String text);
    }

    private static final ExecutorService WORK = Executors.newSingleThreadExecutor();
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private Joiner() {}

    public static History history(Context c) {
        return new History(new File(c.getFilesDir(), "history.json"));
    }

    public static void join(Context context, String text, Listener l) {
        Context c = context.getApplicationContext();
        Context ui = StudActivity.withLanguage(c);
        RobloxLinks.Launch launch = RobloxLinks.parse(text);
        if (launch == null || launch.isEmpty()) {
            l.done(false, ui.getString(R.string.not_a_link));
            return;
        }
        if (launch.passthrough != null) {
            boolean ok = RobloxClient.handOff(c, launch.passthrough, launch.masked());
            l.done(ok, ok ? ui.getString(R.string.opening_roblox) : ui.getString(R.string.roblox_missing));
            return;
        }
        if (launch.userId > 0) {
            boolean ok = RobloxClient.handOff(c, launch.deepLink(), launch.masked());
            l.done(ok, ok ? ui.getString(R.string.opening_roblox) : ui.getString(R.string.roblox_missing));
            return;
        }
        String asked = launch.number > 0 ? Long.toString(launch.number) : Long.toString(launch.placeId);
        l.status(ui.getString(R.string.looking_up, asked));
        WORK.execute(() -> {
            RobloxApi.Game game = null;
            String lookupError = null;
            try {
                if (launch.number > 0) {
                    game = RobloxApi.resolveNumber(launch.number);
                    if (game == null) {
                        String msg = ui.getString(R.string.not_a_game, asked);
                        MAIN.post(() -> l.done(false, msg));
                        return;
                    }
                    launch.placeId = game.rootPlaceId;
                } else {
                    game = RobloxApi.gameOfPlace(launch.placeId);
                }
            } catch (IOException e) {
                lookupError = e.getMessage();
                Log.w(RobloxClient.TAG, "Lookup of " + asked + " failed: " + e);
            }
            if (launch.placeId == 0) {
                // A bare number and no answer from Roblox: there is no place to join.
                String msg = ui.getString(R.string.offline_lookup, asked, String.valueOf(lookupError));
                MAIN.post(() -> l.done(false, msg));
                return;
            }
            Settings s = Settings.of(c);
            if (s.historyGames()) {
                history(c).record(Long.toString(launch.placeId), game != null ? game.name : "",
                        game != null ? game.icon : "", launch.jobId, System.currentTimeMillis() / 1000,
                        s.historyServers());
            }
            MAIN.post(() -> {
                boolean ok = RobloxClient.handOff(c, launch.deepLink(), launch.masked());
                l.done(ok, ok ? ui.getString(R.string.opening_roblox) : ui.getString(R.string.roblox_missing));
            });
        });
    }
}
