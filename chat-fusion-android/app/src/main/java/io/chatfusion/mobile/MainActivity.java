package io.chatfusion.mobile;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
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
 * Hosts the merged app UI (a local WebView) and up to five ChatGPT Web pages, one per
 * worker. The ChatGPT pages get no JavaScript interface: the app drives them only through
 * evaluateJavascript and polling, so chatgpt.com scripts cannot call native code.
 */
public class MainActivity extends Activity {
    static final int MAX_PAGES = 5; // Same parallel-tab cap as the desktop launcher.
    static final String CHATGPT_URL = "https://chatgpt.com/";
    private static final int FILE_CHOOSER = 41;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final Map<String, WebView> pages = new LinkedHashMap<>();
    private WebView ui;
    private FrameLayout pageHost;
    private LinearLayout pageOverlay;
    private TextView pageTitle;
    private String shownPage;
    private String pageScript;
    private ValueCallback<Uri[]> pendingChooser;
    NativeBridge bridge;

    @SuppressLint("SetJavaScriptEnabled")
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        pageScript = readAsset("bridge/chatgpt-page.js");

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.parseColor("#0f1115"));

        // Hidden host keeps worker pages alive and laid out while the app UI is in front.
        pageHost = new FrameLayout(this);
        root.addView(pageHost, match());

        ui = new WebView(this);
        WebSettings s = ui.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(true);
        s.setAllowContentAccess(false);
        ui.setBackgroundColor(Color.parseColor("#0f1115"));
        bridge = new NativeBridge(this);
        ui.addJavascriptInterface(bridge, "FusionNative");
        ui.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                Uri u = r.getUrl();
                if ("file".equals(u.getScheme())) return false;
                startActivity(new Intent(Intent.ACTION_VIEW, u));
                return true;
            }
        });
        root.addView(ui, match());

        pageOverlay = buildOverlayBar();
        root.addView(pageOverlay, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(52), Gravity.TOP));
        pageOverlay.setVisibility(View.GONE);

        setContentView(root);
        CookieManager.getInstance().setAcceptCookie(true);
        ui.loadUrl("file:///android_asset/app/index.html");
    }

    private LinearLayout buildOverlayBar() {
        LinearLayout bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setBackgroundColor(Color.parseColor("#171a21"));
        bar.setPadding(dp(8), 0, dp(8), 0);
        Button back = new Button(this);
        back.setText("← Back to app");
        back.setAllCaps(false);
        back.setOnClickListener(v -> hidePage());
        bar.addView(back);
        pageTitle = new TextView(this);
        pageTitle.setTextColor(Color.parseColor("#c9d1d9"));
        pageTitle.setPadding(dp(12), 0, 0, 0);
        bar.addView(pageTitle);
        return bar;
    }

    // ---- ChatGPT pages -------------------------------------------------------------

    @SuppressLint("SetJavaScriptEnabled")
    WebView page(String id, String startUrl) {
        WebView w = pages.get(id);
        if (w != null) return w;
        if (pages.size() >= MAX_PAGES) return null;
        w = new WebView(this);
        WebSettings s = w.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(true);
        s.setSupportMultipleWindows(false);
        s.setAllowFileAccess(false);
        CookieManager.getInstance().setAcceptThirdPartyCookies(w, true);
        final String pid = id;
        w.setWebViewClient(new WebViewClient() {
            @Override
            public void onPageFinished(WebView v, String url) {
                v.evaluateJavascript(pageScript, null);
                emit("page", "{\"id\":" + JSONObject.quote(pid) + ",\"url\":" + JSONObject.quote(url) + "}");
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
        w.loadUrl(startUrl == null || startUrl.isEmpty() ? CHATGPT_URL : startUrl);
        return w;
    }

    void closePage(String id) {
        WebView w = pages.remove(id);
        if (w == null) return;
        if (id.equals(shownPage)) hidePage();
        pageHost.removeView(w);
        w.destroy();
    }

    int pageCount() { return pages.size(); }

    void showPage(String id, String title) {
        WebView w = page(id, null);
        if (w == null) return;
        shownPage = id;
        for (WebView other : pages.values()) other.setVisibility(other == w ? View.VISIBLE : View.INVISIBLE);
        pageTitle.setText(title == null ? "ChatGPT" : title);
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) pageHost.getLayoutParams();
        lp.topMargin = dp(52);
        pageHost.setLayoutParams(lp);
        ui.setVisibility(View.GONE);
        pageOverlay.setVisibility(View.VISIBLE);
    }

    void hidePage() {
        shownPage = null;
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) pageHost.getLayoutParams();
        lp.topMargin = 0;
        pageHost.setLayoutParams(lp);
        pageOverlay.setVisibility(View.GONE);
        ui.setVisibility(View.VISIBLE);
        emit("pageHidden", "{}");
    }

    /** Runs one call of the page driver and hands its JSON result to the app UI. */
    void pageCall(String id, String js, String callbackId) {
        WebView w = page(id, null);
        if (w == null) {
            reply(callbackId, "{\"ok\":false,\"error\":\"Up to " + MAX_PAGES + " ChatGPT pages can run at once.\"}");
            return;
        }
        String wrapped = "(function(){try{if(!window.__fusion){" + pageScript + "}"
                + "return JSON.stringify(" + js + ");}catch(e){return JSON.stringify({ok:false,error:String(e)});}})()";
        w.evaluateJavascript(wrapped, value -> {
            String json = "{\"ok\":false,\"error\":\"no result\"}";
            try {
                if (value != null && !"null".equals(value)) json = new org.json.JSONTokener(value).nextValue().toString();
            } catch (Exception ignored) { }
            reply(callbackId, json);
        });
    }

    void loadPage(String id, String url) {
        WebView w = page(id, url);
        if (w != null) w.loadUrl(url);
    }

    // ---- UI callbacks --------------------------------------------------------------

    void reply(String callbackId, String json) {
        main.post(() -> ui.evaluateJavascript("window.Fusion&&Fusion.reply(" + JSONObject.quote(callbackId)
                + "," + JSONObject.quote(json) + ")", null));
    }

    void emit(String type, String json) {
        main.post(() -> ui.evaluateJavascript("window.Fusion&&Fusion.event(" + JSONObject.quote(type)
                + "," + JSONObject.quote(json) + ")", null));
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
            if (!"true".equals(v)) MainActivity.super.onBackPressed();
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
        if (Build.VERSION.SDK_INT >= 33) requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 7);
    }

    @Override
    protected void onPause() {
        super.onPause();
        CookieManager.getInstance().flush();
    }

    private String readAsset(String path) {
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
