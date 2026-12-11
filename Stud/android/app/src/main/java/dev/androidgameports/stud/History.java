package dev.androidgameports.stud;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * Places played through Stud, most recent first, in Stud's own history.json format
 * (ui/src/history.cpp): place, name, subplace, icon, lastJob, lastPlayed,
 * secondsPlayed and servers[job, location, joined, seconds].
 *
 * Desktop Stud learns the time played and each server's location from the
 * client's logs. The Android Roblox app keeps its logs to itself, so here a
 * session is the launch: secondsPlayed and seconds stay 0 and location "".
 */
public final class History {
    public static final class Server {
        public String job;
        public String location = "";
        public long joined;
        public long seconds;
    }

    public static final class Entry {
        public String place;
        public String name = "";
        public String subplace = "";
        public String icon = "";
        public String lastJob = "";
        public long lastPlayed;
        public long secondsPlayed;
        public final List<Server> servers = new ArrayList<>();
    }

    /** At most this many servers per place, like a history, not a log. */
    static final int MAX_SERVERS = 20;

    private final File file;

    public History(File file) {
        this.file = file;
    }

    public synchronized List<Entry> load() {
        List<Entry> out = new ArrayList<>();
        if (!file.exists()) return out;
        try {
            JSONArray array = new JSONArray(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8));
            for (int i = 0; i < array.length(); i++) {
                JSONObject o = array.getJSONObject(i);
                Entry e = new Entry();
                e.place = o.optString("place");
                e.name = o.optString("name");
                e.subplace = o.optString("subplace");
                e.icon = o.optString("icon");
                e.lastJob = o.optString("lastJob");
                e.lastPlayed = o.optLong("lastPlayed");
                e.secondsPlayed = o.optLong("secondsPlayed");
                JSONArray servers = o.optJSONArray("servers");
                for (int j = 0; servers != null && j < servers.length(); j++) {
                    JSONObject so = servers.getJSONObject(j);
                    Server s = new Server();
                    s.job = so.optString("job");
                    s.location = so.optString("location");
                    s.joined = so.optLong("joined");
                    s.seconds = so.optLong("seconds");
                    e.servers.add(s);
                }
                if (!e.place.isEmpty()) out.add(e);
            }
        } catch (IOException | JSONException e) {
            return out;
        }
        out.sort((a, b) -> Long.compare(b.lastPlayed, a.lastPlayed));
        return out;
    }

    /** Adds a launch of `place` at `when` (Unix seconds); its server too when `job` is set and `keepServer`. */
    public synchronized void record(String place, String name, String icon, String job, long when, boolean keepServer) {
        if (place == null || place.isEmpty()) return;
        List<Entry> entries = load();
        Entry e = null;
        for (Entry x : entries) if (x.place.equals(place)) e = x;
        if (e == null) {
            e = new Entry();
            e.place = place;
            entries.add(e);
        }
        if (name != null && !name.isEmpty()) e.name = name;
        if (icon != null && !icon.isEmpty()) e.icon = icon;
        e.lastPlayed = when;
        if (keepServer && job != null && !job.isEmpty()) {
            e.lastJob = job;
            e.servers.removeIf(s -> job.equals(s.job));
            Server s = new Server();
            s.job = job;
            s.joined = when;
            e.servers.add(0, s);
            while (e.servers.size() > MAX_SERVERS) e.servers.remove(e.servers.size() - 1);
        }
        save(entries);
    }

    public synchronized void remove(String place) {
        List<Entry> entries = load();
        entries.removeIf(e -> e.place.equals(place));
        save(entries);
    }

    public synchronized void clear() {
        //noinspection ResultOfMethodCallIgnored
        file.delete();
    }

    private void save(List<Entry> entries) {
        JSONArray array = new JSONArray();
        try {
            for (Entry e : entries) {
                JSONArray servers = new JSONArray();
                for (Server s : e.servers) {
                    servers.put(new JSONObject().put("job", s.job).put("location", s.location)
                            .put("joined", s.joined).put("seconds", s.seconds));
                }
                array.put(new JSONObject().put("servers", servers).put("place", e.place).put("name", e.name)
                        .put("subplace", e.subplace).put("icon", e.icon).put("lastJob", e.lastJob)
                        .put("lastPlayed", e.lastPlayed).put("secondsPlayed", e.secondsPlayed));
            }
        } catch (JSONException ex) {
            return;
        }
        File parent = file.getParentFile();
        if (parent != null) //noinspection ResultOfMethodCallIgnored
            parent.mkdirs();
        // Write then rename, like QSaveFile: a crash mid-write keeps the old history.
        File tmp = new File(file.getPath() + ".tmp");
        try (FileOutputStream out = new FileOutputStream(tmp)) {
            out.write(array.toString().getBytes(StandardCharsets.UTF_8));
            out.getFD().sync();
        } catch (IOException ex) {
            return;
        }
        //noinspection ResultOfMethodCallIgnored
        tmp.renameTo(file);
    }
}
