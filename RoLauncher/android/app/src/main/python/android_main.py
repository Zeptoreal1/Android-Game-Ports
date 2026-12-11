"""Entry point used by the Android host instead of backend/main.py.

Builds the same mapping objects as main.Api and dispatches calls coming from
the JavaScript `pywebview.api` shim. Windows-only parts of main.py (process
supervisor, MessageBox, updater, CLI shortcut mode) are not used on Android.
"""
import json
import os
import threading
import traceback

_api = None
_lock = threading.Lock()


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

        initialize_database()
        last = get_last_account()
        client = api.Client(last.get("cookie") if last else None)
        # Upstream defaults to the third-party roproxy.com mirror for most
        # endpoints, and its cookie jar is not domain-scoped, so the
        # .ROBLOSECURITY cookie would be sent there. The Android build talks
        # to roblox.com directly (same paths).
        client._url_generator.base_url = "roblox.com"
        client._url_generator_roproxy.base_url = "roblox.com"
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
    return json.dumps(results)
