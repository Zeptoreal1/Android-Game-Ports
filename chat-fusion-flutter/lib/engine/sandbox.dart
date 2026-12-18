import 'dart:async';
import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

/// Script tools run here: a WebView that is never shown, loaded from a string with a
/// Content-Security-Policy of default-src 'none' (no fetch, XHR, WebSocket, images or frames).
/// fetch/XMLHttpRequest/WebSocket are also shadowed inside the tool's function. The only way out
/// is call(tool, args), which Dart answers through Builder's permission-checked `inner`.
/// A script that hangs (an endless loop) is ended by its timeout, which throws the WebView away.
class Sandbox {
  static final instance = Sandbox();

  WebViewController? _c;
  Completer<void>? _ready;
  var _n = 0;
  final _runs = <String, _SRun>{};
  final _syntax = <String, Completer<String?>>{};

  static const _html = r'''<!doctype html><html><head>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'">
</head><body><script>
"use strict";
const runs = new Map();
const post = (o) => SandboxHost.postMessage(JSON.stringify(o));
const make = (code) => new Function('args', 'call', 'log', 'sleep', 'fetch', 'XMLHttpRequest', 'WebSocket', 'EventSource', 'importScripts',
  '"use strict"; return (async () => {\n' + code + '\n})();');
window.__syntax = (id, code) => { try { make(code); post({ id, type: 'syntax', error: null }); } catch (e) { post({ id, type: 'syntax', error: String(e && e.message || e) }); } };
window.__run = (id, code, args) => {
  const pending = new Map(); let n = 0;
  runs.set(id, pending);
  const call = (tool, a) => new Promise((res) => { const k = ++n; pending.set(k, res); post({ id, type: 'call', k, tool: String(tool), args: a || {} }); });
  const log = (...a) => post({ id, type: 'log', text: a.map((x) => typeof x === 'string' ? x : JSON.stringify(x)).join(' ').slice(0, 800) });
  const sleep = (ms) => new Promise((r) => setTimeout(r, Math.min(10000, ms | 0)));
  let f;
  try { f = make(code); } catch (e) { post({ id, type: 'done', error: String(e && e.message || e) }); return; }
  Promise.resolve().then(() => f(args, call, log, sleep)).then(
    (out) => post({ id, type: 'done', out: out === undefined ? null : out }),
    (err) => post({ id, type: 'done', error: String(err && err.message || err) }));
};
window.__result = (id, k, value) => { const p = runs.get(id); if (!p) return; const f = p.get(k); p.delete(k); if (f) f(value); };
window.__end = (id) => runs.delete(id);
post({ type: 'ready' });
</script></body></html>''';

  Future<void> _ensure() async {
    if (_ready != null) return _ready!.future;
    final ready = _ready = Completer<void>();
    final c = WebViewController();
    _c = c;
    await c.setJavaScriptMode(JavaScriptMode.unrestricted);
    await c.setNavigationDelegate(NavigationDelegate(onNavigationRequest: (r) => r.url.startsWith('about:') || r.url.startsWith('data:') ? NavigationDecision.navigate : NavigationDecision.prevent));
    await c.addJavaScriptChannel('SandboxHost', onMessageReceived: (m) => _onMessage(m.message));
    await c.loadHtmlString(_html);
    return ready.future.timeout(const Duration(seconds: 10), onTimeout: () {
      _ready = null;
      throw Exception('The script sandbox did not start');
    });
  }

  void _reset() {
    _c = null;
    _ready = null;
  }

  void _onMessage(String raw) {
    final m = jsonDecode(raw) as Map<String, dynamic>;
    final id = '${m['id']}';
    switch (m['type']) {
      case 'ready':
        if (!(_ready?.isCompleted ?? true)) _ready!.complete();
      case 'syntax':
        _syntax.remove(id)?.complete(m['error'] as String?);
      case 'log':
        final r = _runs[id];
        if (r != null && r.logs.length < 50) r.logs.add('${m['text']}');
      case 'call':
        final r = _runs[id];
        if (r == null) return;
        if (++r.calls > 40) { r.end({'ok': false, 'error': 'More than 40 tool calls'}); return; }
        r.inner('${m['tool']}', Map<String, dynamic>.from(m['args'] as Map? ?? {})).then((v) {
          if (_runs[id] == r) _c?.runJavaScript('__result(${jsonEncode(id)},${m['k']},${jsonEncode(v)})');
        });
      case 'done':
        final r = _runs[id];
        if (r == null) return;
        if (m['error'] != null) {
          r.end({'ok': false, 'error': m['error']});
        } else {
          final text = jsonEncode(m['out']);
          r.end(text.length > 20000 ? {'ok': true, 'output': text.substring(0, 20000), 'truncated': true} : {'ok': true, 'output': m['out']});
        }
    }
  }

  /// null when the code compiles, else the error.
  Future<String?> syntax(String code) async {
    try {
      await _ensure();
    } catch (e) {
      return 'sandbox unavailable: $e';
    }
    final id = 's${++_n}';
    final c = _syntax[id] = Completer<String?>();
    await _c!.runJavaScript('__syntax(${jsonEncode(id)},${jsonEncode(code)})');
    return c.future.timeout(const Duration(seconds: 3), onTimeout: () => null);
  }

  Future<Map<String, dynamic>> run(String chatId, String code, Map<String, dynamic> args,
      Future<Map<String, dynamic>> Function(String tool, Map<String, dynamic> args) inner, List<String> logs, {int timeoutMs = 20000}) async {
    try {
      await _ensure();
    } catch (e) {
      return {'ok': false, 'error': 'Sandbox unavailable: $e'};
    }
    final id = 'r${++_n}';
    final r = _SRun(chatId, inner, logs);
    _runs[id] = r;
    final timer = Timer(Duration(milliseconds: timeoutMs.clamp(500, 60000)), () {
      // The script may be stuck in a loop: drop this WebView; the next run gets a fresh one.
      r.end({'ok': false, 'error': 'Timed out after $timeoutMs ms'});
      _reset();
    });
    await _c!.runJavaScript('__run(${jsonEncode(id)},${jsonEncode(code)},${jsonEncode(args)})');
    final out = await r.done.future;
    timer.cancel();
    _runs.remove(id);
    _c?.runJavaScript('__end(${jsonEncode(id)})');
    return out;
  }

  void stopFor(String chatId) {
    for (final r in _runs.values.where((r) => r.chat == chatId).toList()) {
      r.end({'ok': false, 'error': 'Stopped'});
    }
  }
}

class _SRun {
  _SRun(this.chat, this.inner, this.logs);
  final String chat;
  final Future<Map<String, dynamic>> Function(String, Map<String, dynamic>) inner;
  final List<String> logs;
  final done = Completer<Map<String, dynamic>>();
  var calls = 0;
  void end(Map<String, dynamic> v) { if (!done.isCompleted) done.complete(v); }
}
