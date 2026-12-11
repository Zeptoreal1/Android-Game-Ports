package dev.androidgameports.stud;

import static org.junit.Assert.*;

import org.junit.Test;

public class RobloxLinksTest {
    @Test public void bareNumberIsResolvedLater() {
        RobloxLinks.Launch l = RobloxLinks.parse(" 920587237 ");
        assertEquals(920587237L, l.number);
        assertNull(l.deepLink());
    }

    @Test public void gamePage() {
        RobloxLinks.Launch l = RobloxLinks.parse("https://www.roblox.com/games/920587237/Adopt-Me");
        assertEquals("roblox://placeId=920587237", l.deepLink());
    }

    @Test public void localisedGamePageInSharedText() {
        RobloxLinks.Launch l = RobloxLinks.parse("Play this! https://www.roblox.com/de/games/606849621/Jailbreak.");
        assertEquals("roblox://placeId=606849621", l.deepLink());
    }

    @Test public void privateServerInvite() {
        RobloxLinks.Launch l = RobloxLinks.parse(
                "https://www.roblox.com/games/920587237/Adopt-Me?privateServerLinkCode=1234567890abc");
        assertEquals("roblox://placeId=920587237&linkCode=1234567890abc", l.deepLink());
        assertEquals("roblox://placeId=920587237&linkCode=…", l.masked());
    }

    @Test public void specificServer() {
        RobloxLinks.Launch l = RobloxLinks.parse(
                "roblox://placeId=920587237&gameInstanceId=625f7c19-dec7-44bf-9cf9-d1cfe5d67071");
        assertEquals("625f7c19-dec7-44bf-9cf9-d1cfe5d67071", l.jobId);
        assertEquals("roblox://placeId=920587237&gameInstanceId=625f7c19-dec7-44bf-9cf9-d1cfe5d67071",
                l.deepLink());
    }

    @Test public void experiencesStartForm() {
        RobloxLinks.Launch l = RobloxLinks.parse("roblox://experiences/start?placeId=1818&accessCode=abc");
        assertEquals("roblox://placeId=1818&accessCode=abc", l.deepLink());
    }

    @Test public void gamesStartWebForm() {
        RobloxLinks.Launch l = RobloxLinks.parse("https://www.roblox.com/games/start?placeId=1818&launchData=x");
        assertEquals("roblox://placeId=1818", l.deepLink());
    }

    @Test public void followUser() {
        assertEquals("roblox://userId=1", RobloxLinks.parse("roblox://userId=1").deepLink());
    }

    @Test public void shareLinkGoesToTheRobloxAppUnchanged() {
        String link = "https://www.roblox.com/share?code=abc123&type=ExperienceInvite";
        RobloxLinks.Launch l = RobloxLinks.parse(link);
        assertNull(l.deepLink());
        assertEquals(link, l.passthrough);
        assertTrue(l.masked().contains("code=…"));
    }

    @Test public void nothingRobloxShaped() {
        assertNull(RobloxLinks.parse("https://example.com/games/123"));
        assertNull(RobloxLinks.parse("hello"));
        assertNull(RobloxLinks.parse(""));
        assertNull(RobloxLinks.parse("0"));
        assertNull(RobloxLinks.parse("https://roblox.com.evil.example/games/1"));
    }
}
