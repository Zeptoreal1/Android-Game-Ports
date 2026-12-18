import 'package:chat_fusion/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const create = r'{"tool":"tool_create","name":"w","code":"const m = {}; for (const w of words) { m[w] = (m[w] || 0) + 1; } log(`n ${words.length}`); return { n: 1 };"}';

  test('fenced fusion-tool blocks parse, with braces and backticks inside strings', () {
    final t = 'Building it.\n\n```fusion-tool\n$create\n```\n```fusion-tool\n{"tool":"read","path":"a.md"}\n```';
    final calls = Engine.parseTools(t, const []);
    expect(calls.map((c) => c['tool']), ['tool_create', 'read']);
  });

  test('code blocks reported by the page driver win', () {
    final calls = Engine.parseTools('ignored', [
      {'lang': 'fusion-tool', 'text': '{"tool":"exec","command":"ls"}'},
      {'lang': 'python', 'text': '{"tool":"nope"}'},
    ]);
    expect(calls.single['tool'], 'exec');
  });

  test('unfenced calls in plain text are found', () {
    final calls = Engine.parseTools('Sure.\nfusion-tool\n{"tool":"update_plan","steps":[{"text":"a","status":"pending"}]}\nthen more', const []);
    expect(calls.single['tool'], 'update_plan');
  });

  test('stripTools leaves no empty fences and keeps normal code', () {
    final t = "I'll do it.\n\n```fusion-tool\n{\"tool\":\"read\",\"path\":\"x\"}\n```\n\nHere:\n```js\nconst x = 1;\n```";
    final s = Engine.stripTools(t);
    expect(s.contains('fusion-tool'), isFalse);
    expect(s.contains('```js\nconst x = 1;\n```'), isTrue);
    expect(RegExp(r'```\s*```').hasMatch(s), isFalse);
  });

  test('invalid JSON is ignored, not thrown', () {
    expect(Engine.parseTools('```fusion-tool\n{"tool": "read", oops}\n```', const []), isEmpty);
  });

  test('schemaFromLine: required, optional, alternatives, enums and types', () {
    final a = schemaFromLine('phone_swipe {x1, y1, x2, y2, ms?} — swipe');
    expect(a['required'], ['x1', 'y1', 'x2', 'y2']);
    expect(a['properties']['ms']['type'], 'number');
    expect(a['properties'].containsKey('chat'), true);
    final b = schemaFromLine('phone_tap {x, y} or {text} — tap');
    expect(b['required'], isEmpty);
    final c = schemaFromLine('phone_key {key: back|home|recents} — press a key');
    expect(c['properties']['key']['enum'], ['back', 'home', 'recents']);
  });

  test('fillTemplate fills whole values and inline text', () {
    final ctx = {'args': {'q': 'cats', 'n': 3}, 'steps': [{'ok': true, 'files': ['a', 'b']}]};
    expect(fillTemplate('{{args.n}}', ctx), 3);
    expect(fillTemplate('find {{args.q}} x{{args.n}}', ctx), 'find cats x3');
    expect(fillTemplate({'k': ['{{args.q}}']}, ctx), {'k': ['cats']});
  });

  test('a tool call still streaming is hidden', () {
    expect(Engine.stripTools('Moving the files now.\n\nfusion-tool\n{"tool":"exec","command":"cd /sdcard/Download && for f in'), 'Moving the files now.');
    expect(Engine.stripTools('Done.\n```fusion-tool\n{"tool":"read"'), 'Done.');
    expect(Engine.stripTools('Plain answer with no tools.'), 'Plain answer with no tools.');
  });
  test('a half-written tool fence at the end is hidden', () {
    expect(Engine.stripTools('No malware yet.\n\nfus'), 'No malware yet.');
    expect(Engine.stripTools('Done.\n\n```fusion-to'), 'Done.');
    expect(Engine.stripTools('Done.\n\n```'), 'Done.');
    expect(Engine.stripTools('Code:\n```js\nx()\n```'), 'Code:\n```js\nx()\n```');
    expect(Engine.stripTools('Use fusion for this'), 'Use fusion for this');
  });
}
