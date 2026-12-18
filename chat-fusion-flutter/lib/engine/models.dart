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
  bool streaming = false;
  final DateTime at;

  Map<String, dynamic> toJson() => {
        'kind': kind, 'text': text, 'tool': tool, 'args': args, 'status': status, 'result': result, 'ok': ok, 'error': error, 'image': image, 'meta': meta,
        if (diffs != null) 'diffs': diffs!.map((d) => d.toJson()).toList(),
        'at': at.millisecondsSinceEpoch,
      };
  factory Item.fromJson(Map<String, dynamic> j) => Item(
        kind: j['kind'] ?? 'note', text: j['text'] ?? '', tool: j['tool'],
        args: j['args'] == null ? null : Map<String, dynamic>.from(j['args']),
        status: j['status'], result: j['result'], ok: j['ok'], error: j['error'] == true, image: j['image'], meta: j['meta'],
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] ?? 0),
      )..diffs = j['diffs'] is List ? [for (final d in j['diffs'] as List) if (d is Map) FileDiff.fromJson(d)] : null;
}

class PlanStep {
  PlanStep(this.text, this.status);
  String text;
  String status; // pending | in_progress | completed
  Map<String, dynamic> toJson() => {'text': text, 'status': status};
}

/// Execution modes (Chat On Steroids' Normal / Goal / Steer / Workers / Plan, adapted).
const modes = ['normal', 'live', 'always', 'steer', 'parallel', 'plan'];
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
  bool pinned = false;
  /// mcp: the chat that MCP clients outside any running chat report into.
  String kind = 'chat'; // chat | mcp | checkin
  String status = 'idle'; // idle | running | paused | done | error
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
  List<PlanStep> plan = [];
  /// Files the AI changed in this task (kept across continuations as a checkpoint).
  Set<String> touched = {};
  /// Writing blocks by title: every version, ChatGPT's and the user's, oldest first.
  Map<String, List<WritingVersion>> writings = {};
  DateTime updated = DateTime.now();

  bool get running => status == 'running' || status == 'paused';

  Map<String, dynamic> toJson() => {
        'id': id, 'title': title, 'model': model, 'effort': effort, 'projectId': projectId, 'parent': parent, 'workerName': workerName,
        'mode': mode, 'url': url, 'primed': primed, 'limitSwitched': limitSwitched, 'pinned': pinned, 'kind': kind,
        // A turn that was running when the app closed resumes as "interrupted": the user can continue it.
        'status': running ? 'interrupted' : status, 'finished': finished, 'continuations': continuations, 'planApproved': planApproved,
        'workMinutes': workMinutes, 'workUntil': workUntil?.millisecondsSinceEpoch,
        'steer': steer, 'touched': touched.toList(),
        'writings': {for (final e in writings.entries) e.key: [for (final v in e.value) v.toJson()]},
        'items': items.map((e) => e.toJson()).toList(), 'plan': plan.map((e) => e.toJson()).toList(),
        'updated': updated.millisecondsSinceEpoch,
      };
  factory Chat.fromJson(Map<String, dynamic> j) {
    final c = Chat(id: j['id'], title: j['title'] ?? 'New chat', model: j['model'] ?? 'current', effort: j['effort'] ?? '',
        projectId: j['projectId'] ?? 'scratch', parent: j['parent'], workerName: j['workerName']);
    c.mode = modes.contains(j['mode']) ? j['mode'] : 'normal';
    c.url = j['url'];
    c.primed = j['primed'] == true;
    c.limitSwitched = j['limitSwitched'] == true;
    c.pinned = j['pinned'] == true;
    c.kind = j['kind'] ?? 'chat';
    c.status = j['status'] ?? 'idle';
    c.finished = j['finished'];
    c.continuations = j['continuations'] ?? 0;
    c.planApproved = j['planApproved'] == true;
    c.workMinutes = (j['workMinutes'] as num?)?.toInt() ?? 0;
    c.workUntil = j['workUntil'] is num ? DateTime.fromMillisecondsSinceEpoch((j['workUntil'] as num).toInt()) : null;
    c.steer = [for (final s in (j['steer'] as List? ?? [])) '$s'];
    c.touched = {for (final s in (j['touched'] as List? ?? [])) '$s'};
    if (j['writings'] is Map) {
      for (final e in (j['writings'] as Map).entries) {
        c.writings['${e.key}'] = [for (final v in (e.value as List? ?? [])) if (v is Map) WritingVersion.fromJson(v)];
      }
    }
    c.items = [for (final i in (j['items'] as List? ?? [])) Item.fromJson(Map<String, dynamic>.from(i))];
    c.plan = [for (final p in (j['plan'] as List? ?? [])) PlanStep(p['text'] ?? '', p['status'] ?? 'pending')];
    c.updated = DateTime.fromMillisecondsSinceEpoch(j['updated'] ?? 0);
    return c;
  }
}

/// One version of a writing block: who wrote it (agent | you) and when.
class WritingVersion {
  WritingVersion(this.text, this.by, this.at);
  String text;
  final String by;
  DateTime at;
  Map<String, dynamic> toJson() => {'text': text, 'by': by, 'at': at.millisecondsSinceEpoch};
  static WritingVersion fromJson(Map j) =>
      WritingVersion('${j['text'] ?? ''}', '${j['by'] ?? 'agent'}', DateTime.fromMillisecondsSinceEpoch((j['at'] as num?)?.toInt() ?? 0));
}

class Project {
  Project(this.id, this.name);
  final String id;
  String name;
  /// GitHub link: "owner/name", the branch it was imported from and that commit's sha.
  String? repo;
  String? branch;
  String? baseSha;
  String get folder => 'projects/$id';
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'repo': repo, 'branch': branch, 'baseSha': baseSha};
  static Project fromJson(Map j) => Project('${j['id']}', '${j['name']}')
    ..repo = j['repo']
    ..branch = j['branch']
    ..baseSha = j['baseSha'];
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

  Map<String, dynamic> toJson() => {
        'write': write, 'exec': exec, 'phoneSee': phoneSee, 'phoneAct': phoneAct, 'files': files, 'shizuku': shizuku, 'read': read,
        'finish': finish, 'workers': workers, 'makeTools': makeTools, 'themeTool': themeTool, 'autoInstant': autoInstant, 'dark': dark,
        'dynamicColor': dynamicColor, 'seed': seed, 'maxRounds': maxRounds, 'signedIn': signedIn, 'transport': transport,
        'mcpOn': mcpOn, 'mcpPort': mcpPort, 'mcpAskAll': mcpAskAll, 'tunnelUrl': tunnelUrl, 'persistent': persistent, 'returnToApp': returnToApp,
        'checkinMin': checkinMin, 'speakReplies': speakReplies, 'bubble': bubble, 'defaultMode': defaultMode,
        'alwaysBudget': alwaysBudget, 'retryLimit': retryLimit, 'taskMinutes': taskMinutes, 'githubUser': githubUser, 'customTools': customTools,
        'provider': provider, 'apiBase': apiBase, 'apiModel': apiModel, 'apiVision': apiVision, 'liveVoice': liveVoice, 'liveMinutes': liveMinutes,
      };
  void load(Map<String, dynamic> j) {
    T v<T>(String k, T d) => j[k] is T ? j[k] as T : d;
    write = v('write', write); exec = v('exec', exec); phoneSee = v('phoneSee', phoneSee); phoneAct = v('phoneAct', phoneAct);
    files = v('files', files); shizuku = v('shizuku', shizuku); read = v('read', read); finish = v('finish', finish);
    workers = v('workers', workers); makeTools = v('makeTools', makeTools); themeTool = v('themeTool', themeTool);
    autoInstant = v('autoInstant', autoInstant); dark = v('dark', dark); dynamicColor = v('dynamicColor', dynamicColor);
    seed = v('seed', seed); maxRounds = v('maxRounds', maxRounds); signedIn = v('signedIn', signedIn);
    transport = v('transport', transport); mcpOn = v('mcpOn', mcpOn); mcpPort = v('mcpPort', mcpPort); mcpAskAll = v('mcpAskAll', mcpAskAll);
    tunnelUrl = v('tunnelUrl', tunnelUrl); persistent = v('persistent', persistent); returnToApp = v('returnToApp', returnToApp); checkinMin = v('checkinMin', checkinMin);
    speakReplies = v('speakReplies', speakReplies); bubble = v('bubble', bubble); defaultMode = v('defaultMode', defaultMode);
    alwaysBudget = v('alwaysBudget', alwaysBudget); retryLimit = v('retryLimit', retryLimit); taskMinutes = v('taskMinutes', taskMinutes); githubUser = v('githubUser', githubUser);
    provider = v('provider', provider); apiBase = v('apiBase', apiBase); apiModel = v('apiModel', apiModel); apiVision = v('apiVision', apiVision);
    liveVoice = v('liveVoice', liveVoice); liveMinutes = v('liveMinutes', liveMinutes);
    customTools = [for (final t in (j['customTools'] as List? ?? [])) if (t is Map) Map<String, dynamic>.from(t)];
  }
}

/// JSON state in the app's documents folder, written atomically.
class Store {
  static late Directory root;
  static Future<void> init() async => root = await getApplicationDocumentsDirectory();
  static File get _file => File('${root.path}/state.json');
  static Directory get workspace => Directory('${root.path}/workspace');

  static Future<Map<String, dynamic>> load() async {
    try {
      return Map<String, dynamic>.from(jsonDecode(await _file.readAsString()));
    } catch (_) {
      return {};
    }
  }

  static Future<void> save(Map<String, dynamic> j) async {
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode(j));
    await tmp.rename(_file.path);
  }
}

String fmtMinutes(int m) {
  if (m < 60) return '$m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '$h h' : '$h h $r min';
}
