part of 'engine.dart';

/// MCP: the phone runs a Streamable-HTTP MCP server (McpServer.java: initialize with version
/// negotiation, tools/list, tools/call, ping, notifications/cancelled). As in Chat On Steroids,
/// ChatGPT reaches it as a custom MCP connector through a tunnel; the secret path
/// (/mcp/<token>) is the authentication, so the connector is added with "No authentication".
/// Every call goes through runTool: the same validation, permissions and approvals as a chat.
const _mcpSkip = {'ask_user_to_run'};

extension Mcp on Engine {
  /// The connector URL to paste into ChatGPT (empty until a tunnel URL is known).
  Future<String> connectorUrl() async {
    final token = '${await Native.raw('mcpToken') ?? ''}';
    if (settings.tunnelUrl.isEmpty || token.isEmpty) return '';
    return '${settings.tunnelUrl}/mcp/$token';
  }

  List<Map<String, dynamic>> mcpManifest() {
    final tools = <Map<String, dynamic>>[];
    final custom = {for (final x in liveTools) '${x['name']}': x};
    for (final line in allToolLines()) {
      for (final part in line.split(RegExp(r' · | / '))) {
        final name = part.split(' ').first;
        if (!RegExp(r'^[a-z_]+$').hasMatch(name) || _mcpSkip.contains(name) || tools.any((t) => t['name'] == name)) continue;
        final x = custom[name];
        if (x != null) {
          final schema = Map<String, dynamic>.from(x['input'] ?? {});
          final props = Map<String, dynamic>.from(schema['properties'] ?? {})..['chat'] = {'type': 'string'};
          tools.add({'name': name, 'description': '${x['description']} (custom tool v${x['version']})', 'inputSchema': {...schema, 'properties': props}});
          continue;
        }
        final desc = part.contains(' — ') ? part.substring(part.indexOf(' — ') + 3) : part.substring(name.length).trim();
        final readOnly = readOnlyCall({'tool': name});
        tools.add({
          'name': name, 'description': desc, 'inputSchema': schemaFromLine(part),
          'annotations': {'readOnlyHint': readOnly, 'destructiveHint': !readOnly && (name == 'phone_files' || name == 'exec' || name == 'shizuku_exec')},
        });
      }
    }
    return tools;
  }

  void mcpSyncTools() {
    if (mcp['running'] == true) Native.raw('mcpTools', [jsonEncode(mcpManifest())]);
  }

  Future<Map<String, dynamic>> mcpStart(bool on) async {
    settings.mcpOn = on;
    if (!on) {
      await Native.raw('mcpStop');
      if (!settings.persistent && !chats.any((x) => x.running)) Native.raw('persistent', [false]);
      mcp = {'running': false};
      touch();
      return {'ok': true, 'running': false};
    }
    final r = Native.decode('${await Native.raw('mcpStart', [settings.mcpPort, jsonEncode(mcpManifest())]) ?? '{"ok":false,"error":"Only available in the Android app"}'}');
    if (r['ok'] != true) { settings.mcpOn = false; toast('${r['error']}'); }
    mcp = r['ok'] == true ? r : {'running': false};
    // ChatGPT calls in at any time: keep the app (and so the server) alive in the background,
    // otherwise Android freezes it and the connector reports the tunnel client as gone.
    if (r['ok'] == true) Native.raw('persistent', [true]);
    touch();
    return r;
  }

  Chat mcpChat() {
    final have = chats.where((c) => c.kind == 'mcp' && c.parent == null).firstOrNull;
    if (have != null) return have;
    final c = newChat(title: 'MCP client', select: false)..kind = 'mcp'..primed = true;
    touch(c);
    return c;
  }

  /// A tools/call from ChatGPT's connector (or any MCP client). It goes to the chat named in
  /// "chat", else to the chat that is working right now, else to the "MCP client" chat.
  Future<void> _onMcpCall(Map<String, dynamic> d) async {
    final args = Map<String, dynamic>.from(d['args'] ?? {});
    final name = '${d['name']}';
    final target = byId('${args['chat']}') ?? chats.where((c) => c.status == 'running' && c.parent == null).firstOrNull;
    final chat = target ?? mcpChat();
    final call = {...args, 'tool': name}..remove('chat');
    final rt = _rt(chat);
    rt.mcpInFlight++;
    _mcpCalls['${d['id']}'] = chat;
    Map<String, dynamic> res;
    try {
      if (!mcpManifest().any((t) => t['name'] == name)) {
        res = {'ok': false, 'error': 'UNKNOWN_TOOL: $name is not offered by this phone (refresh the connector\'s tools).'};
      } else if (target == null && settings.mcpAskAll && !readOnlyCall(call)) {
        final card = push(chat, Item(kind: 'tool', tool: name, args: call, status: 'Waiting for you'));
        final ok = await _approve(chat, card, 'MCP client wants to run $name ${_clip(jsonEncode(args), 200)}', 'ask');
        chat.items.remove(card);
        res = ok ? await runTool(chat, call) : {'ok': false, 'error': "The phone's owner denied this call"};
      } else {
        res = await runTool(chat, call);
      }
    } catch (e) {
      res = {'ok': false, 'error': '$e'};
    } finally {
      rt.mcpInFlight = (rt.mcpInFlight - 1).clamp(0, 1 << 30);
      _mcpCalls.remove('${d['id']}');
    }
    // A screenshot from this call goes back as MCP image content, not as a page attachment.
    final content = <Map<String, dynamic>>[
      {'type': 'text', 'text': _clip(const JsonEncoder.withIndent(' ').convert(Engine._forModel(res)), 60000)},
    ];
    if (res['image'] != null) {
      rt.images.remove('${res['image']}');
      final b64 = await Native.raw('shotBase64', ['${res['image']}']);
      if (b64 is String && b64.isNotEmpty) content.add({'type': 'image', 'data': b64, 'mimeType': 'image/jpeg'});
    }
    await Native.raw('mcpReply', ['${d['id']}', jsonEncode({'content': content, 'isError': res['ok'] == false})]);
    touch(chat);
  }

  // ---- public tunnel (cloudflared in Termux), checked against this server's instance id
  Future<Map<String, dynamic>> startTunnel() async {
    if (mcp['running'] != true) await mcpStart(true);
    return Native.json('termuxTunnel', [settings.mcpPort]);
  }

  Future<Map<String, dynamic>> setTunnel(String url) async {
    final u = url.trim().replaceAll(RegExp(r'/+$'), '').replaceAll(RegExp(r'/mcp(/.*)?$'), '');
    final r = await Native.async('mcpCheckTunnel', [u], const Duration(seconds: 40));
    if (r['ok'] == true) { settings.tunnelUrl = u; touch(); }
    return r;
  }

  // ---- native events
  void _onNative(NativeEvent e) {
    if (e.type.startsWith('live') && onLiveEvent(e)) return;
    final d = e.data;
    switch (e.type) {
      case 'fileProgress':
        onFileProgress(d);
        return;
      case 'pageGone':
        unawaited(onPageGone('${d['url'] ?? ''}', d['crashed'] == true));
      case 'mcpCall':
        _onMcpCall(d);
      case 'mcpCancel':
        final c = _mcpCalls['${d['id']}'];
        if (c != null) push(c, Item(kind: 'note', text: 'The MCP client cancelled a tool call.'));
      case 'tunnelUrl':
        setTunnel('${d['url']}').then((r) => toast(r['ok'] == true ? 'Public MCP URL connected' : 'Tunnel URL did not check out: ${r['error']}'));
      case 'execOutput':
        final ref = _execCards['${d['id']}'];
        if (ref != null) {
          final card = ref.$2;
          if (card.text.length < 64000) card.text += '${d['chunk'] ?? ''}';
          touch(ref.$1);
        }
      case 'overlaySend':
        _onOverlaySend(d);
      case 'phoneStop' || 'stopAll':
        stopAll();
      case 'persistentStopped':
        // The notification's Stop: end the work too, not only the notification.
        settings.persistent = false;
        stopAll();
        touch();
      case 'shizukuPermission':
        toast(d['granted'] == true ? 'Shizuku allowed' : '${d['error'] ?? 'Shizuku permission denied'}');
        refreshPhone();
      case 'toast':
        toast('${d['text']}');
      case 'permsChanged' || 'resume':
        refreshPhone();
      case 'partialSpeech':
        speech.value = '${d['text'] ?? ''}';
      case 'micDenied':
        toast('Microphone permission denied');
    }
  }

  void _onOverlaySend(Map<String, dynamic> d) {
    var c = current;
    if (c == null || c.parent != null || c.kind != 'chat') c = newChat();
    final shot = d['shot'] is Map ? Map<String, dynamic>.from(d['shot']) : null;
    if (shot != null && shot['ok'] != true) push(c, Item(kind: 'note', text: 'Screenshot failed: ${shot['error']}', error: true));
    final text = '${d['text'] ?? ''}';
    if (c.running) {
      steerChat(c, text, files: shot?['ok'] == true ? [{'id': shot!['image'], 'thumb': shot['thumb'], 'name': 'screenshot.jpg'}] : const []);
      Native.raw('bubbleReply', [null, 'received']);
      Native.raw('bubbleReply', [null, 'Added as steering to the running task']);
      return;
    }
    _bubbleChats.add(c.id);
    // The bubble keeps the typed text until this arrives, so nothing is lost if the app was busy.
    Native.raw('bubbleReply', [null, 'received']);
    sendMessage(c, text + (shot?['ok'] == true ? '\n\n(Sent from the floating bubble with a screenshot of what I am looking at.)' : ''),
        files: shot?['ok'] == true ? [{'id': shot!['image'], 'thumb': shot['thumb'], 'name': 'screenshot.jpg'}] : const []);
  }

  /// After a task: bubble reply, check-in notification.
  void _afterTurn(Chat c) {
    final last = Engine.stripTools(c.items.lastWhere((i) => i.kind == 'assistant', orElse: () => Item(kind: 'assistant')).text);
    if (_bubbleChats.remove(c.id)) Native.raw('bubbleReply', [last.length > 600 ? '${last.substring(0, 600)}…' : last, 'done']);
    final silent = c.kind == 'checkin' && (last.isEmpty || RegExp(r'^\W*NOTHING\W*$', caseSensitive: false).hasMatch(last.trim()));
    if (c.kind == 'checkin' && !silent) {
      Native.raw('notify', ['Chat Fusion', last.length > 300 ? last.substring(0, 300) : last]);
    }
    // The one place replies are spoken: the turn's final reply, never a silent check-in,
    // never Live Assist (it speaks for itself) or a helper chat.
    if (settings.speakReplies && !silent && last.isNotEmpty && c.parent == null && c.mode != 'live' && c.status != 'cancelled') {
      Native.raw('speak', [last]);
    }
    if (c.parent == null && c.kind == 'chat' && (c.status == 'done' || c.status == 'stopped' || c.status == 'stalled') && c.continuations > 0) {
      Native.raw('notify', ['Chat Fusion · ${c.title}', c.finished ?? 'Stopped after ${c.continuations} continuations']);
    }
  }

  /// Persistent mode check-ins: every N minutes, if nothing is running, ask for anything useful.
  void _checkinTick() {
    final m = settings.checkinMin;
    if (!settings.persistent || m <= 0 || !settings.signedIn) return;
    if (DateTime.now().difference(_lastCheckin).inMinutes < m) return;
    if (chats.any((c) => c.running)) return;
    _lastCheckin = DateTime.now();
    var c = chats.where((x) => x.kind == 'checkin').firstOrNull;
    if (c == null) {
      c = newChat(title: 'Check-ins', select: false)..kind = 'checkin';
    }
    final byRecent = chats.where((x) => x.parent == null && x.kind == 'chat').toList()..sort((a, b) => b.updated.compareTo(a.updated));
    final recent = byRecent.take(5).map((x) {
      final l = Engine.stripTools(x.items.lastWhere((i) => i.kind == 'assistant', orElse: () => Item(kind: 'assistant')).text).replaceAll('\n', ' ');
      return '- ${x.title} [${x.status}]: ${_clip(l, 200)}';
    }).join('\n');
    sendMessage(c, "[Check-in ${DateTime.now().toIso8601String().substring(11, 16)}] You are the user's always-on assistant. Their other chats:\n${recent.isEmpty ? '- nothing yet' : recent}\n\n"
        'If there is something genuinely useful to say right now (a reminder, a finished task to point out, a next step), say it in one or two short sentences. Otherwise reply with exactly NOTHING.');
  }

  // ---- voice
  /// One dictation. Ends with the text, or null (no speech, denied, cancelled); the native
  /// side always answers, and a newer request or [stopListening] ends an older one.
  Future<String?> listen() async {
    speech.value = '';
    final r = await Native.async('listen', const [], const Duration(seconds: 90), 'listen');
    if (r['cancelled'] == true) return null;
    if (r['ok'] != true) { toast('${r['error'] ?? 'No speech'}'); return null; }
    return '${r['text'] ?? ''}';
  }

  /// Cancels the recogniser and drops any late result.
  void stopListening() {
    Native.cancel('listen');
    Native.raw('stopListening');
    speech.value = '';
  }

  // ---- photos and videos ------------------------------------------------------------------

  /// The phone's newest photos and/or videos (kind: image | video | any).
  Future<Map<String, dynamic>> mediaList({String kind = 'any', int limit = 120, String query = ''}) =>
      Native.async('mediaList', [kind, limit, query], const Duration(seconds: 20));

  /// A cached thumbnail for a gallery item.
  Future<Uint8List?> mediaThumb(String id) async {
    final have = _thumbs[id];
    if (have != null) return have;
    final r = await Native.async('mediaThumb', [id, 256], const Duration(seconds: 15));
    if (r['ok'] != true) return null;
    final b = base64Decode('${r['data']}');
    if (_thumbs.length > 400) _thumbs.remove(_thumbs.keys.first);
    return _thumbs[id] = b;
  }

  /// Attaches gallery items to the next message, like picked files.
  Future<List<Map<String, dynamic>>> mediaAttach(List<String> ids) async {
    final r = await Native.async('mediaAttach', [jsonEncode(ids)], const Duration(minutes: 3));
    return _pickedFiles(r);
  }

  /// Copies one gallery item ("image:12") into [dest] (default: the app's media folder).
  Future<Map<String, dynamic>> mediaCopy(String id, [String dest = '']) =>
      Native.async('mediaCopy', [id, dest], const Duration(minutes: 5));

  /// Opens the system picker for one photo or video, kept in the app's media folder.
  Future<Map<String, dynamic>> pickMedia([String kind = 'any']) => Native.async('pickMedia', [kind], const Duration(minutes: 30));

  /// Sets a photo or video file as the app background.
  void setBackgroundFile(String path, {double? dim}) {
    settings.look = {...settings.look, 'background': {'type': isVideoPath(path) ? 'video' : 'image', 'path': path, 'dim': ?dim}};
    touch();
  }

  /// Takes a photo with the phone's camera app and attaches it.
  Future<List<Map<String, dynamic>>> takePhoto() async => _pickedFiles(await Native.async('takePhoto', const [], const Duration(minutes: 30)));

  Future<List<Map<String, dynamic>>> pickFiles() async {
    return _pickedFiles(await Native.async('pickFiles'));
  }

  List<Map<String, dynamic>> _pickedFiles(Map<String, dynamic> r) {
    if (r['ok'] != true) { if (r['cancelled'] != true) toast('${r['error'] ?? 'Could not pick files'}'); return []; }
    final out = <Map<String, dynamic>>[];
    for (final f in (r['files'] as List? ?? [])) {
      final m = Map<String, dynamic>.from(f as Map);
      if (m['ok'] == true) { out.add(m); } else { toast('${m['name']}: ${m['error']}'); }
    }
    // Files that were not attached are named, never dropped silently.
    final skipped = [for (final x in (r['skipped'] as List? ?? const [])) if (x is Map) '${x['name']} (${x['error']})'];
    if (skipped.isNotEmpty) toast('Not attached: ${skipped.take(3).join(', ')}${skipped.length > 3 ? ' and ${skipped.length - 3} more' : ''}');
    return out;
  }
}

final Map<String, Uint8List> _thumbs = {};
final Map<String, Chat> _mcpCalls = {};
final Set<String> _bubbleChats = {};
var _lastCheckin = DateTime.now();

/// Live partial speech-recognition text for the composer.
final speech = ValueNotifier<String>('');
