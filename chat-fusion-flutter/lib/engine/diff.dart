import 'dart:isolate';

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

/// Whether text ends without a newline (an end-of-file change is shown as its own line).
bool _noEol(String? s) => s != null && s.isNotEmpty && !s.endsWith('\n');

/// Edit script as a list of (op, oldIndex, newIndex); op is ' ', '-' or '+'.
///
/// The common head and tail are matched first, so only the changed middle is searched. The
/// search keeps only the diagonals each step can reach (memory grows with the square of the
/// number of differences, not with file length) and gives up past [maxCells] stored values,
/// returning the middle as replaced.
List<(String, int, int)> _myers(List<String> a, List<String> b, {int maxCells = 3000000}) {
  var head = 0;
  while (head < a.length && head < b.length && a[head] == b[head]) { head++; }
  var tail = 0;
  while (tail < a.length - head && tail < b.length - head && a[a.length - 1 - tail] == b[b.length - 1 - tail]) { tail++; }
  final out = <(String, int, int)>[for (var i = 0; i < head; i++) (' ', i, i)];
  final n = a.length - head - tail, m = b.length - head - tail;
  final mid = _myersCore(n, m, (x, y) => a[head + x] == b[head + y], maxCells);
  for (final (op, x, y) in mid) { out.add((op, head + x, head + y)); }
  for (var i = 0; i < tail; i++) { out.add((' ', a.length - tail + i, b.length - tail + i)); }
  return out;
}

List<(String, int, int)> _myersCore(int n, int m, bool Function(int, int) eq, int maxCells) {
  final max = n + m;
  if (max == 0) return const [];
  if (n == 0) return [for (var j = 0; j < m; j++) ('+', 0, j)];
  if (m == 0) return [for (var i = 0; i < n; i++) ('-', i, 0)];
  // v[k] for k in -d..d is stored at index k + d of the step's own list.
  final trace = <List<int>>[];
  var prev = <int>[0, 0]; // d = -1 view: v[1] = 0 at index 1 (k=1 with offset 0)
  var cells = 0;
  var found = false;
  for (var d = 0; d <= max; d++) {
    final v = List<int>.filled(2 * d + 1, 0);
    int at(List<int> arr, int dd, int k) => (k < -dd || k > dd) ? -1 : arr[k + dd];
    for (var k = -d; k <= d; k += 2) {
      int x;
      if (d == 0) {
        x = 0;
      } else if (k == -d || (k != d && at(prev, d - 1, k - 1) < at(prev, d - 1, k + 1))) {
        x = at(prev, d - 1, k + 1);
      } else {
        x = at(prev, d - 1, k - 1) + 1;
      }
      var y = x - k;
      while (x < n && y < m && eq(x, y)) { x++; y++; }
      v[k + d] = x;
      if (x >= n && y >= m) { found = true; break; }
    }
    trace.add(v);
    cells += v.length;
    prev = v;
    if (found) break;
    if (cells > maxCells) break;
  }
  if (!found) {
    // Too different to diff within the memory bound: the changed middle is shown as replaced.
    return [for (var i = 0; i < n; i++) ('-', i, 0), for (var j = 0; j < m; j++) ('+', n, j)];
  }
  final out = <(String, int, int)>[];
  var x = n, y = m;
  for (var d = trace.length - 1; d >= 0; d--) {
    final k = x - y;
    if (d == 0) {
      while (x > 0 && y > 0) { x--; y--; out.add((' ', x, y)); }
      break;
    }
    final pv = trace[d - 1];
    int at(int kk) => (kk < -(d - 1) || kk > d - 1) ? -1 : pv[kk + d - 1];
    final int pk = (k == -d || (k != d && at(k - 1) < at(k + 1))) ? k + 1 : k - 1;
    final px = at(pk), py = px - pk;
    while (x > px && y > py) { x--; y--; out.add((' ', x, y)); }
    if (x == px) { y--; out.add(('+', x, y)); } else { x--; out.add(('-', x, y)); }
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
  // A change to the final newline alone still shows: the last lines are kept as context.
  final eolChanged = before != null && after != null && _noEol(before) != _noEol(after);
  if (eolChanged) {
    for (var j = (ops.length - context).clamp(0, ops.length); j < ops.length; j++) { keep[j] = true; }
  }
  final lines = <DiffLine>[];
  var skipped = 0;
  var truncated = false;
  for (var i = 0; i < ops.length; i++) {
    final (op, ai, bi) = ops[i];
    if (!keep[i]) { skipped++; continue; }
    if (skipped > 0) { lines.add(DiffLine('@', '$skipped unchanged lines', null, null)); skipped = 0; }
    if (lines.length >= maxLines) { lines.add(DiffLine('@', 'diff truncated', null, null)); truncated = true; break; }
    lines.add(switch (op) {
      '+' => DiffLine('+', b[bi], null, bi + 1),
      '-' => DiffLine('-', a[ai], ai + 1, null),
      _ => DiffLine(' ', a[ai], ai + 1, bi + 1),
    });
  }
  if (!truncated && skipped > 0 && lines.isNotEmpty) lines.add(DiffLine('@', '$skipped unchanged lines', null, null));
  if (eolChanged) lines.add(DiffLine('@', _noEol(after) ? 'No newline at end of file (newline removed)' : 'Newline added at end of file', null, null));
  return FileDiff(path, added, removed, lines, isNew: before == null, deleted: after == null);
}

/// [diffText] on a background isolate for big inputs, so the UI thread never stalls.
Future<FileDiff> diffTextAsync(String path, String? before, String? after, {int context = 3, int maxLines = 400}) async {
  if ((before?.length ?? 0) + (after?.length ?? 0) < 200000) return diffText(path, before, after, context: context, maxLines: maxLines);
  return Isolate.run(() => diffText(path, before, after, context: context, maxLines: maxLines));
}
