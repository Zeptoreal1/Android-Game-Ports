# Serves the real android_main backend (Java calls stubbed) over HTTP so the
# built UI can run in Chromium against live Roblox endpoints. No account: the
# few calls that need a signed-in user are answered by a clearly-labelled
# "guest preview" placeholder; everything else is real.
import sys, types, base64, os, json, tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
R=os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.getandroidapilevel = lambda: 35
class FakeBridge:
    key=base64.urlsafe_b64encode(os.urandom(32)).decode()
    fernetKey=staticmethod(lambda: FakeBridge.key)
    launchRoblox=staticmethod(lambda uri: (print("DEEPLINK", uri, flush=True), "ok:STUB")[1])
    openShareLink=staticmethod(lambda url: "ok")
    robloxClientInfo=staticmethod(lambda: json.dumps({"installed": False}))
    pinShortcut=staticmethod(lambda *a: True)
    openLogin=staticmethod(lambda url: None); loginCookies=staticmethod(lambda: None)
    isLoginOpen=staticmethod(lambda: False); closeLogin=staticmethod(lambda: None)
    evaluateJs=staticmethod(lambda s: None)
java=types.ModuleType("java"); java.jclass=lambda name: FakeBridge; sys.modules["java"]=java
sys.path[:0]=[R+"/android/app/src/main/python", R+"/backend"]
import android_main
android_main.init(tempfile.mkdtemp())
GUEST = os.environ.get("GUEST_PREVIEW") == "1"
ME = {"id": 0, "name": "guest_preview", "displayName": "Guest preview", "robux": 0, "image": ""}
fake = {
  "auth.get_last_account": {"id": 1, "name": "guest_preview", "displayName": "Guest preview"},
  "auth.switch_account": {"id": 1, "name": "guest_preview", "displayName": "Guest preview"},
  "auth.get_all_accounts": [],
  "user.get_authed_user": {**ME, "id": 1},
}
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_OPTIONS(self):
        self.send_response(204); self.cors(); self.end_headers()
    def cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "content-type")
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["content-length"])))
        path, args = body["path"], body["args"]
        if GUEST and path in fake:
            out = json.dumps({"ok": True, "value": fake[path]})
        else:
            out = android_main.call(path, json.dumps(args))
        print("CALL", path, json.loads(out)["ok"], flush=True)
        self.send_response(200); self.cors(); self.send_header("content-type", "application/json"); self.end_headers()
        self.wfile.write(out.encode())
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
