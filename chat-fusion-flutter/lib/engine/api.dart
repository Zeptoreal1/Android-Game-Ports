part of 'engine.dart';

/// The AI provider is separate from Chat Fusion's features. Every mode, Live Assist included,
/// runs the same way on either provider:
/// - 'chatgpt': the person's own ChatGPT account in the built-in web page (whatever their plan
///   allows; Chat Fusion adds no charge and does not bypass any limit).
/// - 'api': any OpenAI-compatible Chat Completions endpoint the person chooses: a provider they
///   have an API key for, or a local model server such as Ollama (http://127.0.0.1:11434/v1) or
///   LM Studio (http://127.0.0.1:1234/v1). The provider may charge for usage; Chat Fusion does not.

/// Incremental parser for a Server-Sent Events stream of Chat Completions chunks.
class SseParser {
  final _buf = StringBuffer();
  bool done = false;

  /// Feeds raw text; returns the content deltas completed by it, in order.
  List<String> add(String chunk) {
    _buf.write(chunk);
    final all = _buf.toString();
    final cut = all.lastIndexOf('\n');
    if (cut < 0) return const [];
    _buf
      ..clear()
      ..write(all.substring(cut + 1));
    final out = <String>[];
    for (final raw in all.substring(0, cut).split('\n')) {
      final line = raw.trimRight();
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data == '[DONE]') { done = true; continue; }
      try {
        final j = jsonDecode(data);
        if (j is! Map) continue;
        if (j['error'] != null) throw ApiError('${j['error'] is Map ? j['error']['message'] : j['error']}');
        final choices = j['choices'];
        if (choices is! List || choices.isEmpty) continue;
        final delta = choices.first['delta'] ?? choices.first['message'];
        final content = delta is Map ? delta['content'] : null;
        if (content is String && content.isNotEmpty) out.add(content);
        if (choices.first['finish_reason'] != null) done = true;
      } on FormatException {
        continue;
      }
    }
    return out;
  }
}

class ApiError implements Exception {
  ApiError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Messages for one chat on the API provider. Screenshots are kept only on the newest user
/// message; older ones become a text marker so the context stays small.
class ApiHistory {
  final messages = <Map<String, dynamic>>[];

  void user(String text, List<Map<String, dynamic>> images) {
    for (final m in messages) {
      if (m['content'] is List) {
        final parts = m['content'] as List;
        final shots = parts.where((p) => p is Map && p['type'] == 'image_url').length;
        final t = parts.where((p) => p is Map && p['type'] == 'text').map((p) => p['text']).join('\n');
        m['content'] = shots > 0 ? '$t\n[$shots earlier screenshot(s) omitted]' : t;
      }
    }
    messages.add({
      'role': 'user',
      'content': images.isEmpty ? text : [
        {'type': 'text', 'text': text},
        for (final f in images) {'type': 'image_url', 'image_url': {'url': 'data:${f['type'] ?? 'image/jpeg'};base64,${f['data']}'}},
      ],
    });
    // Keep the first message (Chat Fusion's operating instructions) and the newest 40.
    while (messages.length > 41) { messages.removeAt(1); }
  }

  void assistant(String text) => messages.add({'role': 'assistant', 'content': text});
}

extension ApiProvider on Engine {
  bool get useApi => settings.provider == 'api';

  Future<String> apiKey() async => '${await Native.raw('apiKey') ?? ''}';

  /// One turn on the API provider: streams the reply into the chat like the web page does.
  Future<Map<String, dynamic>> apiSendAndWait(Chat c, String text, {void Function()? onSent}) async {
    final rt = _rt(c);
    final hist = _apiHist.putIfAbsent(c.id, () {
      final h = ApiHistory();
      // A chat that was primed on another provider: carry its visible conversation over.
      if (c.primed && !text.contains('# Chat Fusion — operating instructions')) h.user(preamble(c), const []);
      for (final it in c.items.where((i) => i.kind == 'user' || i.kind == 'assistant')) {
        it.kind == 'user' ? h.user(it.text, const []) : h.assistant(it.text);
      }
      return h;
    });
    final images = <Map<String, dynamic>>[];
    if (rt.images.isNotEmpty) {
      final ids = List<String>.from(rt.images);
      rt.images.clear();
      final data = await Native.async('attachData', [jsonEncode(ids)], const Duration(seconds: 30));
      for (final f in (data['list'] as List? ?? [])) {
        final m = Map<String, dynamic>.from(f as Map);
        if ('${m['type']}'.startsWith('image/')) images.add(m);
      }
    }
    hist.user(text, settings.apiVision ? images : const []);
    final base = settings.apiBase.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty || settings.apiModel.trim().isEmpty) throw ApiError('Set the API address and model in Settings → AI provider.');
    final key = await apiKey();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    rt.http = client;
    rt.thinking = '';
    c.thinking = '';
    c.turnStarted = DateTime.now();
    Item? item;
    final out = StringBuffer();
    try {
      final req = await client.postUrl(Uri.parse('$base/chat/completions'));
      req.headers.contentType = ContentType.json;
      req.headers.set('Accept', 'text/event-stream');
      if (key.isNotEmpty) req.headers.set('Authorization', 'Bearer $key');
      req.add(utf8.encode(jsonEncode({'model': settings.apiModel.trim(), 'stream': true, 'messages': hist.messages})));
      final res = await req.close();
      onSent?.call();
      if (res.statusCode >= 400) {
        final body = await res.transform(utf8.decoder).join();
        String msg = body;
        try { final j = jsonDecode(body); msg = '${j['error'] is Map ? j['error']['message'] : j['error'] ?? body}'; } catch (_) {}
        hist.messages.removeLast();
        throw ApiError('The AI provider answered HTTP ${res.statusCode}: ${msg.length > 300 ? msg.substring(0, 300) : msg}');
      }
      final sse = SseParser();
      var lastPaint = DateTime.now();
      await for (final chunk in res.transform(utf8.decoder)) {
        if (rt.abort || rt.interrupt) break;
        final before = out.length;
        for (final d in sse.add(chunk)) { out.write(d); }
        if (out.length != before) _earlyScan(c, out.toString());
        if (out.isNotEmpty) {
          item ??= push(c, Item(kind: 'assistant')..streaming = true);
          if (DateTime.now().difference(lastPaint).inMilliseconds > 80) {
            item.text = out.toString();
            lastPaint = DateTime.now();
            touch(c);
          }
        }
        if (sse.done) break;
      }
    } on SocketException catch (e) {
      throw Exception('network: could not reach the AI provider at $base (${e.message})');
    } on HttpException catch (e) {
      if (!rt.abort && !rt.interrupt) throw Exception('connection to the AI provider dropped (${e.message})');
    } finally {
      rt.http = null;
      client.close(force: true);
    }
    final reply = out.toString();
    hist.assistant(reply);
    if (item != null) {
      item.text = reply;
      item.streaming = false;
      touch(c);
    } else if (!rt.abort && !rt.interrupt) {
      push(c, Item(kind: 'note', text: 'The AI provider sent an empty reply.', error: true));
    }
    return {'text': reply, 'code': const []};
  }
}

final _apiHist = <String, ApiHistory>{};
