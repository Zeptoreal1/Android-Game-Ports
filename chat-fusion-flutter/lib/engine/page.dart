import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:webview_flutter/webview_flutter.dart';

/// One ChatGPT page (chatgpt.com in a WebView) driven by the same page driver as the
/// web-view app (assets/bridge/chatgpt-page.js, `window.__fusion`). ChatGPT's own scripts get
/// no bridge to the app: the app only evaluates the driver's functions and reads their JSON.
class ChatGptPage {
  ChatGptPage._(this.controller);

  final WebViewController controller;
  static String? _shim, _driver;
  String url = 'https://chatgpt.com/';
  final _loaded = StreamController<String>.broadcast();
  Stream<String> get onPage => _loaded.stream;

  static Future<ChatGptPage> create([String start = 'https://chatgpt.com/']) async {
    _shim ??= await rootBundle.loadString('assets/bridge/page-start.js');
    _driver ??= await rootBundle.loadString('assets/bridge/chatgpt-page.js');
    final c = WebViewController();
    final p = ChatGptPage._(c)..url = start;
    await c.setJavaScriptMode(JavaScriptMode.unrestricted);
    await c.setNavigationDelegate(NavigationDelegate(
      onPageStarted: (u) => p._disposed ? null : c.runJavaScript(_shim!).catchError((_) {}),
      onPageFinished: (u) async {
        try {
          await c.runJavaScript(_shim!);
          await c.runJavaScript(_driver!);
        } catch (_) {}
        if (p._disposed) return;
        if (u.startsWith('https://chatgpt.com/')) p.url = u;
        p._loaded.add(u);
      },
      onNavigationRequest: (r) {
        final s = Uri.tryParse(r.url)?.scheme ?? '';
        return (s == 'https' || s == 'http') ? NavigationDecision.navigate : NavigationDecision.prevent;
      },
    ));
    await c.loadRequest(Uri.parse(p.url));
    return p;
  }

  bool _disposed = false;
  bool get disposed => _disposed;

  /// Ends this page: its stream is closed, callbacks stop and the WebView drops chatgpt.com
  /// (an empty document), so its scripts, sockets and memory are released even if the
  /// platform view is kept for a moment by the widget tree.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _loaded.close();
    try {
      await controller.setNavigationDelegate(NavigationDelegate());
      await controller.loadHtmlString('<!doctype html><title></title>');
    } catch (_) {}
  }

  Future<void> load(String u) async {
    if (_disposed) return;
    url = u;
    await controller.loadRequest(Uri.parse(u));
  }

  /// Runs `__fusion.<expr>` and returns its JSON result as a map.
  Future<Map<String, dynamic>> call(String expr, {Duration timeout = const Duration(seconds: 8)}) async {
    if (_disposed) return {'ok': false, 'error': 'page closed'};
    final js = "(function(){try{if(!window.__fusion)return JSON.stringify({ok:false,loading:true,error:'page loading'});"
        'return JSON.stringify($expr);}catch(e){return JSON.stringify({ok:false,error:String(e)});}})()';
    try {
      // A page whose renderer died never answers: give up instead of waiting forever.
      Object? v = await controller.runJavaScriptReturningResult(js).timeout(timeout);
      // Android returns the JSON string itself, sometimes quoted once more.
      for (var i = 0; i < 2 && v is String; i++) {
        try {
          v = jsonDecode(v);
        } catch (_) {
          break;
        }
      }
      if (v is Map) return Map<String, dynamic>.from(v);
      return {'ok': false, 'error': 'no result'};
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
  }

  Future<Map<String, dynamic>> status() => call('__fusion.status()');

  /// Whether the page still runs scripts (false after its renderer died).
  Future<bool> alive() async {
    if (_disposed) return false;
    try {
      await controller.runJavaScriptReturningResult('1').timeout(const Duration(seconds: 2));
      return true;
    } catch (_) {
      return false;
    }
  }
  Future<Map<String, dynamic>> send(String text) => call('__fusion.send(${jsonEncode(text)})');
  /// Downloads an image the page shows, with the page's own sign-in (base64 + type).
  Future<Map<String, dynamic>> fetchImage(String url) async {
    final id = 'i${DateTime.now().microsecondsSinceEpoch}';
    await call('__fusion.fetchImage(${jsonEncode(url)},${jsonEncode(id)})');
    for (var i = 0; i < 60; i++) {
      await Future.delayed(const Duration(milliseconds: 250));
      final r = await call('__fusion.takeImage(${jsonEncode(id)})');
      if (r['pending'] != true) return r;
    }
    return {'ok': false, 'error': 'timed out'};
  }

  /// File links in ChatGPT's recent replies.
  Future<Map<String, dynamic>> files() => call('__fusion.files()');
  /// Fetches a file the page links to and hands it over in base64 slices ([onPart] per slice).
  Future<Map<String, dynamic>> fetchFile(String href, String message, Future<void> Function(String part, bool first) onPart) async {
    final id = 'f${DateTime.now().microsecondsSinceEpoch}';
    final s = await call('__fusion.fetchFile(${jsonEncode(href)},${jsonEncode(message)},${jsonEncode(id)})');
    if (s['ok'] != true) return s;
    for (var i = 0; i < 480; i++) {
      await Future.delayed(const Duration(milliseconds: 250));
      final r = await call('__fusion.takeFile(${jsonEncode(id)},0)');
      if (r['pending'] == true) continue;
      if (r['ok'] != true) return r;
      var part = r;
      for (var n = 0;; n++) {
        await onPart(part['part'] as String, n == 0);
        if (part['last'] == true) return {'ok': true, 'type': r['type'], 'size': r['size']};
        part = await call('__fusion.takeFile(${jsonEncode(id)},${n + 1})', timeout: const Duration(seconds: 20));
        if (part['ok'] != true) return part;
      }
    }
    return {'ok': false, 'error': 'timed out'};
  }

  Future<Map<String, dynamic>> resend(String text, int usersBefore) => call('__fusion.resend(${jsonEncode(text)},$usersBefore)');
  Future<Map<String, dynamic>> stop() => call('__fusion.stop()');
  /// Puts files ([{name, type, data(base64)}]) into the composer before the next send.
  Future<Map<String, dynamic>> attach(List<dynamic> files) => call('__fusion.attach(${jsonEncode(files)})');
  Future<Map<String, dynamic>> selectModel(Map<String, dynamic> model, String effort) =>
      call('__fusion.selectModel(${jsonEncode(model)},${jsonEncode(effort)})');
}
