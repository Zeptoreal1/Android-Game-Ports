package io.chatfusion.mobile;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Hosts the app UI (a local WebView) and up to MAX_PAGES ChatGPT Web pages, one per chat or
 * worker. ChatGPT pages get no JavaScript interface: the app drives them only through
 * evaluateJavascript and polling, so chatgpt.com scripts cannot call native code.
 *
 * Stability: a crashed or killed WebView renderer is handled (onRenderProcessGone) instead of
 * taking the whole app down, which is what Android does when nobody handles it.
 */
public class MainActivity extends Activity {
    static final int MAX_PAGES = 4;
    static final String CHATGPT_URL = "https://chatgpt.com/";
    private static final int FILE_CHOOSER = 41;
    static MainActivity current;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final Map<String, WebView> pages = new LinkedHashMap<>();
    private final Map<String, String> pageUrls = new LinkedHashMap<>();
    private FrameLayout root;
    private WebView ui;
    private FrameLayout pageHost;
    private LinearLayout pageBar;
    private TextView pageTitle;
    private String shownPage;
    private String pageScript;
    private String shimScript;
    private ValueCallback<Uri[]> pendingChooser;
    NativeBridge bridge;

    @SuppressLint("SetJavaScriptEnabled")
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        CrashLog.install(this);
        current = this;
        pageScript = readAsset("bridge/chatgpt-page.js");
        shimScript = readAsset("bridge/page-start.js");

        root = new FrameLayout(this);
        root.setBackgroundColor(Color.parseColor("#181818"));
        pageHost = new FrameLayout(this);
        root.addView(pageHost, match());
        bridge = new NativeBridge(this);
        createUi();

        pageBar = buildPageBar();
        root.addView(pageBar, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(56), Gravity.TOP));
        pageBar.setVisibility(View.GONE);
        setContentView(root);
        applyInsets();
        CookieManager.getInstance().setAcceptCookie(true);
        askNotificationsOnce();
        main.postDelayed(() -> handleLink(getIntent()), 1500); // the UI must be loaded first
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleLink(intent);
    }

    /**
     * chatfusion://tunnel?url=https://NAME.trycloudflare.com — sent by the cloudflared script
     * that the MCP sheet starts in Termux. Any app can send this link, so the UI only offers the
     * URL to the user and checks it reaches this phone (X-Chat-Fusion-Instance) before using it.
     */
    private void handleLink(Intent intent) {
        if (intent == null || intent.getData() == null) return;
        Uri d = intent.getData();
        if (!"chatfusion".equals(d.getScheme()) || !"tunnel".equals(d.getHost())) return;
        String url = d.getQueryParameter("url");
        intent.setData(null);
        if (url == null || !url.matches("https://[a-z0-9-]{3,80}\\.trycloudflare\\.com/?")) return;
        try { emit("tunnelUrl", new JSONObject().put("url", url.replaceAll("/$", "")).toString()); } catch (Exception ignored) { }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void createUi() {
        ui = new WebView(this);
        WebSettings s = ui.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(true);
        s.setAllowContentAccess(false);
        s.setTextZoom(100);
        ui.setBackgroundColor(Color.parseColor("#181818"));
        ui.addJavascriptInterface(bridge, "FusionNative");
        ui.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                Uri u = r.getUrl();
                if ("file".equals(u.getScheme())) return false;
                openExternal(u);
                return true;
            }

            @Override
            public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail d) {
                // Rebuild the app UI instead of letting Android kill the process.
                root.removeView(ui);
                ui.destroy();
                createUi();
                return true;
            }
        });
        root.addView(ui, 1, match());
        ui.loadUrl("file:///android_asset/app/index.html");
    }

    /** Android 15 draws apps under the status and navigation bars; keep content (and the
     *  keyboard) out of them. Older versions already lay out below the bars. */
    private void applyInsets() {
        if (Build.VERSION.SDK_INT < 35) return;
        root.setOnApplyWindowInsetsListener((v, in) -> {
            android.graphics.Insets bars = in.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            android.graphics.Insets ime = in.getInsets(WindowInsets.Type.ime());
            v.setPadding(bars.left, bars.top, bars.right, Math.max(bars.bottom, ime.bottom));
            return WindowInsets.CONSUMED;
        });
        root.requestApplyInsets();
    }

    // ---- sign-in watch: the session cookie is the signal, not the page's DOM ----------
    private boolean watchingSignIn;
    private long signInDeadline;

    static boolean hasSession() {
        String c = CookieManager.getInstance().getCookie("https://chatgpt.com");
        return c != null && c.matches("(?s).*(__Secure-next-auth|__Secure-authjs)\\.session-token[.0-9]*=[^;\\s].*");
    }

    void watchSignIn() {
        watchingSignIn = true;
        signInDeadline = System.currentTimeMillis() + 15 * 60_000L;
        main.removeCallbacks(signInTick);
        main.postDelayed(signInTick, 1500);
    }

    private final Runnable signInTick = new Runnable() {
        @Override public void run() {
            if (!watchingSignIn) return;
            WebView w = pages.get("setup");
            String url = w == null ? "" : String.valueOf(w.getUrl());
            if (hasSession() && !url.contains("/auth") && !url.contains("auth.openai.com")) {
                watchingSignIn = false;
                CookieManager.getInstance().flush();
                hidePage();
                emit("signedIn", "{}");
                return;
            }
            if (System.currentTimeMillis() < signInDeadline) main.postDelayed(this, 1000);
            else watchingSignIn = false;
        }
    };

    private void askNotificationsOnce() {
        if (Build.VERSION.SDK_INT < 33) return;
        if (checkSelfPermission("android.permission.POST_NOTIFICATIONS") == PackageManager.PERMISSION_GRANTED) return;
        if (getSharedPreferences("fusion", MODE_PRIVATE).getBoolean("askedNotify", false)) return;
        getSharedPreferences("fusion", MODE_PRIVATE).edit().putBoolean("askedNotify", true).apply();
        requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 7);
    }

    private LinearLayout buildPageBar() {
        LinearLayout bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setBackgroundColor(Color.parseColor("#20221f"));
        bar.setPadding(dp(6), 0, dp(12), 0);
        TextView back = new TextView(this);
        back.setText("‹  Back to app");
        back.setTextColor(Color.parseColor("#eceeeb"));
        back.setTextSize(15);
        back.setPadding(dp(12), dp(10), dp(12), dp(10));
        back.setOnClickListener(v -> hidePage());
        bar.addView(back);
        pageTitle = new TextView(this);
        pageTitle.setTextColor(Color.parseColor("#8f9488"));
        pageTitle.setTextSize(13);
        pageTitle.setSingleLine(true);
        bar.addView(pageTitle, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        return bar;
    }

    void openExternal(Uri u) {
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, u));
        } catch (ActivityNotFoundException ignored) { }
    }

    // ---- ChatGPT pages -------------------------------------------------------------

    @SuppressLint("SetJavaScriptEnabled")
    WebView page(String id, String startUrl) {
        WebView w = pages.get(id);
        if (w != null) return w;
        if (pages.size() >= MAX_PAGES) evictOldestPage(id);
        if (pages.size() >= MAX_PAGES) return null;
        w = new WebView(this);
        WebSettings s = w.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(true);
        s.setSupportMultipleWindows(false);
        s.setAllowFileAccess(false);
        s.setTextZoom(100);
        CookieManager.getInstance().setAcceptThirdPartyCookies(w, true);
        final String pid = id;
        w.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                String scheme = r.getUrl().getScheme();
                if ("https".equals(scheme) || "http".equals(scheme)) return false;
                openExternal(r.getUrl()); // intent:, mailto:, etc. never crash the page
                return true;
            }

            @Override
            public void onPageStarted(WebView v, String url, android.graphics.Bitmap icon) {
                v.evaluateJavascript(shimScript, null);
            }

            @Override
            public void onPageFinished(WebView v, String url) {
                v.evaluateJavascript(shimScript, null);
                v.evaluateJavascript(pageScript, null);
                if (url != null && url.startsWith("https://chatgpt.com/")) pageUrls.put(pid, url);
                emit("page", "{\"id\":" + JSONObject.quote(pid) + ",\"url\":" + JSONObject.quote(url) + "}");
            }

            @Override
            public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail d) {
                boolean crashed = d.didCrash();
                pages.remove(pid);
                pageHost.removeView(v);
                v.destroy();
                if (pid.equals(shownPage)) hidePage();
                emit("pageGone", "{\"id\":" + JSONObject.quote(pid) + ",\"crashed\":" + crashed + "}");
                return true;
            }
        });
        w.setWebChromeClient(new WebChromeClient() {
            // Lets ChatGPT's own voice mode use the microphone (chatgpt.com only).
            @Override
            public void onPermissionRequest(android.webkit.PermissionRequest r) {
                String host = r.getOrigin() == null ? "" : String.valueOf(r.getOrigin().getHost());
                if (!host.equals("chatgpt.com") && !host.endsWith(".chatgpt.com")) { r.deny(); return; }
                java.util.List<String> ok = new java.util.ArrayList<>();
                for (String res : r.getResources())
                    if (android.webkit.PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(res)) ok.add(res);
                if (ok.isEmpty()) { r.deny(); return; }
                if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                    pendingWebMic = r;
                    requestPermissions(new String[]{android.Manifest.permission.RECORD_AUDIO}, 9);
                    return;
                }
                r.grant(ok.toArray(new String[0]));
            }

            @Override
            public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> cb, FileChooserParams p) {
                if (pendingChooser != null) pendingChooser.onReceiveValue(null);
                pendingChooser = cb;
                try {
                    startActivityForResult(p.createIntent(), FILE_CHOOSER);
                } catch (Exception e) {
                    pendingChooser = null;
                    return false;
                }
                return true;
            }
        });
        pages.put(id, w);
        pageHost.addView(w, match());
        // Pages stay VISIBLE behind the app UI: a hidden WebView pauses rendering and focus,
        // and ChatGPT's editor then ignores typed text. The shown page is raised instead.
        if (shownPage != null && !id.equals(shownPage)) { WebView top = pages.get(shownPage); if (top != null) top.bringToFront(); }
        String url = startUrl;
        if (url == null || url.isEmpty()) url = pageUrls.containsKey(id) ? pageUrls.get(id) : CHATGPT_URL;
        w.loadUrl(url);
        return w;
    }

    /** Frees the least recently created page that is neither shown nor the one being opened. */
    private void evictOldestPage(String keep) {
        for (String k : pages.keySet()) {
            if (k.equals(keep) || k.equals(shownPage)) continue;
            closePage(k);
            emit("pageGone", "{\"id\":" + JSONObject.quote(k) + ",\"crashed\":false,\"evicted\":true}");
            return;
        }
    }

    void closePage(String id) {
        WebView w = pages.remove(id);
        if (w == null) return;
        if (id.equals(shownPage)) hidePage();
        pageHost.removeView(w);
        w.destroy();
    }

    void showPage(String id, String title) {
        WebView w = page(id, null);
        if (w == null) return;
        shownPage = id;
        for (WebView other : pages.values()) other.setVisibility(View.VISIBLE);
        w.bringToFront();
        pageTitle.setText(title == null ? "ChatGPT" : title);
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) pageHost.getLayoutParams();
        lp.topMargin = dp(56);
        pageHost.setLayoutParams(lp);
        ui.setVisibility(View.GONE);
        pageBar.setVisibility(View.VISIBLE);
    }

    void hidePage() {
        if (shownPage == null) return;
        String was = shownPage;
        shownPage = null;
        if ("setup".equals(was)) watchingSignIn = false;
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) pageHost.getLayoutParams();
        lp.topMargin = 0;
        pageHost.setLayoutParams(lp);
        pageBar.setVisibility(View.GONE);
        ui.setVisibility(View.VISIBLE);
        emit("pageHidden", "{\"id\":" + JSONObject.quote(was) + "}");
    }

    /** Runs one call of the page driver and hands its JSON result to the app UI. */
    void pageCall(String id, String js, String callbackId) {
        WebView w = page(id, null);
        if (w == null) {
            reply(callbackId, "{\"ok\":false,\"error\":\"Too many ChatGPT pages are open.\"}");
            return;
        }
        String wrapped = "(function(){try{if(!window.__fusion)return JSON.stringify({ok:false,loading:true,error:'page loading'});"
                + "return JSON.stringify(" + js + ");}catch(e){return JSON.stringify({ok:false,error:String(e)});}})()";
        w.evaluateJavascript(wrapped, value -> {
            String json = "{\"ok\":false,\"error\":\"no result\"}";
            try {
                if (value != null && !"null".equals(value)) json = new org.json.JSONTokener(value).nextValue().toString();
            } catch (Exception ignored) { }
            reply(callbackId, json);
        });
    }

    /** Hands saved images to the page driver, which attaches them to ChatGPT's composer. */
    void pageAttach(String id, String filesJson, String callbackId) {
        WebView w = page(id, null);
        if (w == null) { reply(callbackId, "{\"ok\":false,\"error\":\"page closed\"}"); return; }
        String js = "JSON.stringify(window.__fusion?__fusion.attach(" + filesJson + "):{ok:false,error:'page loading'})";
        w.evaluateJavascript(js, value -> {
            String json = "{\"ok\":false,\"error\":\"no result\"}";
            try { if (value != null && !"null".equals(value)) json = new org.json.JSONTokener(value).nextValue().toString(); }
            catch (Exception ignored) { }
            reply(callbackId, json);
        });
    }

    void loadPage(String id, String url) {
        WebView w = pages.get(id);
        if (w == null) page(id, url);
        else w.loadUrl(url);
    }

    void bringToFront() {
        Intent i = new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT | Intent.FLAG_ACTIVITY_NEW_TASK);
        startActivity(i);
    }

    // ---- UI callbacks --------------------------------------------------------------

    void reply(String callbackId, String json) {
        main.post(() -> { if (ui != null) ui.evaluateJavascript("window.Fusion&&Fusion.reply(" + JSONObject.quote(callbackId)
                + "," + JSONObject.quote(json) + ")", null); });
    }

    void emit(String type, String json) {
        main.post(() -> { if (ui != null) ui.evaluateJavascript("window.Fusion&&Fusion.event(" + JSONObject.quote(type)
                + "," + JSONObject.quote(json) + ")", null); });
    }

    void runOnMain(Runnable r) { main.post(r); }

    @Override
    public void onBackPressed() {
        if (shownPage != null) {
            WebView w = pages.get(shownPage);
            if (w != null && w.canGoBack()) w.goBack(); else hidePage();
            return;
        }
        ui.evaluateJavascript("window.Fusion?Fusion.back():false", v -> {
            if (!"true".equals(v)) moveTaskToBack(true); // keep running chats alive
        });
    }

    @Override
    protected void onActivityResult(int req, int res, Intent data) {
        if (req == PICK_FILES) {
            String cb = pendingPick; pendingPick = null;
            if (cb == null) return;
            java.util.List<Uri> uris = new java.util.ArrayList<>();
            if (res == RESULT_OK && data != null) {
                if (data.getClipData() != null) for (int i = 0; i < data.getClipData().getItemCount(); i++) uris.add(data.getClipData().getItemAt(i).getUri());
                else if (data.getData() != null) uris.add(data.getData());
            }
            new Thread(() -> reply(cb, copyPicked(uris))).start();
            return;
        }
        if (req == FILE_CHOOSER && pendingChooser != null) {
            pendingChooser.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(res, data));
            pendingChooser = null;
            return;
        }
        super.onActivityResult(req, res, data);
    }

    @Override
    protected void onResume() {
        super.onResume();
        emit("resume", "{}");
    }

    @Override
    protected void onPause() {
        super.onPause();
        CookieManager.getInstance().flush();
    }

    @Override
    public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        if (level >= TRIM_MEMORY_RUNNING_LOW) emit("lowMemory", "{\"level\":" + level + "}");
    }

    // ---- file picker: copies picked files into the app cache so they can go to ChatGPT ----
    static final int PICK_FILES = 13;
    private String pendingPick;

    void pickFiles(String cb) {
        runOnMain(() -> {
            if (pendingPick != null) reply(pendingPick, "{\"ok\":true,\"files\":[]}");
            pendingPick = cb;
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(Intent.CATEGORY_OPENABLE);
            i.setType("*/*");
            i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            try { startActivityForResult(i, PICK_FILES); }
            catch (ActivityNotFoundException e) { pendingPick = null; reply(cb, "{\"ok\":false,\"error\":\"No file picker on this phone\"}"); }
        });
    }

    private String copyPicked(java.util.List<Uri> uris) {
        try {
            java.io.File dir = new java.io.File(getCacheDir(), "attach");
            //noinspection ResultOfMethodCallIgnored
            dir.mkdirs();
            org.json.JSONArray out = new org.json.JSONArray();
            long ts = System.currentTimeMillis();
            int n = 0;
            for (Uri u : uris) {
                if (n >= 10) break;
                String name = "file", mime = getContentResolver().getType(u);
                long size = -1;
                try (android.database.Cursor c = getContentResolver().query(u, null, null, null, null)) {
                    if (c != null && c.moveToFirst()) {
                        int ni = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME), si = c.getColumnIndex(android.provider.OpenableColumns.SIZE);
                        if (ni >= 0) name = c.getString(ni);
                        if (si >= 0) size = c.getLong(si);
                    }
                }
                if (size > 25L * 1024 * 1024) { out.put(new JSONObject().put("ok", false).put("name", name).put("error", "larger than 25 MB")); continue; }
                String id = "file-" + ts + "-" + n++;
                java.io.File f = new java.io.File(dir, id + ".bin");
                try (InputStream in = getContentResolver().openInputStream(u); java.io.FileOutputStream o = new java.io.FileOutputStream(f)) {
                    byte[] buf = new byte[65536]; int r; long total = 0;
                    while ((r = in.read(buf)) > 0) { total += r; if (total > 25L * 1024 * 1024) throw new IOException("larger than 25 MB"); o.write(buf, 0, r); }
                }
                JSONObject meta = new JSONObject().put("id", id).put("name", name).put("type", mime == null ? "application/octet-stream" : mime).put("size", f.length());
                try (java.io.FileOutputStream o = new java.io.FileOutputStream(new java.io.File(dir, id + ".json"))) { o.write(meta.toString().getBytes(StandardCharsets.UTF_8)); }
                if (mime != null && mime.startsWith("image/")) {
                    android.graphics.BitmapFactory.Options op = new android.graphics.BitmapFactory.Options();
                    op.inSampleSize = 8;
                    android.graphics.Bitmap bm = android.graphics.BitmapFactory.decodeFile(f.getPath(), op);
                    if (bm != null) {
                        ByteArrayOutputStream tb = new ByteArrayOutputStream();
                        android.graphics.Bitmap t = android.graphics.Bitmap.createScaledBitmap(bm, 160, Math.max(1, Math.round(bm.getHeight() * 160f / bm.getWidth())), true);
                        t.compress(android.graphics.Bitmap.CompressFormat.JPEG, 70, tb);
                        meta.put("thumb", "data:image/jpeg;base64," + android.util.Base64.encodeToString(tb.toByteArray(), android.util.Base64.NO_WRAP));
                    }
                }
                out.put(meta.put("ok", true));
            }
            return new JSONObject().put("ok", true).put("files", out).toString();
        } catch (Exception e) {
            try { return new JSONObject().put("ok", false).put("error", String.valueOf(e.getMessage())).toString(); } catch (Exception x) { return "{\"ok\":false}"; }
        }
    }

    // ---- voice: speech-to-text for the composer, text-to-speech for replies ----------
    private android.webkit.PermissionRequest pendingWebMic;
    private Runnable afterMicGrant;
    private android.speech.tts.TextToSpeech tts;
    private boolean ttsReady;
    private android.speech.SpeechRecognizer recognizer;

    boolean ensureMic(Runnable then) {
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) return true;
        afterMicGrant = then;
        requestPermissions(new String[]{android.Manifest.permission.RECORD_AUDIO}, 8);
        return false;
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] res) {
        super.onRequestPermissionsResult(code, perms, res);
        boolean granted = res.length > 0 && res[0] == PackageManager.PERMISSION_GRANTED;
        if (code == 9 && pendingWebMic != null) {
            if (granted) pendingWebMic.grant(new String[]{android.webkit.PermissionRequest.RESOURCE_AUDIO_CAPTURE}); else pendingWebMic.deny();
            pendingWebMic = null;
        }
        if (code == 8) {
            Runnable r = afterMicGrant; afterMicGrant = null;
            if (granted && r != null) r.run();
            else if (!granted) emit("micDenied", "{}");
        }
        if (code == 14 && !granted) {
            // No dialog was shown (or it was refused): App info lists it under Additional permissions.
            try { startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + getPackageName()))); } catch (Exception ignored) { }
            emit("toast", "{\"text\":\"Allow \\\"Run commands in Termux environment\\\" under Permissions → Additional permissions\"}");
        }
        emit("permsChanged", "{}");
    }

    /** One utterance; the result goes to the app UI as callback {ok, text}. */
    void listen(String cb) {
        runOnMain(() -> {
            if (!ensureMic(() -> listen(cb))) return;
            if (!android.speech.SpeechRecognizer.isRecognitionAvailable(this)) { reply(cb, "{\"ok\":false,\"error\":\"No speech recognition on this phone\"}"); return; }
            if (recognizer != null) recognizer.destroy();
            recognizer = android.speech.SpeechRecognizer.createSpeechRecognizer(this);
            recognizer.setRecognitionListener(new android.speech.RecognitionListener() {
                boolean done;
                private void finish(String json) { if (done) return; done = true; reply(cb, json); }
                @Override public void onReadyForSpeech(Bundle b) { emit("listening", "{\"state\":\"ready\"}"); }
                @Override public void onBeginningOfSpeech() { }
                @Override public void onRmsChanged(float v) { }
                @Override public void onBufferReceived(byte[] b) { }
                @Override public void onEndOfSpeech() { emit("listening", "{\"state\":\"end\"}"); }
                @Override public void onError(int e) {
                    finish("{\"ok\":false,\"error\":\"" + (e == android.speech.SpeechRecognizer.ERROR_NO_MATCH || e == android.speech.SpeechRecognizer.ERROR_SPEECH_TIMEOUT ? "Didn't catch that" : "Mic error " + e) + "\",\"code\":" + e + "}");
                }
                @Override public void onResults(Bundle b) {
                    java.util.ArrayList<String> r = b.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION);
                    try { finish(new JSONObject().put("ok", true).put("text", r == null || r.isEmpty() ? "" : r.get(0)).toString()); } catch (Exception ignored) { }
                }
                @Override public void onPartialResults(Bundle b) {
                    java.util.ArrayList<String> r = b.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION);
                    if (r != null && !r.isEmpty()) emit("partialSpeech", "{\"text\":" + JSONObject.quote(r.get(0)) + "}");
                }
                @Override public void onEvent(int t, Bundle b) { }
            });
            Intent i = new Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
            i.putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
            i.putExtra(android.speech.RecognizerIntent.EXTRA_PARTIAL_RESULTS, true);
            recognizer.startListening(i);
        });
    }

    void stopListening() { runOnMain(() -> { if (recognizer != null) { recognizer.destroy(); recognizer = null; } }); }

    /** Speaks text; then runs onDone (on the main thread). */
    void speak(String text, Runnable onDone) {
        runOnMain(() -> {
            Runnable go = () -> {
                String id = "u" + System.nanoTime();
                tts.setOnUtteranceProgressListener(new android.speech.tts.UtteranceProgressListener() {
                    @Override public void onStart(String u) { }
                    @Override public void onDone(String u) { if (id.equals(u)) { emit("spoke", "{}"); if (onDone != null) runOnMain(onDone); } }
                    @Override public void onError(String u) { if (id.equals(u)) { emit("spoke", "{}"); if (onDone != null) runOnMain(onDone); } }
                });
                String t = text.length() > 3800 ? text.substring(0, 3800) : text;
                tts.speak(t, android.speech.tts.TextToSpeech.QUEUE_FLUSH, null, id);
            };
            if (tts != null && ttsReady) { go.run(); return; }
            tts = new android.speech.tts.TextToSpeech(this, st -> {
                ttsReady = st == android.speech.tts.TextToSpeech.SUCCESS;
                if (ttsReady) runOnMain(go); else if (onDone != null) runOnMain(onDone);
            });
        });
    }

    void stopSpeaking() { runOnMain(() -> { if (tts != null) tts.stop(); }); }

    @Override
    protected void onDestroy() {
        if (current == this) current = null;
        if (tts != null) tts.shutdown();
        if (recognizer != null) recognizer.destroy();
        super.onDestroy();
    }

    String readAsset(String path) {
        try (InputStream in = getAssets().open(path)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return out.toString(StandardCharsets.UTF_8.name());
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
    }

    private FrameLayout.LayoutParams match() {
        return new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    int dp(int v) { return Math.round(v * getResources().getDisplayMetrics().density); }
}
