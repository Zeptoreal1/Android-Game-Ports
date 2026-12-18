part of 'engine.dart';

const _seeTools = {'phone_observe', 'phone_list_apps', 'phone_wait', 'phone_find', 'phone_wait_for', 'phone_state'};

String compactTree(List nodes) => nodes.map((n) {
      final m = Map<String, dynamic>.from(n as Map);
      final d = ((m['d'] as num?) ?? 0).toInt().clamp(0, 8);
      return '[${m['i']}] ${'  ' * d}${m['cls']}${m['text'] != null ? ' "${m['text']}"' : ''}${m['desc'] != null ? ' (${m['desc']})' : ''}'
          '${m['id'] != null ? ' #${m['id']}' : ''} ${(m['b'] as List? ?? []).join(',')}${m['click'] == true ? ' click' : ''}${m['edit'] == true ? ' edit' : ''}'
          '${m['scroll'] == true ? ' scroll' : ''}${m['checked'] != null ? (m['checked'] == true ? ' checked' : ' unchecked') : ''}${m['focus'] == true ? ' focused' : ''}';
    }).join('\n');

String fmtBytes(num n) => n > 1e9 ? '${(n / 1e9).toStringAsFixed(1)} GB' : n > 1e6 ? '${(n / 1e6).toStringAsFixed(1)} MB' : n > 1e3 ? '${(n / 1e3).round()} KB' : '${n.toInt()} B';

double _n(Object? v, [double d = 0]) => v is num ? v.toDouble() : double.tryParse('$v') ?? d;
int _i(Object? v, int d) => v is num ? v.toInt() : int.tryParse('$v') ?? d;

extension PhoneTools on Engine {
  Future<void> refreshPhone() async {
    final p = await Native.raw('phoneStatus');
    if (p is String) phone = Native.decode(p);
    shz = await Native.json('shizukuStatus');
    final m = await Native.raw('mcpStatus');
    if (m is String) mcp = Native.decode(m);
    files = await Native.json('sdStatus');
    touch();
  }

  List<String> phoneToolLines() {
    final s = settings, out = <String>[];
    if (phoneOn) {
      if (s.phoneSee != 'off') {
        out.addAll([
          'phone_observe {screenshot?: true, max_nodes?: 250} — read what is on the phone screen: on-screen elements with bounds [left,top,right,bottom], and a screenshot attached to the next message',
          'phone_list_apps {} — installed apps',
        ]);
      }
      if (s.phoneAct != 'off') {
        out.addAll([
          'phone_tap {x, y} or {text} — tap a point (view coordinates, 720 px wide like the screenshot) or the element showing that text',
          'phone_long_press {x, y}', 'phone_swipe {x1, y1, x2, y2, ms?} — swipe/scroll', 'phone_type {text, append?: false, enter?: false} — type into the focused field',
          'phone_key {key: back|home|recents|notifications|quick_settings|enter}', 'phone_open_app {name, direct?: false} — open an app by name or package the way a person would: Home, then your cursor glides to its icon and taps it (the app drawer if needed). direct: true launches it instantly without the icon. "Chat Fusion" returns to this app',
          'phone_wait {ms} — wait up to 10000 ms for the screen to settle', 'phone_double_tap {x, y}',
          'phone_drag {x1, y1, x2, y2, hold_ms?: 600, ms?: 500} — press, hold, then move (drag and drop, sliders)',
          'phone_sequence {steps: [{tool:"phone_tap",...}, ...], delay_ms?: 300} — up to 20 phone actions in a row, stopping at the first failure',
        ]);
      }
      if (s.phoneSee != 'off') {
        out.addAll([
          'phone_find {text, limit?: 10} — find on-screen elements by text, description or id; returns bounds and center',
          'phone_wait_for {text, gone?: false, timeout_ms?: 8000} — wait until an element with that text appears (or disappears)',
          'phone_state {} — foreground app, screen size, orientation, battery, network, free storage',
        ]);
      }
    }
    if (s.files != 'off' && files['granted'] == true) {
      out.add("phone_files {action: list|read|write|mkdir|move|search|info|delete, path, content?, to?, name?, text?} — the phone's shared storage (/sdcard). search takes a glob name and/or regex text. delete always asks the user.");
    }
    if (s.files != 'off') {
      out.add('phone_media {action: list|copy|allow, kind?: image|video|any, limit?: 60, query?, id?, to?} — the phone gallery (photos and videos). list gives ids such as "image:123" with name, size, date, width/height and video length (query filters by name); copy {id, to?} copies one into the project (to: a folder or file path; default media/), so you can read it, edit it or use it as a background with app_customize {background: "<path or id>"}; allow shows Android\'s permission dialog to the user if the gallery is not allowed yet.');
    }
    if (s.shizuku != 'off' && shz['granted'] == true) {
      out.add("shizuku_exec {command, timeout?: 60} — run a shell command as Android's ${shz['as'] ?? 'shell'} user through Shizuku: input tap/swipe/text, screencap, am start, pm list packages, pm grant, settings, cmd, dumpsys. Destructive commands only when the user asked for exactly that.");
    }
    return out;
  }

  String describePhone(Map<String, dynamic> c) => switch ('${c['tool']}') {
        'phone_observe' => 'Look at the screen${c['screenshot'] == false ? '' : ' and take a screenshot'}',
        'phone_list_apps' => 'List installed apps',
        'phone_wait' => 'Wait ${c['ms'] ?? 1000} ms',
        'phone_tap' => c['text'] != null ? 'Tap “${c['text']}”' : 'Tap at ${c['x']}, ${c['y']}',
        'phone_long_press' => 'Long-press at ${c['x']}, ${c['y']}',
        'phone_swipe' => 'Swipe ${c['x1']},${c['y1']} → ${c['x2']},${c['y2']}',
        'phone_type' => 'Type “${'${c['text']}'.length > 40 ? '${'${c['text']}'.substring(0, 40)}…' : c['text']}”',
        'phone_key' => 'Press ${c['key']}',
        'phone_open_app' => 'Open ${c['name'] ?? c['package']}',
        'phone_double_tap' => 'Double-tap at ${c['x']}, ${c['y']}',
        'phone_drag' => 'Drag ${c['x1']},${c['y1']} → ${c['x2']},${c['y2']}',
        'phone_sequence' => 'Run ${(c['steps'] as List?)?.length ?? 0} phone actions',
        'phone_find' => 'Find “${c['text']}” on screen',
        'phone_wait_for' => 'Wait for “${c['text']}”',
        'phone_state' => 'Read the phone state',
        'phone_media' => c['action'] == 'copy' ? 'Copy ${c['id']} from the gallery' : 'Look through the gallery',
        _ => '${c['tool']}',
      };

  Future<Map<String, dynamic>> phoneTool(Chat c, Item card, String t, Map<String, dynamic> a) async {
    if (t == 'phone_files') return _filesTool(c, card, a);
    if (t == 'phone_media') return _mediaTool(c, card, a);
    if (t == 'shizuku_exec') return _shizukuTool(c, card, a);
    await refreshPhone();
    final see = _seeTools.contains(t);
    final shizukuShot = t == 'phone_observe' && a['screenshot'] != false && shz['granted'] == true;
    if (phone['enabled'] != true && !shizukuShot) {
      card.meta = 'needs-accessibility';
      return {'ok': false, 'error': t == 'phone_observe'
          ? 'Phone control is off, so no screenshot. The user must turn on "Chat Fusion 4 phone control" in Android Settings → Accessibility (or start Shizuku and allow Chat Fusion). Tell the user this in one sentence.'
          : 'Phone control is off. The user must turn on "Chat Fusion 4 phone control" in Android Settings → Accessibility. Tell the user this in one sentence.'};
    }
    final level = see ? settings.phoneSee : settings.phoneAct;
    if (level == 'off') return {'ok': false, 'error': '${see ? 'Seeing the screen' : 'Acting on the phone'} is turned off in Settings'};
    final what = describePhone(a);
    if (!await _approve(c, card, what, level)) return {'ok': false, 'error': 'The user denied this'};
    _rt(c).usedPhone = true;
    Native.raw('phoneBar', [what]);
    return _phoneExec(c, card, a);
  }

  Future<Map<String, dynamic>> _phoneExec(Chat c, Item card, Map<String, dynamic> a) async {
    final waitMs = _i(a['ms'], 0) + _i(a['timeout_ms'], 0);
    Future<Map<String, dynamic>> n(String m, [List<Object?> args = const []]) =>
        Native.async(m, args, Duration(seconds: m == 'phoneWaitFor' ? 20 + waitMs ~/ 1000 : 25));
    switch ('${a['tool']}') {
      case 'phone_observe':
        final sw = Stopwatch()..start();
        final a11y = phone['enabled'] == true;
        final shotF = a['screenshot'] == false ? null : a11y ? n('phoneScreenshot') : n('shizukuScreenshot');
        final tree = a11y ? await n('phoneObserve', [_i(a['max_nodes'], 250).clamp(1, 600)]) : {'ok': false, 'error': 'Phone control (accessibility) is off, so only the screenshot is available'};
        var shot = await shotF;
        // Accessibility screenshots fail in some apps and on some phones: try Shizuku, if allowed.
        if (shot != null && shot['ok'] != true && a11y && shz['granted'] == true) {
          final s2 = await n('shizukuScreenshot');
          shot = s2['ok'] == true ? s2 : {'ok': false, 'error': '${shot['error']}; ${s2['error']}'};
        }
        if (shot != null && shot['ok'] == true) {
          _rt(c).images.add('${shot['image']}');
          card.image = '${shot['thumb']}';
        }
        final nodes = (tree['nodes'] as List?) ?? [];
        final treeOk = tree['ok'] != false, shotOk = shot?['ok'] == true;
        // When only the screenshot worked, its own metadata (app, size, how it was taken)
        // fills in; fields neither source has are reported as unavailable.
        final app = tree['app'] ?? (shotOk ? shot!['app'] : null);
        final view = tree['view'] ?? (shotOk ? {'width': shot!['width'], 'height': shot['height']} : null);
        final mode = shotOk ? '${shot!['mode'] ?? (a11y ? 'accessibility' : 'shizuku')}' : null;
        card.meta = '${treeOk ? '${nodes.length} elements' : 'screenshot only'}${mode == 'shizuku' || (!a11y && shotOk) ? ' · via Shizuku' : ''}${app != null ? ' · $app' : ''} · ${sw.elapsedMilliseconds} ms';
        if (shot != null && !shotOk && !treeOk) card.meta = 'needs-accessibility';
        return {
          'ok': treeOk || shotOk, 'app': app ?? 'unavailable', 'view': view ?? 'unavailable',
          if (mode != null) 'capture': mode,
          'screen': tree['ok'] == false ? tree['error'] : compactTree(nodes),
          'screenshot': shot == null ? 'not requested' : shot['ok'] == true ? 'attached to this message (${shot['width']}×${shot['height']}, ${shot['ms']} ms)' : shot['error'],
          if (shot != null && shot['ok'] == true) ...{'image': shot['image'], 'thumb': shot['thumb']},
        };
      case 'phone_list_apps':
        final r = await n('phoneListApps');
        card.meta = '${(r['apps'] as List?)?.length ?? 0} apps';
        return r;
      case 'phone_wait':
        await Future.delayed(Duration(milliseconds: _i(a['ms'], 1000).clamp(100, 10000)));
        return {'ok': true};
      case 'phone_tap':
        if (a['text'] != null) return n('phoneClickText', ['${a['text']}']);
        return n('phoneTap', [_n(a['x']), _n(a['y']), 60]);
      case 'phone_long_press':
        return n('phoneTap', [_n(a['x']), _n(a['y']), 700]);
      case 'phone_swipe':
        return n('phoneSwipe', [_n(a['x1']), _n(a['y1']), _n(a['x2']), _n(a['y2']), _i(a['ms'], 350)]);
      case 'phone_type':
        return n('phoneType', ['${a['text'] ?? ''}', a['append'] == true, a['enter'] == true]);
      case 'phone_key':
        return n('phoneKey', ['${a['key'] ?? ''}']);
      case 'phone_open_app':
        final r = await n(a['direct'] == true ? 'phoneOpenAppDirect' : 'phoneOpenApp', ['${a['name'] ?? a['package'] ?? ''}']);
        if (r['how'] != null) card.meta = '${r['how']}';
        return r;
      case 'phone_double_tap':
        return n('phoneDoubleTap', [_n(a['x']), _n(a['y'])]);
      case 'phone_drag':
        return n('phoneDrag', [_n(a['x1']), _n(a['y1']), _n(a['x2']), _n(a['y2']), _i(a['hold_ms'], 600), _i(a['ms'], 500)]);
      case 'phone_find':
        final r = await n('phoneFind', ['${a['text'] ?? a['query'] ?? ''}', _i(a['limit'], 10)]);
        card.meta = '${r['count'] ?? 0} matches';
        return r;
      case 'phone_wait_for':
        return n('phoneWaitFor', ['${a['text'] ?? ''}', a['gone'] == true, _i(a['timeout_ms'], 8000)]);
      case 'phone_state':
        return n('phoneState');
      case 'phone_sequence':
        final steps = (a['steps'] as List? ?? []).take(20).toList();
        final out = <Map<String, dynamic>>[];
        final sw = Stopwatch()..start();
        for (var i = 0; i < steps.length; i++) {
          final st = Map<String, dynamic>.from(steps[i] as Map);
          if (!'${st['tool']}'.startsWith('phone_') || st['tool'] == 'phone_sequence') { out.add({'ok': false, 'error': 'step $i: only phone_* tools'}); break; }
          if (_rt(c).abort) { out.add({'ok': false, 'error': 'Stopped'}); break; }
          Native.raw('phoneBar', ['Chat Fusion · ${i + 1}/${steps.length} · ${describePhone(st)}']);
          final r = await _phoneExec(c, card, st)..remove('thumb');
          out.add({'step': i, 'tool': st['tool'], ...r});
          if (r['ok'] == false) break;
          if (i < steps.length - 1) await Future.delayed(Duration(milliseconds: _i(a['delay_ms'], 200).clamp(0, 3000)));
        }
        card.meta = '${out.length}/${steps.length} steps · ${sw.elapsedMilliseconds} ms';
        return {'ok': out.length == steps.length && out.every((r) => r['ok'] != false), 'ran': out.length, 'of': steps.length, 'results': out};
      default:
        return {'ok': false, 'error': 'Unknown phone tool ${a['tool']}'};
    }
  }

  Future<Map<String, dynamic>> _mediaTool(Chat c, Item card, Map<String, dynamic> a) async {
    if (settings.files == 'off') return {'ok': false, 'error': 'Phone files and media are turned off in Settings'};
    final act = '${a['action'] ?? 'list'}';
    switch (act) {
      case 'allow':
        if ((await Native.json('permStatus'))['media'] == true) return {'ok': true, 'allowed': true};
        await Native.raw('permRequest', ['media']);
        for (var i = 0; i < 40; i++) {
          await Future.delayed(const Duration(milliseconds: 500));
          if ((await Native.json('permStatus'))['media'] == true) return {'ok': true, 'allowed': true};
        }
        return {'ok': false, 'error': 'The user has not allowed photos and videos (Android asked them).'};
      case 'list':
        final r = await mediaList(kind: '${a['kind'] ?? 'any'}', limit: _i(a['limit'], 60).clamp(1, 300), query: '${a['query'] ?? ''}');
        if (r['needs'] == 'media') {
          return {'ok': false, 'error': 'Photos and videos are not allowed yet. Call phone_media {action: "allow"} to show Android\'s dialog, or ask the user to open + → Photos and tap Allow access.'};
        }
        card.meta = '${(r['items'] as List?)?.length ?? 0} items';
        return r;
      case 'copy':
        final id = '${a['id'] ?? ''}'.replaceFirst('gallery:', '');
        if (!RegExp(r'^(image|video):\d+$').hasMatch(id)) return {'ok': false, 'error': 'id must be one from phone_media list, such as "image:123"'};
        final to = '${a['to'] ?? 'media'}';
        final dest = _inProject(c, to);
        if (!await _approve(c, card, 'Copy $id from your gallery to $to', settings.files)) return {'ok': false, 'error': 'The user denied this'};
        final r = await mediaCopy(id, dest);
        if (r['ok'] == true) {
          final ws = Store.workspace.path;
          final p = '${r['path']}';
          card.meta = p.startsWith(ws) ? p.substring(ws.length + 1) : p;
          return {...r, 'path': card.meta};
        }
        return r;
    }
    return {'ok': false, 'error': 'action must be list, copy or allow'};
  }

  Future<Map<String, dynamic>> _filesTool(Chat c, Item card, Map<String, dynamic> a) async {
    if (settings.files == 'off') return {'ok': false, 'error': 'Phone files are turned off in Settings'};
    files = await Native.json('sdStatus');
    if (files['granted'] != true) return {'ok': false, 'error': 'Full file access is not granted. The user can allow it on the Phone page.'};
    final act = '${a['action'] ?? 'list'}';
    final path = '${a['path'] ?? '/sdcard'}';
    if (act == 'delete') {
      final info = await Native.json('sdInfo', [path]);
      if (info['ok'] != true) return info;
      final what = 'DELETE ${info['path']}${info['dir'] == true ? ' (folder, ${info['files']} files, ' : ' ('}${fmtBytes(info['bytes'] ?? 0)})';
      if (!await _approve(c, card, what, 'ask')) return {'ok': false, 'error': 'The user denied this delete'};
      return Native.json('sdDelete', [path]);
    }
    const writes = {'write', 'mkdir', 'move'};
    if (writes.contains(act) && !await _approve(c, card, '${act[0].toUpperCase()}${act.substring(1)} $path${act == 'move' ? ' → ${a['to']}' : ''}', settings.files)) {
      return {'ok': false, 'error': 'The user denied this'};
    }
    switch (act) {
      case 'list': return Native.json('sdList', [path]);
      case 'read': return Native.json('sdRead', [path]);
      case 'info': return Native.json('sdInfo', [path]);
      case 'mkdir': return Native.json('sdMkdir', [path]);
      case 'write': return Native.json('sdWrite', [path, '${a['content'] ?? ''}']);
      case 'move': return Native.json('sdMove', [path, '${a['to'] ?? ''}']);
      case 'search': return Native.async('sdSearch', [path, '${a['name'] ?? ''}', '${a['text'] ?? ''}'], const Duration(seconds: 60));
    }
    return {'ok': false, 'error': 'action must be list, read, write, mkdir, move, search, info or delete'};
  }

  Future<Map<String, dynamic>> _shizukuTool(Chat c, Item card, Map<String, dynamic> a) async {
    if (settings.shizuku == 'off') return {'ok': false, 'error': 'Shizuku is turned off in Settings'};
    shz = await Native.json('shizukuStatus');
    if (shz['granted'] != true) {
      return {'ok': false, 'error': shz['running'] == true ? 'Chat Fusion has no Shizuku permission yet. The user can allow it on the Phone page.' : 'Shizuku is not running on this phone.'};
    }
    final cmd = '${a['command'] ?? ''}'.trim();
    if (cmd.isEmpty) return {'ok': false, 'error': 'command is required'};
    if (!await _approve(c, card, 'Shizuku (${shz['as'] ?? 'shell'}): $cmd', settings.shizuku)) return {'ok': false, 'error': 'The user denied this command'};
    final r = await Native.async('shizukuExec', [cmd, _i(a['timeout'], 60).clamp(1, 300)]);
    card.text = '${r['output'] ?? r['stdout'] ?? ''}';
    return r;
  }

  /// Screenshot latency on this phone: the optimised capture path against the pre-4.1 path.
  /// Android allows about one screenshot per second, so runs are spaced 1.1 s apart.
  Future<Map<String, dynamic>> benchmarkScreenshots({int runs = 5}) async {
    Future<List<int>> series(String m) async {
      final out = <int>[];
      for (var i = 0; i < runs; i++) {
        await Future.delayed(const Duration(milliseconds: 1100));
        final r = await Native.async(m, const [], const Duration(seconds: 20));
        if (r['ok'] != true) throw Exception(r['error'] ?? 'screenshot failed');
        out.add(((r['ms'] as num?) ?? 0).toInt());
      }
      return out..sort();
    }
    try {
      final before = await series('phoneScreenshotLegacy');
      final after = await series('phoneScreenshot');
      int med(List<int> l) => l[l.length ~/ 2];
      return {'ok': true, 'runs': runs, 'beforeMs': before, 'afterMs': after, 'beforeMedian': med(before), 'afterMedian': med(after)};
    } catch (e) {
      return {'ok': false, 'error': '$e'.replaceFirst('Exception: ', '')};
    }
  }
}

/// Shared-storage access state (All files access), refreshed with the phone status.
Map<String, dynamic> files = {};
