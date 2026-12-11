package dev.androidgameports.stud;

import static org.junit.Assert.*;
import static org.junit.Assume.assumeTrue;

import org.junit.Test;

/** Against the live Roblox API. Runs only with STUD_LIVE_TESTS=1. */
public class RobloxApiLiveTest {
    private static void live() {
        assumeTrue("set STUD_LIVE_TESTS=1", "1".equals(System.getenv("STUD_LIVE_TESTS")));
    }

    @Test public void placeId() throws Exception {
        live();
        RobloxApi.Game g = RobloxApi.resolveNumber(920587237L);  // Adopt Me's start place
        assertEquals(383310974L, g.universeId);
        assertEquals(920587237L, g.rootPlaceId);
        assertTrue(g.name, g.name.contains("Adopt Me"));
        assertTrue(g.icon, g.icon.startsWith("https://"));
        System.out.println("place 920587237 -> " + g.name + ", " + g.playing + " playing, icon " + g.icon);
    }

    @Test public void universeId() throws Exception {
        live();
        RobloxApi.Game g = RobloxApi.resolveNumber(383310974L);  // Adopt Me's universe
        assertEquals(920587237L, g.rootPlaceId);
    }

    @Test public void neither() throws Exception {
        live();
        assertNull(RobloxApi.resolveNumber(999999999999L));  // neither a place nor a universe
    }
}
