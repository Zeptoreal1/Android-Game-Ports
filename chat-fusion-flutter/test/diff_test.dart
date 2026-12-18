import 'package:chat_fusion/engine/diff.dart';
import 'package:flutter_test/flutter_test.dart';

String render(FileDiff d) => d.lines.map((l) => '${l.op}${l.text}').join('\n');

void main() {
  test('changed line in the middle, with context', () {
    final a = List.generate(20, (i) => 'line $i').join('\n');
    final b = a.replaceFirst('line 10', 'line ten');
    final d = diffText('x.txt', a, b);
    expect(d.added, 1);
    expect(d.removed, 1);
    expect(render(d), '@7 unchanged lines\n line 7\n line 8\n line 9\n-line 10\n+line ten\n line 11\n line 12\n line 13\n@6 unchanged lines');
  });

  test('new and deleted files', () {
    final n = diffText('n.txt', null, 'a\nb\n');
    expect([n.isNew, n.added, n.removed], [true, 2, 0]);
    final del = diffText('d.txt', 'a\nb', null);
    expect([del.deleted, del.added, del.removed], [true, 0, 2]);
  });

  test('line numbers follow both sides', () {
    final d = diffText('x', 'a\nb\nc', 'a\nX\nb\nc');
    final plus = d.lines.firstWhere((l) => l.op == '+');
    expect([plus.text, plus.newNo], ['X', 2]);
    expect(d.lines.last.oldNo, 3);
    expect(d.lines.last.newNo, 4);
  });

  test('json round trip', () {
    final d = diffText('x', 'a', 'b');
    final back = FileDiff.fromJson(d.toJson());
    expect(render(back), render(d));
  });
}
