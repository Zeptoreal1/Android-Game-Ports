import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'diff.dart';
import 'models.dart';
import 'native.dart';
import 'page.dart';
import 'coderun.dart';
import 'sandbox.dart';

part 'tools_core.dart';
part 'tools_phone.dart';
part 'builder.dart';
part 'mcp.dart';
part 'github.dart';
part 'live.dart';
part 'api.dart';
part 'app_control.dart';
part 'files.dart';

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
  /// More calls follow the one running now in the same reply (a chain of actions): in-between
  /// actions skip the full screen look, only the last one reports the new screen.
  bool moreCalls = false;
  /// The Live screenshot queued for the next send (only the newest one is uploaded).
  String? liveImage;
  /// Tool calls started while the reply was still streaming (signature, result), in order.
  final early = <(String, Future<String>)>[];
  /// What Live already said aloud from this reply (the words before its first tool block).
  String spokenEarly = '';
  Future<void> earlyChain = Future.value();
  /// The task's deadline passed (a timed session or the per-task minutes): it was stopped.
  bool expired = false;
  Timer? deadline;
  /// Steering messages included in the payload now being sent: marked delivered when the
  /// send is confirmed, put back in the queue otherwise.
  int steerInFlight = 0;
  /// Attachment ids that the page did not accept yet, with how often they failed.
  final attachFails = <String, int>{};
  /// The last tool round's calls and how many rounds in a row repeated them.
  String lastCalls = '';
  int sameCalls = 0;
  bool interrupt = false;
  bool denied = false;
  /// Persistent: session_finish was answered with the review pass already.
  bool finishReviewed = false;
  /// Persistent: continuations in a row in which ChatGPT did no work (no tool calls).
  int idle = 0;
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

/// Whether [path] is a video the background can play.
bool isVideoPath(String path) => RegExp(r'\.(mp4|webm|mkv|mov|3gp|m4v)$', caseSensitive: false).hasMatch(path);

class Engine extends ChangeNotifier {
  /// ChatGPT sometimes tries a ChatGPT connector/MCP app (whose tunnel can be down) instead of
  /// Chat Fusion's own tools. Those need no connector: tell it to write fusion-tool blocks.
  static String connectorHint(String reply) {
    if (completeCalls(reply).isNotEmpty) return '';
    if (!RegExp(r'tunnel|connector|MCP|not been seen|reconnect|bridge|connection fail|cannot (reach|access) the (tools|workspace)', caseSensitive: false).hasMatch(reply)) return '';
    return '\n[Chat Fusion: do NOT use any ChatGPT connector, app or MCP tool — it is not needed and its tunnel is down. '
        'Chat Fusion runs tools itself from your reply: write ```fusion-tool``` JSON blocks (as in the first message) and they run right away on the phone. Do that now.]';
  }

  /// Lets the engine part extensions redraw.
  void changed() => notifyListeners();
  /// The coding course menu (set by the UI): learn {language, action, lesson?}.
  static Future<Map<String, dynamic>> Function(Map<String, dynamic>)? learnTool;
  final codeRunner = CodeRunner();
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
  /// App control: the UI watches these to switch tabs and ring targets (see app_control.dart).
  final navRequest = ValueNotifier<(int, int)?>(null);
  /// A file or folder to open in the Space tab (app_navigate {path}).
  final openPath = ValueNotifier<String?>(null);
  final highlight = ValueNotifier<HighlightRequest?>(null);
  final Map<String, _Run> _runs = {};
  final Map<String, Completer<void>> _pageLocks = {};
  final Map<String, String> _applied = {};
  /// Saved chats this version could not read: kept verbatim and saved back.
  final List<dynamic> _badChats = [];
  /// What startup had to recover from, shown once (null = nothing to say).
  String? startupNotice;
  bool _listening = false;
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

  /// Loads saved state. Safe to call again after a failure (the boot screen's Retry): it
  /// starts from empty lists each time and never writes over what it could not read.
  Future<void> init({bool withPages = true}) async {
    chats.clear();
    projects.removeWhere((p) => p.id != 'scratch');
    toolLogs.clear();
    _badChats.clear();
    await Store.init();
    await Store.workspace.create(recursive: true);
    final j = await Store.load();
    final notes = <String>[if (Store.notice != null) Store.notice!];
    settings.load(j['settings'] is Map ? Map<String, dynamic>.from(j['settings']) : {});
    for (final p in (j['projects'] as List? ?? [])) {
      try {
        if (p is Map && p['id'] != 'scratch') projects.add(Project.fromJson(p));
      } catch (_) {}
    }
    for (final p in projects) {
      await Directory('${Store.workspace.path}/${p.folder}').create(recursive: true);
    }
    var badItems = 0;
    for (final c in (j['chats'] as List? ?? [])) {
      try {
        final chat = Chat.fromJson(Map<String, dynamic>.from(c as Map));
        badItems += chat.badItems.length;
        chats.add(chat);
      } catch (_) {
        _badChats.add(c);
      }
    }
    if (_badChats.isNotEmpty) notes.add('${_badChats.length} saved chat(s) could not be opened by this version; they are kept unchanged in the saved data.');
    if (badItems > 0) notes.add('$badItems saved message(s) could not be shown; they are kept unchanged in the saved data.');
    (j['toolLogs'] as Map? ?? {}).forEach((k, v) {
      try { toolLogs['$k'] = [for (final e in v as List) Map<String, dynamic>.from(e as Map)]; } catch (_) {}
    });
    chats.sort((a, b) => b.updated.compareTo(a.updated));
    final saved = j['current'];
    currentId = chats.any((c) => c.id == saved) ? saved as String : chats.where((c) => c.parent == null).firstOrNull?.id;
    startupNotice = notes.isEmpty ? null : notes.join('\n');
    if (withPages) {
      Native.init();
      if (!_listening) { _listening = true; Native.events.listen(_onNative); }
      signInPage ??= await ChatGptPage.create();
      await refreshPhone();
      if (settings.mcpOn) await mcpStart(true);
      if (settings.persistent) await Native.raw('persistent', [true]);
      if (settings.bubble) await Native.raw('bubble', [true]);
      syncNativeLook();
      _tick ??= Timer.periodic(const Duration(seconds: 30), (_) => _checkinTick());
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
    // The app going to the background flushes at once (flushNow, from main.dart).
    _saveTimer ??= Timer(const Duration(milliseconds: 1500), () { _saveTimer = null; save(); });
  }

  String? _saveError;
  Future<void> save() => Store.save({
        'settings': settings.toJson(), 'current': currentId, 'chats': [...chats.map((c) => c.toJson()), ..._badChats],
        'projects': projects.where((p) => p.id != 'scratch').map((p) => p.toJson()).toList(), 'toolLogs': toolLogs,
      }).then((_) => _saveError = null, onError: (Object e) {
        // Told once per distinct failure; the next save tries again with the newest state.
        if (_saveError != '$e') toast('Could not save your chats: $e');
        _saveError = '$e';
      });

  /// Writes any pending change now and waits for it (the app is leaving the foreground).
  Future<void> flushNow() async {
    if (_saveTimer != null) {
      _saveTimer!.cancel();
      _saveTimer = null;
    }
    await save();
    await Store.flush();
  }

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

  /// Removes a chat and its helpers; returns them (in order) so [restoreChats] can undo it.
  List<Chat> deleteChat(Chat c) {
    final gone = <Chat>[];
    for (final w in workersOf(c)) { gone.addAll(deleteChat(w)); }
    stop(c);
    chats.remove(c);
    gone.insert(0, c);
    _closePage(c.id);
    _runs.remove(c.id);
    if (currentId == c.id) currentId = chats.where((x) => x.parent == null).firstOrNull?.id;
    touch();
    return gone;
  }

  /// Undo for [deleteChat]: puts the chats back as they were (stopped).
  void restoreChats(List<Chat> gone, {bool select = true}) {
    for (final c in gone) {
      if (chats.any((x) => x.id == c.id)) continue;
      if (c.running) c.status = 'cancelled';
      chats.add(c);
    }
    chats.sort((a, b) => b.updated.compareTo(a.updated));
    if (select && gone.isNotEmpty) currentId = gone.first.id;
    touch();
  }

  void renameChat(Chat c, String t) { c.title = t.trim().isEmpty ? c.title : t.trim(); touch(c); }
  void pin(Chat c) {
    final lead = c.parent == null ? c : (byId(c.parent) ?? c);
    lead.pinned = !lead.pinned;
    if (lead != c) c.pinned = false;
    touch(lead);
  }

  Project newProject(String name) {
    final id = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');
    final base = id.isEmpty ? 'project' : id;
    // A removed project keeps its files, so an id whose folder is still on disk is not reused:
    // a new project never inherits an old one's files.
    bool taken(String id) => projects.any((p) => p.id == id) || Directory('${Store.workspace.path}/projects/$id').existsSync();
    var pid = base;
    for (var i = 2; taken(pid); i++) { pid = '$base-$i'; }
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
    _halt(c, rt);
    if (live.on && live.chatId == c.id) { Native.raw('liveStopSpeaking'); Native.raw('liveStatusText', ['Stopped']); }
    for (final w in workersOf(c)) { if (w.running) stop(w); }
    touch(c);
  }

  /// Stops every running task (the notification's or the bubble's Stop).
  void stopAll() {
    for (final c in chats.where((c) => c.running).toList()) { stop(c); }
  }

  /// The task's deadline: the timed session's end, or the per-task minutes (Settings).
  DateTime? _deadlineOf(Chat c, _Run rt) {
    final a = c.timed ? c.workUntil : null;
    final b = settings.taskMinutes > 0 ? rt.started.add(Duration(minutes: settings.taskMinutes)) : null;
    if (a == null) return b;
    if (b == null) return a;
    return a.isBefore(b) ? a : b;
  }

  /// (Re)arms the deadline timer of a running task: at the deadline the current reply or tool
  /// is stopped like Stop does, and the task ends as "stopped (time is up)".
  void _armDeadline(Chat c) {
    final rt = _rt(c);
    rt.deadline?.cancel();
    rt.deadline = null;
    final d = _deadlineOf(c, rt);
    if (d == null || !c.running) return;
    final left = d.difference(DateTime.now());
    rt.deadline = Timer(left.isNegative ? Duration.zero : left, () {
      if (!c.running || rt.abort) return;
      rt.expired = true;
      _halt(c, rt);
    });
  }

  /// Stops whatever is in flight for [c] (generation, HTTP, native commands, approvals).
  void _halt(Chat c, _Run rt) {
    rt.abort = true;
    if (c.status == 'paused') c.status = 'running';
    for (final a in approvals.values.where((a) => c.items.contains(a.item)).toList()) { a.resolve(false); }
    pages[c.id]?.stop();
    rt.http?.close(force: true);
    for (final id in rt.execs) { Native.raw('stopExec', [id]); }
    _builderStop(c);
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
    // An interrupted or stopped task is resumed with the continuation instruction. Resuming
    // renews the budget: a fresh continuation count and, for a timed session, a fresh
    // session of the chosen length (the old deadline has usually passed).
    if (!c.running && c.primed) {
      c.continuations = 0;
      c.workUntil = c.timed ? DateTime.now().add(Duration(minutes: c.workMinutes)) : null;
      _start(c, '$continueText\n${_checkpoint(c)}',
          note: c.timed ? 'Resuming the task with a new ${fmtMinutes(c.workMinutes)} session.' : 'Resuming the task (continuation budget renewed).');
    }
  }

  /// Steering while the AI works: injected at the next boundary without restarting the task.
  /// [interrupt] stops the current generation first so it applies at once (redirect).
  void steerChat(Chat c, String text, {bool interrupt = false, List<Map<String, dynamic>> files = const []}) {
    final t = text.trim();
    if (t.isEmpty && files.isEmpty) return;
    // Attachments go out with the next message ChatGPT gets (the steering's own send).
    if (files.isNotEmpty) _rt(c).images.addAll(files.map((f) => '${f['id']}'));
    final say = t.isEmpty ? '(see the attached file${files.length == 1 ? '' : 's'})' : t;
    c.steer.add(say);
    // In Live the AI is mid-conversation: what you type goes out now, not at the next step.
    final now = interrupt || c.mode == 'steer' || c.mode == 'live';
    push(c, Item(kind: 'steer', text: say, status: now ? 'redirect' : 'queued')
      ..files = files.isEmpty ? null : [for (final f in files) {'name': f['name'], if (f['thumb'] != null) 'thumb': f['thumb']}]);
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
    if (c.running) {
      c.workUntil = m > 0 ? DateTime.now().add(Duration(minutes: m)) : null;
      _armDeadline(c);
    }
    touch(c);
  }

  void approvePlan(Chat c) {
    c.planApproved = true;
    _start(c, 'Plan approved. Execute it now, step by step, keeping the plan updated with update_plan. When everything is done and verified, call session_finish.',
        note: 'Plan approved — executing.');
  }

  DateTime _barSent = DateTime(2000);
  String _barLast = '';
  /// The live line on the phone pill (what ChatGPT is doing), at most twice a second.
  void phoneBarLive(String text) {
    final now = DateTime.now();
    if (text == _barLast || now.difference(_barSent).inMilliseconds < 500) return;
    _barSent = now;
    _barLast = text;
    Native.raw('phoneBarLive', [text.length > 240 ? '${text.substring(0, 240)}…' : text]);
  }

  // ------------------------------------------------------------------ prompt
  String folderOf(Chat c) => projectOf(c).folder;
  bool get phoneOn => phone['enabled'] == true && (settings.phoneSee != 'off' || settings.phoneAct != 'off');

  List<String> toolLines(Chat c) => [
        if (settings.read) ...['read {path, from?, to?} — read a file or list a folder', 'find {path?, name?, text?} — find files by glob name and/or regex text'],
        if (settings.write != 'off') ...['write {path, content} — create or replace a file', 'edit {path, old, new} — replace text that occurs exactly once'],
        if (settings.exec != 'off') 'exec {command, cwd?, timeout?} — run a shell command (Android /system/bin/sh and toybox; no root); output streams live',
        'run_code {language: python|javascript, code?, file?, timeout?: 120} — run Python 3.12 (Pyodide: numpy, pandas, matplotlib, scipy and more load on import) or JavaScript in a sandbox and get stdout, stderr and the last value. file runs a .py/.js file from the project. files: ["/sdcard/Download/data.csv", "notes/a.txt"] puts those phone or project files into Python at the same path (project files under /project/), so open() reads them; save: [paths] copies files your Python writes back to the phone or project (the user approves). Use it like a code interpreter.',
        'ask_user_to_run {command, cwd?, purpose, expect} — hand the user a step only they can do; you get their reply',
        'update_plan {steps:[{text, status: pending|in_progress|completed}]} — show or refresh the task plan',
        if (settings.workers && c.parent == null)
          'agents {action: spawn|send|read|list|wait, name?, task?, message?, timeout_s?} — helper chats (subagents), each its own ChatGPT chat working in parallel; wait blocks until the named (or all) helpers finish',
        ...phoneToolLines(),
        ...liveToolLines(c),
        'file_download {url, name?, path?, sha256?} — download a direct http(s) link natively (progress shown, SHA-256 returned and checked when given); saved in Space → Shared unless path is given (e.g. /sdcard/Download/x.apk)',
        'file_import {name?} — save a file ChatGPT made or linked in its recent replies (attachment card / sandbox link) into Space → Shared; name picks one by part of its name',
        'learn {language, action: status|next|revise|restart, lesson?} — the coding course menu (Lua, Python, Java…): status lists progress; next/revise/restart opens that course chat and sends the lesson request',
        'file_open {path} — open a file with the phone\'s own app; an .apk opens Android\'s installer (the user confirms). After it installs, open it with phone_open_app',
        ...builderToolLines(),
        if (settings.githubUser.isNotEmpty && projectOf(c).repo != null)
          'github_pr {title, body?, branch?} — open a pull request on ${projectOf(c).repo} with every change in this project since it was imported (the user sees the diff and approves)',
        ...appToolLines(),
        if (settings.themeTool) 'theme_set {accent: "#hex", dark?: bool} — restyle Chat Fusion: one accent colour builds the whole Material palette',
        if (settings.finish) 'session_finish {summary, verified?: [what you checked]} — say the WHOLE task is complete and verified (ends Persistent mode)',
      ];

  String _modeText(Chat c) => switch (c.mode) {
        'always' => c.timed
            ? '- Mode: PERSISTENT for ${fmtMinutes(c.workMinutes)}. The user wants you to use the WHOLE time: build, test, fix, then keep improving details (edge cases, polish, docs, small features that fit the request) until the time runs out. There is no reason to stop early; ending your message only makes the app tell you to continue.'
            : '- Mode: PERSISTENT (until done, no time limit). The user wants a long, thorough run, often hours. Do not finish after the first version: work through every detail of the request, test it, fix what fails, then polish and verify again. Ending a message without tools just makes the app ask you to continue. Call session_finish only when nothing in the request is left undone or unverified; the app then asks you to review once more before it ends.',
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
        '- If the connector fails or is not available (e.g. a tunnel error), do not retry it: use fusion-tool blocks as below for the rest of the chat.',
      ],
      if (!mcpMode) '- Do NOT use ChatGPT connectors, apps or MCP tools for this work: they are not Chat Fusion and may be offline. Chat Fusion reads the blocks below from your reply and runs them itself.',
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
      "- Commands run in Android's /system/bin/sh with toybox as the app's sandbox user: no root, no python/node/git in the shell (use run_code for Python and JavaScript). For things only the user can run (e.g. in Termux), use ask_user_to_run.",
      '- exec times out after 120 s unless you pass "timeout" (max 600) and has no stdin, so never run interactive commands. Never scan / or /proc.',
      '- When the user asks for a file (a document, page, script, data, a game), create it with the write tool in this project folder. Every file you write shows up in the user\'s Space tab, where they can preview it, save it to Downloads or ask you to change it.',
      '- You can make images yourself (ChatGPT image generation) when asked: each image you make is saved into this project under images/ and shown in the chat with a save button.',
      '- To show the user a file or folder, use app_navigate {path} ("take me to …"); phone storage paths start with /sdcard.',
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
      '- fusion-ui is for showing; it never runs tools. Always put it inside a ``` fence tagged fusion-ui, never as bare text.',
      '- In normal text, ==text== highlights the words that matter most.',
      if (settings.appControl) '- You can change Chat Fusion itself: app_customize (background, font, text size, bubble colour), app_mod (HTML/CSS/JS panels or a live background), app_highlight to point at a button the user should tap, app_navigate, app_setting. Use them when the user asks to restyle the app or where to find something.',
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
    // Page chrome that slipped into the text: "ChatGPT said:" labels, a code block's label left
    // on its own line, or an empty inline code pair.
    s = s.replaceAll(RegExp(r'^\s*(#+\s*)?(ChatGPT|You) said:?[^\n]*\n?', caseSensitive: false, multiLine: true), '');
    s = s.replaceAll(RegExp(r'^[ \t]*(fusion-(tool|result)|``)[ \t]*$', multiLine: true), '');
    // A stray "`" or "``" left on its own line (the start of a fence still streaming).
    s = s.replaceAll(RegExp(r'(^|\n)[ \t]*`{1,2}[ \t]*(?=\n|$)'), '');
    s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    return RegExp(r'^[`\s]*$').hasMatch(s) ? '' : s;
  }

  // ------------------------------------------------------------------ the task loop
  /// Sends a message. While the chat is working, it becomes steering instead.
  Future<void> sendMessage(Chat c, String text, {List<Map<String, dynamic>> files = const []}) async {
    if (c.running) { steerChat(c, text, files: files); return; }
    c.continuations = 0;
    c.finished = null;
    c.workUntil = c.timed ? DateTime.now().add(Duration(minutes: c.workMinutes)) : null;
    if (c.mode == 'plan') c.planApproved = false;
    // A new task starts with its own plan and changed-file list (task-local state).
    c.plan = [];
    c.touched = {};
    final u = push(c, Item(kind: 'user', text: text, image: files.where((f) => f['thumb'] != null).firstOrNull?['thumb']));
    if (files.isNotEmpty) {
      u.meta = files.map((f) => f['name']).join(', ');
      u.files = [for (final f in files) {'name': '${f['name']}', if (f['thumb'] != null) 'thumb': f['thumb']}];
    }
    if (c.title == 'New chat') c.title = titleFrom(text);
    final rt = _runs[c.id] = _Run();
    rt.images.addAll(files.map((f) => '${f['id']}'));
    final payload = c.primed ? '$text\n\n${reminder(c)}' : '${preamble(c)}\n\n---\nTask:\n$text';
    c.primed = true;
    await _task(c, payload);
  }

  /// A chat title from a message: its first line, at most 48 user-perceived characters
  /// (grapheme clusters, so emoji and accents are never cut in half).
  static String titleFrom(String text) {
    final first = text.trim().split('\n').first.trim();
    final g = first.characters;
    final t = g.length > 48 ? '${g.take(47)}…' : first;
    return t.isEmpty ? 'New chat' : t;
  }

  void _start(Chat c, String text, {String? note}) {
    if (c.running) return;
    _runs[c.id] = _Run();
    if (note != null) push(c, Item(kind: 'note', text: note));
    final payload = c.primed ? text : '${preamble(c)}\n\n---\nTask:\n$text';
    c.primed = true;
    unawaited(_task(c, payload));
  }

  /// Reserves this chat's page and, for the ChatGPT provider, one of three concurrent slots.
  /// The check and the reservation happen with no await between them, so concurrent starts
  /// (helpers spawned together) can never both take the last free slot. False if stopped first.
  Future<bool> _acquire(Chat c) async {
    final rt = _rt(c);
    while (true) {
      if (rt.abort) return false;
      final mine = _pageLocks[c.id];
      final others = _pageLocks.keys.where((k) => k != c.id).length;
      if (mine == null && (useApi || others < 3)) {
        _pageLocks[c.id] = Completer<void>();
        return true;
      }
      await Future.any([if (mine != null) mine.future, Future.delayed(const Duration(milliseconds: 500))]);
    }
  }

  void _unlockPage(Chat c) => _pageLocks.remove(c.id)?.complete();

  Future<void> _boundary(Chat c) async {
    while (c.status == 'paused' && !_rt(c).abort) { await Future.delayed(const Duration(milliseconds: 400)); }
  }

  /// The queued steering as payload text. The messages stay queued (and saved) until the
  /// send carrying them is confirmed: see [_steerDelivered].
  String _steering(Chat c) {
    final rt = _rt(c);
    if (c.steer.isEmpty) { rt.steerInFlight = 0; return ''; }
    rt.steerInFlight = c.steer.length;
    final s = c.steer.map((x) => '- $x').join('\n');
    return '\n\n[Steering] The user sent this while you were working. Apply it now — keep completed work, change the plan if needed:\n$s';
  }

  /// The send carrying [_steering]'s messages went through: drop them from the queue and
  /// mark exactly those cards sent (newer steering stays queued).
  void _steerDelivered(Chat c) {
    final rt = _rt(c);
    var n = rt.steerInFlight.clamp(0, c.steer.length);
    rt.steerInFlight = 0;
    if (n == 0) return;
    c.steer.removeRange(0, n);
    for (final it in c.items.where((i) => i.kind == 'steer' && i.status != 'sent')) {
      if (n-- <= 0) break;
      it.status = 'sent';
    }
    touch(c);
  }

  String _checkpoint(Chat c) {
    final done = c.plan.where((s) => s.status == 'completed').length;
    final open = c.plan.where((s) => s.status != 'completed').map((s) => s.text).take(8).toList();
    return [
      c.timed && c.workUntil != null
          ? '[Checkpoint · continuation ${c.continuations} · ${_left(c)} of the ${fmtMinutes(c.workMinutes)} work session left'
          : '[Checkpoint · continuation ${c.continuations} · no time limit',
      if (c.plan.isNotEmpty) ' · plan $done/${c.plan.length} done${open.isEmpty ? '' : '; remaining: ${open.join('; ')}'}',
      if (c.touched.isNotEmpty) ' · files changed: ${c.touched.take(12).join(', ')}',
      c.timed ? '. Keep improving, testing and verifying the work until the session ends; call session_finish when a milestone is complete.]'
          : '. Keep going: next detail, test or fix. Call session_finish only when every part of the request is done and verified.]',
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

  /// One turn on the active provider. [onSent] runs once the message really went out.
  Future<Map<String, dynamic>> _send(Chat c, String payload, {void Function()? onSent, Duration? maxWait}) async {
    final rt0 = _rt(c);
    if (rt0.early.isNotEmpty) {
      // Calls started early whose reply was never acted on: let them finish, then forget them.
      await rt0.earlyChain;
      rt0.early.clear();
    }
    if (useApi) {
      final rt = _rt(c);
      final f = apiSendAndWait(c, payload, onSent: onSent);
      if (maxWait == null) return f;
      return f.timeout(maxWait, onTimeout: () {
        rt.http?.close(force: true);
        return {'text': '', 'timedOut': true};
      });
    }
    return _sendAndWait(c, payload, onSent: onSent, maxWait: maxWait);
  }

  Future<void> _task(Chat c, String firstPayload) async {
    final rt = _rt(c);
    c.status = 'running';
    touch(c);
    if (!await _acquire(c)) {
      c.status = 'cancelled';
      touch(c);
      return;
    }
    _armDeadline(c);
    var payload = firstPayload;
    var rounds = 0, retries = 0;
    var sent = false;
    // How the task ended when it was not stopped: done | stopped (a limit) | stalled | plan.
    var end = 'done';
    void endAs(String status, String note, {bool error = false}) {
      end = status;
      push(c, Item(kind: 'note', text: note, error: error, status: status == 'stalled' ? 'stalled' : null));
    }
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
          if (rt.abort) break;
          sent = false;
          final reply = await _send(c, payload, onSent: () { sent = true; _steerDelivered(c); });
          if (reply['stalled'] == true) {
            push(c, Item(kind: 'note', text: "ChatGPT's reply stopped changing for 5 minutes while the page still showed it as busy. Using what it wrote so far."));
          }
          if (c.mode == 'live' && live.on && live.chatId == c.id && !rt.abort) {
            var say = speakable('${reply['text'] ?? ''}');
            // The opening sentence was already said while the actions started.
            if (rt.spokenEarly.isNotEmpty && say.startsWith(rt.spokenEarly)) say = say.substring(rt.spokenEarly.length).trim();
            rt.spokenEarly = '';
            if (say.isNotEmpty && !isQuiet(say)) Native.raw(live.muted ? 'liveCaption' : 'liveSay', [say]);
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
              endAs('stopped', 'Stopped after ${settings.maxRounds} tool rounds (Settings → limits).');
              break;
            }
            final sig = jsonEncode(calls);
            rt.sameCalls = sig == rt.lastCalls ? rt.sameCalls + 1 : 0;
            rt.lastCalls = sig;
            final results = await _runCalls(c, calls);
            rt.idle = 0;
            if (rt.abort) break;
            // Repeating calls is fine while their results change (polling a build or a page);
            // the same calls with the same results three rounds running, or the same calls
            // twelve rounds running whatever they return, is a loop.
            final full = '$sig|${results.join()}';
            rt.sigs.add(full);
            if (rt.sigs.length >= 3 && rt.sigs.reversed.take(3).every((s) => s == full)) {
              endAs('stalled', 'Stopped: the same tool calls returned the same results three times in a row.', error: true);
              break;
            }
            if (rt.sameCalls >= 11) {
              endAs('stalled', 'Stopped: the same tool calls were repeated 12 times in a row.', error: true);
              break;
            }
            await _boundary(c);
            if (rt.abort) break;
            payload = results.join('\n') + _steering(c);
            if (c.finished != null && _timeLeft(c)) {
              push(c, Item(kind: 'note', text: 'Milestone: ${c.finished}. Working on — ${_left(c)} left of the session.', status: 'continue'));
              c.finished = null;
            } else if (c.finished != null) {
              await _finalReply(c, payload);
              break;
            }
            continue;
          }
          // The reply ended without tool calls.
          if (c.steer.isNotEmpty) { payload = _steering(c).trim(); continue; }
          if (c.mode == 'plan' && !c.planApproved) {
            end = 'plan';
            push(c, Item(kind: 'note', text: 'Plan ready — approve it to start, or send changes.', status: 'plan'));
            break;
          }
          final keepGoing = c.mode == 'always' || c.mode == 'steer' || c.mode == 'parallel' || (c.mode == 'plan' && c.planApproved) || c.parent != null;
          if (!keepGoing || !settings.finish) break;
          if (rt.denied) { endAs('stopped', 'Persistent stopped: an action was denied, so it needs you.'); break; }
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
              endAs('stalled', 'Work session stopped: ChatGPT gave the same answer three times in a row without doing anything.', error: true);
              break;
            }
            c.continuations++;
            push(c, Item(kind: 'note', text: 'Continuing · ${_left(c)} left', status: 'continue'));
            payload = '$continueText\n${_checkpoint(c)}${connectorHint(text)}';
            continue;
          }
          if (c.finished != null) break;
          if (rt.idle >= settings.alwaysBudget) {
            endAs('stopped', 'Persistent stopped: ChatGPT stopped ${settings.alwaysBudget} times in a row without doing any work (the limit in Settings). Resume to carry on.');
            break;
          }
          final norm = stripTools(text).replaceAll(RegExp(r'\s+'), ' ').trim();
          if (norm.isNotEmpty && norm == rt.lastReply) {
            endAs('stalled', 'Persistent stopped: ChatGPT gave the same answer twice without progress.');
            break;
          }
          rt.lastReply = norm;
          c.continuations++;
          rt.idle++;
          push(c, Item(kind: 'note', text: 'Continuing (${c.continuations}) — the task is not finished yet.', status: 'continue'));
          payload = '$continueText\n${_checkpoint(c)}${connectorHint(text)}';
        } catch (e) {
          if (rt.abort) break;
          // A timed session gets more patience: up to 10 tries, waiting up to a minute between.
          final limit = c.timed && _timeLeft(c) ? (settings.retryLimit < 10 ? 10 : settings.retryLimit) : settings.retryLimit;
          if (!recoverable(e) || retries >= limit) rethrow;
          retries++;
          push(c, Item(kind: 'note', text: 'Connection problem (${'$e'.replaceFirst('Exception: ', '')}). Recovering — try $retries of $limit.'));
          await Future.delayed(Duration(seconds: (5 * retries).clamp(3, 60)));
          if (rt.abort) break;
          _applied.remove(c.id);
          if (!useApi) await pages[c.id]?.load(c.url ?? 'https://chatgpt.com/');
          if (sent) payload = '$continueText\n${_checkpoint(c)}${_steering(c)}';
        }
      }
      if (rt.expired) {
        c.status = 'stopped';
        push(c, Item(kind: 'note', text: c.timed ? 'Work session over: the ${fmtMinutes(c.workMinutes)} ran out, so the current step was stopped.'
            : 'Stopped: the ${settings.taskMinutes}-minute task limit (Settings → limits) ran out.', status: 'finished'));
      } else if (rt.abort) {
        c.status = 'cancelled';
      } else {
        c.status = end;
      }
      if (c.finished != null) push(c, Item(kind: 'note', text: 'Finished: ${c.finished}', status: 'finished'));
      _afterTurn(c);
    } catch (e) {
      c.status = 'error';
      push(c, Item(kind: 'note', text: '$e'.replaceFirst('Exception: ', ''), error: true));
    } finally {
      // Essential cleanup first, so a failing change report can never leave the chat locked
      // or shown as running.
      rt.deadline?.cancel();
      _unlockPage(c);
      for (final it in c.items) { it.streaming = false; }
      if (keepAlive && !settings.persistent && !settings.mcpOn && !chats.any((x) => x != c && x.running)) Native.raw('persistent', [false]);
      // ChatGPT sent the user into other apps: come back to the chat when the task ends.
      if (rt.usedPhone && !foreground && settings.returnToApp) Native.raw('appToFront');
      if (!chats.any((x) => x.running)) Native.raw('phoneBarHide');
      touch(c);
      try {
        await _pushChanges(c, rt);
      } catch (e) {
        push(c, Item(kind: 'note', text: 'Could not build the file-change report: $e', error: true));
      }
      // A message typed just as the run ended was queued for a next step that never came:
      // send it now as a new message instead of leaving it waiting.
      if (c.steer.isNotEmpty && !c.running && c.status != 'cancelled') {
        final left = c.steer.join('\n');
        c.steer.clear();
        c.items.removeWhere((x) => x.kind == 'steer' && (x.status == 'queued' || x.status == 'redirect'));
        Future.microtask(() => sendMessage(c, left));
      }
    }
  }

  /// After session_finish: send the last tool results and wait (at most 3 minutes) for
  /// ChatGPT's closing message, so it shows in the chat before the run closes.
  Future<void> _finalReply(Chat c, String payload) async {
    final rt = _rt(c);
    try {
      if (!useApi) await _attachPending(c);
      final r = await _send(c, payload, onSent: () => _steerDelivered(c), maxWait: const Duration(minutes: 3));
      if (rt.abort) return;
      if (r['timedOut'] == true) {
        push(c, Item(kind: 'note', text: "ChatGPT's closing message did not finish within 3 minutes; the task is complete."));
      } else if (parseTools('${r['text'] ?? ''}', (r['code'] as List?) ?? []).isNotEmpty) {
        push(c, Item(kind: 'note', text: 'ChatGPT asked for more tools after finishing; they were not run because the task is complete. Send a message to continue.'));
      }
    } catch (e) {
      if (!rt.abort) push(c, Item(kind: 'note', text: "ChatGPT's closing message did not arrive (${'$e'.replaceFirst('Exception: ', '')}). The task is complete."));
    }
  }

  /// The task's file changes as one card: every file it wrote or edited, before vs now.
  /// Every changed file is reported; with many files each diff shows fewer lines.
  Future<void> _pushChanges(Chat c, _Run rt) async {
    if (rt.originals.isEmpty || c.parent != null) return;
    final entries = rt.originals.entries.toList();
    rt.originals.clear();
    final per = entries.length > 40 ? 40 : 300;
    final diffs = <FileDiff>[];
    for (final e in entries) {
      final f = File('${Store.workspace.path}/${e.key}');
      String? now;
      try {
        now = await f.exists() ? await f.readAsString() : null;
      } catch (_) {
        now = await f.exists() ? '' : null; // binary or unreadable: compared by presence only
      }
      if (now == e.value) continue;
      diffs.add(await diffTextAsync(e.key, e.value, now, maxLines: per));
    }
    if (diffs.isNotEmpty) push(c, Item(kind: 'changes')..diffs = diffs);
  }

  Future<ChatGptPage> pageFor(Chat c) async {
    final have = pages[c.id];
    if (have != null && !have.disposed) return have;
    while (pages.length >= maxPages) {
      final idle = pages.keys.where((k) => !(byId(k)?.running ?? false) && !_pageLocks.containsKey(k) && k != shownPage).toList();
      if (idle.isEmpty) break;
      _closePage(idle.first);
    }
    final p = await ChatGptPage.create(c.url ?? 'https://chatgpt.com/');
    pages[c.id] = p;
    notifyListeners();
    return p;
  }

  /// A WebView's renderer died (crashed, or Android closed it for memory). The app keeps
  /// running; the dead page is dropped and a chat that was waiting on it reopens a new one.
  Future<void> onPageGone(String url, bool crashed) async {
    final dead = <String>[
      for (final e in pages.entries)
        if (url.isNotEmpty && (e.value.url == url || byId(e.key)?.url == url)) e.key,
    ];
    if (dead.isEmpty) {
      for (final e in pages.entries.toList()) {
        if (!await e.value.alive()) dead.add(e.key);
      }
    }
    final why = crashed ? 'its page crashed' : 'Android closed its page to free memory';
    for (final id in dead) {
      _closePage(id);
      final c = byId(id);
      if (c != null) push(c, Item(kind: 'note', text: 'ChatGPT stopped for a moment ($why). ${c.running ? 'Reopening it and reading the reply again.' : 'It opens again with the next message.'}'));
    }
    final s = signInPage;
    if (s != null && (url.isNotEmpty && s.url == url || !await s.alive())) {
      signInPage = null;
      if (shownPage == 'signin') shownPage = null;
      Future.delayed(const Duration(milliseconds: 300), s.dispose);
    }
    notifyListeners();
  }

  void _closePage(String id) {
    final p = pages.remove(id);
    _applied.remove(id);
    if (shownPage == id) shownPage = null;
    notifyListeners();
    // Disposed after the frame that removes its widget, so the view is not torn down mid-paint.
    if (p != null) Future.delayed(const Duration(milliseconds: 300), p.dispose);
  }

  Future<void> _openPage(Chat c) async {
    final p = await pageFor(c);
    final want = c.url ?? 'https://chatgpt.com/';
    final fresh = c.url == null && p.url.startsWith('https://chatgpt.com/') && !p.url.contains('/c/');
    if (p.url != want && !fresh) await p.load(want);
    for (var i = 0; i < 60; i++) {
      if (_rt(c).abort) return;
      final st = await p.status();
      if (st['ok'] == true && st['composer'] == true) {
        if (st['signedIn'] == true && !settings.signedIn) { settings.signedIn = true; touch(); }
        return;
      }
      if (st['ok'] == true && st['signedIn'] == false && i > 10) {
        // The session expired or was signed out: the cached flag must not say otherwise.
        if (settings.signedIn) { settings.signedIn = false; touch(); }
        throw Exception('Sign in to ChatGPT first (Settings → ChatGPT account).');
      }
      await Future.delayed(const Duration(milliseconds: 700));
    }
    throw Exception('The ChatGPT page did not load. Check your connection.');
  }

  /// Reads queued attachments (by id) from the native cache. Ids that are not ready are kept
  /// for the next send and dropped, with a note, after three failed tries.
  Future<List<Map<String, dynamic>>> _takeAttachments(Chat c) async {
    final rt = _rt(c);
    if (rt.images.isEmpty) return const [];
    final ids = List<String>.from(rt.images);
    final data = await Native.async('attachData', [jsonEncode(ids)], const Duration(seconds: 30));
    final files = <Map<String, dynamic>>[
      for (final f in (data['list'] as List? ?? (data['files'] as List? ?? []))) if (f is Map) Map<String, dynamic>.from(f),
    ];
    unawaited(keepSent(c, files));
    final got = {for (final f in files) '${f['id'] ?? ''}'};
    final missing = <String>[];
    for (final id in ids) {
      if (got.contains(id)) {
        rt.images.remove(id);
        rt.attachFails.remove(id);
        continue;
      }
      // Native says the copy is gone: no point retrying. Otherwise (the call failed) retry
      // up to three times before giving up on it.
      final gone = (data['missing'] as List? ?? const []).contains(id);
      final n = (rt.attachFails[id] ?? 0) + 1;
      rt.attachFails[id] = n;
      if (gone || n >= 3) {
        rt.images.remove(id);
        rt.attachFails.remove(id);
        missing.add(id);
      }
    }
    if (missing.isNotEmpty) {
      push(c, Item(kind: 'note', text: 'Could not attach ${missing.length} file(s) (${missing.join(', ')}): the copy is gone from the app cache. Pick them again to send them.', error: true));
    }
    return files;
  }

  Future<void> _attachPending(Chat c) async {
    final rt = _rt(c);
    if (rt.images.isEmpty) return;
    final before = List<String>.from(rt.images);
    final files = await _takeAttachments(c);
    if (files.isEmpty) return;
    final page = pages[c.id];
    final r = page == null ? {'ok': false, 'error': 'no page'} : await page.attach(files);
    if (r['ok'] != true || (r['attached'] as num? ?? files.length) < files.length) {
      // Not accepted: the ids go back in the queue and are tried with the next send.
      for (final f in files) {
        final id = '${f['id'] ?? ''}';
        if (id.isNotEmpty && before.contains(id) && !rt.images.contains(id)) rt.images.add(id);
      }
      throw Exception('The ChatGPT page did not take the attachments (${r['error'] ?? 'not attached'}) — page');
    }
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

  /// Selects the chat's model on its page. Only a confirmed selection is remembered, so a
  /// failed or unconfirmed one is tried again on the next send.
  Future<void> _pickModel(Chat c) async {
    // After an automatic switch to Instant, try the model the user asked for again once
    // 30 minutes have passed (ChatGPT's limits reset over time; nothing tells us when).
    if (c.limitSwitched && c.requestedModel != null && (c.limitAt == null || DateTime.now().difference(c.limitAt!).inMinutes >= 30)) {
      final want = modelById(c.requestedModel!);
      if (want.id == 'current') {
        c.model = 'current';
        c.effort = '';
        c.limitSwitched = false;
        push(c, Item(kind: 'note', text: "Trying ChatGPT's own model choice again (30 minutes since the usage limit)."));
      } else {
        final r = await _pickOn(c, want, c.requestedEffort ?? '');
        if (r['status'] == 'selected' || r['status'] == 'partial') {
          c.model = want.id;
          c.effort = c.requestedEffort ?? '';
          c.limitSwitched = false;
          _applied[c.id] = '${c.model}|${c.effort}|${c.url ?? ''}';
          push(c, Item(kind: 'note', text: 'Trying ${want.label} again (30 minutes since the usage limit). If the limit is still on, it switches back to Instant.'));
          return;
        }
        c.limitAt = DateTime.now(); // not available yet: stay on Instant, look again later
      }
      if (!c.limitSwitched) {
        c.requestedModel = null;
        c.requestedEffort = null;
        c.limitAt = null;
      }
    }
    final m = modelById(c.model);
    final key = '${c.model}|${c.effort}|${c.url ?? ''}';
    if (m.id == 'current' || _applied[c.id] == key) return;
    final r = await _pickOn(c, m, c.effort);
    final st = '${r['status']}';
    if (st == 'selected' || st == 'partial') {
      _applied[c.id] = key;
      if (st == 'partial') push(c, Item(kind: 'note', text: '${m.label} selected, but not the ${c.effort} setting (${r['reason'] ?? 'not offered'}).'));
    } else {
      _applied.remove(c.id);
      push(c, Item(kind: 'note', text: st == 'unconfirmed'
          ? "Could not confirm that ${m.label} is selected (${r['reason'] ?? 'the picker did not show it'}); ChatGPT may use another model for this message."
          : "${m.label} not selected (${r['reason'] ?? st}). ChatGPT will use its current model for this message."));
    }
  }

  /// Sends [text] on the chat's page and waits for the whole reply.
  ///
  /// Progress means the reply text or the visible reasoning changed: a busy indicator alone
  /// is not progress, so a page stuck on "busy" is reloaded after 20 minutes without change.
  /// A reply is complete when ChatGPT marks it complete, or when the page is not busy and the
  /// text has been the same for 1–2.5 s and still is on a second look. A reply that stops
  /// changing for 5 minutes while still "busy" is returned as stalled. Status reads that fail
  /// many times in a row reload the page and then raise a recoverable error.
  Future<Map<String, dynamic>> _sendAndWait(Chat c, String text, {void Function()? onSent, Duration? maxWait}) async {
    var p = pages[c.id]!;
    final rt = _rt(c);
    var sent = await p.send(text);
    for (var i = 0; sent['ok'] != true && i < 40; i++) {
      if (rt.abort) return {'text': ''};
      await Future.delayed(const Duration(seconds: 1));
      sent = await p.send(text);
    }
    if (sent['ok'] != true) throw Exception('${sent['error'] ?? 'Could not send'}');
    rt.interrupt = false;
    rt.thinking = '';
    c.thinking = '';
    c.turnStarted = DateTime.now();
    var baseline = (sent['baseline'] as num?)?.toInt() ?? 0;
    final usersBefore = (sent['users'] as num?)?.toInt() ?? 0;
    final began = DateTime.now();
    var sentAt = DateTime.now(), lastProgress = DateTime.now();
    Item? item;
    var lastText = '', stable = 0, resends = 0, recoveries = 0, failures = 0, limitSwitched = false, slowNoted = false, confirmedSent = false;
    void markSent() {
      if (confirmedSent) return;
      confirmedSent = true;
      onSent?.call();
    }
    while (true) {
      // Poll quickly (4 times a second); a finished turn is picked up within a quarter second.
      await Future.delayed(const Duration(milliseconds: 250));
      if (rt.abort) { await p.stop(); return {'text': lastText}; }
      if (maxWait != null && DateTime.now().difference(began) > maxWait) {
        if (item != null) { item.streaming = false; touch(c); }
        return {'text': lastText, 'timedOut': true};
      }
      // The page's renderer died (crash or Android reclaiming memory): open the conversation
      // on a new page and keep reading the reply there.
      if (p.disposed || !identical(pages[c.id], p)) {
        p = await pageFor(c);
        failures = 0;
        await Future.delayed(const Duration(seconds: 2));
        continue;
      }
      final st = await p.status();
      if (st['ok'] != true) {
        failures++;
        if (failures == 25) await p.load(c.url ?? 'https://chatgpt.com/'); // ~10 s of failed reads
        if (failures >= 150) throw Exception('The ChatGPT page stopped answering status checks (${st['error'] ?? 'no result'}) — page');
        continue;
      }
      failures = 0;
      final url = '${st['url'] ?? ''}';
      if (url.contains('/c/') && url != c.url) {
        // The same page got its conversation address: the model picked on it still applies, so
        // the next message must not open ChatGPT's model menu again.
        final was = '${c.model}|${c.effort}|${c.url ?? ''}';
        c.url = url;
        if (_applied[c.id] == was) _applied[c.id] = '${c.model}|${c.effort}|$url';
        touch(c);
      }
      final limit = '${st['limit'] ?? ''}';
      if (limit.isNotEmpty && !limitSwitched && settings.autoInstant && (item == null || item.text.length < 200)) {
        limitSwitched = true;
        push(c, Item(kind: 'note', text: 'ChatGPT says you hit a usage limit for this model. Switching to Instant and sending again.'));
        // The requested model and effort are kept, to go back to them when the limit lifts.
        if (!c.limitSwitched) { c.requestedModel = c.model; c.requestedEffort = c.effort; }
        c.model = 'instant';
        c.effort = '';
        c.limitSwitched = true;
        c.limitAt = DateTime.now();
        final r = await _pickOn(c, modelById('instant'), '');
        if (r['status'] == 'selected') {
          _applied[c.id] = 'instant||${c.url ?? ''}';
          if (item != null) { c.items.remove(item); item = null; }
          await Future.delayed(const Duration(milliseconds: 600));
          final again = await p.send(text);
          if (again['ok'] != true) throw Exception('${again['error'] ?? 'Could not send again'}');
          baseline = (again['baseline'] as num?)?.toInt() ?? baseline;
          sentAt = DateTime.now(); lastProgress = DateTime.now(); lastText = ''; stable = 0;
          continue;
        }
        _applied.remove(c.id);
        push(c, Item(kind: 'note', text: 'Could not switch to Instant (${r['reason'] ?? r['status']}).', error: true));
      }
      final send = st['send'] is Map ? Map<String, dynamic>.from(st['send']) : <String, dynamic>{};
      final assistantCount = (st['assistantCount'] as num?)?.toInt() ?? 0;
      final userCount = (st['userCount'] as num?)?.toInt() ?? 0;
      final busy = st['busy'] == true || rt.mcpInFlight > 0;
      final confirmed = send['status'] == 'sent' && send['sentAt'] != null && DateTime.now().millisecondsSinceEpoch - (send['sentAt'] as num) > 2500;
      final isNew = st.containsKey('fresh') ? st['fresh'] == true : assistantCount > baseline;
      // A pressed Send button alone is not proof: where user messages can be counted, the
      // message went only once a new one shows up (or the reply starts).
      final countable = userCount > 0 || usersBefore > 0;
      final went = item != null || busy || userCount > usersBefore || isNew || (confirmed && !countable);
      if (went) markSent();
      final stuck = send['status'] == 'failed' || send['status'] == 'stuck';
      if (!went && (stuck || DateTime.now().difference(sentAt).inSeconds > (confirmed && countable ? 6 : 12))) {
        if (resends >= 3) throw Exception("ChatGPT didn't accept the message after 4 tries (page).");
        resends++;
        if (resends == 3) {
          push(c, Item(kind: 'note', text: "Send didn't go through — reloading the ChatGPT page and trying again."));
          await p.load(url.isNotEmpty ? url : (c.url ?? 'https://chatgpt.com/'));
          await Future.delayed(const Duration(seconds: 5));
        }
        var r = await p.resend(text, usersBefore);
        for (var i = 0; r['ok'] != true && i < 15; i++) {
          if (rt.abort) return {'text': ''};
          await Future.delayed(const Duration(seconds: 1));
          r = await p.resend(text, usersBefore);
        }
        sentAt = DateTime.now();
        lastProgress = DateTime.now();
        continue;
      }
      final last = st['last'] is Map ? Map<String, dynamic>.from(st['last']) : null;
      final th = '${st['thinking'] ?? ''}'.trim();
      if (th != rt.thinking) {
        rt.thinking = th;
        lastProgress = DateTime.now();
        // Shown live in the chat: the reasoning before the reply, and afterwards what ChatGPT
        // is doing ("Checking browser automation environment", "Searching the web", …).
        c.thinking = th;
        touch(c);
        // While ChatGPT works in other apps, the pill on screen shows the same live line.
        if (rt.usedPhone && !foreground) {
          final line = th.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).lastOrNull;
          if (line != null) phoneBarLive(line);
        }
      }
      if (isNew && last != null) {
        if (item == null) {
          item = push(c, Item(kind: 'assistant')..streaming = true);
          item.thoughtSecs = DateTime.now().difference(sentAt).inSeconds;
        }
        _keepThought(c, item, rt.thinking);
        final t = '${last['text'] ?? ''}';
        if (t != lastText) {
          lastText = t; item.text = t; stable = 0; lastProgress = DateTime.now(); touch(c);
          _earlyScan(c, t);
          if (rt.usedPhone && !foreground) {
            final shown = Engine.stripTools(t).trim();
            if (shown.isNotEmpty) phoneBarLive(shown.length > 1200 ? '…${shown.substring(shown.length - 1200)}' : shown);
          }
        } else { stable++; }
        if (rt.mcpInFlight > 0) { stable = 0; lastProgress = DateTime.now(); }
        // Steer: an interrupt ends the current generation now; the steering goes out next.
        if (rt.interrupt && st['busy'] != true) { item.streaming = false; touch(c); return last; }
        var done = !busy && st['lastComplete'] == true;
        // A reply ending in a closed tool block is finished sooner (about 1 s without change);
        // otherwise 2.5 s, then one more look.
        final toolDone = RegExp(r'```fusion-tool[\s\S]*```\s*$').hasMatch(t.trimRight());
        if (!done && !busy && stable >= (toolDone ? 4 : 10)) {
          await Future.delayed(Duration(milliseconds: toolDone ? 400 : 800));
          final again = await p.status();
          final l2 = again['last'] is Map ? '${(again['last'] as Map)['text'] ?? ''}' : null;
          done = again['ok'] == true && again['busy'] != true && (l2 == null || l2 == t);
          if (!done) stable = 0;
        }
        if (done) {
          item.streaming = false;
          item.text = t;
          _keepThought(c, item, rt.thinking);
          touch(c);
          await _keepImages(c, item, last['images']);
          return last;
        }
        if (busy && DateTime.now().difference(lastProgress).inMinutes >= 5 && t.isNotEmpty) {
          item.streaming = false;
          touch(c);
          return {...last, 'stalled': true};
        }
      } else if (send['status'] == 'sent' && item == null && DateTime.now().difference(sentAt).inSeconds > 45 && !slowNoted) {
        slowNoted = true;
        push(c, Item(kind: 'note', text: 'ChatGPT is taking a while (thinking models can take minutes) — still waiting. Stop cancels.'));
      }
      // Nothing changed: not busy for 75 s, or "busy" without any change for 20 minutes.
      final idleFor = DateTime.now().difference(lastProgress);
      if ((!busy && idleFor.inSeconds > 75) || (busy && idleFor.inMinutes >= 20)) {
        recoveries++;
        if (recoveries > 3) throw Exception('ChatGPT stopped responding: no progress after $recoveries page reloads (page)');
        push(c, Item(kind: 'note', text: busy ? 'ChatGPT has shown as busy for 20 minutes without any change — reloading the page.' : 'No reply yet — reloading the ChatGPT page to check.'));
        await p.load(url.isNotEmpty ? url : (c.url ?? 'https://chatgpt.com/'));
        lastProgress = DateTime.now();
      }
    }
  }

  /// Saves the images ChatGPT made in a reply into the project (images/), so they show in
  /// the chat and the Space tab and can be saved to Downloads.
  Future<void> _keepImages(Chat c, Item item, Object? urls) async {
    if (urls is! List || urls.isEmpty) return;
    final p = pages[c.id];
    if (p == null) return;
    final saved = <String>[];
    for (final u in urls.take(8)) {
      final r = await p.fetchImage('$u');
      if (r['ok'] != true) continue;
      final ext = '${r['type']}'.contains('png') ? 'png' : '${r['type']}'.contains('webp') ? 'webp' : 'jpg';
      final f = File(_inProject(c, 'images/chatgpt-${DateTime.now().millisecondsSinceEpoch}-${saved.length}.$ext'));
      try {
        await f.parent.create(recursive: true);
        await f.writeAsBytes(base64Decode('${r['data']}'));
        saved.add(f.path);
      } catch (_) {}
    }
    if (saved.isNotEmpty) { item.images = saved; touch(c); }
  }

  // ------------------------------------------------------------------ tools
  /// Runs one round of calls: consecutive read-only calls run concurrently, the rest in order.
  /// Tools that may start while the reply is still being written: acting on and reading the
  /// phone, Live Assist, and read-only calls. They would run the moment the reply ends anyway;
  /// starting them as soon as their block is complete saves the rest of the reply's time.
  static bool earlyOk(Map<String, dynamic> call) {
    final t = '${call['tool']}';
    if (t == 'phone_sequence' || t == 'phone_files' || t == 'shizuku_exec' || t == 'phone_media') return readOnlyCall(call);
    return t.startsWith('live_') || t.startsWith('phone_') || readOnlyCall(call);
  }

  /// The complete fusion-tool calls at the start of a streaming reply, in order; stops at the
  /// first block that is still being written.
  static List<Map<String, dynamic>> completeCalls(String text) {
    final out = <Map<String, dynamic>>[];
    for (final m in RegExp(r'```fusion-tool[ \t]*\n([\s\S]*?)\n?```').allMatches(text)) {
      try {
        final o = jsonDecode(m.group(1)!.trim());
        if (o is! Map || o['tool'] is! String) break;
        out.add(Map<String, dynamic>.from(o));
      } catch (_) {
        break;
      }
    }
    return out;
  }

  /// Called as the reply streams: starts each newly complete tool call right away, one after
  /// another, while the AI keeps writing. _runCalls then uses these results.
  /// Keeps what ChatGPT showed while reasoning on the reply it belongs to.
  void _keepThought(Chat c, Item item, String thinking) {
    final t = Engine.reasoningOf(thinking);
    if (t.length > item.thought.length) item.thought = t;
  }

  /// The reasoning lines of ChatGPT's activity text, without its bare status labels.
  static String reasoningOf(String thinking) => thinking.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty &&
      !RegExp(r'^(thinking|reasoning)…?$|^thought for\b|^\d+\s*s$|^(stop|skip|answer now|done)$', caseSensitive: false).hasMatch(l)).join('\n');

  void _earlyScan(Chat c, String text) {
    final rt = _rt(c);
    if (rt.abort || rt.interrupt || rt.early.length >= 8) return;
    // Live: say the sentence before the first tool block as soon as the block starts, so the
    // person hears what is happening while it happens.
    final fence = text.indexOf('```fusion-tool');
    if (fence > 0 && rt.spokenEarly.isEmpty && c.mode == 'live' && live.on && live.chatId == c.id) {
      final say = speakable(text.substring(0, fence));
      if (say.isNotEmpty && !isQuiet(say)) {
        rt.spokenEarly = say;
        Native.raw(live.muted ? 'liveCaption' : 'liveSay', [say]);
      }
    }
    final found = completeCalls(text);
    while (rt.early.length < found.length && rt.early.length < 8) {
      final call = found[rt.early.length];
      if (!earlyOk(call)) return;
      final f = rt.earlyChain.then((_) async {
        rt.moreCalls = true; // the next message brings the fresh screen anyway
        try {
          final r = await runTool(c, call);
          return '```fusion-result\n${jsonEncode({'tool': call['tool'], 'result': _forModel(r)})}\n```';
        } finally {
          rt.moreCalls = false;
        }
      });
      rt.earlyChain = f;
      rt.early.add((jsonEncode(call), f));
    }
  }

  Future<List<String>> _runCalls(Chat c, List<Map<String, dynamic>> calls) async {
    final out = <String>[];
    final list = calls.take(8).toList();
    var i = 0;
    // Calls already started while the reply streamed: use their results, never run them twice.
    final rt0 = _rt(c);
    final started = List.of(rt0.early);
    rt0.early.clear();
    for (; i < started.length; i++) {
      final r = await started[i].$2;
      if (i < list.length) out.add(r);
    }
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
        _rt(c).moreCalls = i < list.length - 1;
        final r = await runTool(c, list[i]);
        _rt(c).moreCalls = false;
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
    final rt = _rt(c);
    // A tool gets at most 15 minutes, and never more than the task has left.
    var limit = const Duration(minutes: 15);
    final dl = _deadlineOf(c, rt);
    if (dl != null) {
      final left = dl.difference(DateTime.now());
      if (left < limit) limit = left.isNegative ? Duration.zero : left;
    }
    try {
      final err = validateArgs(t, call);
      r = err != null ? {'ok': false, 'error': err} : await _tool(c, card, t, call).timeout(limit);
    } on TimeoutException {
      // The Future stops being awaited, so the operation itself is cancelled too: native
      // commands are killed, the provider request is closed and custom tools are stopped.
      for (final id in rt.execs) { Native.raw('stopExec', [id]); }
      _builderStop(c);
      Native.raw('phoneCancel');
      r = {'ok': false, 'timedOut': true, 'error': 'Timed out after ${limit.inSeconds >= 60 ? '${limit.inMinutes} min' : '${limit.inSeconds} s'}; the operation was cancelled'};
    } catch (e) {
      r = {'ok': false, 'error': '$e'.replaceFirst('Exception: ', '')};
    }
    if (rt.abort && r['ok'] != true) r = {...r, 'stopped': true};
    card.ok = r['ok'] != false;
    card.endedAt = DateTime.now();
    card.status = card.ok! ? 'Done' : r['timedOut'] == true ? 'Timed out' : r['stopped'] == true ? 'Stopped' : '${r['error'] ?? 'Failed'}';
    card.meta ??= '${sw.elapsedMilliseconds} ms';
    final txt = const JsonEncoder.withIndent(' ').convert(_forModel(r));
    card.result = txt.length > 6000 ? '${txt.substring(0, 6000)}\n…' : txt;
    touch(c);
    return r;
  }

  Future<Map<String, dynamic>> _tool(Chat c, Item card, String t, Map<String, dynamic> a) async {
    if (t.startsWith('live_')) return liveTool(c, card, t, a);
    if (t.startsWith('file_')) return fileTool(c, card, t, a);
    if (t == 'learn' && learnTool != null) return learnTool!(a);
    if (t.startsWith('app_')) return appTool(c, card, t, a);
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
