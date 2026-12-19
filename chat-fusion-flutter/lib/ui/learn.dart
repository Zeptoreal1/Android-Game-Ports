import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';
import 'shell.dart';

/// Coding learner: pick a language, ChatGPT teaches it lesson by lesson ("Lesson 1: …").
/// Progress (lesson number + a short recap) is kept per language, so a course carries on in a
/// fresh chat when ChatGPT's chat hits its limit or stops.
class Learn {
  static const languages = [
    ('Lua', '🌙'), ('Python', '🐍'), ('JavaScript', '🟨'), ('Java', '☕'), ('Kotlin', '🟣'),
    ('C', '🔧'), ('C++', '⚙️'), ('C#', '🎯'), ('Go', '🐹'), ('Rust', '🦀'), ('Dart', '🎯'),
    ('Swift', '🕊️'), ('TypeScript', '🔷'), ('HTML & CSS', '🌐'), ('SQL', '🗄️'), ('Bash', '💻'),
  ];

  /// The AI's handle on this menu.
  static Future<Map<String, dynamic>> tool(Map<String, dynamic> a) async {
    final action = '${a['action'] ?? 'status'}';
    if (action == 'status') {
      return {'ok': true, 'courses': {for (final (l, _) in languages) if (((of(l)['lesson'] as int?) ?? 0) > 0) l: {'lesson': of(l)['lesson'], 'titles': of(l)['titles']}},
          'languages': [for (final (l, _) in languages) l]};
    }
    final want = '${a['language'] ?? ''}'.toLowerCase();
    final lang = languages.map((e) => e.$1).where((l) => l.toLowerCase() == want).firstOrNull ?? '${a['language']}';
    if (lang.trim().isEmpty) return {'ok': false, 'error': 'language is required'};
    // Runs after this tool returns, so the current chat's turn is not interrupted.
    Future.delayed(const Duration(milliseconds: 300), () => go(lang, action, lesson: (a['lesson'] as num?)?.toInt()));
    return {'ok': true, 'note': 'Opening the $lang course ($action) in its own chat.'};
  }

  static File get _file => File('${Store.root.path}/learn.json');
  static Map<String, dynamic> _data = {};
  static bool _loaded = false;

  static Map<String, dynamic> of(String lang) {
    if (!_loaded) {
      _loaded = true;
      try { _data = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>; } catch (_) {}
    }
    return (_data[lang] ??= <String, dynamic>{'lesson': 0}) as Map<String, dynamic>;
  }

  static void _save() { try { _file.writeAsStringSync(jsonEncode(_data)); } catch (_) {} }

  /// Highest "Lesson N" ChatGPT has written in the course chat, and the lesson titles so far.
  static void sync(String lang) {
    final p = of(lang), c = engine.byId(p['chat'] as String?);
    if (c == null) return;
    final titles = <int, String>{...((p['titles'] as Map?) ?? {}).map((k, v) => MapEntry(int.parse('$k'), '$v'))};
    for (final i in c.items.where((i) => i.kind == 'assistant')) {
      for (final m in RegExp(r'Lesson\s+(\d+)\s*[:\-–—]\s*([^\n*#]{1,80})', caseSensitive: false).allMatches(i.text)) {
        titles[int.parse(m.group(1)!)] = m.group(2)!.trim();
      }
    }
    if (titles.isNotEmpty) p['lesson'] = titles.keys.reduce((a, b) => a > b ? a : b);
    p['titles'] = titles.map((k, v) => MapEntry('$k', v));
    _save();
  }

  static String _brief(String lang) =>
      'You are my $lang teacher inside Chat Fusion. Teach me $lang from zero as a numbered course. '
      'Every lesson starts with a heading exactly like "Lesson N: <title>", then a short explanation, a small code example, '
      'and 1-2 exercises. End each lesson by asking me to try the exercise or say "next". Keep each lesson short so it fits '
      'in one reply. You may run code with run_code to show output (when the language is supported).';

  /// Starts, continues, revises or restarts a course, opening its chat.
  static Future<void> go(String lang, String action, {int? lesson}) async {
    sync(lang);
    final p = of(lang);
    final n = (p['lesson'] as int?) ?? 0;
    var c = engine.byId(p['chat'] as String?);
    final titles = ((p['titles'] as Map?) ?? {}).entries.map((e) => 'Lesson ${e.key}: ${e.value}').join('; ');
    // A long chat, or one ChatGPT stopped/limited, continues in a fresh chat with a recap.
    final tired = c != null && (c.items.length > 80 || c.items.reversed.take(4).any((i) => i.kind == 'note' && RegExp(r'limit|too long|maximum', caseSensitive: false).hasMatch(i.text)));
    String text;
    if (action == 'restart' || c == null && n == 0) {
      p['lesson'] = 0; p['titles'] = {};
      c = null;
      text = '${_brief(lang)}\n\nStart with Lesson 1.';
    } else if (action == 'revise') {
      text = 'Revise Lesson ${lesson ?? n}${titles.isEmpty ? '' : ' (${((p['titles'] as Map)['${lesson ?? n}']) ?? ''})'}: re-explain it differently, give a new example and a quick quiz.';
    } else {
      text = 'Next: Lesson ${n + 1}.';
    }
    if (c == null || tired) {
      if (c != null || n > 0) {
        text = '${_brief(lang)}\n\nWe are continuing an existing course (the last chat hit its limit). Covered so far: ${titles.isEmpty ? 'up to Lesson $n' : titles}.\n\n$text';
      }
      c = engine.newChat(title: 'Learn $lang');
      p['chat'] = c.id;
    } else {
      engine.open(c);
    }
    _save();
    tab.value = 0;
    await engine.sendMessage(c, text);
  }
}

class LearnScreen extends StatefulWidget {
  const LearnScreen({super.key});
  @override
  State<LearnScreen> createState() => _LearnScreenState();
}

class _LearnScreenState extends State<LearnScreen> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Learn to code')),
      body: GridView.count(
        padding: const EdgeInsets.all(14),
        crossAxisCount: 2, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 1.6,
        children: [
          for (final (lang, icon) in Learn.languages)
            Builder(builder: (context) {
              Learn.sync(lang);
              final n = (Learn.of(lang)['lesson'] as int?) ?? 0;
              return Material(
                color: n > 0 ? cs.primaryContainer : cs.surfaceContainerHigh,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () => _pick(lang),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(icon, style: const TextStyle(fontSize: 24)),
                      const Spacer(),
                      Text(lang, style: Theme.of(context).textTheme.titleMedium),
                      Text(n == 0 ? 'Start' : 'Lesson $n · continue', style: Theme.of(context).textTheme.bodySmall),
                    ]),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  void _pick(String lang) {
    final p = Learn.of(lang);
    final n = (p['lesson'] as int?) ?? 0;
    final titles = ((p['titles'] as Map?) ?? {}).entries.toList()..sort((a, b) => int.parse('${a.key}').compareTo(int.parse('${b.key}')));
    void run(String a, {int? lesson}) {
      Navigator.of(context)..pop()..pop();
      Learn.go(lang, a, lesson: lesson);
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(child: ListView(shrinkWrap: true, children: [
        ListTile(title: Text(lang, style: Theme.of(context).textTheme.titleLarge)),
        ListTile(leading: const Icon(Icons.play_arrow_rounded), title: Text(n == 0 ? 'Start Lesson 1' : 'Continue · Lesson ${n + 1}'), onTap: () => run('next')),
        if (n > 0) ListTile(leading: const Icon(Icons.replay_rounded), title: Text('Revise Lesson $n'), onTap: () => run('revise', lesson: n)),
        for (final e in titles.reversed.take(8))
          ListTile(dense: true, leading: const Icon(Icons.menu_book_outlined), title: Text('Lesson ${e.key}: ${e.value}'), subtitle: const Text('Tap to revise'),
              onTap: () => run('revise', lesson: int.parse('${e.key}'))),
        if (n > 0) ListTile(leading: const Icon(Icons.restart_alt_rounded), title: const Text('Restart from Lesson 1'), onTap: () => run('restart')),
      ])),
    );
  }
}
