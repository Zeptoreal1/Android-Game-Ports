package dev.androidgameports.stud;

import java.net.URI;
import java.net.URLDecoder;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * What a link, place ID or shared text asks for, and the Roblox app link that does it.
 *
 * Desktop Stud passes roblox: and roblox-player: links to the client unchanged
 * (ui/src/launch_uri.cpp). The Android Roblox app takes Roblox's documented deep
 * links instead (create.roblox.com/docs/production/promotion/deeplinking):
 * roblox://placeId=..[&gameInstanceId=..|&accessCode=..|&linkCode=..] and
 * roblox://userId=.. . Links this port doesn't understand go to the Roblox app as
 * they are.
 */
public final class RobloxLinks {
    private RobloxLinks() {}

    public static final class Launch {
        /** A bare number: a place ID or a universe ID, decided by asking Roblox. */
        public long number;
        public long placeId;
        public long userId;
        public String jobId;
        public String accessCode;
        public String linkCode;
        /** A roblox.com or roblox:// link handed to the Roblox app unchanged. */
        public String passthrough;

        public boolean isEmpty() {
            return number == 0 && placeId == 0 && userId == 0 && passthrough == null;
        }

        /** The deep link for the Roblox app, or null while `number` is unresolved or for a passthrough. */
        public String deepLink() {
            if (placeId > 0) {
                StringBuilder b = new StringBuilder("roblox://placeId=").append(placeId);
                if (jobId != null) b.append("&gameInstanceId=").append(enc(jobId));
                else if (accessCode != null) b.append("&accessCode=").append(enc(accessCode));
                else if (linkCode != null) b.append("&linkCode=").append(enc(linkCode));
                return b.toString();
            }
            if (userId > 0) return "roblox://userId=" + userId;
            return null;
        }

        /** For logs: the deep link with access and link codes hidden. */
        public String masked() {
            String link = deepLink() != null ? deepLink() : passthrough;
            if (link == null) return "(nothing)";
            return link.replaceAll("(?i)(accessCode|linkCode|privateServerLinkCode|code)=[^&]+", "$1=…");
        }
    }

    private static final Pattern URL = Pattern.compile("(?i)(roblox://\\S+|https?://\\S*roblox\\.com\\S*)");
    private static final Pattern DIGITS = Pattern.compile("\\d{1,20}");
    private static final Pattern GAME_PATH = Pattern.compile("(?i)^/(?:[a-z]{2}(?:-[a-z]{2})?/)?games/(\\d+)");

    /** Null when the text holds nothing Roblox-shaped. */
    public static Launch parse(String text) {
        if (text == null) return null;
        String t = text.trim();
        if (t.isEmpty()) return null;
        Launch l = new Launch();
        if (DIGITS.matcher(t).matches()) {
            l.number = Long.parseLong(t);
            return l.number > 0 ? l : null;
        }
        Matcher m = URL.matcher(t);
        if (!m.find()) return null;
        String link = m.group(1).replaceAll("[)\\].,!?'\"]+$", "");
        if (link.regionMatches(true, 0, "roblox://", 0, 9)) return parseDeepLink(link, l);
        return parseWeb(link, l);
    }

    private static Launch parseDeepLink(String link, Launch l) {
        String rest = link.substring("roblox://".length());
        // roblox://experiences/start?placeId=.. and roblox://placeId=.. both appear in the wild.
        int q = rest.indexOf('?');
        String query = rest.startsWith("experiences/start") && q >= 0 ? rest.substring(q + 1) : rest;
        Map<String, String> p = params(query);
        l.placeId = number(p.get("placeid"));
        l.userId = number(p.get("userid"));
        l.jobId = p.get("gameinstanceid");
        l.accessCode = p.get("accesscode");
        l.linkCode = p.get("linkcode");
        if (l.placeId == 0 && l.userId == 0) {
            l.passthrough = link;
        }
        return l;
    }

    private static Launch parseWeb(String link, Launch l) {
        URI uri;
        try {
            uri = URI.create(link.replace(" ", "%20"));
        } catch (IllegalArgumentException e) {
            return null;
        }
        String host = uri.getHost() == null ? "" : uri.getHost().toLowerCase();
        if (!(host.equals("roblox.com") || host.endsWith(".roblox.com"))) return null;
        String path = uri.getRawPath() == null ? "" : uri.getRawPath();
        Map<String, String> p = params(uri.getRawQuery());
        Matcher g = GAME_PATH.matcher(path);
        if (g.find()) {
            l.placeId = number(g.group(1));
        } else if (path.toLowerCase().startsWith("/games/start")) {
            l.placeId = number(p.get("placeid"));
        }
        if (l.placeId > 0) {
            l.linkCode = p.containsKey("privateserverlinkcode") ? p.get("privateserverlinkcode") : p.get("linkcode");
            l.jobId = p.get("gameinstanceid");
            l.accessCode = p.get("accesscode");
            return l;
        }
        // Share links (/share?code=..), profiles and the rest: the Roblox app opens them itself.
        l.passthrough = link;
        return l;
    }

    static Map<String, String> params(String query) {
        Map<String, String> out = new LinkedHashMap<>();
        if (query == null) return out;
        for (String part : query.split("&")) {
            int eq = part.indexOf('=');
            if (eq <= 0) continue;
            String value = URLDecoder.decode(part.substring(eq + 1), StandardCharsets.UTF_8);
            if (!value.isEmpty()) out.put(part.substring(0, eq).toLowerCase(), value);
        }
        return out;
    }

    private static long number(String s) {
        if (s == null || !DIGITS.matcher(s).matches()) return 0;
        return Long.parseLong(s);
    }

    private static String enc(String s) {
        return URLEncoder.encode(s, StandardCharsets.UTF_8);
    }
}
