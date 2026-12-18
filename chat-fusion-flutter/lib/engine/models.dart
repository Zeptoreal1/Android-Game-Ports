import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// One entry in a chat timeline.
class Item {
  Item({required this.kind, this.text = '', this.tool, this.args, this.status, this.result, this.ok, this.error = false, DateTime? at})
      : at = at ?? DateTime.now();

  /// user | assistant | tool | note | plan
  final String kind;
  String text;
  String? tool;
  Map<String, dynamic>? args;
  String? status;
  String? result;
  bool? ok;
  bool error;
  bool streaming = false;
  final DateTime at;

  Map<String, dynamic> toJson() => {
        'kind': kind, 'text': text, 'tool': tool, 'args': args, 'status': status, 'result': result, 'ok': ok, 'error': error,
        'at': at.millisecondsSinceEpoch,
      };
  factory Item.fromJson(Map<String, dynamic> j) => Item(
        kind: j['kind'] ?? 'note', text: j['text'] ?? '', tool: j['tool'],
        args: j['args'] == null ? null : Map<String, dynamic>.from(j['args']),
        status: j['status'], result: j['result'], ok: j['ok'], error: j['error'] == true,
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] ?? 0),
      );
}

class PlanStep {
  PlanStep(this.text, this.status);
  String text;
  String status; // pending | in_progress | completed
  Map<String, dynamic> toJson() => {'text': text, 'status': status};
}

class Chat {
  Chat({required this.id, this.title = 'New chat', this.model = 'current', this.effort = ''});
  final String id;
  String title;
  String model;
  String effort;
  String? url;
  bool primed = false;
  bool limitSwitched = false;
  String status = 'idle'; // idle | running | done | error
  String? finished;
  List<Item> items = [];
  List<PlanStep> plan = [];
  DateTime updated = DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id, 'title': title, 'model': model, 'effort': effort, 'url': url, 'primed': primed, 'limitSwitched': limitSwitched,
        'status': status == 'running' ? 'idle' : status, 'finished': finished,
        'items': items.map((e) => e.toJson()).toList(), 'plan': plan.map((e) => e.toJson()).toList(),
        'updated': updated.millisecondsSinceEpoch,
      };
  factory Chat.fromJson(Map<String, dynamic> j) {
    final c = Chat(id: j['id'], title: j['title'] ?? 'New chat', model: j['model'] ?? 'current', effort: j['effort'] ?? '');
    c.url = j['url'];
    c.primed = j['primed'] == true;
    c.limitSwitched = j['limitSwitched'] == true;
    c.status = j['status'] ?? 'idle';
    c.finished = j['finished'];
    c.items = [for (final i in (j['items'] as List? ?? [])) Item.fromJson(Map<String, dynamic>.from(i))];
    c.plan = [for (final p in (j['plan'] as List? ?? [])) PlanStep(p['text'] ?? '', p['status'] ?? 'pending')];
    c.updated = DateTime.fromMillisecondsSinceEpoch(j['updated'] ?? 0);
    return c;
  }
}

/// How each kind of action is handled: ask, auto (no prompt) or off.
class Settings {
  String write = 'ask';
  String exec = 'ask';
  bool read = true;
  bool finish = true;
  bool autoInstant = true;
  bool dark = true;
  bool dynamicColor = true;
  int seed = 0xFF486F9D;
  int maxRounds = 0; // 0 = no limit
  bool signedIn = false;

  Map<String, dynamic> toJson() => {
        'write': write, 'exec': exec, 'read': read, 'finish': finish, 'autoInstant': autoInstant, 'dark': dark,
        'dynamicColor': dynamicColor, 'seed': seed, 'maxRounds': maxRounds, 'signedIn': signedIn,
      };
  void load(Map<String, dynamic> j) {
    write = j['write'] ?? write;
    exec = j['exec'] ?? exec;
    read = j['read'] ?? read;
    finish = j['finish'] ?? finish;
    autoInstant = j['autoInstant'] ?? autoInstant;
    dark = j['dark'] ?? dark;
    dynamicColor = j['dynamicColor'] ?? dynamicColor;
    seed = j['seed'] ?? seed;
    maxRounds = j['maxRounds'] ?? maxRounds;
    signedIn = j['signedIn'] ?? signedIn;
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
