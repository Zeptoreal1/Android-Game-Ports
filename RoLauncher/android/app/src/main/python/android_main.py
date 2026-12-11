"""Entry point used by the Android host instead of backend/main.py.

Builds the same mapping objects as main.Api and dispatches calls coming from
the JavaScript `pywebview.api` shim. Windows-only parts of main.py (process
supervisor, MessageBox, updater, CLI shortcut mode) are not used on Android.
"""
import json
import os
import sys
import threading
import traceback


def _import_trio():
    """Python 3.13 on Android reports sys.platform == "android". trio 0.32
    picks its I/O backend at import time from sys.platform == "linux" checks,
    and with "android" it tries the kqueue names, so `import trio` fails (seen
    on an API 34 emulator). Android runs the Linux kernel, so epoll is the
    right backend: report "linux" only while trio is first imported.

    trio.socket also imports socket.if_indextoname / if_nametoindex
    unconditionally on CPython, and Android's Python 3.13 socket module lacks
    them. They only map IPv6 interface scope names, so stand-ins that raise
    OSError are added for any socket name trio asks for and Android lacks."""
    if sys.platform != "android" or "trio" in sys.modules:
        return
    import re
    import socket

    def missing(name):
        def unsupported(*_args):
            raise OSError("socket.%s is not available on Android" % name)
        unsupported.__name__ = name
        return unsupported

    sys.platform = "linux"
    try:
        for _ in range(8):
            try:
                import trio  # noqa: F401  (also imports trio.lowlevel, trio.socket)
                return
            except ImportError as e:
                m = re.match(r"cannot import name '(\w+)' from 'socket'", str(e))
                if not m or hasattr(socket, m.group(1)):
                    raise
                setattr(socket, m.group(1), missing(m.group(1)))
                print("RoLauncher: added Android stand-in for socket.%s" % m.group(1))
                for mod in [k for k in sys.modules if k == "trio" or k.startswith("trio.")]:
                    del sys.modules[mod]
        import trio  # noqa: F401
    finally:
        sys.platform = "android"


_import_trio()

_api = None
_lock = threading.Lock()


def _use_roblox_hosts_only():
    """Upstream defaults to the third-party roproxy.com mirror (Client's default
    base_url, its _url_generator_roproxy, and the temporary Client that checks a
    new login), and its cookie jar is not domain-scoped, so .ROBLOSECURITY would
    be sent there. On Android every URL generator is pointed at roblox.com."""
    from api.utilities import url as url_module
    if getattr(url_module.URLGenerator, "_rolauncher_android", False):
        return
    original_init = url_module.URLGenerator.__init__

    def init(self, base_url, *args, **kwargs):
        if str(base_url).endswith("roproxy.com"):
            base_url = "roblox.com"
        original_init(self, base_url, *args, **kwargs)

    url_module.URLGenerator.__init__ = init
    url_module.URLGenerator._rolauncher_android = True


class Api:
    def __init__(self):
        from mapping.database import initialize_database, get_last_account
        from mapping.games import Games
        from mapping.friends import Friends
        from mapping.user import User
        from mapping.auth import Auth
        from mapping.utility import Utility
        from mapping.realtime import Realtime
        import api

        _use_roblox_hosts_only()
        initialize_database()
        last = get_last_account()
        client = api.Client(last.get("cookie") if last else None)
        self.client = client
        self.auth = Auth(client)
        self.user = User(client)
        self.games = Games(client)
        self.friends = Friends(client)
        self.utility = Utility(client, lambda: self.auth)
        Realtime(client, lambda: self.user)


def init(data_dir):
    os.environ["ROLAUNCHER_DATA_DIR"] = str(data_dir)


def _get_api():
    global _api
    with _lock:
        if _api is None:
            _api = Api()
        return _api


def _resolve(path):
    target = _get_api()
    for part in path.split("."):
        if part.startswith("_"):
            raise AttributeError(f"{path} is not callable from JavaScript")
        target = getattr(target, part)
    if not callable(target):
        raise AttributeError(f"{path} is not callable")
    return target


def call(path, args_json):
    """Returns a JSON string: {"ok": true, "value": ...} or {"ok": false, "error": "..."}."""
    try:
        args = json.loads(args_json) if args_json else []
        value = _resolve(str(path))(*args)
        return json.dumps({"ok": True, "value": value}, default=str)
    except Exception as e:
        traceback.print_exc()
        return json.dumps({"ok": False, "error": f"{type(e).__name__}: {e}"})


def launch_shortcut(account_id, place_id):
    """Pinned home-screen shortcut: same as the desktop `--cli --mode Play`."""
    api = _get_api()
    return bool(api.utility.launch_roblox_with_id("Play", int(account_id), place_id=int(place_id)))


def self_test():
    """Debug-build check run by CI (launch extra `selftest`): no account needed."""
    import api  # noqa: F401  (httpx, trio, signalrcore, dateutil)
    import msgpack
    from mapping import database
    from mapping.utility import android_deep_link
    from cryptography.fernet import Fernet

    results = {}
    a = _get_api()
    results["api"] = type(a).__name__
    token = database.encrypt_data("selftest-value")
    results["fernet_keystore_roundtrip"] = database.decrypt_data(token) == "selftest-value"
    results["fernet_key_valid"] = bool(Fernet(database.generate_machine_fingerprint()))
    results["last_account"] = database.get_last_account()
    results["db_path"] = str(database.get_database_path())
    results["msgpack"] = msgpack.unpackb(msgpack.packb([1, "a"])) == [1, "a"]
    results["deep_link_job"] = android_deep_link(place_id=1818, job_id="abc-123")
    results["deep_link_follow"] = android_deep_link(follow_user_id=1)
    results["base_url"] = a.client._url_generator.base_url
    results["roproxy_generator"] = a.client._url_generator_roproxy.base_url
    import api as api_module
    results["temp_client_base_url"] = api_module.Client(enable_websocket=False)._url_generator.base_url
    return json.dumps(results)
