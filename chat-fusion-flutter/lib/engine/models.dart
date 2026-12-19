import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'diff.dart';

/// One entry in a chat timeline.
class Item {
  Item({required this.kind, this.text = '', this.tool, this.args, this.status, this.result, this.ok, this.error = false, this.image, this.meta, DateTime? at})
      : at = at ?? DateTime.now();

  /// user | assistant | tool | note | steer | changes
  final String kind;
  String text;
  String? tool;
  Map<String, dynamic>? args;
  String? status;
  String? result;
  bool? ok;
  bool error;
  /// A screenshot or picked image as a data: URL thumbnail.
  String? image;
  /// Short result summary ("12 elements · Chrome", "340 ms").
  String? meta;
  /// File changes: one diff on a write/edit step, all of a task's files on a 'changes' item.
  List<FileDiff>? diffs;
  /// Attachments sent with a user message: {name, thumb?, status?} each (a structured list,
  /// so every picked image keeps its own thumbnail).
  List<Map<String, dynamic>>? files;
  /// Images ChatGPT made in this reply, saved as project files (paths).
  List<String>? images;
  bool streaming = false;
  /// What ChatGPT showed while it reasoned before this reply (kept, shown folded above it).
  String thought = '';
  /// How long it thought, in seconds (0 = unknown).
  int thoughtSecs = 0;
  final DateTime at;
  /// When a tool step finished (its start is [at]).
  DateTime? endedAt;
  /// Whether this step is still unfinished: a tool without a result (running or waiting).
  bool get pending => kind == 'tool' && ok == null;

  Map<String, dynamic> toJson() => {
        'kind': kind, 'text': text, 'tool': tool, 'args': args, 'status': status, 'result': result, 'ok': ok, 'error': error, 'image': image, 'meta': meta,
        if (diffs != null) 'diffs': diffs!.map((d) => d.toJson()).toList(),
        if (files != null) 'files': files,
        if (images != null) 'images': images,
        if (thought.isNotEmpty) 'thought': thought,
        if (thoughtSecs > 0) 'thoughtSecs': thoughtSecs,
        if (endedAt != null) 'endedAt': endedAt!.millisecondsSinceEpoch,
        'at': at.millisecondsSinceEpoch,
      };
  factory Item.fromJson(Map<String, dynamic> j) => Item(
        kind: j['kind'] ?? 'note', text: j['text'] ?? '', tool: j['tool'],
        args: j['args'] == null ? null : Map<String, dynamic>.from(j['args']),
        status: j['status'], result: j['result'], ok: j['ok'], error: j['error'] == true, image: j['image'], meta: j['meta'],
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] ?? 0),
      )
        ..diffs = j['diffs'] is List ? [for (final d in j['diffs'] as List) if (d is Map) FileDiff.fromJson(d)] : null
        ..endedAt = j['endedAt'] is num ? DateTime.fromMillisecondsSinceEpoch((j['endedAt'] as num).toInt()) : null
        ..files = j['files'] is List ? [for (final f in j['files'] as List) if (f is Map) Map<String, dynamic>.from(f)] : null
        ..images = j['images'] is List ? [for (final x in j['images'] as List) '$x'] : null
        ..thought = '${j['thought'] ?? ''}'
        ..thoughtSecs = (j['thoughtSecs'] as num?)?.toInt() ?? 0;

  /// After a restart nothing is still running: a step saved without a result was cut off.
  void reconcile() {
    streaming = false;
    if (pending) {
      ok = false;
      status = 'Interrupted';
      error = true;
    }
  }
}

class PlanStep {
  PlanStep(this.text, this.status);
  String text;
  String status; // pending | in_progress | completed
  Map<String, dynamic> toJson() => {'text': text, 'status': status};
}

/// Execution modes (Chat On Steroids' Normal / Goal / Steer / Workers / Plan, adapted).
const modes = ['normal', 'live', 'always', 'steer', 'parallel', 'plan'];
/// The Live Assist rules a new install starts with.
const defaultLiveRules = [
  'Before every tap, glide your cursor to the exact thing and say in a few words what it is.',
  'Open apps the way I would: go Home and tap the app icon with your cursor (phone_open_app does this), so I can watch. Only launch directly if I ask.',
  'One step at a time: act, then look at the screen again to check it worked before the next step.',
  'When I ask where something is, point at it or highlight it. Do not tap it unless I ask you to.',
  'Keep spoken replies to one or two short sentences.',
  'If I touch the screen or say stop, stop at once and wait for me.',
  'Ask before sending, posting, buying, paying, deleting or anything hard to undo.',
  'Never type passwords, one-time codes or payment details.',
];

const modeLabels = {'normal': 'Normal', 'live': 'Live Assist', 'always': 'Persistent', 'steer': 'Steer', 'parallel': 'Parallel', 'plan': 'Plan'};

class Chat {
  Chat({required this.id, this.title = 'New chat', this.model = 'current', this.effort = '', this.projectId = 'scratch', this.parent, this.workerName});
  final String id;
  String title;
  String model;
  String effort;
  String projectId;
  /// Helper chats (workers) belong to a lead chat and run on their own ChatGPT page.
  final String? parent;
  final String? workerName;
  String mode = 'normal';
  String? url;
  bool primed = false;
  /// Live, not saved: ChatGPT's visible reasoning line(s) and when the current turn started.
  String thinking = '';
  DateTime? turnStarted;
  bool limitSwitched = false;
  /// What the user chose before an automatic switch to Instant, and when the limit was seen.
  String? requestedModel, requestedEffort;
  DateTime? limitAt;
  bool pinned = false;
  /// mcp: the chat that MCP clients outside any running chat report into.
  String kind = 'chat'; // chat | mcp | checkin
  /// idle | running | paused | done | plan | stopped (a limit or the deadline) | stalled |
  /// cancelled (Stop) | interrupted (the app closed mid-task) | error
  String status = 'idle';
  String? finished;
  /// Always-On: continuations sent for the current task, and the plan state for Plan mode.
  int continuations = 0;
  bool planApproved = false;
  /// Timed Always-On: keep working for this many minutes (0 = use the continuation budget),
  /// and the moment the current timed run ends.
  int workMinutes = 0;
  DateTime? workUntil;
  bool get timed => mode == 'always' && workMinutes > 0;
  /// Steering messages waiting for the next execution boundary.
  List<String> steer = [];
  List<Item> items = [];
  /// Saved timeline records this version could not read, kept verbatim.
  List<dynamic> badItems = [];
  List<PlanStep> plan = [];
  /// Files the AI changed in this task (kept across continuations as a checkpoint).
  Set<String> touched = {};
  /// Writing documents by stable id. A block in a reply is linked to its document through
  /// [writingRefs] ("<reply time>:<block index>" → id), so two blocks that share a title stay
  /// separate unless the second is a revision of the first.
  Map<String, WritingDoc> writings = {};
  Map<String, String> writingRefs = {};
  /// The document an "Ask ChatGPT" revision request is about: its next block joins it.
  String? writingTarget;
  DateTime updated = DateTime.now();

  bool get running => status == 'running' || status == 'paused';

  Map<String, dynamic> toJson() => {
        'id': id, 'title': title, 'model': model, 'effort': effort, 'projectId': projectId, 'parent': parent, 'workerName': workerName,
        'mode': mode, 'url': url, 'primed': primed, 'limitSwitched': limitSwitched,
        'requestedModel': requestedModel, 'requestedEffort': requestedEffort, 'limitAt': limitAt?.millisecondsSinceEpoch, 'pinned': pinned, 'kind': kind,
        // A turn that was running when the app closed resumes as "interrupted": the user can continue it.
        'status': running ? 'interrupted' : status, 'finished': finished, 'continuations': continuations, 'planApproved': planApproved,
        'workMinutes': workMinutes, 'workUntil': workUntil?.millisecondsSinceEpoch,
        'steer': steer, 'touched': touched.toList(),
        'writingDocs': [for (final d in writings.values) d.toJson()], 'writingRefs': writingRefs, 'writingTarget': writingTarget,
        'items': items.map((e) => e.toJson()).toList(), if (badItems.isNotEmpty) 'badItems': badItems, 'plan': plan.map((e) => e.toJson()).toList(),
        'updated': updated.millisecondsSinceEpoch,
      };
  factory Chat.fromJson(Map<String, dynamic> j) {
    final c = Chat(id: '${j['id']}', title: j['title'] ?? 'New chat', model: j['model'] ?? 'current', effort: j['effort'] ?? '',
        projectId: j['projectId'] ?? 'scratch', parent: j['parent'], workerName: j['workerName']);
    c.mode = modes.contains(j['mode']) ? j['mode'] : 'normal';
    c.url = j['url'];
    c.primed = j['primed'] == true;
    c.limitSwitched = j['limitSwitched'] == true;
    c.requestedModel = j['requestedModel'] as String?;
    c.requestedEffort = j['requestedEffort'] as String?;
    c.limitAt = j['limitAt'] is num ? DateTime.fromMillisecondsSinceEpoch((j['limitAt'] as num).toInt()) : null;
    c.pinned = j['pinned'] == true;
    c.kind = j['kind'] ?? 'chat';
    c.status = j['status'] ?? 'idle';
    c.finished = j['finished'];
    c.continuations = (j['continuations'] as num?)?.toInt() ?? 0;
    c.planApproved = j['planApproved'] == true;
    c.workMinutes = (j['workMinutes'] as num?)?.toInt() ?? 0;
    c.workUntil = j['workUntil'] is num ? DateTime.fromMillisecondsSinceEpoch((j['workUntil'] as num).toInt()) : null;
    c.steer = [for (final s in (j['steer'] as List? ?? [])) '$s'];
    c.touched = {for (final s in (j['touched'] as List? ?? [])) '$s'};
    if (j['writingDocs'] is List) {
      for (final d in j['writingDocs'] as List) {
        if (d is Map) { final w = WritingDoc.fromJson(d); c.writings[w.id] = w; }
      }
      c.writingRefs = {for (final e in ((j['writingRefs'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'};
      c.writingTarget = j['writingTarget'] as String?;
    } else if (j['writings'] is Map) {
      // Before 4.5 writings were keyed by title; each title becomes one document.
      var n = 0;
      for (final e in (j['writings'] as Map).entries) {
        final w = WritingDoc('w${n++}', '${e.key}')..versions = [for (final v in (e.value as List? ?? [])) if (v is Map) WritingVersion.fromJson(v)];
        c.writings[w.id] = w;
      }
    }
    for (final i in (j['items'] as List? ?? [])) {
      try {
        c.items.add(Item.fromJson(Map<String, dynamic>.from(i as Map))..reconcile());
      } catch (_) {
        // Keep what could not be read, unchanged, so it is saved back and not lost.
        c.badItems.add(i);
      }
    }
    c.badItems.addAll((j['badItems'] as List? ?? []));
    c.plan = [for (final p in (j['plan'] as List? ?? [])) if (p is Map) PlanStep('${p['text'] ?? ''}', '${p['status'] ?? 'pending'}')];
    c.updated = DateTime.fromMillisecondsSinceEpoch((j['updated'] as num?)?.toInt() ?? 0);
    return c;
  }
}

/// One writing document: its title and every version, ChatGPT's and the user's, oldest first.
class WritingDoc {
  WritingDoc(this.id, this.title);
  final String id;
  String title;
  List<WritingVersion> versions = [];
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'versions': [for (final v in versions) v.toJson()]};
  static WritingDoc fromJson(Map j) => WritingDoc('${j['id']}', '${j['title'] ?? 'Writing'}')
    ..versions = [for (final v in (j['versions'] as List? ?? [])) if (v is Map) WritingVersion.fromJson(v)];
}

/// One version of a writing block: who wrote it (agent | you), when, and how.
/// [src] is the reply block an agent version came from; [restoredFrom] marks a restore.
class WritingVersion {
  WritingVersion(this.text, this.by, this.at, {this.src, this.restoredFrom});
  String text;
  final String by;
  DateTime at;
  String? src;
  final DateTime? restoredFrom;
  Map<String, dynamic> toJson() => {'text': text, 'by': by, 'at': at.millisecondsSinceEpoch, if (src != null) 'src': src,
        if (restoredFrom != null) 'restoredFrom': restoredFrom!.millisecondsSinceEpoch};
  static WritingVersion fromJson(Map j) => WritingVersion('${j['text'] ?? ''}', '${j['by'] ?? 'agent'}',
      DateTime.fromMillisecondsSinceEpoch((j['at'] as num?)?.toInt() ?? 0),
      src: j['src'] as String?, restoredFrom: j['restoredFrom'] is num ? DateTime.fromMillisecondsSinceEpoch((j['restoredFrom'] as num).toInt()) : null);
}

class Project {
  Project(this.id, this.name);
  final String id;
  String name;
  /// GitHub link: "owner/name", the branch it was imported from and that commit's sha.
  String? repo;
  String? branch;
  String? baseSha;
  /// Set when the GitHub import left files out (limits, a truncated tree).
  String? importNote;
  String get folder => 'projects/$id';
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'repo': repo, 'branch': branch, 'baseSha': baseSha, if (importNote != null) 'importNote': importNote};
  static Project fromJson(Map j) => Project('${j['id']}', '${j['name']}')
    ..repo = j['repo'] as String?
    ..branch = j['branch'] as String?
    ..baseSha = j['baseSha'] as String?
    ..importNote = j['importNote'] as String?;
}

/// How each kind of action is handled: ask, auto (no prompt) or off.
class Settings {
  String write = 'ask';
  String exec = 'ask';
  String phoneSee = 'ask';
  String phoneAct = 'ask';
  String files = 'ask';
  String shizuku = 'ask';
  bool read = true;
  bool finish = true;
  bool workers = true;
  bool makeTools = true;
  bool themeTool = true;
  bool autoInstant = true;
  bool dark = true;
  bool dynamicColor = true;
  /// Chat On Steroids' own colours (its dark and light palettes) instead of wallpaper/seed colours.
  bool steroids = true;
  int seed = 0xFF486F9D;
  int maxRounds = 0; // 0 = no limit
  bool signedIn = false;
  /// 'mcp': ChatGPT calls tools through the Chat Fusion connector (Chat On Steroids' design);
  /// 'blocks': ChatGPT writes ```fusion-tool``` blocks that the app parses (works without a tunnel).
  String transport = 'blocks';
  bool mcpOn = false;
  int mcpPort = 8765;
  bool mcpAskAll = true;
  String tunnelUrl = '';
  bool persistent = false;
  bool returnToApp = true; // bring Chat Fusion back when a task that used other apps ends
  int checkinMin = 0;
  bool speakReplies = false;
  bool bubble = false;
  String defaultMode = 'normal';
  /// Always-On budget: continuations per task, retries per recoverable error, minutes per task (0 = none).
  int alwaysBudget = 20;
  int retryLimit = 3;
  int taskMinutes = 0;
  String githubUser = '';
  List<Map<String, dynamic>> customTools = [];
  /// The AI provider: 'chatgpt' (the ChatGPT web page) or 'api' (an OpenAI-compatible endpoint).
  String provider = 'chatgpt';
  String apiBase = '';
  String apiModel = '';
  bool apiVision = true;
  /// Live Assist: listen and speak, and an optional session limit in minutes (0 = none).
  bool liveVoice = true;
  int liveMinutes = 0;
  /// Rules the AI follows in Live Assist, editable in Settings → Live Assist.
  List<String> liveRules = List.of(defaultLiveRules);
  /// App customization by the user or the AI (app_customize): background, font scale,
  /// corner radius, chat bubble colour. Empty = the stock look. See ui/look.dart.
  Map<String, dynamic> look = {};
  /// HTML/CSS/JS mods the AI or the user added: {id, title, html, css, js, place: panel|background, on}.
  List<Map<String, dynamic>> mods = [];
  /// Lets the AI drive Chat Fusion itself: highlight, navigate, customize, change settings.
  bool appControl = true;
  /// Text size in the file viewer and editor (Space).
  double fileFont = 17;

  Map<String, dynamic> toJson() => {
        'write': write, 'exec': exec, 'phoneSee': phoneSee, 'phoneAct': phoneAct, 'files': files, 'shizuku': shizuku, 'read': read,
        'finish': finish, 'workers': workers, 'makeTools': makeTools, 'themeTool': themeTool, 'autoInstant': autoInstant, 'dark': dark,
        'dynamicColor': dynamicColor, 'steroids': steroids, 'seed': seed, 'maxRounds': maxRounds, 'signedIn': signedIn, 'transport': transport,
        'mcpOn': mcpOn, 'mcpPort': mcpPort, 'mcpAskAll': mcpAskAll, 'tunnelUrl': tunnelUrl, 'persistent': persistent, 'returnToApp': returnToApp,
        'checkinMin': checkinMin, 'speakReplies': speakReplies, 'bubble': bubble, 'defaultMode': defaultMode,
        'alwaysBudget': alwaysBudget, 'retryLimit': retryLimit, 'taskMinutes': taskMinutes, 'githubUser': githubUser, 'customTools': customTools,
        'provider': provider, 'apiBase': apiBase, 'apiModel': apiModel, 'apiVision': apiVision, 'liveVoice': liveVoice, 'liveMinutes': liveMinutes, 'liveRules': liveRules,
        'look': look, 'mods': mods, 'appControl': appControl, 'fileFont': fileFont,
      };
  void load(Map<String, dynamic> j) {
    T v<T>(String k, T d) => j[k] is T ? j[k] as T : d;
    write = v('write', write); exec = v('exec', exec); phoneSee = v('phoneSee', phoneSee); phoneAct = v('phoneAct', phoneAct);
    files = v('files', files); shizuku = v('shizuku', shizuku); read = v('read', read); finish = v('finish', finish);
    workers = v('workers', workers); makeTools = v('makeTools', makeTools); themeTool = v('themeTool', themeTool);
    autoInstant = v('autoInstant', autoInstant); dark = v('dark', dark); dynamicColor = v('dynamicColor', dynamicColor); steroids = v('steroids', steroids);
    seed = v('seed', seed); maxRounds = v('maxRounds', maxRounds); signedIn = v('signedIn', signedIn);
    transport = v('transport', transport); mcpOn = v('mcpOn', mcpOn); mcpPort = v('mcpPort', mcpPort); mcpAskAll = v('mcpAskAll', mcpAskAll);
    tunnelUrl = v('tunnelUrl', tunnelUrl); persistent = v('persistent', persistent); returnToApp = v('returnToApp', returnToApp); checkinMin = v('checkinMin', checkinMin);
    speakReplies = v('speakReplies', speakReplies); bubble = v('bubble', bubble); defaultMode = v('defaultMode', defaultMode);
    alwaysBudget = v('alwaysBudget', alwaysBudget); retryLimit = v('retryLimit', retryLimit); taskMinutes = v('taskMinutes', taskMinutes); githubUser = v('githubUser', githubUser);
    provider = v('provider', provider); apiBase = v('apiBase', apiBase); apiModel = v('apiModel', apiModel); apiVision = v('apiVision', apiVision);
    liveVoice = v('liveVoice', liveVoice); liveMinutes = v('liveMinutes', liveMinutes);
    liveRules = j['liveRules'] is List ? [for (final r in j['liveRules'] as List) if ('$r'.trim().isNotEmpty) '$r'.trim()] : List.of(defaultLiveRules);
    customTools = [for (final t in (j['customTools'] as List? ?? [])) if (t is Map) Map<String, dynamic>.from(t)];
    look = j['look'] is Map ? Map<String, dynamic>.from(j['look']) : {};
    mods = [for (final m in (j['mods'] as List? ?? [])) if (m is Map) Map<String, dynamic>.from(m)];
    appControl = v('appControl', appControl);
    fileFont = ((j['fileFont'] as num?)?.toDouble() ?? fileFont).clamp(12, 30).toDouble();
  }
}

/// JSON state in the app's documents folder.
///
/// Saves go through one queue, so two saves never write at the same time; each writes a
/// unique temporary file, flushes it to disk and renames it over state.json, and a backup
/// (state.bak.json) is refreshed at most every ten minutes. Loading tells a missing file
/// apart from one that cannot be read: an unreadable file is copied aside (never
/// overwritten) and the backup is used instead, and [notice] says what happened.
class Store {
  static late Directory root;
  static Future<void> init() async => root = await getApplicationDocumentsDirectory();
  static File get _file => File('${root.path}/state.json');
  static File get _bak => File('${root.path}/state.bak.json');
  static Directory get workspace => Directory('${root.path}/workspace');

  /// What loading had to do to recover, shown once to the user (null = nothing).
  static String? notice;
  /// The last save failure (null after a good save).
  static String? lastError;
  static Future<void> _queue = Future.value();
  static int _seq = 0;
  static DateTime? _bakAt;

  static Future<Map<String, dynamic>?> _read(File f) async {
    final s = await f.readAsString();
    final j = jsonDecode(s);
    if (j is! Map) throw const FormatException('not a JSON object');
    return Map<String, dynamic>.from(j);
  }

  static Future<Map<String, dynamic>> load() async {
    notice = null;
    final f = _file;
    if (!await f.exists()) {
      // No state yet: a fresh install, or a crash between writing and renaming.
      if (await _bak.exists()) {
        try {
          final b = await _read(_bak);
          notice = 'The saved chats file was missing, so the backup was restored.';
          return b!;
        } catch (_) {}
      }
      return {};
    }
    try {
      return (await _read(f))!;
    } catch (e) {
      final keep = File('${root.path}/state.unreadable-${DateTime.now().millisecondsSinceEpoch}.json');
      try { await f.copy(keep.path); } catch (_) {}
      if (await _bak.exists()) {
        try {
          final b = await _read(_bak);
          notice = 'Your saved chats could not be read ($e). The last backup was restored; the unreadable file was kept as ${keep.uri.pathSegments.last}.';
          return b!;
        } catch (_) {}
      }
      notice = 'Your saved chats could not be read ($e) and there is no usable backup. The file was kept as ${keep.uri.pathSegments.last}; nothing was deleted.';
      return {};
    }
  }

  /// Queues a save of [j] (encoded now, so later changes don't leak into this snapshot).
  static Future<void> save(Map<String, dynamic> j) {
    final text = jsonEncode(j);
    final done = _queue.then((_) => _write(text));
    _queue = done.catchError((Object e) { lastError = '$e'; });
    return done;
  }

  /// Completes when every queued save has been written.
  static Future<void> flush() => _queue;

  static Future<void> _write(String text) async {
    final tmp = File('${_file.path}.${pid}_${_seq++}.tmp');
    try {
      final raf = await tmp.open(mode: FileMode.writeOnly);
      try {
        await raf.writeString(text);
        await raf.flush();
      } finally {
        await raf.close();
      }
      final now = DateTime.now();
      if (await _file.exists() && (_bakAt == null || now.difference(_bakAt!) > const Duration(minutes: 10))) {
        // Only a file that still parses becomes the backup.
        try {
          await _read(_file);
          await _file.copy(_bak.path);
          _bakAt = now;
        } catch (_) {}
      }
      await tmp.rename(_file.path);
      lastError = null;
    } catch (e) {
      try { if (await tmp.exists()) await tmp.delete(); } catch (_) {}
      rethrow;
    }
  }
}

String fmtMinutes(int m) {
  if (m < 60) return '$m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '$h h' : '$h h $r min';
}
