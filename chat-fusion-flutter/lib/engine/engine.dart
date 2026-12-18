import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'page.dart';

/// ChatGPT models as the picker names them (same catalogue and patterns as the web-view app).
class ModelInfo {
  const ModelInfo(this.id, this.label, this.short, this.pattern, [this.efforts = const []]);
  final String id, label, short, pattern;
  final List<String> efforts;
  Map<String, dynamic> toPage({bool noFast = false}) => {'label': label, 'pattern': pattern, 'noFast': noFast};
}

const instantRe = r'^((gpt[-\s]?[\d.]+\s+)?instant|instant\b.*|fast|auto)$';
const models = <ModelInfo>[
  ModelInfo('current', "ChatGPT's choice", 'ChatGPT', ''),
  ModelInfo('instant', 'Instant', 'Instant', instantRe),
  ModelInfo('sol62', 'GPT-6.2 Sol', 'GPT-6.2', r'^((GPT[-\s]?)?6\.2(\s+Sol)?|Latest)$', ['Instant', 'Medium', 'High', 'Extra High']),
  ModelInfo('sol6', 'GPT-6 Sol', 'GPT-6', r'^(GPT[-\s]?)?6(\s+Sol)?$', ['Instant', 'Medium', 'High', 'Extra High']),
  ModelInfo('luna', 'GPT-5.6 Luna', 'Luna', r'^(GPT[-\s]?5\.6\s+)?Luna$', ['Default', 'Think']),
  ModelInfo('pro6', 'GPT-6 Pro', 'GPT-6 Pro', r'^(GPT[-\s]?)?6(\s+Astra)?\s+Pro$'),
];
ModelInfo modelById(String id) => models.firstWhere((m) => m.id == id, orElse: () => models.first);

/// A pending approval shown in the chat: the UI answers it with [resolve].
class Approval {
  Approval(this.item, this.what);
  final Item item;
  final String what;
  final _c = Completer<bool>();
  Future<bool> get future => _c.future;
  void resolve(bool ok) { if (!_c.isCompleted) _c.complete(ok); }
}

class Engine extends ChangeNotifier {
  final settings = Settings();
  final List<Chat> chats = [];
  String? currentId;
  ChatGptPage? page;
  final Map<String, Approval> approvals = {};
  final Set<String> _abort = {};
  bool _busyPage = false;
  final Map<String, String> _applied = {};
  Timer? _saveTimer;

  Chat? get current => chats.where((c) => c.id == currentId).firstOrNull;

  Future<void> init() async {
    await Store.init();
    await Store.workspace.create(recursive: true);
    await Directory('${Store.workspace.path}/projects/scratch').create(recursive: true);
    final j = await Store.load();
    settings.load(Map<String, dynamic>.from(j['settings'] ?? {}));
    for (final c in (j['chats'] as List? ?? [])) {
      try {
        chats.add(Chat.fromJson(Map<String, dynamic>.from(c)));
      } catch (_) {}
    }
    chats.sort((a, b) => b.updated.compareTo(a.updated));
    currentId = j['current'] ?? (chats.isNotEmpty ? chats.first.id : null);
    page = await ChatGptPage.create();
    notifyListeners();
  }

  void touch([Chat? c]) {
    if (c != null) c.updated = DateTime.now();
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      Store.save({'settings': settings.toJson(), 'current': currentId, 'chats': chats.map((c) => c.toJson()).toList()});
    });
  }

  Chat newChat() {
    final c = Chat(id: DateTime.now().microsecondsSinceEpoch.toRadixString(36));
    chats.insert(0, c);
    currentId = c.id;
    touch(c);
    return c;
  }

  void open(Chat c) { currentId = c.id; touch(); }

  void deleteChat(Chat c) {
    chats.remove(c);
    if (currentId == c.id) currentId = chats.isNotEmpty ? chats.first.id : null;
    touch();
  }

  Item push(Chat c, Item it) { c.items.add(it); touch(c); return it; }

  void stop(Chat c) {
    _abort.add(c.id);
    for (final a in approvals.values.toList()) {
      a.resolve(false);
    }
    page?.stop();
  }

  // ------------------------------------------------------------------ prompt
  String get folder => 'projects/scratch';

  List<String> toolLines() => [
        if (settings.read) ...['read {path, from?, to?} — read a file or list a folder', 'find {path?, name?, text?} — find files by glob name and/or regex text'],
        if (settings.write != 'off') ...['write {path, content} — create or replace a file', 'edit {path, old, new} — replace text that occurs exactly once'],
        if (settings.exec != 'off') 'exec {command, cwd?, timeout?} — run a shell command (Android /system/bin/sh and toybox; no root)',
        'ask_user_to_run {command, cwd?, purpose, expect} — hand the user a step only they can do; you get their reply',
        'update_plan {steps:[{text, status: pending|in_progress|completed}]} — show or refresh the task plan',
        if (settings.finish) 'session_finish {summary} — say the task is complete',
      ];

  String preamble() => [
        '# Chat Fusion — operating instructions',
        "You are connected to the user's Android phone through Chat Fusion, an app that runs real tools for you. You are NOT limited to text: you can read and write files and run shell commands. Never say you cannot act — use the tools.",
        '',
        '## How to call tools',
        '- Reply with one or more fenced code blocks tagged `fusion-tool`, each holding exactly ONE JSON object with a "tool" field. Example:',
        '```fusion-tool\n{"tool":"read","path":"$folder/README.md"}\n```',
        '- After the tool blocks, STOP and wait. The app runs them in order and replies with `fusion-result` blocks.',
        '- Up to 8 calls per message. Use plain JSON: double quotes, no comments, no trailing commas.',
        '- When you need no tool, just answer normally.',
        '',
        '## Tools',
        ...toolLines().map((s) => '- $s'),
        '',
        '## Workspace',
        '- Project folder: $folder (paths are relative to the app workspace; stay inside this project).',
        "- Commands run in Android's /system/bin/sh with toybox as the app's sandbox user: no root, no python/node/git by default. For things only the user can run (e.g. in Termux), use ask_user_to_run.",
        '- exec times out after 120 s unless you pass "timeout" (max 600) and has no stdin, so never run interactive commands. Never scan / or /proc.',
        '',
        '## Working style',
        '- For multi-step work, call update_plan first and keep it updated (pending / in_progress / completed).',
        '- When the whole task is done, call session_finish with a short summary.',
        '- The user approves actions when their settings ask for it. A denied call is final — do not retry it another way.',
        '- Be concise in chat; put the work in the tools.',
      ].join('\n');

  String reminder() =>
      '[Chat Fusion: you are connected to my Android phone and project through this app. Call tools with ```fusion-tool``` JSON blocks as in the first message. Tools: ${toolLines().map((t) => t.split(' ').first).join(', ')}.]';

  // ------------------------------------------------------------------ parsing
  static List<Map<String, dynamic>> parseTools(String text, List<dynamic> code) {
    final calls = <Map<String, dynamic>>[];
    void tryAdd(String? s) {
      s = (s ?? '').trim();
      if (!s.startsWith('{')) return;
      try {
        final o = jsonDecode(s);
        if (o is Map && o['tool'] is String) calls.add(Map<String, dynamic>.from(o));
      } catch (_) {}
    }
    for (final c in code) {
      if (c is Map && (c['lang'] == null || c['lang'] == '' || RegExp('fusion|tool|json', caseSensitive: false).hasMatch('${c['lang']}'))) tryAdd('${c['text']}');
    }
    if (calls.isEmpty) {
      for (final m in RegExp(r'```fusion-tool\s*\n([\s\S]*?)```').allMatches(text)) tryAdd(m.group(1));
    }
    if (calls.isEmpty) {
      for (final s in jsonSpans(text)) tryAdd(s.$3);
    }
    return calls;
  }

  /// Balanced, string-aware scan for top-level JSON objects that contain a "tool" key.
  static List<(int, int, String)> jsonSpans(String t) {
    final out = <(int, int, String)>[];
    for (var i = 0; i < t.length; i++) {
      if (t[i] != '{') continue;
      var depth = 0, inStr = false, esc = false, j = i;
      for (; j < t.length; j++) {
        final ch = t[j];
        if (inStr) {
          if (esc) { esc = false; } else if (ch == '\\') { esc = true; } else if (ch == '"') { inStr = false; }
          continue;
        }
        if (ch == '"') { inStr = true; } else if (ch == '{') { depth++; } else if (ch == '}' && --depth == 0) { break; }
      }
      if (depth != 0) break;
      final s = t.substring(i, j + 1);
      if (RegExp(r'"tool"\s*:').hasMatch(s)) { out.add((i, j + 1, s)); i = j; }
    }
    return out;
  }

  /// The reply as shown: tool calls removed (fenced first, so no empty fence is left).
  static String stripTools(String t) {
    var s = t.replaceAll(RegExp(r'```fusion-(tool|result)[^\n]*\n[\s\S]*?(```|$)'), '');
    for (final sp in jsonSpans(s).reversed) {
      var a = sp.$1;
      final pre = s.substring(a < 20 ? 0 : a - 20, a);
      final m = RegExp(r'fusion-tool\s*$').firstMatch(pre);
      if (m != null) a -= m.group(0)!.length;
      s = s.substring(0, a) + s.substring(sp.$2);
    }
    return s.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  // ------------------------------------------------------------------ the turn
  Future<void> sendMessage(Chat c, String text) async {
    if (c.status == 'running') return;
    _abort.remove(c.id);
    push(c, Item(kind: 'user', text: text));
    if (c.title == 'New chat') c.title = text.split('\n').first.substring(0, text.split('\n').first.length.clamp(0, 48));
    c.status = 'running';
    c.finished = null;
    touch(c);
    while (_busyPage) { await Future.delayed(const Duration(milliseconds: 300)); }
    _busyPage = true;
    try {
      await _openPage(c);
      await _pickModel(c);
      var payload = c.primed ? '$text\n\n${reminder()}' : '${preamble()}\n\n---\nTask:\n$text';
      c.primed = true;
      var rounds = 0;
      while (true) {
        final reply = await _sendAndWait(c, payload);
        if (_abort.contains(c.id)) break;
        final calls = parseTools('${reply['text'] ?? ''}', (reply['code'] as List?) ?? []);
        if (calls.isEmpty) break;
        if (settings.maxRounds > 0 && ++rounds > settings.maxRounds) {
          push(c, Item(kind: 'note', text: 'Stopped after ${settings.maxRounds} tool rounds.'));
          break;
        }
        final results = <String>[];
        for (final call in calls.take(8)) {
          if (_abort.contains(c.id)) break;
          final r = await runTool(c, call);
          results.add('```fusion-result\n${jsonEncode({'tool': call['tool'], 'result': r})}\n```');
        }
        if (_abort.contains(c.id)) break;
        payload = results.join('\n');
        if (c.finished != null) {
          // Send the results so ChatGPT's chat stays complete, but don't wait for more work.
          await page!.send(payload);
          break;
        }
      }
      c.status = _abort.contains(c.id) ? 'idle' : 'done';
      if (c.finished != null) push(c, Item(kind: 'note', text: 'Finished: ${c.finished}'));
    } catch (e) {
      c.status = 'error';
      push(c, Item(kind: 'note', text: '$e'.replaceFirst('Exception: ', ''), error: true));
    } finally {
      _busyPage = false;
      for (final it in c.items) { it.streaming = false; }
      touch(c);
    }
  }

  Future<void> _openPage(Chat c) async {
    final p = page!;
    final want = c.url ?? 'https://chatgpt.com/';
    if (p.url != want) await p.load(want);
    for (var i = 0; i < 60; i++) {
      final st = await p.status();
      if (st['ok'] == true && st['composer'] == true) {
        if (!settings.signedIn && st['signedIn'] == true) { settings.signedIn = true; touch(); }
        return;
      }
      if (st['ok'] == true && st['signedIn'] == false && i > 10) throw Exception('Sign in to ChatGPT first (menu → ChatGPT account).');
      await Future.delayed(const Duration(milliseconds: 700));
    }
    throw Exception('The ChatGPT page did not load. Check your connection and try again.');
  }

  Future<Map<String, dynamic>> _pickOn(ModelInfo m, String effort, {bool noFast = false}) async {
    await page!.selectModel(m.toPage(noFast: noFast), effort);
    for (var i = 0; i < 50; i++) {
      await Future.delayed(const Duration(milliseconds: 400));
      final st = await page!.status();
      final r = st['modelResult'];
      if (r is Map && r['status'] != 'running') return Map<String, dynamic>.from(r);
    }
    return {'status': 'timeout', 'reason': 'picker did not respond'};
  }

  Future<void> _pickModel(Chat c) async {
    final m = modelById(c.model);
    // Pick once per chat page and again whenever the chat's model or effort changes.
    final key = '${c.model}|${c.effort}|${c.url ?? ''}';
    if (m.id == 'current' || _applied[c.id] == key) return;
    _applied[c.id] = key;
    final recheck = m.id == 'instant' && c.limitSwitched;
    final r = await _pickOn(m, c.effort, noFast: recheck);
    final ok = r['status'] == 'selected' || r['status'] == 'partial';
    if (!ok && recheck) {
      c.model = 'current';
      c.limitSwitched = false;
      push(c, Item(kind: 'note', text: "Your ChatGPT usage is back — using ChatGPT's model again."));
    } else if (!ok) {
      push(c, Item(kind: 'note', text: "${m.label} not selected (${r['reason'] ?? r['status']}). Using ChatGPT's current model."));
    }
  }

  Future<Map<String, dynamic>> _sendAndWait(Chat c, String text) async {
    final p = page!;
    var sent = await p.send(text);
    for (var i = 0; sent['ok'] != true && i < 40; i++) {
      if (_abort.contains(c.id)) return {'text': ''};
      await Future.delayed(const Duration(seconds: 1));
      sent = await p.send(text);
    }
    if (sent['ok'] != true) throw Exception('${sent['error'] ?? 'Could not send'}');
    var baseline = (sent['baseline'] as num?)?.toInt() ?? 0;
    final usersBefore = (sent['users'] as num?)?.toInt() ?? 0;
    var sentAt = DateTime.now(), lastProgress = DateTime.now();
    Item? item;
    var lastText = '', stable = 0, resends = 0, attempts = 0, limitSwitched = false, slowNoted = false;
    while (true) {
      await Future.delayed(const Duration(seconds: 1));
      if (_abort.contains(c.id)) { await p.stop(); return {'text': ''}; }
      final st = await p.status();
      if (st['ok'] != true) { if (st['loading'] == true) lastProgress = DateTime.now(); continue; }
      final url = '${st['url'] ?? ''}';
      if (url.contains('/c/') && url != c.url) { c.url = url; touch(c); }
      final limit = '${st['limit'] ?? ''}';
      if (limit.isNotEmpty && !limitSwitched && settings.autoInstant && (item == null || item.text.length < 200)) {
        limitSwitched = true;
        push(c, Item(kind: 'note', text: 'ChatGPT says you hit a usage limit for this model. Switching to Instant and sending again.'));
        c.model = 'instant';
        c.effort = '';
        c.limitSwitched = true;
        final r = await _pickOn(modelById('instant'), '');
        if (r['status'] == 'selected') {
          if (item != null) { c.items.remove(item); item = null; }
          await Future.delayed(const Duration(milliseconds: 600));
          final again = await p.send(text);
          if (again['ok'] != true) throw Exception('${again['error'] ?? 'Could not send again'}');
          baseline = (again['baseline'] as num?)?.toInt() ?? baseline;
          sentAt = DateTime.now(); lastProgress = DateTime.now(); lastText = ''; stable = 0;
          continue;
        }
        push(c, Item(kind: 'note', text: 'Could not switch to Instant (${r['reason'] ?? r['status']}).', error: true));
      }
      final send = st['send'] is Map ? Map<String, dynamic>.from(st['send']) : <String, dynamic>{};
      final assistantCount = (st['assistantCount'] as num?)?.toInt() ?? 0;
      final userCount = (st['userCount'] as num?)?.toInt() ?? 0;
      final busy = st['busy'] == true;
      final confirmed = send['status'] == 'sent' && send['sentAt'] != null && DateTime.now().millisecondsSinceEpoch - (send['sentAt'] as num) > 2500;
      final went = item != null || busy || confirmed || userCount > usersBefore || assistantCount > baseline;
      final stuck = send['status'] == 'failed' || send['status'] == 'stuck';
      if (!went && (stuck || DateTime.now().difference(sentAt).inSeconds > 12)) {
        if (resends >= 3) throw Exception("ChatGPT didn't accept the message after 4 tries. Open the ChatGPT page from the menu to check.");
        resends++;
        if (resends == 3) {
          push(c, Item(kind: 'note', text: "Send didn't go through — reloading the ChatGPT page and trying again."));
          await p.load(url.isNotEmpty ? url : (c.url ?? 'https://chatgpt.com/'));
          await Future.delayed(const Duration(seconds: 5));
        }
        var r = await p.resend(text, usersBefore);
        for (var i = 0; r['ok'] != true && i < 15; i++) {
          await Future.delayed(const Duration(seconds: 1));
          r = await p.resend(text, usersBefore);
        }
        sentAt = DateTime.now();
        lastProgress = DateTime.now();
        continue;
      }
      final last = st['last'] is Map ? Map<String, dynamic>.from(st['last']) : null;
      if (assistantCount > baseline && last != null) {
        item ??= push(c, Item(kind: 'assistant')..streaming = true);
        final t = '${last['text'] ?? ''}';
        if (t != lastText) { lastText = t; item.text = t; stable = 0; lastProgress = DateTime.now(); touch(c); } else { stable++; }
        // 45 polls with no change end the turn even if a busy signal is stuck on.
        if ((!busy && (st['lastComplete'] == true || stable >= 3)) || stable >= 45) {
          item.streaming = false;
          item.text = t;
          touch(c);
          return last;
        }
      } else if (busy) {
        lastProgress = DateTime.now();
      } else if (send['status'] == 'sent' && item == null && DateTime.now().difference(sentAt).inSeconds > 45 && !slowNoted) {
        slowNoted = true;
        push(c, Item(kind: 'note', text: 'ChatGPT is taking a while (thinking models can take minutes) — still waiting. Press Stop to cancel.'));
      }
      if (DateTime.now().difference(lastProgress).inSeconds > 75) {
        attempts++;
        // No time limit: re-read every 75 s and reload every fourth time; only Stop ends it.
        if (attempts % 4 == 2) await p.load(url.isNotEmpty ? url : (c.url ?? 'https://chatgpt.com/'));
        lastProgress = DateTime.now();
      }
    }
  }

  // ------------------------------------------------------------------ tools
  String _inProject(String? p) {
    var path = (p ?? '').replaceAll(RegExp(r'^/+'), '');
    if (path.isEmpty || path == '.') path = folder;
    if (!path.startsWith(folder)) path = '$folder/$path';
    final full = File('${Store.workspace.path}/$path').absolute.path;
    final norm = Uri.file(full).normalizePath().toFilePath();
    if (!norm.startsWith(Store.workspace.path)) throw Exception('path is outside the workspace');
    return norm;
  }

  Future<bool> _approve(Chat c, Item card, String what, String mode) async {
    if (mode == 'auto') return true;
    if (mode == 'off') return false;
    final a = Approval(card, what);
    approvals[card.at.microsecondsSinceEpoch.toString()] = a;
    card.status = 'Waiting for you';
    touch(c);
    final ok = await a.future;
    approvals.removeWhere((k, v) => v == a);
    return ok;
  }

  Approval? approvalFor(Item it) => approvals.values.where((a) => a.item == it).firstOrNull;

  Future<Map<String, dynamic>> runTool(Chat c, Map<String, dynamic> call) async {
    final t = '${call['tool']}';
    final card = push(c, Item(kind: 'tool', tool: t, args: call, status: 'Running'));
    Map<String, dynamic> r;
    try {
      r = await _tool(c, card, t, call);
    } catch (e) {
      r = {'ok': false, 'error': '$e'.replaceFirst('Exception: ', '')};
    }
    card.ok = r['ok'] != false;
    card.status = card.ok! ? 'Done' : '${r['error'] ?? 'Failed'}';
    final txt = const JsonEncoder.withIndent(' ').convert(r);
    card.result = txt.length > 6000 ? '${txt.substring(0, 6000)}\n…' : txt;
    touch(c);
    return r;
  }

  Future<Map<String, dynamic>> _tool(Chat c, Item card, String t, Map<String, dynamic> a) async {
    switch (t) {
      case 'read':
        final p = _inProject(a['path']);
        if (await Directory(p).exists()) {
          final list = await Directory(p).list().map((e) => (e is Directory ? '${e.uri.pathSegments.reversed.skip(1).first}/' : e.uri.pathSegments.last)).toList();
          list.sort();
          return {'ok': true, 'folder': true, 'entries': list.take(500).toList()};
        }
        final f = File(p);
        if (!await f.exists()) return {'ok': false, 'error': 'not found: ${a['path']}'};
        final lines = (await f.readAsString()).split('\n');
        final from = ((a['from'] as num?)?.toInt() ?? 1).clamp(1, lines.length);
        final to = ((a['to'] as num?)?.toInt() ?? lines.length).clamp(from, lines.length);
        final text = lines.sublist(from - 1, to).join('\n');
        return {'ok': true, 'text': text.length > 60000 ? text.substring(0, 60000) : text, 'lines': lines.length, 'bytes': await f.length()};
      case 'find':
        final root = Directory(_inProject(a['path']));
        final name = a['name'] == null ? null : RegExp('^${RegExp.escape('${a['name']}').replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$');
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
        return {'ok': true, 'files': hits};
      case 'write':
        if (settings.write == 'off') return {'ok': false, 'error': 'Writing is turned off in Settings'};
        final p = _inProject(a['path']);
        final content = '${a['content'] ?? ''}';
        if (!await _approve(c, card, 'Write ${a['path']} (${content.split('\n').length} lines)', settings.write)) return {'ok': false, 'error': 'The user denied this'};
        await File(p).parent.create(recursive: true);
        await File(p).writeAsString(content);
        return {'ok': true, 'written': a['path'], 'bytes': utf8.encode(content).length};
      case 'edit':
        if (settings.write == 'off') return {'ok': false, 'error': 'Writing is turned off in Settings'};
        final f = File(_inProject(a['path']));
        final s = await f.readAsString();
        final old = '${a['old'] ?? ''}';
        final n = old.isEmpty ? 0 : old.allMatches(s).length;
        if (n != 1) return {'ok': false, 'error': n == 0 ? 'old text not found' : 'old text occurs $n times; include more context'};
        if (!await _approve(c, card, 'Edit ${a['path']}', settings.write)) return {'ok': false, 'error': 'The user denied this'};
        await f.writeAsString(s.replaceFirst(old, '${a['new'] ?? ''}'));
        return {'ok': true, 'edited': a['path']};
      case 'exec':
        if (settings.exec == 'off') return {'ok': false, 'error': 'Commands are turned off in Settings'};
        final cmd = '${a['command'] ?? ''}';
        if (!await _approve(c, card, 'Run: $cmd', settings.exec)) return {'ok': false, 'error': 'The user denied this'};
        final cwd = _inProject(a['cwd']);
        await Directory(cwd).create(recursive: true);
        final secs = ((a['timeout'] as num?)?.toInt() ?? 120).clamp(1, 600);
        final proc = await Process.start('/system/bin/sh', ['-c', cmd], workingDirectory: cwd);
        proc.stdin.close();
        final out = StringBuffer(), err = StringBuffer();
        final o = proc.stdout.transform(utf8.decoder).listen((d) { if (out.length < 64000) out.write(d); card.text = out.toString(); touch(c); });
        final e = proc.stderr.transform(utf8.decoder).listen((d) { if (err.length < 16000) err.write(d); });
        var timedOut = false;
        final code = await proc.exitCode.timeout(Duration(seconds: secs), onTimeout: () { timedOut = true; proc.kill(ProcessSignal.sigkill); return -1; });
        await o.cancel();
        await e.cancel();
        return {'ok': !timedOut && code == 0, 'exitCode': code, 'stdout': out.toString(), 'stderr': err.toString(),
          if (timedOut) 'error': 'Timed out after $secs s (killed)', if (!timedOut && code != 0) 'error': 'exit code $code'};
      case 'ask_user_to_run':
        card.text = '${a['command'] ?? ''}';
        final ok = await _approve(c, card, 'Step for you: ${a['purpose'] ?? 'run this'}', 'ask');
        return ok ? {'ok': true, 'user': 'done', 'note': 'The user says they did it.'} : {'ok': false, 'error': 'The user skipped this step'};
      case 'update_plan':
        c.plan = [for (final s in (a['steps'] as List? ?? [])) if (s is Map) PlanStep('${s['text'] ?? ''}', '${s['status'] ?? 'pending'}')];
        touch(c);
        return {'ok': true, 'steps': c.plan.length};
      case 'session_finish':
        c.finished = '${a['summary'] ?? 'Done'}';
        return {'ok': true};
      default:
        return {'ok': false, 'error': 'Unknown tool "$t". Use only the tools listed in the first message.'};
    }
  }

  // ------------------------------------------------------------------ settings
  void update(void Function(Settings s) f) { f(settings); touch(); }
  void setModel(Chat c, String id, [String effort = '']) { c.model = id; c.effort = effort; touch(c); }
}
