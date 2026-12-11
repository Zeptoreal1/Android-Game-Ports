package dev.androidgameports.stud;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/**
 * Roblox's public web APIs, unauthenticated: names and icons for history, and
 * place or universe IDs. Stud has no Roblox sign-in on Android: the Roblox app
 * keeps its own.
 */
public final class RobloxApi {
    private RobloxApi() {}

    public static final class Game {
        public long universeId;
        public long rootPlaceId;
        public String name = "";
        public long playing;
        public String icon = "";
    }

    /** One retry: a phone's first request on a new connection is the one most likely to drop. */
    static String get(String url) throws IOException {
        try {
            return getOnce(url);
        } catch (IOException first) {
            if (first.getMessage() != null && first.getMessage().startsWith("HTTP ")) throw first;
            return getOnce(url);
        }
    }

    private static String getOnce(String url) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(8000);
        c.setReadTimeout(8000);
        c.setRequestProperty("Accept", "application/json");
        c.setRequestProperty("User-Agent", "Stud-Android/" + version());
        try {
            int code = c.getResponseCode();
            if (code / 100 != 2) throw new IOException("HTTP " + code + " from " + new URL(url).getHost());
            try (InputStream in = c.getInputStream()) {
                return new String(in.readAllBytes(), StandardCharsets.UTF_8);
            }
        } finally {
            c.disconnect();
        }
    }

    private static String version() {
        try {
            return BuildConfig.VERSION_NAME;
        } catch (Throwable t) {
            return "test";
        }
    }

    private static JSONObject object(String body) throws IOException {
        try {
            return new JSONObject(body);
        } catch (JSONException e) {
            throw new IOException("Unexpected answer from Roblox", e);
        }
    }

    /** The universe of a place, or 0 when Roblox has no such place. */
    public static long universeOfPlace(long placeId) throws IOException {
        JSONObject o = object(get("https://apis.roblox.com/universes/v1/places/" + placeId + "/universe"));
        return o.isNull("universeId") ? 0 : o.optLong("universeId");
    }

    /** A universe's name, start place, player count and icon; null when there is no such universe. */
    public static Game game(long universeId) throws IOException {
        JSONArray data = object(get("https://games.roblox.com/v1/games?universeIds=" + universeId))
                .optJSONArray("data");
        if (data == null || data.length() == 0) return null;
        JSONObject d = data.optJSONObject(0);
        if (d == null) return null;
        Game g = new Game();
        g.universeId = d.optLong("id");
        g.rootPlaceId = d.optLong("rootPlaceId");
        g.name = d.optString("name");
        g.playing = d.optLong("playing");
        try {
            JSONArray icons = object(get("https://thumbnails.roblox.com/v1/games/icons?universeIds=" + universeId
                    + "&returnPolicy=PlaceHolder&size=150x150&format=Png&isCircular=false")).optJSONArray("data");
            if (icons != null && icons.length() > 0) g.icon = icons.optJSONObject(0) == null ? ""
                    : icons.optJSONObject(0).optString("imageUrl");
        } catch (IOException ignored) {
            // A game without its icon is still a game.
        }
        return g;
    }

    /** The game a place belongs to; null when Roblox has no such place. */
    public static Game gameOfPlace(long placeId) throws IOException {
        long universe = universeOfPlace(placeId);
        return universe == 0 ? null : game(universe);
    }

    /**
     * A bare number: a place ID first, then a universe ID. Returns the game with
     * `rootPlaceId` set to the place to join, or null when it is neither.
     */
    public static Game resolveNumber(long number) throws IOException {
        Game g = gameOfPlace(number);
        if (g != null) {
            g.rootPlaceId = number;  // join the place asked for, which may be a subplace
            return g;
        }
        return game(number);
    }
}
