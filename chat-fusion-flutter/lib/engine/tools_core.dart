part of 'engine.dart';

const _readOnlyTools = {
  'read', 'find', 'update_plan', 'phone_observe', 'phone_find', 'phone_state', 'phone_wait_for', 'phone_list_apps', 'phone_wait',
  'tool_list', 'tool_inspect', 'tool_logs',
};

bool readOnlyCall(Map<String, dynamic> call) {
  final t = '${call['tool']}';
  if (_readOnlyTools.contains(t)) return true;
  if (t == 'phone_files') return ['list', 'read', 'search', 'info'].contains(call['action']);
  if (t == 'agents') return ['read', 'list'].contains(call['action']);
  return false;
}

const _numberKeys = {'x', 'y', 'x1', 'y1', 'x2', 'y2', 'ms', 'timeout', 'limit', 'max_nodes', 'from', 'to', 'hold_ms', 'delay_ms', 'timeout_ms', 'version', 'timeout_s'};
const _boolKeys = {'screenshot', 'append', 'enter', 'gone', 'dark'};
const _arrayKeys = {'steps', 'permissions', 'names'};
const _objectKeys = {'args', 'input_schema', 'output_schema'};

/// A JSON schema from a tool line such as "phone_tap {x, y} or {text} — …": names without "?"
/// are required unless the line offers alternatives ("or {…}").
Map<String, dynamic> schemaFromLine(String line) {
  final sig = line.split(' — ').first;
  final groups = RegExp(r'\{([^{}]*)\}').allMatches(sig).map((m) => m.group(1)!).toList();
  final props = <String, dynamic>{};
  final required = <String>[];
  for (final g in groups) {
    for (final raw in g.split(',')) {
      final part = raw.trim();
      if (part.isEmpty) continue;
      final name = RegExp(r'^[a-z_0-9]+').stringMatch(part);
      if (name == null) continue;
      final opt = part.contains('?') || groups.length > 1;
      final enumM = RegExp(r':\s*([a-z_]+(\|[a-z_]+)+)').firstMatch(part);
      props[name] = {
        'type': _numberKeys.contains(name) ? 'number' : _boolKeys.contains(name) ? 'boolean' : _arrayKeys.contains(name) ? 'array' : _objectKeys.contains(name) ? 'object' : 'string',
        if (enumM != null) 'enum': enumM.group(1)!.split('|'),
      };
      if (!opt && !required.contains(name)) required.add(name);
    }
  }
  props['chat'] = {'type': 'string', 'description': 'Chat Fusion chat id from your instructions (routes the result to that chat)'};
  return {'type': 'object', 'properties': props, 'required': required, 'additionalProperties': true};
}

extension CoreTools on Engine {
  /// Every tool line the app offers now, for MCP tools/list and argument validation.
  List<String> allToolLines() {
    final fake = Chat(id: 'mcp', projectId: current?.projectId ?? 'scratch')..mode = 'normal';
    return toolLines(fake);
  }

  /// Schema validation for built-in and custom tools (required fields, JSON types, enums).
  String? validateArgs(String t, Map<String, dynamic> a) {
    final custom = customTool(t);
    Map<String, dynamic>? schema;
    if (custom != null) {
      schema = Map<String, dynamic>.from(custom['input'] ?? {});
    } else {
      final line = allToolLines().where((l) => l.startsWith('$t ')).firstOrNull;
      if (line == null) return null; // unknown names are answered by the dispatcher
      schema = schemaFromLine(line);
    }
    final args = custom != null && a['args'] is Map && a.length <= 3 ? Map<String, dynamic>.from(a['args']) : a;
    final props = Map<String, dynamic>.from(schema['properties'] ?? {});
    final errs = <String>[];
    for (final r in (schema['required'] as List? ?? [])) {
      if (args[r] == null || args[r] == '') errs.add('missing "$r"');
    }
    props.forEach((k, d) {
      final v = args[k];
      if (v == null || d is! Map) return;
      final ty = d['type'];
      final okType = switch (ty) {
        'number' => v is num || (v is String && num.tryParse(v) != null),
        'integer' => v is int || (v is String && int.tryParse(v) != null),
        'boolean' => v is bool,
        'array' => v is List,
        'object' => v is Map,
        'string' => v is String || v is num || v is bool,
        _ => true,
      };
      if (!okType) errs.add('"$k" should be $ty');
      if (d['enum'] is List && v is String && !(d['enum'] as List).contains(v)) errs.add('"$k" must be one of ${(d['enum'] as List).join(', ')}');
    });
    return errs.isEmpty ? null : 'Bad arguments for $t: ${errs.join('; ')}';
  }

  Future<Map<String, dynamic>> coreTool(Chat c, Item card, String t, Map<String, dynamic> a) async {
    switch (t) {
      case 'read':
        final p = _inProject(c, a['path']);
        if (await Directory(p).exists()) {
          final list = await Directory(p).list().map((e) => e is Directory ? '${e.uri.pathSegments.reversed.skip(1).first}/' : e.uri.pathSegments.last).toList();
          list.sort();
          card.meta = '${list.length} entries';
          return {'ok': true, 'folder': true, 'entries': list.take(500).toList()};
        }
        final f = File(p);
        if (!await f.exists()) return {'ok': false, 'error': 'not found: ${a['path']}'};
        final lines = (await f.readAsString()).split('\n');
        final from = ((num.tryParse('${a['from'] ?? 1}') ?? 1).toInt()).clamp(1, lines.length);
        final to = ((num.tryParse('${a['to'] ?? lines.length}') ?? lines.length).toInt()).clamp(from, lines.length);
        final text = lines.sublist(from - 1, to).join('\n');
        card.meta = '${lines.length} lines';
        return {'ok': true, 'text': text.length > 60000 ? text.substring(0, 60000) : text, 'lines': lines.length, 'bytes': await f.length()};
      case 'find':
        final root = Directory(_inProject(c, a['path']));
        final name = a['name'] == null ? null : RegExp('^${RegExp.escape('${a['name']}').replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$', caseSensitive: false);
        final text = a['text'] == null ? null : RegExp('${a['text']}');
        final hits = <String>[];
        await for (final e in root.list(recursive: true, followLinks: false)) {
          if (e is! File || hits.length >= 200) continue;
          final base = e.uri.pathSegments.last;
          if (name != null && !name.hasMatch(base)) continue;
          if (text != null) {
            try { if (!text.hasMatch(await e.readAsString())) continue; } catch (_) { continue; }
          }
          hits.add(e.path.substring(Store.workspace.path.length + 1));
        }
        card.meta = '${hits.length} files';
        return {'ok': true, 'files': hits};
      case 'write':
        if (settings.write == 'off') return {'ok': false, 'error': 'Writing is turned off in Settings'};
        final p = _inProject(c, a['path']);
        final content = '${a['content'] ?? ''}';
        if (!await _approve(c, card, 'Write ${a['path']} (${content.split('\n').length} lines)', settings.write)) return {'ok': false, 'error': 'The user denied this'};
        await File(p).parent.create(recursive: true);
        final before = await File(p).exists() ? await File(p).readAsString().catchError((_) => '') : null;
        final rel = p.substring(Store.workspace.path.length + 1);
        _rt(c).originals.putIfAbsent(rel, () => before);
        await File(p).writeAsString(content);
        card.diffs = [diffText(rel, before, content, maxLines: 160)];
        c.touched.add('${a['path']}');
        return {'ok': true, 'written': a['path'], 'bytes': utf8.encode(content).length};
      case 'edit':
        if (settings.write == 'off') return {'ok': false, 'error': 'Writing is turned off in Settings'};
        final f = File(_inProject(c, a['path']));
        final s = await f.readAsString();
        final old = '${a['old'] ?? ''}';
        final n = old.isEmpty ? 0 : old.allMatches(s).length;
        if (n != 1) return {'ok': false, 'error': n == 0 ? 'old text not found' : 'old text occurs $n times; include more context'};
        if (!await _approve(c, card, 'Edit ${a['path']}', settings.write)) return {'ok': false, 'error': 'The user denied this'};
        final after = s.replaceFirst(old, '${a['new'] ?? ''}');
        final rel = f.path.substring(Store.workspace.path.length + 1);
        _rt(c).originals.putIfAbsent(rel, () => s);
        await f.writeAsString(after);
        card.diffs = [diffText(rel, s, after, maxLines: 160)];
        c.touched.add('${a['path']}');
        return {'ok': true, 'edited': a['path']};
      case 'exec':
        return _exec(c, card, a);
      case 'ask_user_to_run':
        card.text = '${a['command'] ?? ''}';
        final ok = await _approve(c, card, 'Step for you: ${a['purpose'] ?? 'run this'}', 'ask');
        _rt(c).denied = false; // skipping a hand-off is an answer, not a denied action
        return ok ? {'ok': true, 'user': 'done', 'note': 'The user says they did it.'} : {'ok': false, 'error': 'The user skipped this step'};
      case 'update_plan':
        c.plan = [for (final s in (a['steps'] as List? ?? [])) if (s is Map) PlanStep('${s['text'] ?? ''}', '${s['status'] ?? 'pending'}')];
        card.meta = '${c.plan.where((s) => s.status == 'completed').length}/${c.plan.length} done';
        touch(c);
        return {'ok': true, 'steps': c.plan.length};
      case 'session_finish':
        c.finished = '${a['summary'] ?? 'Done'}';
        return {'ok': true};
      case 'agents':
        return _agents(c, a);
      case 'theme_set':
        if (!settings.themeTool) return {'ok': false, 'error': 'Theme changes are turned off in Settings'};
        final hex = '${a['accent'] ?? ''}'.replaceFirst('#', '');
        final v = int.tryParse(hex.length == 3 ? hex.split('').map((x) => '$x$x').join() : hex, radix: 16);
        if (v == null || hex.length != 6 && hex.length != 3) return {'ok': false, 'error': 'accent must be a #rrggbb colour'};
        settings.seed = 0xFF000000 | v;
        settings.dynamicColor = false;
        if (a['dark'] is bool) settings.dark = a['dark'];
        touch();
        return {'ok': true, 'accent': '#$hex', 'dark': settings.dark};
      default:
        return {'ok': false, 'error': 'Unknown tool "$t". Use only the tools listed in the first message.'};
    }
  }

  /// exec through NativeBridge (process-tree kill on Stop/timeout, live output), with a Dart fallback.
  Future<Map<String, dynamic>> _exec(Chat c, Item card, Map<String, dynamic> a) async {
    if (settings.exec == 'off') return {'ok': false, 'error': 'Commands are turned off in Settings'};
    final cmd = '${a['command'] ?? ''}';
    if (!await _approve(c, card, 'Run: $cmd', settings.exec)) return {'ok': false, 'error': 'The user denied this'};
    final cwd = _inProject(c, a['cwd']);
    await Directory(cwd).create(recursive: true);
    final secs = ((num.tryParse('${a['timeout'] ?? 120}') ?? 120).toInt()).clamp(1, 600);
    if (Native.available) {
      final rel = cwd.substring(Store.workspace.path.length).replaceFirst(RegExp(r'^/'), '');
      final id = 'x${DateTime.now().microsecondsSinceEpoch}';
      final rt = _rt(c)..execs.add(id);
      _execCards[id] = (c, card);
      try {
        final r = await Native.async('exec', [rel, cmd, secs], null, id);
        if (r['error'] != 'Only available in the Android app') {
          card.meta = '${r['ms'] ?? ''} ms · exit ${r['exitCode']}';
          return {...r, if (r['timedOut'] == true) 'error': 'Timed out after $secs s (killed)', if (r['ok'] == true && r['exitCode'] != 0) 'ok': false,
            if (r['ok'] == true && r['exitCode'] != 0 && r['timedOut'] != true) 'error': 'exit code ${r['exitCode']}'};
        }
      } finally {
        rt.execs.remove(id);
        _execCards.remove(id);
      }
    }
    final proc = await Process.start('/system/bin/sh', ['-c', cmd], workingDirectory: cwd);
    proc.stdin.close();
    final out = StringBuffer(), err = StringBuffer();
    final o = proc.stdout.transform(utf8.decoder).listen((d) { if (out.length < 64000) out.write(d); card.text = out.toString(); touch(c); });
    final e = proc.stderr.transform(utf8.decoder).listen((d) { if (err.length < 16000) err.write(d); });
    var timedOut = false;
    final code = await proc.exitCode.timeout(Duration(seconds: secs), onTimeout: () { timedOut = true; proc.kill(ProcessSignal.sigkill); return -1; });
    await o.cancel();
    await e.cancel();
    return {'ok': !timedOut && code == 0, 'exitCode': code, 'output': out.toString(), 'stderr': err.toString(),
      if (timedOut) 'error': 'Timed out after $secs s (killed)', if (!timedOut && code != 0) 'error': 'exit code $code'};
  }

  // ---- helper chats (subagents): each is its own ChatGPT chat and page, running in parallel.
  Future<Map<String, dynamic>> _agents(Chat c, Map<String, dynamic> a) async {
    if (!settings.workers) return {'ok': false, 'error': 'Helper chats are turned off in Settings'};
    if (c.parent != null) return {'ok': false, 'error': 'Helpers cannot start helpers'};
    final workers = workersOf(c);
    Chat? named(String? n) => workers.where((w) => w.workerName == n).firstOrNull;
    Map<String, dynamic> summary(Chat w, [int clip = 600]) {
      final last = w.items.lastWhere((i) => i.kind == 'assistant', orElse: () => Item(kind: 'assistant')).text;
      final r = w.finished ?? Engine.stripTools(last);
      return {'name': w.workerName, 'status': w.status, 'finished': w.finished != null, 'result': r.length > clip ? '${r.substring(0, clip)}…' : r};
    }
    switch ('${a['action']}') {
      case 'list':
        return {'ok': true, 'helpers': workers.map(summary).toList()};
      case 'spawn':
        final name = '${a['name'] ?? 'helper-${workers.length + 1}'}'.replaceAll(RegExp(r'[^\w-]'), '');
        final task = '${a['task'] ?? ''}';
        if (task.isEmpty) return {'ok': false, 'error': 'task is required'};
        if (named(name) != null) return {'ok': false, 'error': 'A helper named $name exists; use send'};
        if (workers.where((w) => w.running).length >= Engine.maxPages - 1) return {'ok': false, 'error': 'At most ${Engine.maxPages - 1} helpers can run at once; wait for one to finish'};
        final w = newChat(parent: c.id, workerName: name, select: false);
        unawaited(sendMessage(w, task));
        return {'ok': true, 'started': name, 'note': 'It works in parallel. Use agents {"action":"wait"} to collect results.'};
      case 'send':
        final w = named('${a['name']}');
        if (w == null) return {'ok': false, 'error': 'No helper ${a['name']}'};
        final msg = '${a['message'] ?? ''}';
        if (w.running) { steerChat(w, msg); return {'ok': true, 'queued': true}; }
        unawaited(sendMessage(w, msg));
        return {'ok': true, 'sent': true};
      case 'read':
        final w = named('${a['name']}');
        if (w == null) return {'ok': false, 'error': 'No helper ${a['name']}'};
        return {'ok': true, ...summary(w, 8000)};
      case 'wait':
        final names = (a['names'] as List?)?.map((e) => '$e').toSet() ?? (a['name'] != null ? {'${a['name']}'} : null);
        final list = workers.where((w) => names == null || names.contains(w.workerName)).toList();
        final until = DateTime.now().add(Duration(seconds: ((num.tryParse('${a['timeout_s'] ?? 900}') ?? 900).toInt()).clamp(10, 3600)));
        while (list.any((w) => w.running) && DateTime.now().isBefore(until) && !_rt(c).abort) {
          await Future.delayed(const Duration(seconds: 2));
        }
        return {'ok': true, 'done': list.every((w) => !w.running), 'helpers': list.map((w) => summary(w, 4000)).toList()};
      default:
        return {'ok': false, 'error': 'action must be spawn, send, read, list or wait'};
    }
  }
}

/// Live exec output goes to the right tool card.
final Map<String, (Chat, Item)> _execCards = {};
