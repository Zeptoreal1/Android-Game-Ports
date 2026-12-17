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

    @Override
    protected void onDestroy() {
        if (current == this) current = null;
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
