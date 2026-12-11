package io.rolauncher.android;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.util.Log;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;

import androidx.webkit.WebViewAssetLoader;
import androidx.webkit.WebViewCompat;
import androidx.webkit.WebViewFeature;

import com.chaquo.python.PyObject;
import com.chaquo.python.Python;
import com.chaquo.python.android.AndroidPlatform;

import org.json.JSONObject;

import java.util.Collections;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Hosts the original RoLauncher Solid UI in a WebView and serves it the same
 * `window.pywebview.api` object the desktop pywebview window provides, backed by
 * the original Python backend running in Chaquopy.
 */
public class MainActivity extends Activity {
    static final String ACTION_LAUNCH_SHORTCUT = "io.rolauncher.android.LAUNCH_SHORTCUT";
    static final String EXTRA_PLACE_ID = "place_id";
    static final String EXTRA_ACCOUNT_ID = "account_id";
    private static final String TAG = "RoLauncher";
    private static final String APP_URL = "https://appassets.androidplatform.net/assets/web/index.html";

    /** pywebview-compatible API: every property path is a callable that returns a Promise. */
    private static final String PYWEBVIEW_SHIM =
            "(function(){if(window.pywebview&&window.pywebview.platform==='android')return;" +
            "var seq=0,pending={};" +
            "window.__rlResolve=function(id,res){var p=pending[id];if(!p)return;delete pending[id];" +
            "if(res.ok)p.resolve(res.value===undefined?null:res.value);else p.reject(new Error(res.error));};" +
            "function call(path,args){return new Promise(function(resolve,reject){var id=++seq;" +
            "pending[id]={resolve:resolve,reject:reject};RoLauncherNative.call(id,path,JSON.stringify(args));});}" +
            "function proxy(path){return new Proxy(function(){},{" +
            "get:function(t,k){if(k==='then'||typeof k!=='string')return undefined;return proxy(path?path+'.'+k:k);}," +
            "apply:function(t,self,args){return call(path,args);}});}" +
            "window.pywebview={api:proxy(''),platform:'android'};" +
            "window.dispatchEvent(new Event('pywebviewready'));})();";

    private WebView web;
    private final ExecutorService pool = Executors.newCachedThreadPool();
    private volatile PyObject backend;

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        RoBridge.init(this);
        RoBridge.attach(this);
        if (!Python.isStarted()) Python.start(new AndroidPlatform(this));

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(0xFF171717);
        Insets.applySystemBarPadding(root);
        web = new WebView(this);
        web.setBackgroundColor(0xFF171717);
        root.addView(web, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        setContentView(root);

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(false);
        s.setMediaPlaybackRequiresUserGesture(true);
        web.setOverScrollMode(View.OVER_SCROLL_NEVER);
        web.addJavascriptInterface(new NativeApi(), "RoLauncherNative");

        WebViewAssetLoader loader = new WebViewAssetLoader.Builder()
                .addPathHandler("/assets/", new WebViewAssetLoader.AssetsPathHandler(this))
                .build();
        final String shim = BuildConfig.DEBUG && getIntent().getBooleanExtra("demo", false)
                ? readAsset("demo-api.js") : PYWEBVIEW_SHIM;
        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(web, shim,
                    Collections.singleton("https://appassets.androidplatform.net"));
        }
        web.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                return loader.shouldInterceptRequest(request.getUrl());
            }

            @Override
            public void onPageStarted(WebView view, String url, android.graphics.Bitmap favicon) {
                if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
                    view.evaluateJavascript(shim, null);
                }
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri u = request.getUrl();
                if ("appassets.androidplatform.net".equals(u.getHost())) return false;
                // Links such as "create an account" open in the browser, like target=_blank on desktop.
                try { startActivity(new Intent(Intent.ACTION_VIEW, u)); } catch (Exception ignored) {}
                return true;
            }
        });
        web.setWebChromeClient(new android.webkit.WebChromeClient() {
            @Override
            public boolean onCreateWindow(WebView view, boolean isDialog, boolean isUserGesture, android.os.Message resultMsg) {
                WebView.HitTestResult r = view.getHitTestResult();
                String url = r != null ? r.getExtra() : null;
                if (url != null) {
                    try { startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url))); } catch (Exception ignored) {}
                }
                return false;
            }
        });
        s.setSupportMultipleWindows(true);

        pool.execute(this::startBackend);
        if (BuildConfig.DEBUG && getIntent().getBooleanExtra("selftest", false)) {
            pool.execute(() -> {
                try {
                    Log.i(TAG, "RL-SELFTEST " + backend().callAttr("self_test").toString());
                } catch (Throwable t) {
                    Log.e(TAG, "RL-SELFTEST FAILED", t);
                }
            });
        }
        web.loadUrl(APP_URL);
        handleIntent(getIntent());
    }

    private synchronized PyObject backend() {
        if (backend == null) {
            PyObject mod = Python.getInstance().getModule("android_main");
            mod.callAttr("init", getFilesDir().getAbsolutePath());
            backend = mod;
        }
        return backend;
    }

    private void startBackend() {
        try {
            backend();
        } catch (Throwable t) {
            Log.e(TAG, "Python backend failed to start", t);
        }
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        handleIntent(intent);
    }

    private void handleIntent(Intent intent) {
        handleShortcut(intent);
        if (intent != null && Intent.ACTION_SEND.equals(intent.getAction())) {
            String text = intent.getStringExtra(Intent.EXTRA_TEXT);
            intent.setAction(Intent.ACTION_MAIN);
            if (text == null) return;
            java.util.regex.Matcher m = java.util.regex.Pattern
                    .compile("(https?://(www\\.)?roblox\\.com/\\S+|roblox://\\S+)").matcher(text);
            String link = m.find() ? m.group(1) : text.trim();
            // The UI picks this up when it is ready (frontend/utils/RobloxLink.ts).
            String js = "window.__rlPendingLink=" + JSONObject.quote(link)
                    + ";window.rolauncherOpenLink&&window.rolauncherOpenLink(window.__rlPendingLink);";
            evaluateJs(js);
        }
    }

    private void handleShortcut(Intent intent) {
        if (intent == null || !ACTION_LAUNCH_SHORTCUT.equals(intent.getAction())) return;
        long place = intent.getLongExtra(EXTRA_PLACE_ID, 0);
        long account = intent.getLongExtra(EXTRA_ACCOUNT_ID, 0);
        intent.setAction(Intent.ACTION_MAIN);
        if (place == 0) return;
        pool.execute(() -> {
            try {
                backend().callAttr("launch_shortcut", account, place);
            } catch (Throwable t) {
                Log.e(TAG, "Shortcut launch failed", t);
            }
        });
    }

    private String readAsset(String name) {
        try (java.io.InputStream in = getAssets().open(name)) {
            return new String(in.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
        } catch (java.io.IOException e) {
            Log.e(TAG, "Missing asset " + name, e);
            return PYWEBVIEW_SHIM;
        }
    }

    void evaluateJs(String script) {
        runOnUiThread(() -> { if (web != null) web.evaluateJavascript(script, null); });
    }

    @Override
    public void onBackPressed() {
        web.evaluateJavascript("(window.rolauncherBack ? window.rolauncherBack() : false)", handled -> {
            if (!"true".equals(handled)) moveTaskToBack(true);
        });
    }

    @Override
    protected void onDestroy() {
        if (web != null) {
            web.removeJavascriptInterface("RoLauncherNative");
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }

    final class NativeApi {
        @JavascriptInterface
        public void call(int id, String path, String argsJson) {
            pool.execute(() -> {
                String result;
                try {
                    result = backend().callAttr("call", path, argsJson).toString();
                } catch (Throwable t) {
                    Log.e(TAG, "Backend call failed: " + path, t);
                    result = "{\"ok\":false,\"error\":" + JSONObject.quote(String.valueOf(t)) + "}";
                }
                String js = "window.__rlResolve(" + id + "," + result + ")";
                evaluateJs(js);
            });
        }
    }
}
