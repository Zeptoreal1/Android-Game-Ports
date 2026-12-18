import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

/// The Android side of Chat Fusion (NativeBridge.java, the same class the web-view app uses):
/// phone control, screenshots, Shizuku, Termux, the MCP server, persistent mode, voice, phone
/// files and the file picker. Methods are called by name; methods whose last Java parameter is a
/// callback id answer later through "reply". Native events (MCP calls, the tunnel URL, the
/// floating bubble, speech) arrive through "event".
class Native {
  static const _ch = MethodChannel('chatfusion/native');
  static final _pending = <String, Completer<Map<String, dynamic>>>{};
  static final _events = StreamController<NativeEvent>.broadcast();
  static var _n = 0;
  static var _ready = false;

  /// False in tests and on platforms without the Android host.
  static bool available = true;

  static Stream<NativeEvent> get events => _events.stream;

  static void init() {
    if (_ready) return;
    _ready = true;
    _ch.setMethodCallHandler((c) async {
      final a = Map<String, dynamic>.from(c.arguments as Map);
      final json = decode('${a['json'] ?? '{}'}');
      if (c.method == 'reply') _pending.remove(a['cb'])?.complete(json);
      if (c.method == 'event') _events.add(NativeEvent('${a['type']}', json));
      return null;
    });
  }

  static Map<String, dynamic> decode(String s) {
    try {
      final v = jsonDecode(s);
      if (v is Map) return Map<String, dynamic>.from(v);
      if (v is List) return {'ok': true, 'list': v};
    } catch (_) {}
    return {'ok': false, 'error': s.isEmpty ? 'empty reply' : s};
  }

  /// A synchronous NativeBridge method: its raw return value (String, bool, int or null).
  static Future<Object?> raw(String m, [List<Object?> a = const []]) async {
    if (!available) return null;
    try {
      return await _ch.invokeMethod('call', {'m': m, 'a': a});
    } on MissingPluginException {
      available = false;
      return null;
    } on PlatformException catch (e) {
      return jsonEncode({'ok': false, 'error': e.message ?? e.code});
    }
  }

  /// A synchronous method that returns JSON.
  static Future<Map<String, dynamic>> json(String m, [List<Object?> a = const []]) async {
    final r = await raw(m, a);
    if (r == null) return {'ok': false, 'error': 'Only available in the Android app'};
    return decode('$r');
  }

  static Future<bool> flag(String m, [List<Object?> a = const []]) async => (await raw(m, a)) == true;

  /// A method that answers through a callback id (its last Java parameter).
  static Future<Map<String, dynamic>> async(String m, [List<Object?> a = const [], Duration? timeout, String? id]) async {
    if (!available) return {'ok': false, 'error': 'Only available in the Android app'};
    final cb = id ?? 'cb${++_n}';
    final c = Completer<Map<String, dynamic>>();
    _pending[cb] = c;
    final r = await raw(m, [...a, cb]);
    if (r is String && r.contains('"ok":false')) {
      _pending.remove(cb);
      return decode(r);
    }
    if (!available) {
      _pending.remove(cb);
      return {'ok': false, 'error': 'Only available in the Android app'};
    }
    if (timeout == null) return c.future;
    return c.future.timeout(timeout, onTimeout: () {
      _pending.remove(cb);
      return {'ok': false, 'error': 'No answer from the phone after ${timeout.inSeconds} s'};
    });
  }
}

class NativeEvent {
  NativeEvent(this.type, this.data);
  final String type;
  final Map<String, dynamic> data;
}
