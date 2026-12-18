import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'diff.dart';
import 'models.dart';
import 'native.dart';
import 'page.dart';
import 'sandbox.dart';

part 'tools_core.dart';
part 'tools_phone.dart';
part 'builder.dart';
part 'mcp.dart';
part 'github.dart';
part 'live.dart';
part 'api.dart';

/// ChatGPT models as the picker names them (same catalogue and patterns as the web-view app).
class ModelInfo {
  const ModelInfo(this.id, this.label, this.short, this.pattern, [this.efforts = const [], this.blurb = '']);
  final String id, label, short, pattern, blurb;
  final List<String> efforts;
  Map<String, dynamic> toPage({bool noFast = false}) => {'label': label, 'pattern': pattern, 'noFast': noFast};
}

const instantRe = r'^((gpt[-\s]?[\d.]+\s+)?instant|instant\b.*|fast|auto)$';
const models = <ModelInfo>[
  ModelInfo('current', "ChatGPT's choice", 'ChatGPT', '', [], 'Whatever the ChatGPT page has selected'),
  ModelInfo('instant', 'Instant', 'Instant', instantRe, [], 'Fastest answers, no long thinking'),
  ModelInfo('sol62', 'GPT-6.2 Sol', 'GPT-6.2', r'^((GPT[-\s]?)?6\.2(\s+Sol)?|Latest)$', ['Instant', 'Medium', 'High', 'Extra High'], 'Newest model, adjustable reasoning'),
  ModelInfo('sol6', 'GPT-6 Sol', 'GPT-6', r'^(GPT[-\s]?)?6(\s+Sol)?$', ['Instant', 'Medium', 'High', 'Extra High'], 'Strong all-rounder'),
  ModelInfo('luna', 'GPT-5.6 Luna', 'Luna', r'^(GPT[-\s]?5\.6\s+)?Luna$', ['Default', 'Think'], 'Light and quick'),
  ModelInfo('pro6', 'GPT-6 Pro', 'GPT-6 Pro', r'^(GPT[-\s]?)?6(\s+Astra)?\s+Pro$', [], 'Longest reasoning for hard problems'),
];
ModelInfo modelById(String id) => models.firstWhere((m) => m.id == id, orElse: () => models.first);

/// The exact instruction Always-On sends when a task's generation ends before it is complete.
const continueText =
    'Continue working from where you left off. Review your current progress, remaining objectives and latest tool results. Do not repeat completed work.';

/// A pending approval shown in the chat: the UI answers it with [resolve].
class Approval {
  Approval(this.item, this.what);
  final Item item;
  final String what;
  final _c = Completer<bool>();
  Future<bool> get future => _c.future;
  void resolve(bool ok) { if (!_c.isCompleted) _c.complete(ok); }
}

/// Live, unsaved state of a running chat.
class _Run {
  bool abort = false;
  bool interrupt = false;
  bool denied = false;
  int mcpInFlight = 0;
  final images = <String>[]; // screenshot / file ids to attach to the next message
  bool usedPhone = false; // this task worked in other apps: bring the user back when it ends
  String lastReply = '';
  String thinking = '';
  /// Files as they were before this task first changed them (null = did not exist).
  final originals = <String, String?>{};
  final sigs = <String>[];
  final started = DateTime.now();
  final execs = <String>{}; // native exec callback ids, killed on Stop
  HttpClient? http; // the API provider's open request, closed on Stop or redirect
}

class Engine extends ChangeNotifier {
  final settings = Settings();
  final List<Chat> chats = [];
  final List<Project> projects = [Project('scratch', 'Scratch')];
  final Map<String, List<Map<String, dynamic>>> toolLogs = {};
  String? currentId;
  /// One ChatGPT page per chat (helper chats included), at most [maxPages]; idle ones are recycled.
  final Map<String, ChatGptPage> pages = {};
  static const maxPages = 4;
  ChatGptPage? signInPage;
  /// The page shown full-screen ('signin' or a chat id), if any.
  String? shownPage;
  final Map<String, Approval> approvals = {};
  final Map<String, _Run> _runs = {};
  final Map<String, Completer<void>> _pageLocks = {};
  final Map<String, String> _applied = {};
  final _toasts = StreamController<String>.broadcast();
  Stream<String> get toasts => _toasts.stream;
  Timer? _saveTimer, _tick;
  Map<String, dynamic> phone = {'enabled': false};
  Map<String, dynamic> shz = {};
  Map<String, dynamic> mcp = {'running': false};

  Chat? get current => chats.where((c) => c.id == currentId).firstOrNull;
  Chat? byId(String? id) => chats.where((c) => c.id == id).firstOrNull;
  Project projectOf(Chat c) => projects.firstWhere((p) => p.id == c.projectId, orElse: () => projects.first);
  List<Chat> workersOf(Chat c) => chats.where((w) => w.parent == c.id).toList();
  _Run _rt(Chat c) => _runs.putIfAbsent(c.id, _Run.new);
  void toast(String s) => _toasts.add(s);

  /// Whether Chat Fusion is on screen (set from the app lifecycle in main.dart).
  bool foreground = true;

  Future<void> init({bool withPages = true}) async {
    await Store.init();
    await Store.workspace.create(recursive: true);
    final j = await Store.load();
    settings.load(Map<String, dynamic>.from(j['settings'] ?? {}));
    for (final p in (j['projects'] as List? ?? [])) {
      if (p is Map && p['id'] != 'scratch') projects.add(Project.fromJson(p));
    }
    for (final p in projects) {
      await Directory('${Store.workspace.path}/${p.folder}').create(recursive: true);
    }
    for (final c in (j['chats'] as List? ?? [])) {
      try {
        chats.add(Chat.fromJson(Map<String, dynamic>.from(c)));
      } catch (_) {}
    }
    (j['toolLogs'] as Map? ?? {}).forEach((k, v) => toolLogs['$k'] = [for (final e in v as List) Map<String, dynamic>.from(e)]);
    chats.sort((a, b) => b.updated.compareTo(a.updated));
    currentId = j['current'] ?? chats.where((c) => c.parent == null).firstOrNull?.id;
    if (withPages) {
      Native.init();
      Native.events.listen(_onNative);
      signInPage = await ChatGptPage.create();
      await refreshPhone();
      if (settings.mcpOn) await mcpStart(true);
      if (settings.persistent) await Native.raw('persistent', [true]);
      if (settings.bubble) await Native.raw('bubble', [true]);
      _tick = Timer.periodic(const Duration(seconds: 30), (_) => _checkinTick());
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void touch([Chat? c]) {
    if (c != null) c.updated = DateTime.now();
    notifyListeners();
    // At most one save every 1.5 s: encoding every chat on each streaming tick caused jank.
    _saveTimer ??= Timer(const Duration(milliseconds: 1500), () { _saveTimer = null; save(); });
  }

  Future<void> save() => Store.save({
        'settings': settings.toJson(), 'current': currentId, 'chats': chats.map((c) => c.toJson()).toList(),
        'projects': projects.where((p) => p.id != 'scratch').map((p) => p.toJson()).toList(), 'toolLogs': toolLogs,
      });

  // ------------------------------------------------------------------ chats & projects
  Chat newChat({String? projectId, String? parent, String? workerName, String? title, bool select = true}) {
    final lead = byId(parent);
    final c = Chat(
      id: DateTime.now().microsecondsSinceEpoch.toRadixString(36),
      title: title ?? workerName ?? 'New chat',
      projectId: projectId ?? lead?.projectId ?? current?.projectId ?? 'scratch',
      parent: parent, workerName: workerName,
      model: lead?.model ?? 'current', effort: lead?.effort ?? '',
    )..mode = parent != null ? 'always' : settings.defaultMode;
    chats.insert(0, c);
    if (select) currentId = c.id;
    touch(c);
    return c;
  }

  void open(Chat c) { currentId = c.id; touch(); }

  void deleteChat(Chat c) {
    for (final w in workersOf(c)) { deleteChat(w); }
    stop(c);
    chats.remove(c);
    _closePage(c.id);
    if (currentId == c.id) currentId = chats.where((x) => x.parent == null).firstOrNull?.id;
    touch();
  }

  void renameChat(Chat c, String t) { c.title = t.trim().isEmpty ? c.title : t.trim(); touch(c); }
  void pin(Chat c) { c.pinned = !c.pinned; touch(c); }

  Project newProject(String name) {
    final id = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');
    final base = id.isEmpty ? 'project' : id;
    var pid = base;
    for (var i = 2; projects.any((p) => p.id == pid); i++) { pid = '$base-$i'; }
    final p = Project(pid, name.trim().isEmpty ? pid : name.trim());
    projects.add(p);
    Directory('${Store.workspace.path}/${p.folder}').create(recursive: true);
    touch();
    return p;
  }

  void deleteProject(Project p) {
    if (p.id == 'scratch') return;
    for (final c in chats.where((c) => c.projectId == p.id)) { c.projectId = 'scratch'; }
    projects.remove(p);
    touch();
  }

  Item push(Chat c, Item it) { c.items.add(it); touch(c); return it; }

  // ------------------------------------------------------------------ controls
  void stop(Chat c) {
    final rt = _rt(c);
    rt.abort = true;
    if (c.status == 'paused') c.status = 'running';
    for (final a in approvals.values.where((a) => c.items.contains(a.item)).toList()) { a.resolve(false); }
    pages[c.id]?.stop();
    rt.http?.close(force: true);
    if (live.on && live.chatId == c.id) { Native.raw('liveStopSpeaking'); Native.raw('liveStatusText', ['Stopped']); }
    for (final id in rt.execs) { Native.raw('stopExec', [id]); }
    _builderStop(c);
    for (final w in workersOf(c)) { if (w.running) stop(w); }
    touch(c);
  }

  /// Pause takes effect at the next execution boundary (after the current reply or tool).
  void pause(Chat c) {
    if (c.status != 'running') return;
    c.status = 'paused';
    push(c, Item(kind: 'note', text: 'Paused — it stops at the next step boundary. Resume to carry on.'));
    for (final w in workersOf(c)) { if (w.status == 'running') { w.status = 'paused'; touch(w); } }
  }

  void resume(Chat c) {
    if (c.status == 'paused') {
      c.status = 'running';
      push(c, Item(kind: 'note', text: 'Resumed.'));
      for (final w in workersOf(c)) { if (w.status == 'paused') { w.status = 'running'; touch(w); } }
      return;
    }
    // An interrupted or stopped task is resumed with the continuation instruction.
    if (!c.running && c.primed) _start(c, '$continueText\n${_checkpoint(c)}', note: 'Resuming the task.');
  }

  /// Steering while the AI works: injected at the next boundary without restarting the task.
  /// [interrupt] stops the current generation first so it applies at once (redirect).
  void steerChat(Chat c, String text, {bool interrupt = false}) {
    final t = text.trim();
    if (t.isEmpty) return;
    c.steer.add(t);
    final now = interrupt || c.mode == 'steer';
    push(c, Item(kind: 'steer', text: t, status: now ? 'redirect' : 'queued'));
    for (final w in workersOf(c)) {
      if (w.running) { w.steer.add('[From the lead chat] $t'); touch(w); }
    }
    if (now) {
      _rt(c).interrupt = true;
      pages[c.id]?.stop();
      _rt(c).http?.close(force: true);
    }
    if (c.status == 'paused') resume(c);
  }

  void setMode(Chat c, String m) {
    c.mode = m;
    if (m == 'plan') c.planApproved = false;
    touch(c);
  }

  /// Always-On work time in minutes (0 = until done). For a running chat the time counts from now.
  void setWorkMinutes(Chat c, int m) {
    c.workMinutes = m.clamp(0, 1440);
    if (c.running) c.workUntil = m > 0 ? DateTime.now().add(Duration(minutes: m)) : null;
    touch(c);
  }

  void approvePlan(Chat c) {
    c.planApproved = true;
    _start(c, 'Plan approved. Execute it now, step by step, keeping the plan updated with update_plan. When everything is done and verified, call session_finish.',
        note: 'Plan approved — executing.');
  }

  // ------------------------------------------------------------------ prompt
  String folderOf(Chat c) => projectOf(c).folder;
  bool get phoneOn => phone['enabled'] == true && (settings.phoneSee != 'off' || settings.phoneAct != 'off');

  List<String> toolLines(Chat c) => [
        if (settings.read) ...['read {path, from?, to?} — read a file or list a folder', 'find {path?, name?, text?} — find files by glob name and/or regex text'],
        if (settings.write != 'off') ...['write {path, content} — create or replace a file', 'edit {path, old, new} — replace text that occurs exactly once'],
        if (settings.exec != 'off') 'exec {command, cwd?, timeout?} — run a shell command (Android /system/bin/sh and toybox; no root); output streams live',
        'ask_user_to_run {command, cwd?, purpose, expect} — hand the user a step only they can do; you get their reply',
        'update_plan {steps:[{text, status: pending|in_progress|completed}]} — show or refresh the task plan',
        if (settings.workers && c.parent == null)
          'agents {action: spawn|send|read|list|wait, name?, task?, message?, timeout_s?} — helper chats (subagents), each its own ChatGPT chat working in parallel; wait blocks until the named (or all) helpers finish',
        ...phoneToolLines(),
        ...liveToolLines(c),
        ...builderToolLines(),
        if (settings.githubUser.isNotEmpty && projectOf(c).repo != null)
          'github_pr {title, body?, branch?} — open a pull request on ${projectOf(c).repo} with every change in this project since it was imported (the user sees the diff and approves)',
        if (settings.themeTool) 'theme_set {accent: "#hex", dark?: bool} — restyle Chat Fusion: one accent colour builds the whole Material palette',
        if (settings.finish) 'session_finish {summary} — say the WHOLE task is complete and verified (ends Persistent mode)',
      ];

  String _modeText(Chat c) => switch (c.mode) {
        'always' => '- Mode: PERSISTENT. Keep working until the task is complete and verified, then call session_finish. If you stop early the app asks you to continue.',
        'steer' => '- Mode: STEER. The user may redirect you mid-task; follow the newest steering message and keep finished work.',
        'parallel' => '- Mode: PARALLEL. Split independent parts of the task into helper chats with agents {action:"spawn"}, then agents {action:"wait"}, review their results and combine them. Do dependent work yourself.',
        'plan' => c.planApproved
            ? '- Mode: PLAN (approved). Execute the approved plan.'
            : '- Mode: PLAN. First call update_plan with a complete plan and explain it briefly. Do NOT run any other tool until the user approves the plan.',
        'live' => liveText(c),
        _ => '',
      };

  String preamble(Chat c) {
    final mcpMode = settings.transport == 'mcp';
    return [
      '# Chat Fusion — operating instructions',
      "You are connected to the user's Android phone through Chat Fusion, an app that runs real tools for you. You are NOT limited to text: you can read and write files, run shell commands${phoneOn ? ', SEE the phone screen (screenshots + a list of on-screen elements) and CONTROL the phone (tap, swipe, type, press keys, open apps)' : ''}. Never say you cannot act — use the tools.",
      '',
      '## How to call tools',
      if (mcpMode) ...[
        '- Use the tools of the "Chat Fusion" connector (MCP) that is enabled in this chat. Pass "chat": "${c.id}" in every call so results go to this chat.',
        '- If the connector is not available, say so once and use fusion-tool blocks as below.',
      ],
      '- Reply with one or more fenced code blocks tagged `fusion-tool`, each holding exactly ONE JSON object with a "tool" field. Example:',
      '```fusion-tool\n{"tool":"read","path":"${folderOf(c)}/README.md"}\n```',
      '- After the tool blocks, STOP and wait. The app runs them and replies with `fusion-result` blocks (and screenshots as attached images).',
      '- Up to 8 calls per message. Use plain JSON: double quotes, no comments, no trailing commas.',
      '',
      '## Tools',
      ...toolLines(c).map((s) => '- $s'),
      '',
      '## Workspace',
      '- Project "${projectOf(c).name}": ${folderOf(c)} (paths are relative to the app workspace; stay inside this project).',
      "- Commands run in Android's /system/bin/sh with toybox as the app's sandbox user: no root, no python/node/git by default. For things only the user can run (e.g. in Termux), use ask_user_to_run.",
      '- exec times out after 120 s unless you pass "timeout" (max 600) and has no stdin, so never run interactive commands. Never scan / or /proc.',
      '- When the user asks for a file (a document, page, script, data, a game), create it with the write tool in this project folder. Every file you write shows up in the user\'s Space tab, where they can preview it, save it to Downloads or ask you to change it.',
      if (phoneOn) ...[
        '',
        '## Phone control',
        '- Coordinates are in "view space": the screen scaled to 720 px wide, the same size as the screenshots. Element bounds are [left, top, right, bottom]; tap the CENTER of an element.',
        '- Loop: phone_observe → decide → act → phone_observe again to confirm. Prefer phone_tap {"text": "..."} when the element has visible text.',
        '- NEVER type passwords, payment details or one-time codes, and never confirm purchases, payments, deletions or messages to other people without the user asking for that exact action.',
      ],
      '',
      '## Working style',
      _modeText(c),
      '- For multi-step work, call update_plan first and keep it updated (pending / in_progress / completed).',
      c.parent != null
          ? '- You are helper "${c.workerName}" of a lead chat. Do only your task, then call session_finish with a concise result.'
          : '- When the whole task is done, call session_finish with a short summary.',
      '- Messages starting with [Steering] are the user correcting you mid-task: apply them at once.',
      '- The user approves actions when their settings ask for it. A denied call is final — do not retry it another way.',
      '- Be concise in chat; put the work in the tools. Do not use emoji.',
      '',
      '## Showing results in the app',
      '- To show the user something better than plain text (a summary, stats, a list of files, a choice, a progress report, a web page or game you built), reply with a fenced block tagged `fusion-ui` holding one JSON object: {"title"?, "blocks": [...]}.',
      '- Block types: {"type":"text","text"} · {"type":"stats","items":[{"label","value"}]} · {"type":"list","items":[{"title","subtitle"?,"icon"?}]} · {"type":"progress","label","value":0..1} · {"type":"table","columns":[...],"rows":[[...]]} · {"type":"callout","tone":"info|success|warning|error","text"} · {"type":"chips","items":["..."]} · {"type":"buttons","items":[{"label","send"}]} (tapping sends "send" as the user\'s next message) · {"type":"code","lang","text"} · {"type":"image","path"} (a workspace image) · {"type":"web","path","title"?} (opens a workspace HTML file, e.g. a game, in a preview).',
      '- icon names: file, folder, image, code, check, warning, error, phone, app, link, star, time, download, music, video, game.',
      '- fusion-ui is for showing; it never runs tools.',
      '',
      '## Writing blocks',
      '- When you write something the user will copy, send or keep editing (an email, a message, a post, a letter, instructions, a plan, notes, a story), put it in a fenced block tagged `writing` whose first line is `# Title`, with Markdown inside. The app shows it as a document card the user can open, edit, copy and share.',
      '- To revise a writing block, reply with a new `writing` block with exactly the same title and the full new text; it becomes the next version. Keep any short comment outside the block.',
    ].join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }

  String reminder(Chat c) =>
      '[Chat Fusion: tools via ${settings.transport == 'mcp' ? 'the Chat Fusion connector (chat "${c.id}") or ' : ''}```fusion-tool``` JSON blocks as in the first message. ${_modeText(c).replaceFirst('- ', '')} Tools: ${toolLines(c).map((t) => t.split(' ').first).join(', ')}.]';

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
      for (final m in RegExp(r'```fusion-tool\s*\n([\s\S]*?)```').allMatches(text)) { tryAdd(m.group(1)); }
    }
    if (calls.isEmpty) {
      for (final s in jsonSpans(text)) { tryAdd(s.$3); }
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
    // A tool call still being written (no closing brace yet) is hidden too, with its label.
    final open = RegExp(r'(fusion-tool\s*)?\{\s*"tool"\s*:').firstMatch(s);
    if (open != null) s = s.substring(0, open.start);
    s = s.replaceAll(RegExp(r'```(json|fusion[-\w]*)\s*$'), '');
    // While streaming, the start of a tool block can show as a last line like "fus" or
    // "```fusion-to": drop a final line that is only the beginning of a tool fence.
    s = s.replaceAll(RegExp(r'\n\s*(`{1,3}\s*)?(fus|fusi|fusio|fusion|fusion-[a-z]*)\s*$'), '');
    if (RegExp('```').allMatches(s).length.isOdd) s = s.replaceAll(RegExp(r'\n\s*```\s*$'), '');
    return s.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  // ------------------------------------------------------------------ the task loop
  /// Sends a message. While the chat is working, it becomes steering instead.
  Future<void> sendMessage(Chat c, String text, {List<Map<String, dynamic>> files = const []}) async {
    if (c.running) { steerChat(c, text); return; }
    c.continuations = 0;
    c.finished = null;
    c.workUntil = c.timed ? DateTime.now().add(Duration(minutes: c.workMinutes)) : null;
    if (c.mode == 'plan') c.planApproved = false;
    final u = push(c, Item(kind: 'user', text: text, image: files.where((f) => f['thumb'] != null).firstOrNull?['thumb']));
    if (files.isNotEmpty) u.meta = files.map((f) => f['name']).join(', ');
    if (c.title == 'New chat') {
      final first = text.split('\n').first;
      c.title = first.substring(0, first.length.clamp(0, 48));
    }
    final rt = _runs[c.id] = _Run();
    rt.images.addAll(files.map((f) => '${f['id']}'));
    final payload = c.primed ? '$text\n\n${reminder(c)}' : '${preamble(c)}\n\n---\nTask:\n$text';
    c.primed = true;
    await _task(c, payload);
  }

  void _start(Chat c, String text, {String? note}) {
    if (c.running) return;
    _runs[c.id] = _Run();
    if (note != null) push(c, Item(kind: 'note', text: note));
    final payload = c.primed ? text : '${preamble(c)}\n\n---\nTask:\n$text';
    c.primed = true;
    unawaited(_task(c, payload));
  }

  Future<void> _lockPage(Chat c) async {
    while (_pageLocks.containsKey(c.id)) { await _pageLocks[c.id]!.future; }
    _pageLocks[c.id] = Completer<void>();
  }

  void _unlockPage(Chat c) => _pageLocks.remove(c.id)?.complete();

  Future<void> _boundary(Chat c) async {
    while (c.status == 'paused' && !_rt(c).abort) { await Future.delayed(const Duration(milliseconds: 400)); }
  }

  String _steering(Chat c) {
    if (c.steer.isEmpty) return '';
    final s = c.steer.map((x) => '- $x').join('\n');
    c.steer.clear();
    for (final it in c.items.where((i) => i.kind == 'steer' && i.status != 'sent')) { it.status = 'sent'; }
    return '\n\n[Steering] The user sent this while you were working. Apply it now — keep completed work, change the plan if needed:\n$s';
  }

  String _checkpoint(Chat c) {
    final done = c.plan.where((s) => s.status == 'completed').length;
    final open = c.plan.where((s) => s.status != 'completed').map((s) => s.text).take(8).toList();
    return [
      c.timed && c.workUntil != null
          ? '[Checkpoint · continuation ${c.continuations} · ${_left(c)} of the ${fmtMinutes(c.workMinutes)} work session left'
          : '[Checkpoint · continuation ${c.continuations}/${settings.alwaysBudget}',
      if (c.plan.isNotEmpty) ' · plan $done/${c.plan.length} done${open.isEmpty ? '' : '; remaining: ${open.join('; ')}'}',
      if (c.touched.isNotEmpty) ' · files changed: ${c.touched.take(12).join(', ')}',
      c.timed ? '. Keep improving, testing and verifying the work until the session ends; call session_finish when a milestone is complete.]'
          : '. When everything is complete and verified, call session_finish.]',
    ].join();
  }

  String _left(Chat c) {
    final m = c.workUntil == null ? 0 : c.workUntil!.difference(DateTime.now()).inMinutes.clamp(0, 1 << 20);
    return fmtMinutes(m);
  }

  bool _timeLeft(Chat c) => c.timed && c.workUntil != null && DateTime.now().isBefore(c.workUntil!);

  static bool recoverable(Object e) {
    final s = '$e'.toLowerCase();
    return !s.contains('sign in') && (s.contains('did not load') || s.contains("didn't accept") || s.contains('could not send') ||
        s.contains('network') || s.contains('connection') || s.contains('timeout') || s.contains('timed out') || s.contains('page'));
  }

  Future<void> _task(Chat c, String firstPayload) async {
    final rt = _rt(c);
    c.status = 'running';
    touch(c);
    if (!useApi) await _waitSlot(c);
    await _lockPage(c);
    var payload = firstPayload;
    var rounds = 0, retries = 0;
    var sent = false;
    // A timed run keeps the app alive (foreground notification) even if persistent mode is off.
    // Every run keeps the app alive (a foreground notification), so it keeps going while the
    // user, or ChatGPT, is in another app. Turned off again when no run is left.
    final keepAlive = !settings.persistent;
    if (keepAlive) Native.raw('persistent', [true]);
    try {
      while (!rt.abort) {
        try {
          if (c.mode == 'live') payload = await liveContext(c, payload);
          if (!useApi) {
            await _openPage(c);
            await _pickModel(c);
            await _attachPending(c);
          }
          sent = false;
          final reply = useApi ? await apiSendAndWait(c, payload, onSent: () => sent = true) : await _sendAndWait(c, payload, onSent: () => sent = true);
          if (c.mode == 'live' && live.on && live.chatId == c.id && !rt.abort) {
            final say = speakable('${reply['text'] ?? ''}');
            if (say.isNotEmpty && !live.muted) Native.raw('liveSay', [say]);
            Native.raw('liveStatusText', [parseTools('${reply['text'] ?? ''}', (reply['code'] as List?) ?? []).isEmpty ? 'Listening' : 'Working']);
          }
          retries = 0;
          if (rt.abort) break;
          await _boundary(c);
          if (rt.abort) break;
          final text = '${reply['text'] ?? ''}';
          final calls = parseTools(text, (reply['code'] as List?) ?? []);
          if (calls.isNotEmpty) {
            if (settings.maxRounds > 0 && ++rounds > settings.maxRounds) {
              push(c, Item(kind: 'note', text: 'Stopped after ${settings.maxRounds} tool rounds (Settings → limits).'));
              break;
            }
            final sig = jsonEncode(calls);
            rt.sigs.add(sig);
            if (rt.sigs.length >= 3 && rt.sigs.reversed.take(3).every((s) => s == sig)) {
              push(c, Item(kind: 'note', text: 'Stopped: the same tool calls were repeated three times in a row.', error: true));
              break;
            }
            final results = await _runCalls(c, calls);
            if (rt.abort) break;
            await _boundary(c);
            payload = results.join('\n') + _steering(c);
            if (c.finished != null && _timeLeft(c)) {
              push(c, Item(kind: 'note', text: 'Milestone: ${c.finished}. Working on — ${_left(c)} left of the session.', status: 'continue'));
              c.finished = null;
            } else if (c.finished != null) {
              if (useApi) {
                _apiHist[c.id]?.user(payload, const []);
              } else {
                await _attachPending(c);
                await pages[c.id]?.send(payload);
              }
              break;
            }
            continue;
          }
          // The reply ended without tool calls.
          if (c.steer.isNotEmpty) { payload = _steering(c).trim(); continue; }
          if (c.mode == 'plan' && !c.planApproved) {
            push(c, Item(kind: 'note', text: 'Plan ready — approve it to start, or send changes.', status: 'plan'));
            break;
          }
          final keepGoing = c.mode == 'always' || c.mode == 'steer' || c.mode == 'parallel' || (c.mode == 'plan' && c.planApproved) || c.parent != null;
          if (!keepGoing || !settings.finish) break;
          if (rt.denied) { push(c, Item(kind: 'note', text: 'Persistent stopped: an action was denied, so it needs you.')); break; }
          if (c.timed) {
            if (!_timeLeft(c)) {
              push(c, Item(kind: 'note', text: 'Work session over: ${fmtMinutes(c.workMinutes)} done after ${c.continuations} continuations.', status: 'finished'));
              break;
            }
            if (c.finished != null) {
              push(c, Item(kind: 'note', text: 'Milestone: ${c.finished}. Working on — ${_left(c)} left of the session.', status: 'continue'));
              c.finished = null;
            }
            final norm = stripTools(text).replaceAll(RegExp(r'\s+'), ' ').trim();
            rt.sigs.add('reply:$norm');
            if (norm.isNotEmpty && rt.sigs.length >= 3 && rt.sigs.reversed.take(3).every((x) => x == 'reply:$norm')) {
              push(c, Item(kind: 'note', text: 'Work session stopped: ChatGPT gave the same answer three times in a row without doing anything.', error: true));
              break;
            }
            c.continuations++;
            push(c, Item(kind: 'note', text: 'Continuing · ${_left(c)} left', status: 'continue'));
            payload = '$continueText\n${_checkpoint(c)}';
            continue;
          }
          if (c.finished != null) break;
          if (c.continuations >= settings.alwaysBudget) {
            push(c, Item(kind: 'note', text: 'Persistent stopped: ${settings.alwaysBudget} continuations used (the budget in Settings).'));
            break;
          }
          if (settings.taskMinutes > 0 && DateTime.now().difference(rt.started).inMinutes >= settings.taskMinutes) {
            push(c, Item(kind: 'note', text: 'Persistent stopped: the ${settings.taskMinutes}-minute task budget is used.'));
            break;
          }
          final norm = stripTools(text).replaceAll(RegExp(r'\s+'), ' ').trim();
          if (norm.isNotEmpty && norm == rt.lastReply) {
            push(c, Item(kind: 'note', text: 'Persistent stopped: ChatGPT gave the same answer twice without progress.'));
            break;
          }
          rt.lastReply = norm;
          c.continuations++;
          push(c, Item(kind: 'note', text: 'Continuing (${c.continuations}/${settings.alwaysBudget}) — the task is not finished yet.', status: 'continue'));
          payload = '$continueText\n${_checkpoint(c)}';
        } catch (e) {
          if (rt.abort) break;
          // A timed session gets more patience: up to 10 tries, waiting up to a minute between.
          final limit = c.timed && _timeLeft(c) ? (settings.retryLimit < 10 ? 10 : settings.retryLimit) : settings.retryLimit;
          if (!recoverable(e) || retries >= limit) rethrow;
          retries++;
          push(c, Item(kind: 'note', text: 'Connection problem (${'$e'.replaceFirst('Exception: ', '')}). Recovering — try $retries of $limit.'));
          await Future.delayed(Duration(seconds: (5 * retries).clamp(3, 60)));
          _applied.remove(c.id);
          if (!useApi) await pages[c.id]?.load(c.url ?? 'https://chatgpt.com/');
          if (sent) payload = '$continueText\n${_checkpoint(c)}';
        }
      }
      c.status = rt.abort ? 'idle' : (c.items.lastOrNull?.status == 'plan' ? 'plan' : 'done');
      if (c.finished != null) push(c, Item(kind: 'note', text: 'Finished: ${c.finished}', status: 'finished'));
      _afterTurn(c);
    } catch (e) {
      c.status = 'error';
      push(c, Item(kind: 'note', text: '$e'.replaceFirst('Exception: ', ''), error: true));
    } finally {
      await _pushChanges(c, rt);
      if (keepAlive && !settings.persistent && !chats.any((x) => x != c && x.running)) Native.raw('persistent', [false]);
      // ChatGPT sent the user into other apps: come back to the chat when the task ends.
      if (rt.usedPhone && !foreground && settings.returnToApp) Native.raw('appToFront');
      _unlockPage(c);
      for (final it in c.items) { it.streaming = false; }
      if (!chats.any((x) => x.running)) Native.raw('phoneBarHide');
      touch(c);
    }
  }

  /// The task's file changes as one card: every file it wrote or edited, before vs now.
  Future<void> _pushChanges(Chat c, _Run rt) async {
    if (rt.originals.isEmpty || c.parent != null) return;
    final diffs = <FileDiff>[];
    for (final e in rt.originals.entries.take(40)) {
      final f = File('${Store.workspace.path}/${e.key}');
      final now = await f.exists() ? await f.readAsString().catchError((_) => '') : null;
      if (now == e.value) continue;
      diffs.add(diffText(e.key, e.value, now, maxLines: 300));
    }
    rt.originals.clear();
    if (diffs.isNotEmpty) push(c, Item(kind: 'changes')..diffs = diffs);
  }

  Future<void> _waitSlot(Chat c) async {
    // At most three chats talk to ChatGPT at once (pages are heavy on a phone).
    while (!_rt(c).abort && _pageLocks.keys.where((k) => k != c.id).length >= 3) {
      await Future.delayed(const Duration(seconds: 1));
    }
  }

  Future<ChatGptPage> pageFor(Chat c) async {
    final have = pages[c.id];
    if (have != null) return have;
    while (pages.length >= maxPages) {
      final idle = pages.keys.where((k) => !(byId(k)?.running ?? false) && k != shownPage).toList();
      if (idle.isEmpty) break;
      _closePage(idle.first);
    }
    final p = await ChatGptPage.create(c.url ?? 'https://chatgpt.com/');
    pages[c.id] = p;
    notifyListeners();
    return p;
  }

  void _closePage(String id) {
    pages.remove(id);
    _applied.remove(id);
    if (shownPage == id) shownPage = null;
    notifyListeners();
  }

  Future<void> _openPage(Chat c) async {
    final p = await pageFor(c);
    final want = c.url ?? 'https://chatgpt.com/';
    final fresh = c.url == null && p.url.startsWith('https://chatgpt.com/') && !p.url.contains('/c/');
    if (p.url != want && !fresh) await p.load(want);
    for (var i = 0; i < 60; i++) {
      final st = await p.status();
      if (st['ok'] == true && st['composer'] == true) {
        if (!settings.signedIn && st['signedIn'] == true) { settings.signedIn = true; touch(); }
        return;
      }
      if (st['ok'] == true && st['signedIn'] == false && i > 10) throw Exception('Sign in to ChatGPT first (Settings → ChatGPT account).');
      await Future.delayed(const Duration(milliseconds: 700));
    }
    throw Exception('The ChatGPT page did not load. Check your connection.');
  }

  Future<void> _attachPending(Chat c) async {
    final rt = _rt(c);
    if (rt.images.isEmpty) return;
    final ids = List<String>.from(rt.images);
    rt.images.clear();
    final data = await Native.async('attachData', [jsonEncode(ids)], const Duration(seconds: 30));
    final files = data['list'];
    if (files is List && files.isNotEmpty) await pages[c.id]?.attach(files);
  }

  Future<Map<String, dynamic>> _pickOn(Chat c, ModelInfo m, String effort, {bool noFast = false}) async {
    final p = pages[c.id]!;
    await p.selectModel(m.toPage(noFast: noFast), effort);
    for (var i = 0; i < 50; i++) {
      await Future.delayed(const Duration(milliseconds: 400));
      final st = await p.status();
      final r = st['modelResult'];
      if (r is Map && r['status'] != 'running') return Map<String, dynamic>.from(r);
    }
    return {'status': 'timeout', 'reason': 'picker did not respond'};
  }

  Future<void> _pickModel(Chat c) async {
    final m = modelById(c.model);
    final key = '${c.model}|${c.effort}|${c.url ?? ''}';
    if (m.id == 'current' || _applied[c.id] == key) return;
    _applied[c.id] = key;
    final recheck = m.id == 'instant' && c.limitSwitched;
    final r = await _pickOn(c, m, c.effort, noFast: recheck);
    final ok = r['status'] == 'selected' || r['status'] == 'partial';
    if (!ok && recheck) {
      c.model = 'current';
      c.limitSwitched = false;
      push(c, Item(kind: 'note', text: "Your ChatGPT usage is back — using ChatGPT's model again."));
    } else if (!ok) {
      push(c, Item(kind: 'note', text: "${m.label} not selected (${r['reason'] ?? r['status']}). Using ChatGPT's current model."));
    }
  }

  Future<Map<String, dynamic>> _sendAndWait(Chat c, String text, {void Function()? onSent}) async {
    final p = pages[c.id]!;
    final rt = _rt(c);
    var sent = await p.send(text);
    for (var i = 0; sent['ok'] != true && i < 40; i++) {
      if (rt.abort) return {'text': ''};
      await Future.delayed(const Duration(seconds: 1));
      sent = await p.send(text);
    }
    if (sent['ok'] != true) throw Exception('${sent['error'] ?? 'Could not send'}');
    onSent?.call();
    rt.interrupt = false;
    rt.thinking = '';
    c.thinking = '';
    c.turnStarted = DateTime.now();
    var baseline = (sent['baseline'] as num?)?.toInt() ?? 0;
    final usersBefore = (sent['users'] as num?)?.toInt() ?? 0;
    var sentAt = DateTime.now(), lastProgress = DateTime.now();
    Item? item;
    var lastText = '', stable = 0, resends = 0, attempts = 0, limitSwitched = false, slowNoted = false;
    while (true) {
      // Poll quickly (about 2.5 times a second); a finished turn is picked up within half a second.
      await Future.delayed(const Duration(milliseconds: 400));
      if (rt.abort) { await p.stop(); return {'text': ''}; }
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
        final r = await _pickOn(c, modelById('instant'), '');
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
      final busy = st['busy'] == true || rt.mcpInFlight > 0;
      final confirmed = send['status'] == 'sent' && send['sentAt'] != null && DateTime.now().millisecondsSinceEpoch - (send['sentAt'] as num) > 2500;
      final isNew = st.containsKey('fresh') ? st['fresh'] == true : assistantCount > baseline;
      final went = item != null || busy || confirmed || userCount > usersBefore || isNew;
      final stuck = send['status'] == 'failed' || send['status'] == 'stuck';
      if (!went && (stuck || DateTime.now().difference(sentAt).inSeconds > 12)) {
        if (resends >= 3) throw Exception("ChatGPT didn't accept the message after 4 tries (page).");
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
      final th = '${st['thinking'] ?? ''}'.trim();
      if (th != rt.thinking && (item == null || item.text.isEmpty)) { rt.thinking = th; c.thinking = th; touch(c); }
      if (isNew && last != null) {
        item ??= push(c, Item(kind: 'assistant')..streaming = true);
        final t = '${last['text'] ?? ''}';
        if (t != lastText) { lastText = t; item.text = t; stable = 0; lastProgress = DateTime.now(); touch(c); } else { stable++; }
        if (rt.mcpInFlight > 0) stable = 0;
        // Steer: an interrupt ends the current generation now; the steering goes out next.
        if (rt.interrupt && st['busy'] != true) { item.streaming = false; touch(c); return last; }
        // About 36 s with no change ends the turn even if a busy signal is stuck on.
        if ((!busy && (st['lastComplete'] == true || stable >= 6)) || stable >= 90) {
          item.streaming = false;
          item.text = t;
          touch(c);
          if (settings.speakReplies && c.parent == null && c.mode != 'live') Native.raw('speak', [stripTools(t)]);
          return last;
        }
      } else if (busy) {
        lastProgress = DateTime.now();
      } else if (send['status'] == 'sent' && item == null && DateTime.now().difference(sentAt).inSeconds > 45 && !slowNoted) {
        slowNoted = true;
        push(c, Item(kind: 'note', text: 'ChatGPT is taking a while (thinking models can take minutes) — still waiting. Stop cancels.'));
      }
      if (DateTime.now().difference(lastProgress).inSeconds > 75) {
        attempts++;
        if (attempts % 4 == 2) await p.load(url.isNotEmpty ? url : (c.url ?? 'https://chatgpt.com/'));
        lastProgress = DateTime.now();
      }
    }
  }

  // ------------------------------------------------------------------ tools
  /// Runs one round of calls: consecutive read-only calls run concurrently, the rest in order.
  Future<List<String>> _runCalls(Chat c, List<Map<String, dynamic>> calls) async {
    final out = <String>[];
    final list = calls.take(8).toList();
    var i = 0;
    while (i < list.length && !_rt(c).abort) {
      if (readOnlyCall(list[i])) {
        var j = i;
        while (j < list.length && readOnlyCall(list[j])) { j++; }
        final rs = await Future.wait([for (final call in list.sublist(i, j)) runTool(c, call)]);
        for (var k = 0; k < rs.length; k++) {
          out.add('```fusion-result\n${jsonEncode({'tool': list[i + k]['tool'], 'result': _forModel(rs[k])})}\n```');
        }
        i = j;
      } else {
        final r = await runTool(c, list[i]);
        out.add('```fusion-result\n${jsonEncode({'tool': list[i]['tool'], 'result': _forModel(r)})}\n```');
        i++;
      }
    }
    return out;
  }

  static Map<String, dynamic> _forModel(Map<String, dynamic> r) => Map<String, dynamic>.from(r)..remove('thumb');

  String _inProject(Chat c, String? p) {
    final folder = folderOf(c);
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
    final prev = card.status;
    card.status = 'Waiting for you';
    touch(c);
    final lead = byId(c.parent);
    if (lead != null) touch(lead);
    Native.raw('notify', ['Chat Fusion needs you', what]);
    // In another app: ask on the floating pill too, so the user doesn't have to come back.
    if (!foreground && phone['enabled'] == true) {
      Native.async('phoneAsk', [what]).then((r) => a.resolve(r['allowed'] == true));
    }
    final ok = await a.future;
    approvals.removeWhere((k, v) => v == a);
    card.status = prev;
    if (!ok) _rt(c).denied = true;
    return ok;
  }

  Approval? approvalFor(Item it) => approvals.values.where((a) => a.item == it).firstOrNull;

  Future<Map<String, dynamic>> runTool(Chat c, Map<String, dynamic> call) async {
    final t = '${call['tool']}';
    final card = push(c, Item(kind: 'tool', tool: t, args: call, status: 'Running'));
    final sw = Stopwatch()..start();
    Map<String, dynamic> r;
    try {
      final err = validateArgs(t, call);
      r = err != null ? {'ok': false, 'error': err} : await _tool(c, card, t, call).timeout(const Duration(minutes: 15));
    } on TimeoutException {
      r = {'ok': false, 'error': 'Timed out after 15 minutes'};
    } catch (e) {
      r = {'ok': false, 'error': '$e'.replaceFirst('Exception: ', '')};
    }
    card.ok = r['ok'] != false;
    card.status = card.ok! ? 'Done' : '${r['error'] ?? 'Failed'}';
    card.meta ??= '${sw.elapsedMilliseconds} ms';
    final txt = const JsonEncoder.withIndent(' ').convert(_forModel(r));
    card.result = txt.length > 6000 ? '${txt.substring(0, 6000)}\n…' : txt;
    touch(c);
    return r;
  }

  Future<Map<String, dynamic>> _tool(Chat c, Item card, String t, Map<String, dynamic> a) async {
    if (t.startsWith('live_')) return liveTool(c, card, t, a);
    if (t.startsWith('phone_') || t == 'shizuku_exec') return phoneTool(c, card, t, a);
    if (t.startsWith('tool_')) return builderTool(c, card, t, a);
    if (t == 'github_pr') return githubTool(c, card, a);
    final custom = customTool(t);
    if (custom != null) return runCustom(c, card, custom, Map<String, dynamic>.from(a)..remove('tool')..remove('chat'));
    return coreTool(c, card, t, a);
  }

  // ------------------------------------------------------------------ settings & pages
  void update(void Function(Settings s) f) { f(settings); touch(); }
  void setModel(Chat c, String id, [String effort = '']) { c.model = id; c.effort = effort; touch(c); }

  /// Shows a chat's ChatGPT page (or the sign-in page) full-screen.
  Future<void> showPage(Chat? c) async {
    if (c == null) {
      shownPage = 'signin';
    } else {
      await pageFor(c);
      shownPage = c.id;
    }
    notifyListeners();
  }

  void hidePage() { shownPage = null; notifyListeners(); }
  ChatGptPage? get visiblePage => shownPage == 'signin' ? signInPage : pages[shownPage];
}
