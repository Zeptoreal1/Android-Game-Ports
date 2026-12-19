// Chat Fusion patch (not in upstream webview_flutter_android): a WebView whose renderer process
// died (crashed, or killed by Android for memory) must be handled, or Chromium ends the whole
// app. This handles it, stops using that WebView, and tells the app so it can open a new page.

package io.flutter.plugins.webviewflutter;

import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebView;

public final class RenderGone {
  public interface Listener { void gone(String url, boolean crashed); }

  /** Set by the app. Called on the main thread with the page's last URL. */
  public static volatile Listener listener;

  private RenderGone() {}

  static boolean handle(WebView view, RenderProcessGoneDetail detail) {
    String url = "";
    try { url = view.getUrl() == null ? "" : view.getUrl(); } catch (Exception ignored) {}
    Listener l = listener;
    if (l != null) {
      try { l.gone(url, detail != null && detail.didCrash()); } catch (Exception ignored) {}
    }
    // This WebView cannot render again: take it off screen. Flutter disposes it when the app
    // drops the page.
    try { view.setVisibility(android.view.View.GONE); } catch (Exception ignored) {}
    return true;
  }
}
