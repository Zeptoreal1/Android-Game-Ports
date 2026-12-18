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
}
