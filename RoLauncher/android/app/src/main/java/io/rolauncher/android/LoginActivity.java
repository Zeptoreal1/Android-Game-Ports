package io.rolauncher.android;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.os.Bundle;
import android.webkit.CookieManager;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

/**
 * Android counterpart of the desktop "Login" pywebview window: shows the official
 * roblox.com login page. The backend polls RoBridge.loginCookies() until the
 * .ROBLOSECURITY cookie appears, then closes this screen.
 */
public class LoginActivity extends Activity {
    static final String EXTRA_URL = "url";
    private WebView web;

    @SuppressLint("SetJavaScriptEnabled")
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        RoBridge.loginActivity = new java.lang.ref.WeakReference<>(this);
        web = new WebView(this);
        Insets.applySystemBarPadding(web);
        setContentView(web);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        // Present as mobile Chrome rather than an embedded WebView.
        s.setUserAgentString(s.getUserAgentString().replace("; wv)", ")"));
        CookieManager.getInstance().setAcceptCookie(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true);
        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                String scheme = request.getUrl().getScheme();
                // Keep the user on the web login; do not hand off to the Roblox app.
                return scheme == null || !(scheme.equals("https") || scheme.equals("http"));
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                String c = CookieManager.getInstance().getCookie(RoBridge.ROBLOX_ORIGIN);
                if (c != null && c.contains(".ROBLOSECURITY=")) RoBridge.loginCookie = c;
            }
        });
        String url = getIntent().getStringExtra(EXTRA_URL);
        web.loadUrl(url != null ? url : "https://www.roblox.com/login");
    }

    @Override
    public void onBackPressed() {
        if (web != null && web.canGoBack()) web.goBack();
        else super.onBackPressed();
    }

    @Override
    protected void onDestroy() {
        if (isFinishing() && RoBridge.loginCookie == null
                && !String.valueOf(CookieManager.getInstance().getCookie(RoBridge.ROBLOX_ORIGIN)).contains(".ROBLOSECURITY=")) {
            RoBridge.loginOpen.set(false);
        }
        if (web != null) web.destroy();
        super.onDestroy();
    }
}
