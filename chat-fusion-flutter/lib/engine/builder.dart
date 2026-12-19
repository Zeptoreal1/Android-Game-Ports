part of 'engine.dart';

/// AI Tool Builder, ported from the web-view app (tools.js). A custom tool is a WORKFLOW (a list
/// of existing tool calls with {{templates}}) or a SCRIPT (JavaScript in a sandbox WebView with no
/// network and no app bridge except call(tool, args), which goes through runTool — the same
/// permissions and approvals as any ChatGPT tool call). Lifecycle: create → validate → test →
/// register (the user approves) → enabled; every edit disables it again.
const tbMgmt = ['tool_create', 'tool_edit', 'tool_test', 'tool_validate', 'tool_register', 'tool_execute', 'tool_list', 'tool_inspect',
  'tool_enable', 'tool_disable', 'tool_delete', 'tool_rollback', 'tool_export', 'tool_import', 'tool_logs'];
final tbNever = {...tbMgmt, 'update_plan', 'session_finish', 'agents', 'theme_set', 'app_customize', 'app_mod', 'app_highlight', 'app_navigate', 'app_setting'};
final _tbName = RegExp(r'^[a-z][a-z0-9_]{2,39}$');
const _tbMaxSteps = 30, _tbMaxCode = 30000, _tbMaxVersions = 20, _tbMaxDepth = 3, _tbMaxLogs = 60;
const _builtinExtra = ['shizuku_exec', 'run_code', 'read', 'find', 'write', 'edit', 'exec', 'ask_user_to_run', 'update_plan', 'agents', 'session_finish',
  'phone_observe', 'phone_list_apps', 'phone_tap', 'phone_long_press', 'phone_swipe', 'phone_type', 'phone_key', 'phone_open_app', 'phone_wait',
  'phone_double_tap', 'phone_drag', 'phone_sequence', 'phone_find', 'phone_wait_for', 'phone_state', 'phone_files', 'phone_media', 'theme_set'];

String _clip(String s, int n) => s.length > n ? '${s.substring(0, n)}…' : s;

Object? _lookup(Map<String, dynamic> ctx, String path) {
  final parts = path.split('.');
  Object? cur = ctx.containsKey(parts.first) ? ctx : ctx['args'];
  for (final p in parts) {
    if (cur is Map) { cur = cur[p]; } else if (cur is List) { cur = int.tryParse(p) != null && int.parse(p) < cur.length ? cur[int.parse(p)] : null; } else { return null; }
  }
  return cur;
}

Object? fillTemplate(Object? v, Map<String, dynamic> ctx) {
  if (v is String) {
    final whole = RegExp(r'^\{\{\s*([^}]+?)\s*\}\}$').firstMatch(v);
    if (whole != null) return _lookup(ctx, whole.group(1)!);
    return v.replaceAllMapped(RegExp(r'\{\{\s*([^}]+?)\s*\}\}'), (m) {
      final x = _lookup(ctx, m.group(1)!);
      return x == null ? '' : x is Map || x is List ? jsonEncode(x) : '$x';
    });
  }
  if (v is List) return v.map((x) => fillTemplate(x, ctx)).toList();
  if (v is Map) return {for (final e in v.entries) '${e.key}': fillTemplate(e.value, ctx)};
  return v;
}

extension ToolBuilder on Engine {
  List<Map<String, dynamic>> get customTools => settings.customTools;
  Map<String, dynamic>? customTool(String name) => customTools.where((t) => t['name'] == name).firstOrNull;
  List<Map<String, dynamic>> get liveTools => customTools.where((t) => t['enabled'] == true && t['status'] == 'registered').toList();

  Set<String> builtinNames() {
    final fake = Chat(id: 'x');
    final saved = settings.customTools;
    settings.customTools = [];
    try {
      return {...toolLines(fake).map((l) => l.split(' ').first), ...tbMgmt, ..._builtinExtra};
    } finally {
      settings.customTools = saved;
    }
  }

  List<String> builderToolLines() => [
        if (settings.makeTools) ...[
          'tool_create {name, description, input_schema, output_schema?, permissions?, steps? , code?} — build a NEW reusable tool: workflow steps [{"tool": "...", ...}] can use {{param}}, {{steps.N.result.field}}, {{prev.field}}; or JS code run in a sandbox (no network) as an async function body with `args`, `await call(tool, args)`, `log(...)`, `sleep(ms)` that returns the result. permissions = tool names it may call',
          'tool_edit {name, …fields} · tool_validate {name} · tool_test {name, args} (side effects ask the user) · tool_register {name} (needs a passing test; the user approves)',
          'tool_execute {name, args} · tool_list {} · tool_inspect {name} · tool_enable / tool_disable / tool_delete {name} · tool_rollback {name, version} · tool_export {name} · tool_import {json} · tool_logs {name?, limit?}',
        ],
        for (final x in liveTools)
          '${x['name']} {${(Map<String, dynamic>.from(x['input']?['properties'] ?? {})).entries.map((e) => '${e.key}${((x['input']?['required'] as List?) ?? []).contains(e.key) ? '' : '?'}').join(', ')}} — ${x['description']} (custom tool v${x['version']})',
      ];

  void _tbLog(String name, Map<String, dynamic> e) {
    final l = toolLogs.putIfAbsent(name, () => []);
    l.insert(0, {'t': DateTime.now().millisecondsSinceEpoch, ...e});
    if (l.length > _tbMaxLogs) l.removeRange(_tbMaxLogs, l.length);
  }

  Map<String, dynamic> _normalize(Map<String, dynamic> d, [Map<String, dynamic>? prev]) {
    final t = prev == null ? <String, dynamic>{'versions': [], 'enabled': false, 'version': 0} : jsonDecode(jsonEncode(prev)) as Map<String, dynamic>;
    if (d['name'] != null) t['name'] = '${d['name']}'.trim();
    if (d['description'] != null) t['description'] = _clip('${d['description']}', 600);
    final schema = d['input_schema'] ?? d['inputSchema'];
    if (schema is Map) {
      t['input'] = Map<String, dynamic>.from(schema);
    } else if (d['params'] is List && t['input'] == null) {
      t['input'] = {'type': 'object', 'properties': {for (final p in d['params']) '$p': {'type': 'string'}}, 'required': [for (final p in d['params']) '$p']};
    }
    t['input'] ??= {'type': 'object', 'properties': {}, 'required': []};
    final out = d['output_schema'] ?? d['outputSchema'];
    if (out is Map) { t['output'] = Map<String, dynamic>.from(out); } else { t['output'] ??= {'type': 'object', 'description': 'Tool result'}; }
    if (d['steps'] is List) { t['kind'] = 'workflow'; t['impl'] = d['steps']; }
    if (d['code'] != null) { t['kind'] = 'script'; t['impl'] = '${d['code']}'; }
    final perms = d['permissions'] ?? d['perms'];
    if (perms is List) {
      t['perms'] = perms.map((e) => '$e').toList();
      t['permsInferred'] = false;
    } else if (t['perms'] == null || (t['permsInferred'] == true && d['steps'] is List)) {
      // Not given: proposed from the workflow's steps, and proposed again whenever the steps
      // change (explicit permissions are never replaced). Registering still needs the user's OK.
      t['perms'] = t['kind'] == 'workflow' && t['impl'] is List ? {for (final s in t['impl'] as List) if (s is Map && s['tool'] != null) '${s['tool']}'}.toList() : <String>[];
      t['permsInferred'] = true;
    }
    if (d['timeout_ms'] != null) t['timeoutMs'] = _i(d['timeout_ms'], 20000).clamp(500, 600000);
    if (d['approve_each_run'] != null) t['approveEachRun'] = d['approve_each_run'] == true;
    t['version'] = (t['version'] as int? ?? 0) + 1;
    t['status'] = 'draft';
    t['enabled'] = false;
    t['validation'] = null;
    t['test'] = null;
    t['updated'] = DateTime.now().millisecondsSinceEpoch;
    t['note'] = '${d['note'] ?? (prev != null ? 'edited' : 'created')}';
    return t;
  }

  Future<Map<String, dynamic>> _validate(Map<String, dynamic> t) async {
    final errors = <String>[], warnings = <String>[];
    final builtin = builtinNames();
    final name = '${t['name'] ?? ''}';
    if (!_tbName.hasMatch(name)) errors.add('name must be 3–40 chars: lowercase letters, digits, _ and start with a letter');
    if (builtin.contains(name)) errors.add('name collides with a built-in tool');
    if (customTools.where((x) => x['name'] == name).length > 1) errors.add('name is not unique');
    if ('${t['description'] ?? ''}'.length < 8) errors.add('description is required (say what it does)');
    final s = t['input'];
    final props = s is Map && s['properties'] is Map ? Map<String, dynamic>.from(s['properties']) : null;
    if (s is! Map || s['type'] != 'object' || props == null) {
      errors.add('input_schema must be {"type":"object","properties":{…},"required":[…]}');
    } else {
      props.forEach((k, v) {
        if (v is! Map || !['string', 'number', 'integer', 'boolean', 'array', 'object'].contains(v['type'])) errors.add('input property "$k" needs a JSON-schema type');
      });
      for (final r in (s['required'] as List? ?? [])) {
        if (!props.containsKey(r)) errors.add('required "$r" is not a property');
      }
    }
    final perms = (t['perms'] as List? ?? []).map((e) => '$e').toList();
    for (final p in perms) {
      if (tbNever.contains(p)) { errors.add('permission "$p" can never be granted to a custom tool'); } else if (!builtin.contains(p) && customTool(p) == null) { errors.add('permission "$p" is not a known tool'); }
      if (p == name) errors.add('a tool cannot call itself');
    }
    if (t['kind'] == 'workflow') {
      final steps = t['impl'];
      if (steps is! List || steps.isEmpty) {
        errors.add('steps must be a non-empty array');
      } else {
        if (steps.length > _tbMaxSteps) errors.add('at most $_tbMaxSteps steps');
        for (var i = 0; i < steps.length; i++) {
          final st = steps[i];
          if (st is! Map || st['tool'] is! String) { errors.add('step $i needs a "tool"'); continue; }
          if (!perms.contains(st['tool'])) errors.add('step $i calls "${st['tool']}" which is not in permissions');
          for (final m in RegExp(r'\{\{\s*([^}]+?)\s*\}\}').allMatches(jsonEncode(st))) {
            final k = m.group(1)!.replaceAll(' ', '');
            final root = k.split('.').first;
            if (root == 'steps') {
              final n = int.tryParse(k.split('.').elementAtOrNull(1) ?? '');
              if (n == null || n >= i) errors.add('step $i refers to $k before it has run');
            } else if (root != 'prev' && root != 'args' && !(props?.containsKey(root) ?? false)) {
              errors.add('step $i uses unknown {{$k}}');
            }
          }
        }
      }
    } else if (t['kind'] == 'script') {
      final code = '${t['impl'] ?? ''}';
      if (code.trim().isEmpty) {
        errors.add('code is empty');
      } else if (code.length > _tbMaxCode) {
        errors.add('code is longer than $_tbMaxCode chars');
      } else {
        final syntax = await Sandbox.instance.syntax(code);
        if (syntax.timedOut) {
          errors.add('the syntax check did not finish in time; validate again');
        } else if (!syntax.ok) {
          errors.add('code does not compile: ${syntax.error}');
        }
        for (final m in RegExp(r'''call\(\s*['"]([a-z0-9_]+)['"]''').allMatches(code)) {
          if (!perms.contains(m.group(1))) errors.add('code calls "${m.group(1)}" which is not in permissions');
        }
        if (!RegExp(r'return\b').hasMatch(code)) warnings.add('code never returns a value');
      }
    } else {
      errors.add('give either steps (workflow) or code (script)');
    }
    return {'ok': errors.isEmpty, 'errors': errors, 'warnings': warnings, 'version': t['version'], 't': DateTime.now().millisecondsSinceEpoch};
  }

  /// The one argument check for custom tools: tests, direct calls and runs all use it.
  List<String> _checkArgs(Map<String, dynamic> t, Map<String, dynamic> args) => schemaErrors(t['input'], args);

  /// Whether a tool has a real output contract (the default placeholder accepts anything).
  static bool _hasOutputContract(Object? s) =>
      s is Map && !(s['type'] == 'object' && s['description'] == 'Tool result' && s['properties'] == null && s['required'] == null);

  void _builderStop(Chat c) => Sandbox.instance.stopFor(c.id);

  Future<Map<String, dynamic>> _execute(Chat c, Map<String, dynamic> t, Map<String, dynamic> args, String mode, int depth) async {
    final sw = Stopwatch()..start();
    final logs = <String>[], trace = <Map<String, dynamic>>[];
    final bad = _checkArgs(t, args);
    if (bad.isNotEmpty) return {'ok': false, 'error': 'Bad arguments: ${bad.join('; ')}'};
    final perms = (t['perms'] as List? ?? []).map((e) => '$e').toSet();
    // One deadline for the whole run: a workflow's steps share it, a script gets what is left.
    final budget = Duration(milliseconds: (t['timeoutMs'] as int?) ?? (t['kind'] == 'workflow' ? 120000 : 20000));
    final deadline = DateTime.now().add(budget);
    var expired = false;
    Future<Map<String, dynamic>> inner(String tool, Map<String, dynamic> a) async {
      if (expired) return {'ok': false, 'error': 'The tool ran out of time'};
      if (tbNever.contains(tool)) return {'ok': false, 'error': '$tool can never be called from a custom tool'};
      if (!perms.contains(tool)) return {'ok': false, 'error': 'Not permitted: "$tool" is not in this tool\'s permissions'};
      if (_rt(c).abort) return {'ok': false, 'error': 'Stopped'};
      Map<String, dynamic> r;
      final sub = customTool(tool);
      if (sub != null) {
        if (depth + 1 > _tbMaxDepth) {
          r = {'ok': false, 'error': 'Custom tools nest too deep'};
        } else if (!(sub['enabled'] == true && sub['status'] == 'registered')) {
          r = {'ok': false, 'error': '$tool is not enabled'};
        } else {
          r = await _execute(c, sub, a, mode, depth + 1);
        }
      } else {
        final call = {...a, 'tool': tool};
        if (mode == 'test' && !readOnlyCall(call)) {
          final card = push(c, Item(kind: 'tool', tool: 'tool_test', args: call, status: 'Running'));
          final ok = await _approve(c, card, 'Test of ${t['name']} wants to run $tool ${_clip(jsonEncode(a), 160)}', 'ask');
          c.items.remove(card);
          touch(c);
          if (!ok) { trace.add({'tool': tool, 'ok': false, 'denied': true}); return {'ok': false, 'error': 'The user denied this step of the test'}; }
        }
        r = Engine._forModel(await runTool(c, call));
      }
      trace.add({'tool': tool, 'ok': r['ok'] != false});
      return r;
    }

    Map<String, dynamic> res;
    if (t['kind'] == 'workflow') {
      final ctx = <String, dynamic>{'args': args, 'steps': <Map<String, dynamic>>[], 'prev': null, ...args};
      res = {'ok': true};
      final steps = t['impl'] as List;
      for (var i = 0; i < steps.length; i++) {
        final step = Map<String, dynamic>.from(steps[i] as Map);
        if (step['if'] != null) {
          final cond = fillTemplate(step['if'], ctx);
          if (cond == null || cond == false || cond == '' || cond == 0) { (ctx['steps'] as List).add({'skipped': true}); continue; }
        }
        final tool = '${step['tool']}';
        final cont = step['continue_on_error'] == true;
        final rest = Map<String, dynamic>.from(step)..remove('tool')..remove('continue_on_error')..remove('if');
        final left = deadline.difference(DateTime.now());
        Map<String, dynamic> r;
        if (left <= Duration.zero) {
          r = {'ok': false, 'error': 'timeout'};
        } else {
          r = await inner(tool, Map<String, dynamic>.from(fillTemplate(rest, ctx) as Map)).timeout(left, onTimeout: () {
            expired = true;
            // The step's own work is cancelled too (commands, page actions, nested scripts).
            for (final id in _rt(c).execs) { Native.raw('stopExec', [id]); }
            Sandbox.instance.stopFor(c.id);
            return {'ok': false, 'error': 'timeout'};
          });
        }
        if (r['error'] == 'timeout') {
          expired = true;
          res = {'ok': false, 'error': 'Workflow timed out after ${budget.inMilliseconds} ms (in step $i, $tool)', 'step': i, 'timedOut': true};
          break;
        }
        (ctx['steps'] as List).add({'result': r});
        ctx['prev'] = r;
        if (r['ok'] == false && !cont) { res = {'ok': false, 'error': 'Step $i ($tool) failed: ${r['error'] ?? 'error'}', 'step': i}; break; }
      }
      if (res['ok'] == true) res = {'ok': true, 'output': ctx['prev'], 'steps': (ctx['steps'] as List).length};
    } else {
      res = await Sandbox.instance.run(c.id, '${t['impl']}', args, inner, logs, timeoutMs: budget.inMilliseconds);
      expired = true; // late calls from a script that outlived its run are refused
    }
    // The declared output contract is enforced on every successful run and test.
    if (res['ok'] != false && _hasOutputContract(t['output'])) {
      final errs = schemaErrors(t['output'], res['output']);
      if (errs.isNotEmpty) res = {'ok': false, 'error': 'Output does not match output_schema: ${errs.join('; ')}', 'output': res['output']};
    }
    res['ms'] = sw.elapsedMilliseconds;
    if (logs.isNotEmpty) res['logs'] = logs;
    _tbLog('${t['name']}', {'mode': mode, 'version': t['version'], 'args': _clip(jsonEncode(args), 400), 'ok': res['ok'] != false, 'ms': res['ms'],
      'error': res['error'], 'output': _clip(jsonEncode(res['output']), 600), 'calls': trace});
    return res;
  }

  void _tbSync() {
    touch();
    mcpSyncTools();
  }

  /// Runs a management tool for ChatGPT, an MCP client or the Tools page ([byUser] skips the approval
  /// the user is giving by pressing the button themselves).
  Future<Map<String, dynamic>> builderTool(Chat c, Item card, String t, Map<String, dynamic> call, {bool byUser = false}) async {
    if (!settings.makeTools && !['tool_list', 'tool_inspect', 'tool_logs'].contains(t)) return {'ok': false, 'error': 'Tool building is turned off in Settings'};
    final name = '${call['name'] ?? ''}';
    Map<String, dynamic> need() => customTool(name) ?? (throw Exception('No custom tool named "$name". Use tool_list.'));
    Map<String, dynamic> summary(Map<String, dynamic> x) => {
          'name': x['name'], 'description': x['description'], 'kind': x['kind'], 'version': x['version'], 'status': x['status'], 'enabled': x['enabled'],
          'permissions': x['perms'], 'input_schema': x['input'], 'output_schema': x['output'], 'approve_each_run': x['approveEachRun'] == true,
        };
    Map<String, dynamic> snapshot(Map<String, dynamic> x) => jsonDecode(jsonEncode(Map<String, dynamic>.from(x)..remove('versions'))) as Map<String, dynamic>;
    switch (t) {
      case 'tool_create':
        if (customTool(name) != null) return {'ok': false, 'error': 'A tool with that name exists. Use tool_edit.'};
        if (!_tbName.hasMatch(name)) return {'ok': false, 'error': 'name must be 3–40 chars: lowercase letters, digits and _, starting with a letter'};
        if (builtinNames().contains(name)) return {'ok': false, 'error': 'name collides with a built-in tool'};
        final x = _normalize(call)..['versions'] = [];
        customTools.add(x);
        x['validation'] = await _validate(x);
        if (x['validation']['ok'] == true) x['status'] = 'validated';
        _tbSync();
        return {'ok': true, 'created': name, 'version': x['version'], 'status': x['status'], 'validation': x['validation'],
          'next': x['validation']['ok'] == true ? 'tool_test {name, args}' : 'fix the errors with tool_edit'};
      case 'tool_edit':
        final x = need();
        final old = snapshot(x);
        final y = _normalize(call, x)..['name'] = x['name'];
        y['versions'] = [old, ...(x['versions'] as List? ?? [])].take(_tbMaxVersions).toList();
        x..clear()..addAll(y);
        x['validation'] = await _validate(x);
        if (x['validation']['ok'] == true) x['status'] = 'validated';
        _tbSync();
        return {'ok': true, 'edited': x['name'], 'version': x['version'], 'status': x['status'], 'validation': x['validation'],
          'note': 'Edits disable the tool until it is tested and registered again.'};
      case 'tool_validate':
        final x = need();
        x['validation'] = await _validate(x);
        if (x['validation']['ok'] == true && x['status'] == 'draft') x['status'] = 'validated';
        touch();
        return {'name': x['name'], ...x['validation'] as Map<String, dynamic>};
      case 'tool_test':
        final x = need();
        if (x['validation']?['ok'] != true || x['validation']?['version'] != x['version']) {
          x['validation'] = await _validate(x);
          if (x['validation']['ok'] != true) { touch(); return {'ok': false, 'error': 'Validation failed', 'validation': x['validation']}; }
        }
        final args = call['args'] is Map ? Map<String, dynamic>.from(call['args']) : <String, dynamic>{};
        final r = await _execute(c, x, args, 'test', 0);
        x['test'] = {'ok': r['ok'] != false, 'version': x['version'], 't': DateTime.now().millisecondsSinceEpoch, 'args': args, 'result': _clip(jsonEncode(r), 1500)};
        if (r['ok'] != false && x['status'] != 'registered') x['status'] = 'tested';
        // A failed test of an unregistered version is shown as failed, not as an older pass.
        if (r['ok'] == false && x['status'] != 'registered') x['status'] = 'test_failed';
        touch();
        return {'ok': r['ok'] != false, 'tested': x['name'], 'version': x['version'], 'result': r,
          'next': r['ok'] != false ? 'tool_register {name}' : 'fix it with tool_edit and test again'};
      case 'tool_register':
        final x = need();
        if (x['validation']?['ok'] != true || x['validation']?['version'] != x['version']) return {'ok': false, 'error': 'Validate this version first (tool_validate)'};
        if (x['test']?['ok'] != true || x['test']?['version'] != x['version']) return {'ok': false, 'error': 'This version has no passing test. Run tool_test first.'};
        final side = (x['perms'] as List? ?? []).where((p) => !readOnlyCall({'tool': p})).toList();
        if (!byUser && !await _approve(c, card, 'Register custom tool "${x['name']}" v${x['version']}${side.isEmpty ? ' (read-only)' : ' — it can use: ${side.join(', ')}'}', 'ask')) {
          return {'ok': false, 'error': 'The user declined registering this tool'};
        }
        x['status'] = 'registered';
        x['enabled'] = true;
        x['registered'] = DateTime.now().millisecondsSinceEpoch;
        _tbSync();
        return {'ok': true, 'registered': x['name'], 'version': x['version'], 'note': 'It is now in your tool list and the MCP manifest. Call it directly: {"tool":"${x['name']}", …args}'};
      case 'tool_execute':
        final x = need();
        return runCustom(c, card, x, call['args'] is Map ? Map<String, dynamic>.from(call['args']) : {});
      case 'tool_list':
        return {'ok': true, 'tools': customTools.map(summary).toList(), 'builtin': builtinNames().where((n) => !tbMgmt.contains(n)).toList()};
      case 'tool_inspect':
        final x = need();
        return {'ok': true, ...summary(x), 'implementation': x['impl'], 'validation': x['validation'], 'test': x['test'],
          'versions': [for (final v in (x['versions'] as List? ?? [])) {'version': v['version'], 'note': v['note'], 'status': v['status'], 'updated': v['updated']}]};
      case 'tool_enable':
        final x = need();
        if (x['status'] != 'registered') return {'ok': false, 'error': 'Only registered tools can be enabled (validate → test → register)'};
        x['enabled'] = true;
        _tbSync();
        return {'ok': true, 'enabled': x['name']};
      case 'tool_disable':
        final x = need();
        x['enabled'] = false;
        _tbSync();
        return {'ok': true, 'disabled': x['name']};
      case 'tool_delete':
        final x = need();
        if (!byUser && !await _approve(c, card, 'Delete custom tool "${x['name']}" and its ${(x['versions'] as List? ?? []).length} older versions', 'ask')) {
          return {'ok': false, 'error': 'The user declined'};
        }
        customTools.remove(x);
        toolLogs.remove(x['name']); // the run log goes with the tool and its versions
        _tbSync();
        return {'ok': true, 'deleted': x['name']};
      case 'tool_rollback':
        final x = need();
        final vs = (x['versions'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)).toList();
        final v = vs.where((s) => s['version'] == _i(call['version'], -1)).firstOrNull ?? (call['version'] == null ? vs.firstOrNull : null);
        if (v == null) return {'ok': false, 'error': 'No such version. Versions: ${vs.map((s) => s['version']).join(', ')}'};
        final cur = snapshot(x);
        final restored = Map<String, dynamic>.from(v)..['versions'] = [cur, ...vs.where((s) => s['version'] != v['version'])].take(_tbMaxVersions).toList();
        restored['note'] = 'rolled back to v${v['version']}';
        x..clear()..addAll(restored);
        _tbSync();
        return {'ok': true, 'name': x['name'], 'version': x['version'], 'status': x['status'], 'enabled': x['enabled']};
      case 'tool_export':
        final x = need();
        final data = {'format': 'chat-fusion-tool', 'formatVersion': 1, 'tool': {'name': x['name'], 'description': x['description'], 'kind': x['kind'],
          'input_schema': x['input'], 'output_schema': x['output'], x['kind'] == 'workflow' ? 'steps' : 'code': x['impl'], 'permissions': x['perms'],
          'timeout_ms': x['timeoutMs'], 'approve_each_run': x['approveEachRun'] == true, 'version': x['version']}};
        final path = '${folderOf(c)}/tools/${x['name']}.fusion-tool.json';
        final f = File('${Store.workspace.path}/$path');
        await f.parent.create(recursive: true);
        await f.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
        return {'ok': true, 'path': path, 'json': data};
      case 'tool_import':
        Object? data = call['json'];
        if (data == null && call['path'] != null) data = await File(_inProject(c, '${call['path']}')).readAsString();
        if (data is String) data = jsonDecode(data);
        final def = data is Map ? Map<String, dynamic>.from((data['tool'] ?? data) as Map) : null;
        if (def == null || def['name'] == null) return {'ok': false, 'error': 'Not a Chat Fusion tool export'};
        if (customTool('${def['name']}') != null) return {'ok': false, 'error': 'A tool named "${def['name']}" already exists'};
        if (!_tbName.hasMatch('${def['name']}') || builtinNames().contains('${def['name']}')) return {'ok': false, 'error': 'Invalid or reserved tool name'};
        final x = _normalize({...def, 'note': 'imported'})..['versions'] = [];
        customTools.add(x);
        x['validation'] = await _validate(x);
        if (x['validation']['ok'] == true) x['status'] = 'validated';
        _tbSync();
        return {'ok': true, 'imported': x['name'], 'status': x['status'], 'validation': x['validation'], 'note': 'Imported tools start disabled. Test and register before use.'};
      case 'tool_logs':
        final lim = _i(call['limit'], 10).clamp(1, 50);
        if (name.isNotEmpty) return {'ok': true, 'name': name, 'logs': (toolLogs[name] ?? []).take(lim).toList()};
        return {'ok': true, 'logs': {for (final e in toolLogs.entries) e.key: e.value.take(lim).toList()}};
    }
    return {'ok': false, 'error': 'Unknown tool $t'};
  }

  Future<Map<String, dynamic>> runCustom(Chat c, Item card, Map<String, dynamic> x, Map<String, dynamic> args) async {
    if (x['status'] != 'registered') return {'ok': false, 'error': '${x['name']} is not registered yet'};
    if (x['enabled'] != true) return {'ok': false, 'error': '${x['name']} is disabled on the Tools page'};
    if (x['approveEachRun'] == true && !await _approve(c, card, 'Run custom tool ${x['name']} ${_clip(jsonEncode(args), 160)}', 'ask')) {
      return {'ok': false, 'error': 'The user denied this run'};
    }
    final a = args['args'] is Map && args.length == 1 ? Map<String, dynamic>.from(args['args']) : args;
    return _execute(c, x, a, 'run', 0);
  }
}

/// Checks [v] against a JSON schema: type, required, enum, properties (nested), items,
/// additionalProperties: false, minimum/maximum and min/maxLength. Errors name the path.
List<String> schemaErrors(Object? schema, Object? v, [String at = '']) {
  if (schema is! Map) return const [];
  final errs = <String>[];
  final name = at.isEmpty ? 'value' : '"$at"';
  final ty = schema['type'];
  bool isType(String t) => switch (t) {
        'string' => v is String,
        'number' => v is num,
        'integer' => v is int || (v is double && v == v.roundToDouble()),
        'boolean' => v is bool,
        'array' => v is List,
        'object' => v is Map,
        'null' => v == null,
        _ => true,
      };
  if (ty is String && !isType(ty)) return ['$name should be $ty'];
  if (ty is List && !ty.any((t) => isType('$t'))) return ['$name should be one of ${ty.join('/')}'];
  if (schema['enum'] is List && !(schema['enum'] as List).contains(v)) errs.add('$name must be one of ${(schema['enum'] as List).join(', ')}');
  if (v is num) {
    if (schema['minimum'] is num && v < (schema['minimum'] as num)) errs.add('$name must be ≥ ${schema['minimum']}');
    if (schema['maximum'] is num && v > (schema['maximum'] as num)) errs.add('$name must be ≤ ${schema['maximum']}');
  }
  if (v is String) {
    if (schema['minLength'] is int && v.length < (schema['minLength'] as int)) errs.add('$name is too short');
    if (schema['maxLength'] is int && v.length > (schema['maxLength'] as int)) errs.add('$name is too long');
  }
  if (v is Map) {
    final props = schema['properties'] is Map ? Map<String, dynamic>.from(schema['properties']) : <String, dynamic>{};
    for (final r in (schema['required'] as List? ?? [])) {
      if (!v.containsKey(r) || v[r] == null || v[r] == '') errs.add('missing "${at.isEmpty ? r : '$at.$r'}"');
    }
    v.forEach((k, val) {
      final path = at.isEmpty ? '$k' : '$at.$k';
      if (props.containsKey(k)) {
        if (val != null) errs.addAll(schemaErrors(props[k], val, path));
      } else if (schema['additionalProperties'] == false) {
        errs.add('unexpected "$path"');
      }
    });
  }
  if (v is List && schema['items'] is Map) {
    for (var i = 0; i < v.length && errs.length < 20; i++) {
      errs.addAll(schemaErrors(schema['items'], v[i], '$at[$i]'));
    }
  }
  return errs;
}
