import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

/// Runs Python (Pyodide, with numpy, pandas and other packages loaded on import) and
/// JavaScript in a hidden web view, like ChatGPT's code sandbox: no access to the phone or
/// the app. Python downloads once (about 10 MB) from cdn.jsdelivr.net on first use.
class CodeRunner {
  WebViewController? _c;
  bool _loaded = false;
  int _n = 0;

  Future<WebViewController> _page() async {
    if (_c != null && _loaded) return _c!;
    final c = _c ??= WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted);
    await c.loadFlutterAsset('assets/bridge/coderun.html');
    for (var i = 0; i < 80; i++) {
      await Future.delayed(const Duration(milliseconds: 100));
      if ('${await c.runJavaScriptReturningResult('window.__ready === true')}' == 'true') { _loaded = true; break; }
    }
    return c;
  }

  Future<Map<String, dynamic>> run(String language, String code, {Duration timeout = const Duration(seconds: 120), Map<String, String> files = const {}, List<String> save = const []}) async {
    final lang = language.toLowerCase().startsWith('py') ? 'python' : 'javascript';
    final c = await _page();
    if (!_loaded) return {'ok': false, 'error': 'The code sandbox did not start'};
    final id = 'r${_n++}';
    await c.runJavaScript('__run(${jsonEncode(id)}, ${jsonEncode(lang)}, ${jsonEncode(code)}, ${jsonEncode(files)}, ${jsonEncode(save)})');
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      await Future.delayed(const Duration(milliseconds: 200));
      Object? v = await c.runJavaScriptReturningResult('__take(${jsonEncode(id)})');
      for (var i = 0; i < 2 && v is String; i++) {
        try { v = jsonDecode(v); } catch (_) { break; }
      }
      if (v is Map && v['done'] == true) {
        String clip(Object? s) { final t = '${s ?? ''}'; return t.length > 20000 ? '${t.substring(0, 20000)}… (cut)' : t; }
        final err = clip(v['stderr']);
        return {'ok': err.isEmpty, 'language': lang, 'stdout': clip(v['stdout']), if (err.isNotEmpty) 'stderr': err, if (v['result'] != null) 'result': clip(v['result']), if (v['files'] is Map) 'files': Map<String, dynamic>.from(v['files'] as Map)};
      }
    }
    // A runaway loop: start a fresh sandbox next time.
    _loaded = false;
    _c = null;
    return {'ok': false, 'error': 'Timed out after ${timeout.inSeconds} s (the sandbox was reset)'};
  }
}
