part of 'engine.dart';

/// Live Assist: the AI watches the screen, listens and talks continuously, points at and
/// annotates what it means, and acts on the phone while the person keeps using it.
///
/// The Android side (android/.../live, partly ported from Joyride, MIT) owns the screen capture,
/// the microphone, the overlays and the gestures. This file connects one chat to that session:
/// what the person says becomes the chat's next message (or steers it while it works), every
/// turn carries the screen only when it changed, replies are spoken, and the live_* tools draw
/// and act. The AI provider is whichever the chat uses (ChatGPT web or an API), so Live Assist
/// itself costs nothing in Chat Fusion.
class LiveState {
  bool on = false;
  String? chatId;
  bool observing = true, interactive = true, muted = false, speaking = false;
  /// Real screen sharing (Android's "share your screen") is on: frames are instant and
  /// games/video changes are seen. Off = accessibility screenshots.
  bool shared = false;
  String heard = ''; // the words being recognised right now
  String status = '';
  DateTime? started;
  int frameVersion = 0; // newest screen version on the phone
  int sentVersion = -1; // the screen version the AI saw last
  String app = '';
  List<Map<String, dynamic>> nodes = []; // the elements the AI saw last (for confirmations)
  Map<String, dynamic> stats = {};
  /// live_watch: the AI is told about screen changes on its own until this time.
  DateTime? watchUntil;
  String watchFor = '';
  DateTime lastAuto = DateTime.fromMillisecondsSinceEpoch(0);
  /// The app the AI last saw a picture of (a new app always gets one).
  String imageApp = '';
  /// The chat's model and effort before Live switched them to the fast setting.
  (String, String)? restore;
}

/// The fast model setting for Live on ChatGPT: the model's Instant effort if it has one,
/// otherwise the Instant model. Null when the chat is already fast.
(String, String)? liveFastSetting(String model, String effort) {
  final m = models.where((x) => x.id == model).firstOrNull;
  if (m == null || model == 'instant') return null;
  if (m.efforts.contains('Instant')) return effort == 'Instant' ? null : (model, 'Instant');
  if (model == 'luna') return effort == 'Default' || effort.isEmpty ? null : (model, 'Default');
  return ('instant', '');
}

final live = LiveState();

/// Whether a Live screen needs a picture, or its element list is enough. A picture costs an
/// upload before ChatGPT can answer (seconds); text costs nothing. Pictures go with: a forced
/// look, the first look at an app, and screens with little readable text (camera, games,
/// photos, video, maps).
bool liveNeedsPicture(List<Map<String, dynamic>> nodes, {required bool force, required bool newApp}) {
  if (force || newApp) return true;
  final labelled = nodes.where((n) => '${n['text'] ?? ''}'.trim().isNotEmpty || '${n['desc'] ?? ''}'.trim().isNotEmpty).length;
  return labelled < 8;
}

/// Words that mark an action as consequential: these pause for review (Skydive does the same
/// before sending messages or deleting). Payments, purchases and permanent deletions wait for an
/// explicit answer.
final _reviewWords = RegExp(r'\b(send|post|publish|share|reply|submit|call|dial|message|tweet|comment|upload|invite|book|reserve|confirm|accept|follow|unfollow|sign out|log out)\b', caseSensitive: false);
final _explicitWords = RegExp(r'\b(pay|payment|buy|purchase|order|checkout|check out|subscribe|transfer|donate|delete|remove|erase|uninstall|factory|wipe|reset|empty trash|discard)\b', caseSensitive: false);

/// 0 = no confirmation, >0 = review pause in seconds, -1 = explicit answer needed.
int liveSensitivity(String what) {
  if (_explicitWords.hasMatch(what)) return -1;
  if (_reviewWords.hasMatch(what)) return 4;
  return 0;
}

/// The smallest element the AI saw that contains (x, y): its text, description and id.
String liveElementAt(List<Map<String, dynamic>> nodes, double x, double y) {
  Map<String, dynamic>? best;
  var area = double.infinity;
  for (final n in nodes) {
    final b = (n['b'] as List?)?.map((v) => (v as num).toDouble()).toList();
    if (b == null || b.length != 4) continue;
    if (x < b[0] || x > b[2] || y < b[1] || y > b[3]) continue;
    final a = (b[2] - b[0]) * (b[3] - b[1]);
    if (a < area && (n['text'] != null || n['desc'] != null || n['id'] != null)) { area = a; best = n; }
  }
  if (best == null) return '';
  return [best['text'], best['desc'], best['id']].where((v) => v != null && '$v'.isNotEmpty).join(' · ');
}

/// Ink strokes for a rectangle with rounded corners in picture coordinates.
List<int> liveRect(List b, {int pad = 6}) {
  final l = (b[0] as num).toInt() - pad, t = (b[1] as num).toInt() - pad, r = (b[2] as num).toInt() + pad, btm = (b[3] as num).toInt() + pad;
  return [l, t, r, t, r, btm, l, btm, l, t];
}

/// An arrow from (x1,y1) to (x2,y2) as one ink polyline: the shaft, then the two head strokes.
List<int> liveArrow(num x1, num y1, num x2, num y2) {
  final dx = (x2 - x1).toDouble(), dy = (y2 - y1).toDouble();
  final len = (dx * dx + dy * dy) == 0 ? 1.0 : math.sqrt(dx * dx + dy * dy);
  final ux = dx / len, uy = dy / len;
  const head = 26.0, spread = 0.5;
  final ax = x2 - head * (ux * math.cos(spread) - uy * math.sin(spread));
  final ay = y2 - head * (uy * math.cos(spread) + ux * math.sin(spread));
  final bx = x2 - head * (ux * math.cos(-spread) - uy * math.sin(-spread));
  final by = y2 - head * (uy * math.cos(-spread) + ux * math.sin(-spread));
  return [x1, y1, x2, y2, ax, ay, x2, y2, bx, by].map((v) => v.round()).toList();
}

/// The reply as it should be spoken: no tool blocks, code, tables, links or Markdown marks.
String speakable(String reply) {
  var s = Engine.stripTools(reply);
  s = s.replaceAll(RegExp(r'```[\s\S]*?(```|$)'), ' ');
  s = s.replaceAll(RegExp(r'^\|.*\|\s*$', multiLine: true), ' ');
  s = s.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m.group(1)!);
  s = s.replaceAll(RegExp(r'[*_`#>]+'), '').replaceAll(RegExp(r'^\s*[-•]\s+', multiLine: true), '');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.length > 600 ? '${s.substring(0, 600)}…' : s;
}

/// A Live reply that means "nothing to say" (live_watch turns), never spoken.
bool isQuiet(String say) => RegExp(r'^\W*\(?quiet\)?\W*$', caseSensitive: false).hasMatch(say.trim());

extension LiveAssist on Engine {
  Chat? get liveChat => live.on ? byId(live.chatId) : null;

  List<String> liveToolLines(Chat c) => c.mode != 'live' && !phoneOn ? const [] : [
        'live_look {force?: false} — the current screen: its elements, plus a screenshot when the screen has little text or is a new app (force: true always adds one). Picture coordinates are 720 px wide. Your own cursor (a small rounded arrow) can appear in it where you last pointed; it is not part of the app.',
        'live_tap {x, y, what} — tap with the on-screen pointer; "what" names the target, e.g. "Send button"',
        'live_long_press {x, y, what}', 'live_double_tap {x, y, what}',
        'live_swipe {x1, y1, x2, y2, ms?: 300} — swipe or scroll',
        'live_type {text, replace?: false} — type into the focused field (refused in password and PIN fields)',
        'live_key {key: back|home|recents|notifications|enter|backspace|select_all}',
        'live_point {x, y, label?} — move the pointer to show the person something, with an optional caption',
        'live_highlight {bounds: [l, t, r, b], label?, color?: blue|red|green} — outline an element for a few seconds',
        'live_arrow {from: [x, y], to: [x, y], label?} — draw a temporary arrow',
        'live_label {x, y, text} — a short temporary caption on screen',
        'live_clear {} — remove drawings',
        'live_watch {seconds?: 120, for} — keep watching on your own (a game, a video, a download, the other player\'s move): whenever the screen changes you get a new turn with the screen, at most every 4 s, until the time is up or the person speaks. seconds: 0 stops watching. Reply exactly (quiet) when a change needs no comment.',
        'live_confirm {question, seconds?: 0} — ask the person before something consequential; seconds > 0 goes ahead unless they stop it',
      ];

  String liveText(Chat c) => [
        '- Mode: LIVE ASSIST. You see the phone screen continuously and talk with the person by voice and text. Their spoken words arrive as messages; your reply text is read aloud, so keep it short and conversational (one to three sentences), no Markdown.',
        '- BE FAST, like a person using the phone: write one short sentence, then the tool blocks. Each block runs the moment you finish writing it, while you keep writing. Chain every step you can predict in ONE reply (e.g. tap the search box, type, press enter, tap the first result) instead of one step per message; only stop to look when you cannot predict the next screen. Prefer exact coordinates from the element list.',
        '- Each message ends with a [Live screen] note with the on-screen elements and their bounds. A screenshot comes with it only when it adds something (a new app, few readable elements); ask with live_look {force: true} when you must see the picture. Call live_look when you need a fresh look after acting.',
        '- KEEP GOING ON YOUR OWN: finish the whole task without waiting for the person between steps. Do not end a reply with a question unless you truly need an answer. When the task is to follow something that changes by itself (a game, a match, a video, a page loading), call live_watch so you are woken on changes and can comment or act straight away.',
        '- Opening an app: use phone_open_app; your cursor leaves this app, goes Home and taps the icon, visibly.',
        '- Show before you do: your cursor glides to every tap (live_tap, live_swipe, phone_tap all move it visibly). Use live_point / live_highlight / live_arrow at the exact element when explaining. Type with live_type, keys with live_key. phone_open_app opens an app by going Home and tapping its icon with your cursor.',
        '- The person can use the phone at the same time and always has priority: if an action is refused because they touched the screen, look again and adapt. If they paused watching or turned actions off, respect it.',
        '- Before sending, posting, buying, paying, deleting or anything hard to undo, the app pauses for the person to review; say what you are about to do. Never type passwords, payment details or one-time codes.',
        if (settings.liveRules.isNotEmpty) ...[
          '- The person\'s Live Assist rules. Follow every one, every time:',
          for (final (i, r) in settings.liveRules.indexed) '  ${i + 1}. $r',
        ],
      ].join('\n');

  // ---- session --------------------------------------------------------------------------

  Future<Map<String, dynamic>> startLive(Chat c) async {
    await refreshPhone();
    if (phone['enabled'] != true) return {'ok': false, 'error': 'Turn on Chat Fusion in Android Settings → Accessibility, then start Live Assist.'};
    final perms = await Native.json('permStatus');
    if (perms['mic'] != true) {
      // Android shows its permission dialog; wait for the answer (up to 20 s) before starting.
      await Native.raw('permRequest', ['mic']);
      for (var i = 0; i < 40; i++) {
        await Future.delayed(const Duration(milliseconds: 500));
        if ((await Native.json('permStatus'))['mic'] == true) break;
      }
    }
    if (c.mode != 'live') setMode(c, 'live');
    // Share the whole screen (Android asks once per session). If the person says no, Live still
    // works with accessibility screenshots, only slower and blind to games and video.
    final share = await Native.async('liveShare', const [], const Duration(minutes: 2));
    final r = await Native.async('liveStart', [jsonEncode({'voice': settings.liveVoice, 'interactive': settings.phoneAct != 'off', 'maxMinutes': settings.liveMinutes})], const Duration(seconds: 15));
    if (r['ok'] != true) return r;
    live
      ..on = true
      ..chatId = c.id
      ..observing = r['observing'] != false
      ..interactive = r['interactive'] != false
      ..muted = r['muted'] == true
      ..started = DateTime.now()
      ..sentVersion = -1
      ..imageApp = ''
      ..shared = share['ok'] == true
      ..heard = ''
      ..status = r['voiceAvailable'] == true || !settings.liveVoice ? 'Listening' : 'Voice unavailable — type instead';
    // Live answers in about a second only without long thinking: use the fast setting while
    // Live runs (ChatGPT provider), and put the chat's own setting back when it ends.
    final fast = useApi ? null : liveFastSetting(c.model, c.effort);
    if (fast != null) {
      live.restore = (c.model, c.effort);
      c.model = fast.$1;
      c.effort = fast.$2;
    }
    push(c, Item(kind: 'note', text: 'Live Assist started${fast != null ? ' · fast replies (${modelById(fast.$1).label}${fast.$2.isEmpty ? '' : ' ${fast.$2}'}) until it ends' : ''} · ${live.shared ? 'sharing the screen' : 'watching with screenshots (screen sharing ${share['cancelled'] == true || share['shared'] == false ? 'not allowed' : 'unavailable'})'}${settings.liveVoice && r['voiceAvailable'] == true ? ' and microphone' : ''}. End it from the pill or the notification.', status: 'live'));
    touch(c);
    return r;
  }

  void endLive([String reason = 'app']) {
    Native.raw('liveEnd');
    _liveEnded(reason, null);
  }

  void _liveEnded(String reason, int? seconds) {
    if (!live.on) return;
    final c = liveChat;
    live.on = false;
    live.shared = false;
    live.watchUntil = null;
    live.heard = '';
    final secs = seconds ?? DateTime.now().difference(live.started ?? DateTime.now()).inSeconds;
    if (c != null) {
      if (c.running) stop(c);
      final why = switch (reason) {
        'person' || 'notification' || 'app' => '',
        'screen off' => ' (screen turned off)',
        'time limit' => ' (time limit)',
        'accessibility off' => ' (phone control was turned off)',
        _ => ' ($reason)',
      };
      final back = live.restore;
      if (back != null) { c.model = back.$1; c.effort = back.$2; live.restore = null; }
      push(c, Item(kind: 'note', text: 'Live Assist ended$why after ${fmtMinutes((secs / 60).ceil())}. Screen sharing and the microphone are off.', status: 'live-end'));
    }
    touch(c);
  }

  void liveToggle(String key) {
    final on = switch (key) { 'observe' => !live.observing, 'interact' => !live.interactive, 'mute' => !live.muted, _ => false };
    Native.raw('liveSet', [key, on]);
  }

  /// Native Live Assist events (see LiveSession.kt).
  bool onLiveEvent(NativeEvent e) {
    final d = e.data;
    switch (e.type) {
      case 'liveHeard':
        final c = liveChat;
        if (c == null) return true;
        final text = '${d['text'] ?? ''}'.trim();
        if (d['final'] != true) { live.heard = text; touch(); return true; }
        live.heard = '';
        if (text.isEmpty) return true;
        Native.raw('liveStopSpeaking');
        if (c.running) {
          steerChat(c, text, interrupt: true);
        } else {
          sendMessage(c, text);
        }
      case 'liveStarted' || 'liveState':
        live.observing = d['observing'] != false;
        live.interactive = d['interactive'] != false;
        live.muted = d['muted'] == true;
        touch();
      case 'liveShare':
        live.shared = d['on'] == true;
        final c = liveChat;
        if (c != null && !live.shared) push(c, Item(kind: 'note', text: 'Screen sharing stopped · Live keeps watching with screenshots.', status: 'live'));
        touch();
      case 'liveEnded':
        _liveEnded('${d['reason'] ?? ''}', (d['seconds'] as num?)?.toInt());
      case 'liveFrame':
        live.frameVersion = (d['version'] as num?)?.toInt() ?? live.frameVersion;
        _liveWatchTick();
      case 'liveSpeaking':
        live.speaking = d['on'] == true;
        touch();
      case 'liveInterrupted':
        live.speaking = false;
        touch();
      case 'liveUserTouch' || 'liveConfirm':
        break;
      default:
        return false;
    }
    return true;
  }

  /// live_watch: a screen change wakes the AI (not while it works, speaks, or the person talks).
  void _liveWatchTick() {
    final c = liveChat, until = live.watchUntil;
    if (c == null || until == null) return;
    final now = DateTime.now();
    if (now.isAfter(until)) { live.watchUntil = null; return; }
    if (c.running || live.speaking || live.heard.isNotEmpty || !live.observing) return;
    if (now.difference(live.lastAuto).inMilliseconds < 4000) return;
    live.lastAuto = now;
    _start(c, '[Live watch: the screen changed. You are watching for: ${live.watchFor.isEmpty ? 'anything relevant' : live.watchFor} (${until.difference(now).inSeconds} s left). Comment in one short sentence or act; reply exactly (quiet) if nothing matters.]');
  }

  // ---- per-turn screen context ----------------------------------------------------------

  /// Appends the [Live screen] note, and queues the screenshot only when the screen changed
  /// since the AI last saw it.
  Future<String> liveContext(Chat c, String payload) async {
    if (!live.on || live.chatId != c.id) return payload;
    final look = await _liveLook(c, force: false);
    return '$payload\n\n${look['note']}';
  }

  Future<Map<String, dynamic>> _liveLook(Chat c, {required bool force}) async {
    final sw = Stopwatch()..start();
    final frame = await Native.async('liveFrame', [force], const Duration(seconds: 10));
    if (frame['paused'] == true) return {'ok': false, 'note': '[Live screen: the person paused screen sharing. Work from what they say, or ask them to resume it.]'};
    if (frame['ok'] != true) return {'ok': false, 'note': '[Live screen: unavailable — ${frame['error'] ?? 'no frame'}]'};
    final version = (frame['version'] as num?)?.toInt() ?? 0;
    final changed = version != live.sentVersion;
    Map<String, dynamic> tree = {};
    if (changed || force) {
      tree = await Native.async('phoneObserve', [160], const Duration(seconds: 10));
      live.nodes = [for (final n in (tree['nodes'] as List? ?? [])) Map<String, dynamic>.from(n as Map)];
      live.app = '${tree['app'] ?? ''}';
    }
    var pictured = false;
    if (changed) {
      final rt = _rt(c);
      // Only the newest screen goes up with the next message: an older queued one is dropped.
      if (rt.liveImage != null) { rt.images.remove(rt.liveImage); rt.liveImage = null; }
      if (liveNeedsPicture(live.nodes, force: force, newApp: live.app != live.imageApp)) {
        rt.liveImage = '${frame['image']}';
        rt.images.add(rt.liveImage!);
        live.imageApp = live.app;
        pictured = true;
      }
      live.sentVersion = version;
    }
    final view = tree['view'] is Map ? tree['view'] : {'width': frame['width'], 'height': frame['height']};
    final note = changed
        ? '[Live screen v$version · ${live.app} · ${view['width']}×${view['height']} · ${pictured ? 'screenshot attached' : 'elements only (no picture, to stay fast: live_look {force: true} for one)'} · ${sw.elapsedMilliseconds} ms]\n${compactTree(live.nodes.take(160).toList())}'
        : '[Live screen v$version: unchanged since you last saw it${live.app.isEmpty ? '' : ' · ${live.app}'}]';
    return {'ok': true, 'changed': changed, 'version': version, 'note': note, 'image': changed ? frame['image'] : null};
  }

  // ---- tools ----------------------------------------------------------------------------

  String describeLive(Map<String, dynamic> a) => switch ('${a['tool']}') {
        'live_look' => 'Look at the screen',
        'live_tap' => 'Tap ${a['what'] ?? '${a['x']}, ${a['y']}'}',
        'live_long_press' => 'Long-press ${a['what'] ?? '${a['x']}, ${a['y']}'}',
        'live_double_tap' => 'Double-tap ${a['what'] ?? '${a['x']}, ${a['y']}'}',
        'live_swipe' => 'Swipe',
        'live_type' => 'Type “${'${a['text']}'.length > 30 ? '${'${a['text']}'.substring(0, 30)}…' : a['text']}”',
        'live_key' => 'Press ${a['key']}',
        'live_point' => 'Point${a['label'] != null ? ': ${a['label']}' : ''}',
        'live_highlight' => 'Highlight${a['label'] != null ? ' ${a['label']}' : ''}',
        'live_arrow' => 'Arrow${a['label'] != null ? ': ${a['label']}' : ''}',
        'live_label' => 'Label “${a['text']}”',
        'live_clear' => 'Clear drawings',
        'live_watch' => _i(a['seconds'], 120) == 0 ? 'Stop watching' : 'Watch${a['for'] != null ? ' for ${a['for']}' : ''}',
        'live_confirm' => 'Ask: ${a['question']}',
        _ => '${a['tool']}',
      };

  Future<Map<String, dynamic>> liveTool(Chat c, Item card, String t, Map<String, dynamic> a) async {
    if (!live.on || live.chatId != c.id) {
      // No separate Live mode needed: the AI starts it when it wants to use it.
      final s = await startLive(c);
      if (!live.on || live.chatId != c.id) return {'ok': false, 'error': 'Could not start Live: ${s['error'] ?? 'unknown'}'};
    }
    Future<Map<String, dynamic>> n(String m, List<Object?> args) => Native.async(m, args, const Duration(seconds: 20));
    Native.raw('liveStatusText', [describeLive(a)]);
    switch (t) {
      case 'live_look':
        final r = await _liveLook(c, force: a['force'] == true);
        card.meta = r['changed'] == true ? 'new screen v${r['version']}' : 'unchanged';
        return {'ok': r['ok'], 'screen': r['note']};
      case 'live_tap' || 'live_long_press' || 'live_double_tap' || 'live_swipe' || 'live_type' || 'live_key':
        return _liveAct(c, card, t, a);
      case 'live_point':
        Native.raw('livePoint', [_n(a['x']), _n(a['y'])]);
        if (a['label'] != null) await n('liveDraw', [jsonEncode({'xy': [_i(a['x'], 0) + 24, _i(a['y'], 0) + 24], 'size': 15, 'text': '${a['label']}'})]);
        return {'ok': true};
      case 'live_highlight':
        final b = a['bounds'];
        if (b is! List || b.length != 4) return {'ok': false, 'error': 'bounds must be [left, top, right, bottom]'};
        Native.raw('livePoint', [((b[0] as num) + (b[2] as num)) / 2, ((b[1] as num) + (b[3] as num)) / 2]);
        final r = await n('liveDraw', [jsonEncode({'xy': liveRect(b), 'size': 5, 'color': a['color'] ?? 'blue'})]);
        if (a['label'] != null) await n('liveDraw', [jsonEncode({'xy': [(b[0] as num).toInt(), ((b[3] as num) + 14).toInt()], 'size': 15, 'text': '${a['label']}', 'color': 'white'})]);
        return r;
      case 'live_arrow':
        final f = a['from'], to = a['to'];
        if (f is! List || to is! List || f.length != 2 || to.length != 2) return {'ok': false, 'error': 'from and to must be [x, y]'};
        final r = await n('liveDraw', [jsonEncode({'xy': liveArrow(f[0], f[1], to[0], to[1]), 'size': 6, 'color': a['color'] ?? 'blue'})]);
        if (a['label'] != null) await n('liveDraw', [jsonEncode({'xy': [(f[0] as num).toInt(), (f[1] as num).toInt()], 'size': 15, 'text': '${a['label']}'})]);
        return r;
      case 'live_label':
        return n('liveDraw', [jsonEncode({'xy': [_i(a['x'], 0), _i(a['y'], 0)], 'size': 15, 'text': '${a['text'] ?? ''}'})]);
      case 'live_clear':
        Native.raw('liveClear');
        return {'ok': true};
      case 'live_watch':
        final secs = _i(a['seconds'], 120).clamp(0, 900);
        live.watchUntil = secs == 0 ? null : DateTime.now().add(Duration(seconds: secs));
        live.watchFor = '${a['for'] ?? ''}';
        live.lastAuto = DateTime.now();
        card.meta = secs == 0 ? 'stopped' : 'for $secs s';
        return {'ok': true, 'watching': secs > 0, 'seconds': secs};
      case 'live_confirm':
        final r = await Native.async('liveConfirm', ['${a['question'] ?? 'Go ahead?'}', _i(a['seconds'], 0).clamp(0, 30)], const Duration(minutes: 5));
        return {'ok': true, 'allowed': r['allowed'] == true};
    }
    return {'ok': false, 'error': 'Unknown live tool $t'};
  }

  Future<Map<String, dynamic>> _liveAct(Chat c, Item card, String t, Map<String, dynamic> a) async {
    if (settings.phoneAct == 'off') return {'ok': false, 'error': 'Acting on the phone is turned off in Settings'};
    if (!live.interactive) return {'ok': false, 'error': 'The person turned off actions. Point or explain instead.'};
    final x = _n(a['x'], -1), y = _n(a['y'], -1);
    // What the action would hit, from the AI's words and from the element under the point.
    final target = [a['what'], if (x >= 0) liveElementAt(live.nodes, x, y), if (t == 'live_key' && a['key'] == 'enter') 'submit']
        .where((v) => v != null && '$v'.isNotEmpty).join(' · ');
    var level = t == 'live_type' ? 0 : liveSensitivity(target);
    if (settings.phoneAct == 'ask') level = level == 0 ? 3 : level;
    if (level != 0) {
      final q = '${describeLive(a)}${target.isNotEmpty && a['what'] == null ? ' ($target)' : ''}?';
      card.status = 'Waiting for you';
      touch(c);
      final r = await Native.async('liveConfirm', [q, level < 0 ? 0 : level], const Duration(minutes: 5));
      if (r['allowed'] != true) {
        _rt(c).denied = true;
        return {'ok': false, 'error': 'The person stopped this: $q Do not retry it another way; ask what they want.'};
      }
    }
    _rt(c).usedPhone = true;
    final before = live.frameVersion;
    final r = switch (t) {
      'live_tap' => await Native.async('liveAct', ['tap', jsonEncode({'x': x.round(), 'y': y.round()})], const Duration(seconds: 15)),
      'live_long_press' => await Native.async('liveAct', ['long_press', jsonEncode({'x': x.round(), 'y': y.round()})], const Duration(seconds: 15)),
      'live_double_tap' => await Native.async('liveAct', ['double_tap', jsonEncode({'x': x.round(), 'y': y.round()})], const Duration(seconds: 15)),
      'live_swipe' => await Native.async('liveAct', ['swipe', jsonEncode({'from_x': _i(a['x1'], 0), 'from_y': _i(a['y1'], 0), 'to_x': _i(a['x2'], 0), 'to_y': _i(a['y2'], 0), 'ms': _i(a['ms'], 300)})], const Duration(seconds: 15)),
      'live_type' => await Native.async('liveType', ['${a['text'] ?? ''}', a['replace'] == true], const Duration(seconds: 15)),
      _ => await Native.async('liveKey', ['${a['key'] ?? ''}'], const Duration(seconds: 15)),
    };
    if (r['ok'] != true) return r;
    // Wait only as long as the app takes to react (not a fixed time): about 180 ms after the
    // screen stops changing, 350 ms if nothing changed, never more than 1.5 s.
    final st = await Native.async('liveSettle', [180, 350, 1500], const Duration(seconds: 5));
    final moved = st['changed'] == true;
    // In a chain of actions only the last one looks at the new screen.
    if (_rt(c).moreCalls) {
      card.meta = '${r['ms'] ?? '?'} ms + ${st['waited'] ?? '?'} ms${moved ? ' · screen changed' : ''}';
      return {'ok': true, 'ms': r['ms'], 'screen_changed': moved};
    }
    final look = await _liveLook(c, force: false);
    card.meta = '${r['ms'] ?? '?'} ms + ${st['waited'] ?? '?'} ms${look['changed'] == true ? ' · screen changed' : ' · no visible change'}';
    return {'ok': true, 'ms': r['ms'], 'screen_changed': look['changed'] == true || moved || live.frameVersion != before, 'screen': look['note']};
  }

  Future<Map<String, dynamic>> liveStats() async => Native.json('liveStats');
}
