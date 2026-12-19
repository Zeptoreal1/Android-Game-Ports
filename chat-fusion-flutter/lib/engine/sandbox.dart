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
  final _syntax = <String, Completer<SyntaxResult>>{};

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

  /// One bounded start: every failure (a setup call that throws, or no "ready" within 10 s)
  /// completes the shared future with the error and clears it, so later calls start afresh
  /// instead of waiting forever on a sandbox that never came up.
  Future<void> _ensure() {
    final have = _ready;
    if (have != null) return have.future;
    final ready = _ready = Completer<void>();
    () async {
      try {
        final c = WebViewController();
        _c = c;
        await c.setJavaScriptMode(JavaScriptMode.unrestricted);
        await c.setNavigationDelegate(NavigationDelegate(onNavigationRequest: (r) => r.url.startsWith('about:') || r.url.startsWith('data:') ? NavigationDecision.navigate : NavigationDecision.prevent));
        await c.addJavaScriptChannel('SandboxHost', onMessageReceived: (m) => _onMessage(m.message));
        await c.loadHtmlString(_html);
      } catch (e) {
        _fail(ready, e);
      }
    }();
    Timer(const Duration(seconds: 10), () => _fail(ready, 'The script sandbox did not start within 10 s'));
    return ready.future;
  }

  void _fail(Completer<void> ready, Object e) {
    if (ready.isCompleted) return;
    if (identical(_ready, ready)) _reset();
    ready.completeError(Exception('$e'));
  }

  void _reset() {
    _c = null;
    _ready = null;
    // Pending syntax checks of the dropped WebView can never answer now.
    for (final k in _syntax.keys.toList()) {
      _syntax.remove(k)?.complete(const SyntaxResult.timeout());
    }
  }

  void _onMessage(String raw) {
    final m = jsonDecode(raw) as Map<String, dynamic>;
    final id = '${m['id']}';
    switch (m['type']) {
      case 'ready':
        if (!(_ready?.isCompleted ?? true)) _ready!.complete();
      case 'syntax':
        _syntax.remove(id)?.complete(m['error'] == null ? const SyntaxResult.ok() : SyntaxResult.error('${m['error']}'));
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

  /// Whether [code] compiles. A check that gets no answer is a distinct timeout result,
  /// never a pass.
  Future<SyntaxResult> syntax(String code) async {
    try {
      await _ensure();
    } catch (e) {
      return SyntaxResult.error('sandbox unavailable: $e');
    }
    final id = 's${++_n}';
    final c = _syntax[id] = Completer<SyntaxResult>();
    try {
      await _c!.runJavaScript('__syntax(${jsonEncode(id)},${jsonEncode(code)})');
    } catch (e) {
      _syntax.remove(id);
      return SyntaxResult.error('sandbox error: $e');
    }
    return c.future.timeout(const Duration(seconds: 3), onTimeout: () {
      _syntax.remove(id);
      return const SyntaxResult.timeout();
    });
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
    final timer = Timer(Duration(milliseconds: timeoutMs.clamp(500, 600000)), () {
      // The script may be stuck in a loop: drop this WebView; the next run gets a fresh one.
      r.end({'ok': false, 'error': 'Timed out after $timeoutMs ms'});
      _reset();
    });
    try {
      await _c!.runJavaScript('__run(${jsonEncode(id)},${jsonEncode(code)},${jsonEncode(args)})');
    } catch (e) {
      r.end({'ok': false, 'error': 'Sandbox error: $e'});
    }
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

/// The outcome of a syntax check: ok, an error message, or no answer in time.
class SyntaxResult {
  const SyntaxResult.ok() : error = null, timedOut = false;
  const SyntaxResult.error(String this.error) : timedOut = false;
  const SyntaxResult.timeout() : error = null, timedOut = true;
  final String? error;
  final bool timedOut;
  bool get ok => error == null && !timedOut;
}
