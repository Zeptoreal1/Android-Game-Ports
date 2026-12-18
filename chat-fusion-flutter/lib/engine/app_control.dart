part of 'engine.dart';

/// Places in the app that app_highlight can point at, and the tab each one lives on
/// (0 Chat, 1 Chats, 2 Space, 3 Phone, 4 Tools, 5 Settings). The UI registers a widget for
/// each id; a highlight only reports success once the UI found and showed it.
const appTargets = <String, int>{
  'tab.chat': 0, 'tab.chats': 1, 'tab.space': 2, 'tab.phone': 3, 'tab.tools': 4, 'tab.settings': 5,
  'composer': 0, 'send': 0, 'attach': 0, 'mic': 0, 'model': 0, 'mode': 0,
  'chats.search': 1, 'chats.new': 1,
  'settings.account': 5, 'settings.provider': 5, 'settings.live': 5, 'settings.tasks': 5,
  'settings.permissions': 5, 'settings.appearance': 5, 'settings.customize': 5, 'settings.about': 5,
  'settings.dark': 5, 'settings.wallpaper': 5, 'settings.accent': 5, 'settings.live_rules': 5,
};

const appTabs = {'chat': 0, 'chats': 1, 'space': 2, 'phone': 3, 'tools': 4, 'settings': 5};

/// Settings app_setting may change. The ones that widen what the AI may do always ask the user.
const _appSettingsFree = {'dark', 'dynamicColor', 'autoInstant', 'returnToApp', 'liveVoice', 'defaultMode', 'retryLimit', 'taskMinutes', 'maxRounds', 'alwaysBudget'};
const _appSettingsAsk = {'read', 'write', 'exec', 'phoneSee', 'phoneAct', 'files', 'shizuku', 'workers', 'makeTools', 'themeTool', 'finish'};

/// A request for the UI to ring a target. [done] completes with whether it was shown.
class HighlightRequest {
  HighlightRequest(this.target, this.text, this.seconds, {this.find = '', this.tab});
  final String target;
  /// Words shown on the control to ring (when there is no named target): the smallest visible
  /// text that contains them, and the button, tile or card around it.
  final String find;
  /// The tab to open before looking for [find].
  final int? tab;
  final String text;
  final int seconds;
  final done = Completer<bool>();
}

/// Names app_customize {colors} accepts, each mapped to the Material colour role it sets
/// (every widget paints from these roles). 'pill' and 'pill_accent' style the phone pill.
const colorAliases = <String, String>{
  'buttons': 'primary', 'send': 'primary', 'primary': 'primary', 'switches': 'primary', 'links': 'primary',
  'button_text': 'onPrimary', 'on_primary': 'onPrimary',
  'tonal_buttons': 'primaryContainer', 'primary_container': 'primaryContainer', 'on_primary_container': 'onPrimaryContainer',
  'secondary': 'secondary', 'chips': 'secondaryContainer', 'selected': 'secondaryContainer', 'secondary_container': 'secondaryContainer',
  'chip_text': 'onSecondaryContainer', 'on_secondary_container': 'onSecondaryContainer',
  'tertiary': 'tertiary', 'highlights': 'tertiaryContainer', 'tertiary_container': 'tertiaryContainer', 'on_tertiary_container': 'onTertiaryContainer',
  'surface': 'surface', 'screens': 'surface',
  'nav': 'surfaceContainerHighest', 'tab_bar': 'surfaceContainerHighest',
  'composer': 'surfaceContainerHigh', 'input': 'surfaceContainerHigh', 'replies': 'reply', 'reply_bubble': 'reply', 'reply_bubbles': 'reply',
  'cards': 'surfaceContainerLow', 'sheets': 'surfaceContainerLow',
  'text': 'onSurface', 'muted_text': 'onSurfaceVariant',
  'borders': 'outlineVariant', 'outline': 'outline', 'error': 'error',
  'pill': 'pill', 'pill_accent': 'pillAccent',
};

int? parseHex(Object? v) {
  var hex = '${v ?? ''}'.trim().replaceFirst('#', '');
  if (hex.length == 3) hex = hex.split('').map((x) => '$x$x').join();
  if (hex.length == 6) hex = 'FF$hex';
  if (hex.length != 8) return null;
  return int.tryParse(hex, radix: 16);
}

extension AppControl on Engine {
  List<String> appToolLines() => [
        if (settings.appControl) ...[
          'app_customize {background?, dim?, colors?, font_scale?, font?, radius?, bubble?, accent?, dark?, reset?} — restyle Chat Fusion itself. colors: {name: "#rrggbb" or "none"} paints any part directly (text on it gets a readable colour automatically): buttons (send, filled buttons, switches, selected tab), button_text, tonal_buttons, chips (selected chips and the tab indicator), chip_text, highlights, screens, nav (the bottom tab bar), composer, replies (the reply bubbles; by default they take a soft tint of your bubble colour), cards (and sheets), text, muted_text, borders, error, pill and pill_accent (the floating pill shown over other apps). background: "none", "#rrggbb", "#a,#b[,#c]" (a gradient, top to bottom), a photo or video path in the project (mp4, webm, mov, mkv, 3gp and m4v play muted on a loop), a gallery item such as "image:123" or "video:45" (ids from phone_media list), or "mod:<id>" for an HTML mod; dim 0–0.8 darkens a photo or video background (default 0.25); font_scale 0.8–1.6; font: inter|serif|mono|rounded; radius 4–40 (message bubble corners, default 22); bubble: "#rrggbb" (your messages); reset: true puts everything back',
          'app_mod {action: add|update|remove|list, id?, title?, place?: panel|background|chats, file?, html?, css?, js?} — add HTML/CSS/JavaScript to the app. For anything more than a few lines (a game, a tool, an app) write it as normal project files first with write (e.g. game/index.html, game/game.js, game/style.css; edit them like any code), then app_mod {action, id, file: "game/index.html"}: local <script src> and stylesheet links next to it are inlined. Call update with the same file after each edit. Do not paste a whole game into html. It runs in a sandboxed web view with no access to the app, files or the phone. panel = a card in Settings → Customise (tap to open full screen), chats = a card on top of the Chats tab, background = behind the whole app',
          'app_highlight {target?, find?, tab?, text?, seconds?: 6} — ring ONE specific control with a short label so the user sees exactly where it is. Ring the most specific thing asked about, never a whole section when a control was asked for. Use a named target (${appTargets.keys.join(', ')}; settings.accent = the accent colour swatches) or find: words shown on the control, e.g. {"find": "Reset appearance", "tab": "settings"} (any button, switch, tile or chip on that tab)',
          'app_navigate {to?: ${appTabs.keys.join('|')}, path?} — switch the app to a tab; with path, open that file or folder for the user in the Space tab (a project path, or /sdcard/... for phone storage, which Space shows under Internal storage). Use it when the user says "take me to" a file',
          'app_setting {name, value} — change a setting. Free: ${_appSettingsFree.join(', ')}. Asks the user first: ${_appSettingsAsk.join(', ')}',
        ],
      ];

  Future<Map<String, dynamic>> appTool(Chat c, Item card, String t, Map<String, dynamic> a) async {
    if (!settings.appControl) return {'ok': false, 'error': 'App control is turned off in Settings → Customise'};
    switch (t) {
      case 'app_customize':
        return await _customize(a);
      case 'app_mod':
        return _mod(c, a);
      case 'app_navigate':
        final path = '${a['path'] ?? ''}'.trim();
        final to = appTabs['${a['to'] ?? (path.isNotEmpty ? 'space' : '')}'.toLowerCase()];
        if (to == null) return {'ok': false, 'error': 'to must be one of ${appTabs.keys.join(', ')}'};
        navRequest.value = (to, DateTime.now().microsecondsSinceEpoch);
        if (path.isNotEmpty) {
          // A project file (relative to this chat's project) or phone storage (/sdcard/...).
          final abs = path.startsWith('/') ? path : _inProject(c, path);
          final phonePath = abs.replaceFirst(RegExp(r'^/sdcard'), '/storage/emulated/0');
          if (!FileSystemEntity.isFileSync(phonePath) && !FileSystemEntity.isDirectorySync(phonePath)) return {'ok': false, 'error': 'Nothing at $path'};
          openPath.value = phonePath;
          return {'ok': true, 'opened': path};
        }
        return {'ok': true, 'tab': a['to']};
      case 'app_highlight':
        var target = '${a['target'] ?? ''}';
        final find = '${a['find'] ?? ''}'.trim();
        var text = '${a['text'] ?? ''}';
        final tabName = '${a['tab'] ?? ''}'.toLowerCase();
        if (target.isEmpty && find.isEmpty) return {'ok': false, 'error': 'Give target or find'};
        if (target.isNotEmpty && !appTargets.containsKey(target)) {
          return {'ok': false, 'error': 'Unknown target "$target". Known: ${appTargets.keys.join(', ')}. Or use find with the words on the control.'};
        }
        if (find.isNotEmpty && tabName.isNotEmpty && !appTabs.containsKey(tabName)) {
          return {'ok': false, 'error': 'tab must be one of ${appTabs.keys.join(', ')}'};
        }
        // The swatches only show while wallpaper colours are off: point at that switch instead.
        if (target == 'settings.accent' && settings.dynamicColor) {
          target = 'settings.wallpaper';
          text = 'Turn this off to pick an accent colour';
        }
        final secs = ((num.tryParse('${a['seconds'] ?? 6}') ?? 6).toInt()).clamp(2, 30);
        final req = HighlightRequest(target, text, secs, find: target.isEmpty ? find : '', tab: appTabs[tabName]);
        highlight.value = req;
        final shown = await req.done.future.timeout(const Duration(seconds: 4), onTimeout: () => false);
        card.meta = target.isNotEmpty ? target : '"$find"';
        return shown
            ? {'ok': true, 'target': card.meta, 'seconds': secs}
            : {'ok': false, 'error': target.isNotEmpty ? 'The app could not show "$target" right now (it may be off screen or hidden).'
                : 'Nothing visible shows "$find"${tabName.isEmpty ? ' on this tab' : ' on the $tabName tab'}. Check the words, or name the tab.'};
      case 'app_setting':
        return _setting(c, card, a);
    }
    return {'ok': false, 'error': 'Unknown tool "$t"'};
  }

  Future<Map<String, dynamic>> _customize(Map<String, dynamic> a) async {
    final look = Map<String, dynamic>.from(settings.look);
    final changed = <String>[];
    if (a['reset'] == true) {
      look.clear();
      changed.add('reset');
    }
    if (a.containsKey('background')) {
      final b = '${a['background'] ?? 'none'}'.trim();
      if (b == 'none' || b.isEmpty) {
        look.remove('background');
      } else if (b.startsWith('mod:')) {
        final id = b.substring(4);
        if (!settings.mods.any((m) => m['id'] == id)) return {'ok': false, 'error': 'No mod "$id". Add it with app_mod first.'};
        look['background'] = {'type': 'mod', 'id': id};
      } else if (b.contains('#')) {
        final cols = [for (final p in b.split(',')) parseHex(p)];
        if (cols.isEmpty || cols.any((x) => x == null)) return {'ok': false, 'error': 'background colours must be #rrggbb, separated by commas'};
        look['background'] = cols.length == 1 ? {'type': 'color', 'colors': cols} : {'type': 'gradient', 'colors': cols};
      } else if (RegExp(r'^(gallery:)?(image|video):\d+$').hasMatch(b)) {
        // A photo or video straight from the phone's gallery (ids from phone_media list).
        final r = await mediaCopy(b.replaceFirst('gallery:', ''));
        if (r['ok'] != true) return {'ok': false, 'error': '${r['error'] ?? 'Could not copy $b from the gallery'}', if (r['needs'] != null) 'needs': r['needs']};
        look['background'] = {'type': isVideoPath('${r['path']}') || b.contains('video:') ? 'video' : 'image', 'path': '${r['path']}'};
      } else {
        final f = File(b.startsWith('/') ? b : '${Store.workspace.path}/$b');
        if (!f.existsSync()) return {'ok': false, 'error': 'No photo or video at $b'};
        look['background'] = {'type': isVideoPath(f.path) ? 'video' : 'image', 'path': f.path};
      }
      changed.add('background');
    }
    if (a.containsKey('dim')) {
      final v = num.tryParse('${a['dim']}');
      if (v == null) return {'ok': false, 'error': 'dim must be a number from 0 to 0.8'};
      if (look['background'] is Map) look['background'] = {...look['background'] as Map, 'dim': v.toDouble().clamp(0, .8)};
      changed.add('dim');
    }
    if (a['colors'] is Map) {
      final cols = Map<String, dynamic>.from(look['colors'] is Map ? look['colors'] as Map : const {});
      final bad = <String>[];
      (a['colors'] as Map).forEach((k, v) {
        final role = colorAliases['$k'.toLowerCase().replaceAll(' ', '_').replaceAll('-', '_')];
        if (role == null) { bad.add('$k'); return; }
        if (v == null || v == 'none' || v == '') { cols.remove(role); return; }
        final c = parseHex(v);
        if (c == null) { bad.add('$k'); return; }
        cols[role] = c;
      });
      if (bad.isNotEmpty) return {'ok': false, 'error': 'Unknown colour name or bad #rrggbb: ${bad.join(', ')}. Names: ${colorAliases.keys.join(', ')}'};
      if (cols.isEmpty) { look.remove('colors'); } else { look['colors'] = cols; }
      changed.add('colors');
    } else if (a.containsKey('colors')) {
      return {'ok': false, 'error': 'colors must be an object such as {"buttons": "#ff4081", "nav": "#202020"}'};
    }
    if (a.containsKey('font_scale')) {
      final v = num.tryParse('${a['font_scale']}');
      if (v == null) return {'ok': false, 'error': 'font_scale must be a number'};
      look['fontScale'] = v.toDouble().clamp(.8, 1.6);
      changed.add('font_scale');
    }
    if (a.containsKey('font')) {
      final f = '${a['font']}'.toLowerCase();
      if (!const {'inter', 'serif', 'mono', 'rounded'}.contains(f)) return {'ok': false, 'error': 'font must be inter, serif, mono or rounded'};
      if (f == 'inter') { look.remove('font'); } else { look['font'] = f; }
      changed.add('font');
    }
    if (a.containsKey('radius')) {
      final v = num.tryParse('${a['radius']}');
      if (v == null) return {'ok': false, 'error': 'radius must be a number'};
      look['radius'] = v.toDouble().clamp(4, 40);
      changed.add('radius');
    }
    if (a.containsKey('bubble')) {
      if (a['bubble'] == null || a['bubble'] == 'none') {
        look.remove('bubble');
      } else {
        final v = parseHex(a['bubble']);
        if (v == null) return {'ok': false, 'error': 'bubble must be a #rrggbb colour'};
        look['bubble'] = v;
      }
      changed.add('bubble');
    }
    if (a.containsKey('accent')) {
      final v = parseHex(a['accent']);
      if (v == null) return {'ok': false, 'error': 'accent must be a #rrggbb colour'};
      settings.seed = v;
      settings.dynamicColor = false;
      changed.add('accent');
    }
    if (a['dark'] is bool) { settings.dark = a['dark']; changed.add('dark'); }
    if (changed.isEmpty) return {'ok': false, 'error': 'Nothing to change: give background, dim, colors, font_scale, font, radius, bubble, accent, dark or reset'};
    settings.look = look;
    touch();
    syncNativeLook();
    return {'ok': true, 'changed': changed, 'look': look, 'note': 'The user can undo everything in Settings → Customise → Reset appearance.'};
  }

  Map<String, dynamic> _mod(Chat? c, Map<String, dynamic> a) {
    final action = '${a['action'] ?? 'list'}';
    String brief(Map m) => '${m['id']} (${m['place']}) ${m['title'] ?? ''}';
    if (action == 'list') return {'ok': true, 'mods': [for (final m in settings.mods) brief(m)]};
    final id = '${a['id'] ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]+'), '-');
    final i = settings.mods.indexWhere((m) => m['id'] == id);
    if (action == 'remove') {
      if (i < 0) return {'ok': false, 'error': 'No mod "$id"'};
      settings.mods = [...settings.mods]..removeAt(i);
      final bg = settings.look['background'];
      if (bg is Map && bg['type'] == 'mod' && bg['id'] == id) settings.look = Map.of(settings.look)..remove('background');
      touch();
      return {'ok': true, 'removed': id};
    }
    if (action != 'add' && action != 'update') return {'ok': false, 'error': 'action must be add, update, remove or list'};
    if (id.isEmpty) return {'ok': false, 'error': 'id is required'};
    if (action == 'add' && i >= 0) return {'ok': false, 'error': 'A mod "$id" exists; use action "update"'};
    if (action == 'update' && i < 0) return {'ok': false, 'error': 'No mod "$id"; use action "add"'};
    final old = i >= 0 ? settings.mods[i] : <String, dynamic>{};
    final place = '${a['place'] ?? old['place'] ?? 'panel'}';
    if (!const {'panel', 'background', 'chats'}.contains(place)) return {'ok': false, 'error': 'place must be panel, background or chats'};
    // A mod written as normal project files: the HTML file, with local <script src> and
    // <link rel=stylesheet href> files next to it inlined (the mod view has no file access).
    String? fromFile;
    if (c != null && a['file'] != null && '${a['file']}'.trim().isNotEmpty) {
      final f = File(_inProject(c, '${a['file']}'));
      if (!f.existsSync()) return {'ok': false, 'error': 'No file ${a['file']}. Write it first with write.'};
      fromFile = inlineLocalAssets(f.readAsStringSync(), f.parent.path);
    }
    final m = <String, dynamic>{
      'id': id,
      'title': '${a['title'] ?? old['title'] ?? id}',
      'place': place,
      if (fromFile != null) 'file': '${a['file']}',
      'html': fromFile ?? '${a['html'] ?? old['html'] ?? ''}',
      'css': '${a['css'] ?? old['css'] ?? ''}',
      'js': '${a['js'] ?? old['js'] ?? ''}',
      'on': true,
    };
    final size = (m['html'] as String).length + (m['css'] as String).length + (m['js'] as String).length;
    if (size == 0) return {'ok': false, 'error': 'Give html, css or js'};
    if (size > 300000) return {'ok': false, 'error': 'A mod is limited to 300 000 characters'};
    final list = [...settings.mods];
    if (i >= 0) { list[i] = m; } else { list.add(m); }
    settings.mods = list;
    if (place == 'background') settings.look = Map.of(settings.look)..['background'] = {'type': 'mod', 'id': id};
    touch();
    return {'ok': true, 'mod': brief(m), 'note': place == 'background' ? 'Now shown behind the app.' : 'Shown in ${place == 'chats' ? 'the Chats tab' : 'Settings → Customise'}.'};
  }

  Future<Map<String, dynamic>> _setting(Chat c, Item card, Map<String, dynamic> a) async {
    final name = '${a['name'] ?? ''}';
    final v = a['value'];
    if (!_appSettingsFree.contains(name) && !_appSettingsAsk.contains(name)) {
      return {'ok': false, 'error': 'Not a setting app_setting can change: "$name"'};
    }
    final j = settings.toJson();
    final cur = j[name];
    Object? value = v;
    // Ask/auto/off settings take those words; on/off settings take booleans; numbers take numbers.
    if (cur is bool) {
      value = v is bool ? v : v == 'true' ? true : v == 'false' ? false : null;
    } else if (cur is num) {
      value = num.tryParse('$v')?.toInt();
    } else if (const {'write', 'exec', 'phoneSee', 'phoneAct', 'files', 'shizuku'}.contains(name)) {
      value = const {'ask', 'auto', 'off'}.contains('$v') ? '$v' : null;
    } else if (name == 'defaultMode') {
      value = modes.contains('$v') ? '$v' : null;
    }
    if (value == null) return {'ok': false, 'error': 'Bad value for $name: ${jsonEncode(v)} (now ${jsonEncode(cur)})'};
    if (value == cur) return {'ok': true, 'name': name, 'value': value, 'note': 'Already set'};
    if (_appSettingsAsk.contains(name)) {
      card.text = '$name: ${jsonEncode(cur)} → ${jsonEncode(value)}';
      if (!await _approve(c, card, 'Change the "$name" permission to ${jsonEncode(value)}', 'ask')) {
        return {'ok': false, 'error': 'The user said no'};
      }
    }
    j[name] = value;
    update((x) => x.load(j));
    return {'ok': true, 'name': name, 'value': value};
  }

  /// Reset appearance: the look, mods and accent go back to the stock app.
  void resetAppearance({bool mods = true}) {
    settings.look = {};
    if (mods) settings.mods = [];
    settings.dynamicColor = true;
    touch();
    syncNativeLook();
  }

  /// The phone pill is native: send it the pill colours (0 = the default look).
  void syncNativeLook() {
    final cols = settings.look['colors'] is Map ? settings.look['colors'] as Map : const {};
    String hex(Object? v) => v is int ? '#${v.toRadixString(16).padLeft(8, '0')}' : '';
    Native.raw('phoneBarColors', [hex(cols['pill']), hex(cols['pillAccent'])]);
  }

  void removeMod(String id) => _mod(null, {'action': 'remove', 'id': id});
}

/// Inlines `<script src="x.js">` and `<link rel="stylesheet" href="x.css">` that point to
/// files in [dir] (no http, no ..), so a mod written as several files runs without file access.
String inlineLocalAssets(String html, String dir) {
  String? read(String rel) {
    if (rel.contains('://') || rel.startsWith('//') || rel.contains('..')) return null;
    final f = File('$dir/${rel.split('?').first}');
    return f.existsSync() ? f.readAsStringSync() : null;
  }
  html = html.replaceAllMapped(RegExp(r'''<script([^>]*?)\ssrc=["']([^"']+)["']([^>]*)>\s*</script>''', caseSensitive: false), (m) {
    final js = read(m[2]!);
    return js == null ? m[0]! : '<script${m[1]}${m[3]}>\n${js.replaceAll('</script', '<\\/script')}\n</script>';
  });
  return html.replaceAllMapped(RegExp(r'''<link([^>]*?)href=["']([^"']+\.css)["']([^>]*)>''', caseSensitive: false), (m) {
    if (!RegExp('stylesheet', caseSensitive: false).hasMatch('${m[1]}${m[3]}')) return m[0]!;
    final css = read(m[2]!);
    return css == null ? m[0]! : '<style>\n$css\n</style>';
  });
}

