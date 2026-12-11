"""Android stand-in for the parts of pywebview that RoLauncher's backend uses.

mapping/auth.py opens a login window and polls its cookies; mapping/realtime.py
calls evaluate_js on every open window. On Android the "window" is the app's
WebView (MainActivity) and the login window is LoginActivity.
"""
from http.cookies import CookieError, SimpleCookie

from java import jclass

_RoBridge = jclass("io.rolauncher.android.RoBridge")


class JavascriptException(Exception):
    pass


class LoginCancelled(Exception):
    pass


class Window:
    """The login window returned by create_window."""

    def __init__(self, title, url):
        self.title = title
        self.url = url
        _RoBridge.openLogin(url)

    def get_cookies(self):
        raw = _RoBridge.loginCookies()
        if raw is None:
            if not _RoBridge.isLoginOpen():
                raise LoginCancelled("Login window was closed")
            return []
        # One SimpleCookie per cookie, like pywebview. Roblox sets many cookies;
        # a name SimpleCookie refuses must not hide .ROBLOSECURITY.
        jars = []
        for part in str(raw).split(";"):
            name, sep, value = part.strip().partition("=")
            if not sep:
                continue
            jar = SimpleCookie()
            try:
                jar[name] = value
            except CookieError:
                continue
            jars.append(jar)
        return jars

    def destroy(self):
        _RoBridge.closeLogin()


class _MainWindow:
    def evaluate_js(self, script):
        _RoBridge.evaluateJs(script)

    def destroy(self):
        pass


windows = [_MainWindow()]


def create_window(title, url=None, **kwargs):
    return Window(title, url)
