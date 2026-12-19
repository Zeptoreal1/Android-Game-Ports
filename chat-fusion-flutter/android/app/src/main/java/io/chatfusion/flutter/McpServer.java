package io.chatfusion.flutter;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Collections;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/**
 * A small MCP server (Streamable HTTP transport, JSON responses) on the phone's local network.
 * POST /mcp takes JSON-RPC: initialize, ping, tools/list, tools/call. Every request needs
 * the pairing token, either as "Authorization: Bearer <token>" or in the path as /mcp/<token>
 * (for clients such as ChatGPT connectors that cannot send custom headers). Tool calls are
 * handed to the app UI, which runs them through the same executor and permission settings as
 * ChatGPT's tool calls (approvals included), and the result comes back here.
 * The server itself speaks plain HTTP; for public HTTPS the user runs a tunnel (cloudflared in
 * Termux) that forwards to it. Every response carries X-Chat-Fusion-Instance so the app can
 * check that a tunnel URL really reaches this phone.
 */
final class McpServer {
    private static volatile McpServer instance;
    private final MainActivity act;
    private final int port;
    private final String token;
    private final ExecutorService pool = Executors.newCachedThreadPool();
    private final Map<String, String[]> waiting = new ConcurrentHashMap<>();
    private final Map<String, CountDownLatch> latches = new ConcurrentHashMap<>();
    private volatile String toolsJson = "[]";
    private ServerSocket server;
    private long calls;
    private final String instanceId = newToken().substring(0, 16);
    private long failWindow;
    private int fails;

    private McpServer(MainActivity act, int port, String token) { this.act = act; this.port = port; this.token = token; }

    static boolean running() { return instance != null; }
    static McpServer get() { return instance; }

    static synchronized String start(MainActivity act, int port, String token, String tools) {
        stop();
        McpServer s = new McpServer(act, port, token);
        s.toolsJson = tools == null ? "[]" : tools;
        try {
            s.server = new ServerSocket(port, 16, InetAddress.getByName("0.0.0.0"));
        } catch (IOException e) {
            return "{\"ok\":false,\"error\":" + JSONObject.quote("Port " + port + ": " + e.getMessage()) + "}";
        }
        instance = s;
        s.pool.execute(s::acceptLoop);
        return s.status();
    }

    static synchronized void stop() {
        McpServer s = instance;
        instance = null;
        if (s == null) return;
        try { s.server.close(); } catch (IOException ignored) { }
        for (CountDownLatch l : s.latches.values()) l.countDown();
        s.pool.shutdownNow();
    }

    static String newToken() {
        byte[] b = new byte[18];
        new SecureRandom().nextBytes(b);
        StringBuilder sb = new StringBuilder();
        for (byte x : b) sb.append(String.format(Locale.ROOT, "%02x", x));
        return sb.toString();
    }

    void setTools(String json) { toolsJson = json; }

    String status() {
        try {
            JSONArray urls = new JSONArray();
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress a : Collections.list(ni.getInetAddresses()))
                    if (a instanceof Inet4Address) urls.put("http://" + a.getHostAddress() + ":" + port + "/mcp");
            }
            urls.put("http://127.0.0.1:" + port + "/mcp");
            return new JSONObject().put("ok", true).put("running", true).put("port", port).put("urls", urls).put("calls", calls).toString();
        } catch (Exception e) { return "{\"ok\":true,\"running\":true,\"port\":" + port + "}"; }
    }

    /** The app UI finished a tools/call. */
    void finish(String id, String resultJson) {
        String[] slot = waiting.get(id);
        CountDownLatch l = latches.get(id);
        if (slot != null) slot[0] = resultJson;
        if (l != null) l.countDown();
    }

    private void acceptLoop() {
        while (instance == this) {
            try {
                Socket s = server.accept();
                s.setSoTimeout(20000);
                pool.execute(() -> handle(s));
            } catch (IOException e) { if (instance != this) return; }
        }
    }

    private void handle(Socket s) {
        try (Socket sock = s; InputStream raw = new BufferedInputStream(sock.getInputStream()); OutputStream out = sock.getOutputStream()) {
            String line = readLine(raw);
            if (line == null) return;
            String[] req = line.split(" ");
            int length = 0;
            String auth = "", origin = null;
            for (String h; (h = readLine(raw)) != null && !h.isEmpty(); ) {
                int c = h.indexOf(':');
                if (c < 0) continue;
                String k = h.substring(0, c).trim().toLowerCase(Locale.ROOT), v = h.substring(c + 1).trim();
                if (k.equals("content-length")) length = Integer.parseInt(v);
                else if (k.equals("authorization")) auth = v;
                else if (k.equals("origin")) origin = v;
            }
            String method = req.length > 0 ? req[0] : "", path = req.length > 1 ? req[1] : "";
            int q = path.indexOf('?');
            if (q >= 0) path = path.substring(0, q);
            if (!path.equals("/mcp") && !path.startsWith("/mcp/")) { send(out, 404, "{\"error\":\"use POST /mcp\"}"); return; }
            String pathToken = path.startsWith("/mcp/") ? path.substring(5) : "";
            boolean authed = constantTimeEquals(auth, "Bearer " + token) || (!pathToken.isEmpty() && constantTimeEquals(pathToken, token));
            if (!authed) {
                if (throttled()) { send(out, 429, "{\"error\":\"too many wrong tokens, wait a minute\"}"); return; }
                send(out, 401, "{\"error\":\"missing or wrong pairing token\"}");
                return;
            }
            // Browser pages could only get here with the token, so a valid token is what protects
            // against DNS rebinding; Origin is no longer refused (ChatGPT's connector may send one).
            if (method.equals("GET")) { send(out, 405, "{\"error\":\"this server answers POST only (no SSE stream)\"}"); return; }
            if (method.equals("DELETE")) { send(out, 200, "{}"); return; }
            if (!method.equals("POST")) { send(out, 405, "{\"error\":\"method not allowed\"}"); return; }
            if (length <= 0 || length > 4 * 1024 * 1024) { send(out, 400, "{\"error\":\"bad body\"}"); return; }
            byte[] body = new byte[length];
            for (int got = 0; got < length; ) { int n = raw.read(body, got, length - got); if (n < 0) throw new IOException("eof"); got += n; }
            String text = new String(body, StandardCharsets.UTF_8).trim();
            if (text.startsWith("[")) {
                JSONArray in = new JSONArray(text), res = new JSONArray();
                for (int i = 0; i < in.length(); i++) { JSONObject r = rpc(in.getJSONObject(i)); if (r != null) res.put(r); }
                if (res.length() == 0) send(out, 202, ""); else send(out, 200, res.toString());
            } else {
                JSONObject r = rpc(new JSONObject(text));
                if (r == null) send(out, 202, ""); else send(out, 200, r.toString());
            }
        } catch (Exception ignored) { }
    }

    private JSONObject rpc(JSONObject m) throws Exception {
        if (!m.has("id")) {
            // notifications/cancelled: the client gave up on a call; tell the app so it stops that tool.
            if ("notifications/cancelled".equals(m.optString("method")) && m.optJSONObject("params") != null) {
                String key = byRequest.remove(String.valueOf(m.getJSONObject("params").opt("requestId")));
                if (key != null) act.emit("mcpCancel", new JSONObject().put("id", key).toString());
            }
            return null;
        }
        Object id = m.get("id");
        String method = m.optString("method");
        JSONObject res = new JSONObject().put("jsonrpc", "2.0").put("id", id);
        switch (method) {
            case "initialize":
                return res.put("result", new JSONObject()
                        .put("protocolVersion", negotiate(m.optJSONObject("params") != null ? m.getJSONObject("params").optString("protocolVersion", "") : ""))
                        .put("capabilities", new JSONObject().put("tools", new JSONObject().put("listChanged", false)))
                        .put("serverInfo", new JSONObject().put("name", "chat-fusion-phone").put("version", "4.1"))
                        .put("instructions", "Tools that see and control this Android phone and its Chat Fusion workspace. Coordinates are in view space (720 px wide). Every call follows the permissions set in the app."));
            case "ping": return res.put("result", new JSONObject());
            case "tools/list": return res.put("result", new JSONObject().put("tools", new JSONArray(toolsJson)));
            case "tools/call": {
                JSONObject p = m.optJSONObject("params");
                if (p == null) return res.put("error", new JSONObject().put("code", -32602).put("message", "params required"));
                String key = "mcp" + System.nanoTime();
                waiting.put(key, new String[1]);
                CountDownLatch l = new CountDownLatch(1);
                latches.put(key, l);
                calls++;
                byRequest.put(String.valueOf(id), key);
                act.emit("mcpCall", new JSONObject().put("id", key).put("name", p.optString("name")).put("args", p.optJSONObject("arguments") == null ? new JSONObject() : p.getJSONObject("arguments")).toString());
                // Up to 10 minutes: a call may wait for the phone's owner to approve it.
                boolean done = l.await(600, TimeUnit.SECONDS);
                byRequest.remove(String.valueOf(id));
                String r = waiting.remove(key)[0];
                latches.remove(key);
                if (!done || r == null) return res.put("result", new JSONObject().put("isError", true)
                        .put("content", new JSONArray().put(new JSONObject().put("type", "text").put("text", "Timed out waiting for the app (is Chat Fusion open?)"))));
                return res.put("result", new JSONObject(r));
            }
            default: return res.put("error", new JSONObject().put("code", -32601).put("message", "Method not found: " + method));
        }
    }

    private synchronized boolean throttled() {
        long now = System.currentTimeMillis();
        if (now - failWindow > 60000) { failWindow = now; fails = 0; }
        return ++fails > 20;
    }

    String instance() { return instanceId; }

    private final java.util.Map<String, String> byRequest = new java.util.concurrent.ConcurrentHashMap<>();

    /** MCP version negotiation: echo a version this server speaks, else offer the newest. */
    static String negotiate(String asked) {
        for (String v : new String[]{"2025-06-18", "2025-03-26", "2024-11-05"}) if (v.equals(asked)) return v;
        return "2025-06-18";
    }

    private static boolean constantTimeEquals(String a, String b) {
        try { return MessageDigest.isEqual(a.getBytes(StandardCharsets.UTF_8), b.getBytes(StandardCharsets.UTF_8)); }
        catch (Exception e) { return false; }
    }

    private static String readLine(InputStream in) throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        int c;
        while ((c = in.read()) >= 0) {
            if (c == '\n') break;
            if (c != '\r') b.write(c);
            if (b.size() > 16384) throw new IOException("header too long");
        }
        if (c < 0 && b.size() == 0) return null;
        return b.toString("UTF-8");
    }

    private void send(OutputStream out, int code, String body) throws IOException {
        byte[] b = body.getBytes(StandardCharsets.UTF_8);
        String head = "HTTP/1.1 " + code + " " + (code == 200 ? "OK" : code == 202 ? "Accepted" : "Error") + "\r\n"
                + "Content-Type: application/json\r\nContent-Length: " + b.length + "\r\nX-Chat-Fusion-Instance: " + instanceId
                + "\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";
        out.write(head.getBytes(StandardCharsets.UTF_8));
        out.write(b);
        out.flush();
    }
}
