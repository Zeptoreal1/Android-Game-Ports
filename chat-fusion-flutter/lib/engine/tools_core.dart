part of 'engine.dart';

const _readOnlyTools = {
  'read', 'find', 'update_plan', 'phone_observe', 'phone_find', 'phone_state', 'phone_wait_for', 'phone_list_apps', 'phone_wait',
  'tool_list', 'tool_inspect', 'tool_logs',
};

bool readOnlyCall(Map<String, dynamic> call) {
  final t = '${call['tool']}';
  if (_readOnlyTools.contains(t)) return true;
  if (t == 'phone_media') return call['action'] != 'copy';
  if (t == 'run_code') return true; // sandboxed; saving files back asks separately
  if (t == 'phone_files') return ['list', 'read', 'search', 'info'].contains(call['action']);
  if (t == 'agents') return ['read', 'list'].contains(call['action']);
  return false;
}

const _numberKeys = {'x', 'y', 'x1', 'y1', 'x2', 'y2', 'ms', 'timeout', 'limit', 'max_nodes', 'from', 'to', 'hold_ms', 'delay_ms', 'timeout_ms', 'version', 'timeout_s'};
const _boolKeys = {'direct', 'screenshot', 'append', 'enter', 'gone', 'dark'};
const _arrayKeys = {'steps', 'permissions', 'names', 'verified'};
const _objectKeys = {'args', 'input_schema', 'output_schema', 'colors'};

/// Argument types that differ between operations, per tool. They win over the type a default
/// value in the tool line implies, which wins over the name-based defaults above (so "from" is
/// a line number for read, a point for live_arrow and a path for nothing else).
const toolArgTypes = <String, Map<String, String>>{
  'read': {'from': 'number', 'to': 'number', 'path': 'string'},
  'live_arrow': {'from': 'array', 'to': 'array', 'label': 'string'},
  'live_highlight': {'bounds': 'array', 'label': 'string', 'color': 'string'},
  'phone_media': {'id': 'string', 'to': 'string', 'query': 'string', 'limit': 'integer'},
  'file_download': {'url': 'string', 'name': 'string', 'path': 'string', 'sha256': 'string'},
  'file_import': {'name': 'string', 'path': 'string'},
  'file_open': {'path': 'string'},
  'learn': {'language': 'string', 'action': 'string'},
  'phone_files': {'to': 'string', 'path': 'string', 'name': 'string', 'text': 'string', 'content': 'string'},
  'phone_tap': {'text': 'string'},
  'tool_test': {'args': 'object'},
  'tool_execute': {'args': 'object'},
  'tool_rollback': {'version': 'number'},
  'app_customize': {'colors': 'object', 'background': 'string', 'dim': 'number', 'bubble': 'string', 'accent': 'string', 'font': 'string', 'reset': 'boolean', 'font_scale': 'number', 'radius': 'number', 'dark': 'boolean'},
  'app_mod': {'html': 'string', 'css': 'string', 'js': 'string', 'file': 'string'},
  'app_highlight': {'seconds': 'number', 'target': 'string', 'text': 'string', 'find': 'string', 'tab': 'string'},
  'app_navigate': {'to': 'string'},
  'app_setting': {'value': 'any', 'name': 'string'},
};

String _typeOf(String tool, String name, String part) {
  final t = toolArgTypes[tool]?[name];
  if (t != null) return t;
  final d = RegExp(r'^[a-z_0-9]+\??\s*:\s*(.+)$').firstMatch(part)?.group(1)?.trim();
  if (d != null) {
    if (d == 'true' || d == 'false' || d == 'bool') return 'boolean';
    if (num.tryParse(d) != null || d == 'number') return 'number';
    if (d.startsWith('[')) return 'array';
    if (d.startsWith('{')) return 'object';
    if (d.startsWith('"') || d.contains('|')) return 'string';
  }
  return _numberKeys.contains(name) ? 'number' : _boolKeys.contains(name) ? 'boolean' : _arrayKeys.contains(name) ? 'array' : _objectKeys.contains(name) ? 'object' : 'string';
}

/// A JSON schema from a tool line such as "phone_tap {x, y} or {text} — …": names without "?"
/// are required unless the line offers alternatives ("or {…}").
Map<String, dynamic> schemaFromLine(String line) {
  final sig = line.split(' — ').first;
  final tool = RegExp(r'^[a-z_0-9]+').stringMatch(sig) ?? '';
  // Only top-level {…} groups are argument lists; braces nested inside a value (the step
  // objects of update_plan's "steps: [{text, status}]") describe that value, not arguments.
  final groups = <String>[];
  var depth = 0, start = -1;
  for (var i = 0; i < sig.length; i++) {
    final ch = sig[i];
    if (ch == '{' || ch == '[') {
      if (depth == 0 && ch == '{') start = i + 1;
      depth++;
    } else if (ch == '}' || ch == ']') {
      depth--;
      if (depth == 0 && ch == '}' && start >= 0) { groups.add(sig.substring(start, i)); start = -1; }
    }
  }
  List<String> splitTop(String g) {
    final out = <String>[];
    var d = 0, from = 0;
    for (var i = 0; i < g.length; i++) {
      final ch = g[i];
      if (ch == '{' || ch == '[') d++;
      if (ch == '}' || ch == ']') d--;
      if (ch == ',' && d == 0) { out.add(g.substring(from, i)); from = i + 1; }
    }
    out.add(g.substring(from));
    return out;
  }
  final props = <String, dynamic>{};
  final required = <String>[];
  for (final g in groups) {
    for (final raw in splitTop(g)) {
      final part = raw.trim();
      if (part.isEmpty) continue;
      final name = RegExp(r'^[a-z_0-9]+').stringMatch(part);
      if (name == null) continue;
      final opt = part.contains('?') || groups.length > 1;
      final enumM = RegExp(r'^[a-z_0-9]+\??\s*:\s*([a-z_]+(\|[a-z_]+)+)\s*$').firstMatch(part);
      final type = _typeOf(tool, name, part);
      props[name] = {
        if (type != 'any') 'type': type,
        if (enumM != null && type == 'string') 'enum': enumM.group(1)!.split('|'),
      };
      if (!opt && !required.contains(name)) required.add(name);
    }
  }
  props['chat'] = {'type': 'string', 'description': 'Chat Fusion chat id from your instructions (routes the result to that chat)'};
  return {'type': 'object', 'properties': props, 'required': required, 'additionalProperties': true};
}

/// Reads lines [from]..[to] (1-based, inclusive) of [f] without loading the whole file: lines
/// are streamed, only the asked range is kept, and the reply stops at [maxChars] characters.
/// The result says which lines it holds and, when cut short, where to continue.
Future<Map<String, dynamic>> readLines(File f, {int from = 1, int? to, int maxChars = 60000}) async {
  if (from < 1) from = 1;
  final out = StringBuffer();
  var n = 0, last = 0;
  var cut = false;
  final stream = f.openRead().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter());
  await for (final line in stream) {
    n++;
    if (n < from || (to != null && n > to) || cut) continue;
    if (out.length + line.length + 1 > maxChars) {
      if (last == 0) {
        // One line longer than the limit: send its start.
        out.write(line.substring(0, maxChars));
        last = n;
      }
      cut = true;
      continue;
    }
    if (last > 0) out.write('\n');
    out.write(line);
    last = n;
  }
  final end = to == null ? n : (to < n ? to : n);
  return {
    'ok': true, 'text': out.toString(), 'lines': n, 'bytes': await f.length(),
    'from': from, 'to': last == 0 ? from - 1 : last,
    if (cut) 'truncated': true,
    if (cut) 'next_from': last + 1,
    if (cut) 'note': 'Only lines $from–$last of $end fit ($maxChars characters). Read again with from: ${last + 1}.',
  };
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
    if (custom != null) {
      final errs = schemaErrors(schema, Map<String, dynamic>.from(args)..remove('tool')..remove('chat'));
      return errs.isEmpty ? null : 'Bad arguments for $t: ${errs.join('; ')}';
    }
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
        _ => true, // 'any'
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
        final r = await readLines(f, from: (num.tryParse('${a['from'] ?? 1}') ?? 1).toInt(), to: (num.tryParse('${a['to'] ?? ''}'))?.toInt());
        card.meta = '${r['lines']} lines${r['truncated'] == true ? ' · partial' : ''}';
        return r;
      case 'find':
        final root = Directory(_inProject(c, a['path']));
        final name = a['name'] == null ? null : RegExp('^${RegExp.escape('${a['name']}').replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$', caseSensitive: false);
        final text = a['text'] == null ? null : RegExp('${a['text']}');
        const max = 200;
        final hits = <String>[];
        var more = false, skipped = 0;
        await for (final e in root.list(recursive: true, followLinks: false)) {
          if (e is! File) continue;
          final base = e.uri.pathSegments.last;
          if (name != null && !name.hasMatch(base)) continue;
          if (text != null) {
            // Text search reads at most 4 MB per file; bigger files are counted as skipped.
            if (await e.length() > 4 << 20) { skipped++; continue; }
            try { if (!text.hasMatch(await e.readAsString())) continue; } catch (_) { continue; }
          }
          if (hits.length >= max) { more = true; break; } // enough: stop walking the tree
          hits.add(e.path.substring(Store.workspace.path.length + 1));
        }
        card.meta = '${hits.length}${more ? '+' : ''} files';
        return {'ok': true, 'files': hits, if (more) 'truncated': true, if (more) 'note': 'Stopped at $max matches; narrow the search (path, name or text) to see the rest.',
          if (skipped > 0) 'skipped_large_files': skipped};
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
      case 'run_code':
        var code = '${a['code'] ?? ''}';
        var lang = '${a['language'] ?? ''}';
        if (a['file'] != null && '${a['file']}'.isNotEmpty) {
          final f = File(_inProject(c, '${a['file']}'));
          if (!await f.exists()) return {'ok': false, 'error': 'No file ${a['file']}'};
          code = await f.readAsString();
          if (lang.isEmpty) lang = f.path.endsWith('.py') ? 'python' : 'javascript';
        }
        if (code.trim().isEmpty) return {'ok': false, 'error': 'Give code or file'};
        // Phone or project files go into the sandbox at the same path; `save` paths come back.
        String real(String f) => f.startsWith('/') ? f.replaceFirst(RegExp(r'^/sdcard'), '/storage/emulated/0') : _inProject(c, f);
        final ins = <String, String>{};
        var total = 0;
        for (final f in (a['files'] as List? ?? const [])) {
          final file = File(real('$f'));
          if (!await file.exists()) return {'ok': false, 'error': 'No file $f (phone files need All files access on the Phone page)'};
          final b = await file.readAsBytes();
          total += b.length;
          if (total > 60 << 20) return {'ok': false, 'error': 'files are limited to 60 MB in all'};
          ins['$f'.startsWith('/') ? '$f' : '/project/$f'] = base64Encode(b);
        }
        final outs = [for (final f in (a['save'] as List? ?? const [])) '$f'.startsWith('/') ? '$f' : '/project/$f'];
        final sw = Stopwatch()..start();
        final r = await codeRunner.run(lang.isEmpty ? 'python' : lang, code, files: ins, save: outs,
            timeout: Duration(seconds: ((num.tryParse('${a['timeout'] ?? 120}') ?? 120).toInt()).clamp(5, 600)));
        card.meta = '${r['language'] ?? lang} · ${sw.elapsedMilliseconds} ms';
        final made = r.remove('files');
        if (made is Map && made.isNotEmpty) {
          if (!await _approve(c, card, 'Save ${made.length} file${made.length == 1 ? '' : 's'} from the code: ${made.keys.join(', ')}', 'ask')) {
            return {...r, 'saved': 'The user did not allow saving'};
          }
          final saved = <String>[];
          for (final e in made.entries) {
            final path = '${e.key}'.startsWith('/project/') ? _inProject(c, '${e.key}'.substring(9)) : real('${e.key}');
            try {
              await File(path).parent.create(recursive: true);
              await File(path).writeAsBytes(base64Decode('${e.value}'));
              saved.add('${e.key}');
            } catch (err) {
              r['stderr'] = '${r['stderr'] ?? ''}\nCould not save ${e.key}: $err';
            }
          }
          r['saved'] = saved;
        }
        return r;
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
        // Persistent (until done) is for long, thorough runs: open plan steps block the finish,
        // and the first finish gets one review pass before the run may end.
        if (c.mode == 'always' && !c.timed && c.parent == null) {
          final open = c.plan.where((s) => s.status != 'completed').map((s) => s.text).toList();
          if (open.isNotEmpty) {
            return {'ok': false, 'error': 'Not finished: ${open.length} plan step(s) are still open: ${open.take(8).join('; ')}. Do them (or update_plan if one is no longer needed), then finish.'};
          }
          final rt = _rt(c);
          if (!rt.finishReviewed) {
            rt.finishReviewed = true;
            return {'ok': false, 'review': true, 'error': 'Before finishing, do one review pass. Re-read the user\'s original request line by line and check every detail against what you built. Test it again. Fix anything missing, broken or rough, and improve details that would make it better. If you change anything, keep working. When truly nothing is left, call session_finish again with {summary, verified: [what you checked]}.'};
          }
          final v = a['verified'];
          if (v is! List || v.isEmpty) {
            return {'ok': false, 'error': 'Give verified: a list of what you checked (tests run, features confirmed) with session_finish.'};
          }
        }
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
        final unknown = names?.where((n) => named(n) == null).toList() ?? const [];
        if (unknown.isNotEmpty) {
          return {'ok': false, 'error': 'No helper named ${unknown.join(', ')}', 'helpers': workers.map((w) => w.workerName).toList()};
        }
        if (list.isEmpty) return {'ok': true, 'done': true, 'helpers': const [], 'note': 'There are no helpers to wait for.'};
        final until = DateTime.now().add(Duration(seconds: ((num.tryParse('${a['timeout_s'] ?? 900}') ?? 900).toInt()).clamp(10, 3600)));
        while (list.any((w) => w.running) && DateTime.now().isBefore(until) && !_rt(c).abort) {
          await Future.delayed(const Duration(seconds: 2));
        }
        final done = list.every((w) => !w.running);
        return {'ok': true, 'done': done, if (!done) 'timedOut': !_rt(c).abort, 'helpers': list.map((w) => summary(w, 4000)).toList()};
      default:
        return {'ok': false, 'error': 'action must be spawn, send, read, list or wait'};
    }
  }
}

/// Live exec output goes to the right tool card.
final Map<String, (Chat, Item)> _execCards = {};
