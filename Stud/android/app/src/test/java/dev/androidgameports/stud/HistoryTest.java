package dev.androidgameports.stud;

import static org.junit.Assert.*;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.List;

public class HistoryTest {
    @Rule public TemporaryFolder dir = new TemporaryFolder();

    @Test public void recordsInStudsFormatMostRecentFirst() throws Exception {
        File f = new File(dir.getRoot(), "history.json");
        History h = new History(f);
        h.record("920587237", "Adopt Me!", "https://tr.rbxcdn.com/x", null, 100, true);
        h.record("606849621", "Jailbreak", "", "job-a", 200, true);
        h.record("606849621", "", "", "job-b", 300, true);
        List<History.Entry> list = h.load();
        assertEquals("606849621", list.get(0).place);
        assertEquals("Jailbreak", list.get(0).name);  // an empty name keeps the known one
        assertEquals("job-b", list.get(0).lastJob);
        assertEquals(2, list.get(0).servers.size());
        assertEquals("job-b", list.get(0).servers.get(0).job);

        // The keys desktop Stud reads.
        JSONObject o = new JSONArray(new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8))
                .getJSONObject(0);
        for (String key : new String[] {"place", "name", "subplace", "icon", "lastJob", "lastPlayed",
                "secondsPlayed", "servers"}) {
            assertTrue(key, o.has(key));
        }
    }

    @Test public void serversAreOptionalAndCapped() {
        History h = new History(new File(dir.getRoot(), "h.json"));
        h.record("1", "A", "", "job", 1, false);
        assertTrue(h.load().get(0).servers.isEmpty());
        for (int i = 0; i < History.MAX_SERVERS + 5; i++) h.record("1", "A", "", "job" + i, 10 + i, true);
        assertEquals(History.MAX_SERVERS, h.load().get(0).servers.size());
    }

    @Test public void removeAndClear() {
        History h = new History(new File(dir.getRoot(), "h.json"));
        h.record("1", "A", "", null, 1, true);
        h.record("2", "B", "", null, 2, true);
        h.remove("1");
        assertEquals(1, h.load().size());
        h.clear();
        assertTrue(h.load().isEmpty());
    }
}
