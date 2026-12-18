/// Line diffs for the change cards (Myers' O(ND) algorithm, with a bound so huge files can't
/// stall the UI thread).
class DiffLine {
  const DiffLine(this.op, this.text, this.oldNo, this.newNo);
  /// ' ' context, '+' added, '-' removed, '@' hunk header / skipped lines.
  final String op;
  final String text;
  final int? oldNo, newNo;
  List<Object?> toJson() => [op, text, oldNo, newNo];
  static DiffLine fromJson(List j) => DiffLine('${j[0]}', '${j[1]}', (j[2] as num?)?.toInt(), (j[3] as num?)?.toInt());
}

class FileDiff {
  FileDiff(this.path, this.added, this.removed, this.lines, {this.isNew = false, this.deleted = false});
  final String path;
  final int added, removed;
  final List<DiffLine> lines;
  final bool isNew, deleted;
  Map<String, dynamic> toJson() => {'path': path, 'added': added, 'removed': removed, 'new': isNew, 'deleted': deleted, 'lines': lines.map((l) => l.toJson()).toList()};
  static FileDiff fromJson(Map j) => FileDiff('${j['path']}', (j['added'] as num?)?.toInt() ?? 0, (j['removed'] as num?)?.toInt() ?? 0,
      [for (final l in (j['lines'] as List? ?? [])) if (l is List) DiffLine.fromJson(l)], isNew: j['new'] == true, deleted: j['deleted'] == true);
}

List<String> _lines(String? s) {
  if (s == null || s.isEmpty) return const [];
  final l = s.split('\n');
  if (l.isNotEmpty && l.last.isEmpty) l.removeLast();
  return l;
}

/// Edit script as a list of (op, oldIndex, newIndex); op is ' ', '-' or '+'.
List<(String, int, int)> _myers(List<String> a, List<String> b, {int maxD = 4000}) {
  final n = a.length, m = b.length, max = n + m;
  if (max == 0) return const [];
  final off = max;
  var v = List<int>.filled(2 * max + 2, 0);
  final trace = <List<int>>[];
  var found = false;
  for (var d = 0; d <= max && d <= maxD; d++) {
    trace.add(List<int>.of(v));
    for (var k = -d; k <= d; k += 2) {
      int x;
      if (k == -d || (k != d && v[off + k - 1] < v[off + k + 1])) {
        x = v[off + k + 1];
      } else {
        x = v[off + k - 1] + 1;
      }
      var y = x - k;
      while (x < n && y < m && a[x] == b[y]) { x++; y++; }
      v[off + k] = x;
      if (x >= n && y >= m) { found = true; break; }
    }
    if (found) break;
  }
  if (!found) {
    // Too different to diff cheaply: everything old removed, everything new added.
    return [for (var i = 0; i < n; i++) ('-', i, 0), for (var j = 0; j < m; j++) ('+', n, j)];
  }
  final out = <(String, int, int)>[];
  var x = n, y = m;
  for (var d = trace.length - 1; d >= 0; d--) {
    final vv = trace[d];
    final k = x - y;
    final int pk;
    if (k == -d || (k != d && vv[off + k - 1] < vv[off + k + 1])) {
      pk = k + 1;
    } else {
      pk = k - 1;
    }
    final px = vv[off + pk], py = px - pk;
    while (x > px && y > py) { x--; y--; out.add((' ', x, y)); }
    if (d > 0) {
      if (x == px) { y--; out.add(('+', x, y)); } else { x--; out.add(('-', x, y)); }
    }
  }
  return out.reversed.toList();
}

/// A unified-style diff with [context] lines around each change, at most [maxLines] lines.
FileDiff diffText(String path, String? before, String? after, {int context = 3, int maxLines = 400}) {
  final a = _lines(before), b = _lines(after);
  final ops = _myers(a, b);
  var added = 0, removed = 0;
  for (final o in ops) {
    if (o.$1 == '+') added++;
    if (o.$1 == '-') removed++;
  }
  final keep = List<bool>.filled(ops.length, false);
  for (var i = 0; i < ops.length; i++) {
    if (ops[i].$1 == ' ') continue;
    for (var j = (i - context).clamp(0, ops.length); j <= (i + context).clamp(0, ops.length - 1); j++) { keep[j] = true; }
  }
  final lines = <DiffLine>[];
  var skipped = 0;
  for (var i = 0; i < ops.length; i++) {
    final (op, ai, bi) = ops[i];
    if (!keep[i]) { skipped++; continue; }
    if (skipped > 0) { lines.add(DiffLine('@', '$skipped unchanged lines', null, null)); skipped = 0; }
    if (lines.length >= maxLines) { lines.add(DiffLine('@', 'diff truncated', null, null)); break; }
    lines.add(switch (op) {
      '+' => DiffLine('+', b[bi], null, bi + 1),
      '-' => DiffLine('-', a[ai], ai + 1, null),
      _ => DiffLine(' ', a[ai], ai + 1, bi + 1),
    });
  }
  if (skipped > 0 && lines.isNotEmpty) lines.add(DiffLine('@', '$skipped unchanged lines', null, null));
  return FileDiff(path, added, removed, lines, isNew: before == null, deleted: after == null);
}
