package dev.androidgameports.stud;

import android.content.Context;
import android.content.SharedPreferences;

/** Stud's settings that make sense on Android, under the names its stud.toml uses. */
public final class Settings {
    private final SharedPreferences p;

    private Settings(Context c) {
        p = c.getApplicationContext().getSharedPreferences("stud", Context.MODE_PRIVATE);
    }

    public static Settings of(Context c) {
        return new Settings(c);
    }

    /** "system", "en", "pt", "pt-BR", "ru" or "uk": the languages Stud is translated to. */
    public String language() { return p.getString("language", "system"); }
    public void setLanguage(String v) { p.edit().putString("language", v).apply(); }

    /** Open Roblox Player directly, without the welcome page. */
    public boolean playerDirectly() { return p.getBoolean("player_directly", false); }
    public void setPlayerDirectly(boolean v) { p.edit().putBoolean("player_directly", v).apply(); }

    /** Track games / Track servers (Stud's History tab). */
    public boolean historyGames() { return p.getBoolean("history_games", true); }
    public void setHistoryGames(boolean v) { p.edit().putBoolean("history_games", v).apply(); }
    public boolean historyServers() { return p.getBoolean("history_servers", true); }
    public void setHistoryServers(boolean v) { p.edit().putBoolean("history_servers", v).apply(); }

    /** Themes: accent, the grid backdrop and the corner radius in dp. */
    public int accent() { return p.getInt("theme_accent", Theme.DEFAULT_ACCENT); }
    public void setAccent(int v) { p.edit().putInt("theme_accent", v).apply(); }
    public boolean grid() { return p.getBoolean("theme_grid", true); }
    public void setGrid(boolean v) { p.edit().putBoolean("theme_grid", v).apply(); }
    public int radius() { return p.getInt("theme_radius", 0); }
    public void setRadius(int v) { p.edit().putInt("theme_radius", v).apply(); }

    public void clear() { p.edit().clear().apply(); }
}
