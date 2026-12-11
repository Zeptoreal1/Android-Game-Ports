package io.rolauncher.android;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

/**
 * Android counterpart of the desktop "Login" pywebview window: the official roblox.com
 * login (or sign-up) page. Credentials are typed into Roblox's own page; the launcher
 * never sees them. The backend polls RoBridge.loginCookies() until the .ROBLOSECURITY
 * session cookie appears, then closes this screen.
 */
public class LoginActivity extends Activity {
    static final String EXTRA_URL = "url";
    private static final int BG = 0xFF171717;
    private WebView web;
    private ProgressBar progress;
    private TextView title;
    private LinearLayout errorView;
    private TextView errorText;
    private String startUrl;

    private int dp(float v) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics());
    }

    private TextView pill(String text, int bg) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(Color.WHITE);
        b.setTextSize(14);
        GradientDrawable d = new GradientDrawable();
        d.setColor(bg);
        d.setCornerRadius(dp(100));
        b.setBackground(d);
        b.setPadding(dp(16), 0, dp(16), 0);
        b.setMinHeight(0);
        b.setMinimumHeight(dp(36));
        return b;
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        RoBridge.loginActivity = new java.lang.ref.WeakReference<>(this);
        startUrl = getIntent().getStringExtra(EXTRA_URL);
        if (startUrl == null) startUrl = "https://www.roblox.com/login";

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(BG);
        Insets.applySystemBarPadding(root);

        // Top bar: Cancel | title | Sign up / Log in switch
        LinearLayout bar = new LinearLayout(this);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setPadding(dp(10), dp(8), dp(10), dp(8));
        TextView cancel = pill("Cancel", 0x1AFFFFFF);
        cancel.setOnClickListener(v -> finish());
        title = new TextView(this);
        title.setTextColor(Color.WHITE);
        title.setTextSize(16);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setGravity(Gravity.CENTER);
        boolean signup = startUrl.contains("CreateAccount");
        title.setText(signup ? "Create a Roblox account" : "Log in with Roblox");
        TextView swap = pill(signup ? "Log in" : "Sign up", 0xCC3B82F6);
        swap.setOnClickListener(v -> {
            boolean toSignup = !String.valueOf(web.getUrl()).contains("CreateAccount");
            ((TextView) v).setText(toSignup ? "Log in" : "Sign up");
            title.setText(toSignup ? "Create a Roblox account" : "Log in with Roblox");
            web.loadUrl(toSignup ? "https://www.roblox.com/CreateAccount" : "https://www.roblox.com/login");
        });
        bar.addView(cancel, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(36)));
        bar.addView(title, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        bar.addView(swap, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(36)));
        root.addView(bar);

        TextView hint = new TextView(this);
        hint.setText("Already signed in to the Roblox app? Tap \"Quick Sign-in\" below, then enter the code in "
                + "Roblox → Settings → Quick Log In. Your password is typed into roblox.com only.");
        hint.setTextColor(0x99FFFFFF);
        hint.setTextSize(12);
        hint.setPadding(dp(14), 0, dp(14), dp(8));
        root.addView(hint);

        progress = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        progress.setMax(100);
        root.addView(progress, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(3)));

        FrameLayout content = new FrameLayout(this);
        web = new WebView(this);
        content.addView(web, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        errorView = new LinearLayout(this);
        errorView.setOrientation(LinearLayout.VERTICAL);
        errorView.setGravity(Gravity.CENTER);
        errorView.setBackgroundColor(BG);
        errorView.setPadding(dp(32), 0, dp(32), 0);
        errorText = new TextView(this);
        errorText.setTextColor(0xCCFFFFFF);
        errorText.setTextSize(15);
        errorText.setGravity(Gravity.CENTER);
        TextView retry = pill("Retry", 0xCC3B82F6);
        retry.setOnClickListener(v -> {
            errorView.setVisibility(View.GONE);
            web.reload();
        });
        errorView.addView(errorText);
        LinearLayout.LayoutParams rp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(40));
        rp.topMargin = dp(16);
        errorView.addView(retry, rp);
        errorView.setVisibility(View.GONE);
        content.addView(errorView, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        root.addView(content, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        setContentView(root);

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        // Present as mobile Chrome rather than an embedded WebView.
        s.setUserAgentString(s.getUserAgentString().replace("; wv)", ")"));
        CookieManager.getInstance().setAcceptCookie(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true);
        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onProgressChanged(WebView view, int p) {
                progress.setProgress(p);
                progress.setVisibility(p >= 100 ? View.INVISIBLE : View.VISIBLE);
            }
        });
        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                String scheme = request.getUrl().getScheme();
                // Keep the user on the web login; "open in app" banners would leave this screen.
                return scheme == null || !(scheme.equals("https") || scheme.equals("http"));
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                captureSession();
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (request.isForMainFrame()) {
                    errorText.setText("Couldn't reach roblox.com.\n" + error.getDescription()
                            + "\n\nCheck your internet connection.");
                    errorView.setVisibility(View.VISIBLE);
                }
            }
        });
        web.loadUrl(startUrl);
    }

    private void captureSession() {
        String c = CookieManager.getInstance().getCookie(RoBridge.ROBLOX_ORIGIN);
        if (c != null && c.contains(".ROBLOSECURITY=")) {
            RoBridge.loginCookie = c;
            title.setText("Signed in. Finishing…");
        }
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
