import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/native.dart';

/// Keyword sets and aliases from the web-view app's highlighter (app.js), ported to Dart.
const _kw = {
  'js': 'await async break case catch class const continue default delete do else export extends false finally for from function if import in instanceof let new null of return static super switch this throw true try typeof undefined var void while yield',
  'py': 'and as assert async await break class continue def del elif else except False finally for from global if import in is lambda None nonlocal not or pass raise return True try while with yield self',
  'sh': 'if then else elif fi for in do done case esac while until function return export local echo cd ls mkdir rm cp mv cat grep sed awk sudo pkg apt git npm pip python node chmod chown find touch',
  'java': 'abstract boolean break byte case catch char class continue default do double else enum extends final finally float for if implements import instanceof int interface long new null package private protected public return short static super switch this throw throws true false try void while var val fun when object override',
  'c': 'auto break case char const continue default do double else enum extern float for goto if int long register return short signed sizeof static struct switch typedef union unsigned void volatile while include define bool true false nullptr class public private template namespace using',
  'css': 'important',
  'sql': 'select from where insert into values update set delete create table drop alter join left right inner outer on group by order having limit and or not null as distinct',
  'dart': 'abstract as async await break case catch class const continue default do dynamic else enum extends extension false final finally for if import in is late library new null on part required return static super switch this throw true try var void while with yield',
};
const _alias = {
  'javascript': 'js', 'jsx': 'js', 'ts': 'js', 'typescript': 'js', 'tsx': 'js', 'mjs': 'js', 'js': 'js', 'json': 'json', 'python': 'py', 'py': 'py',
  'bash': 'sh', 'sh': 'sh', 'shell': 'sh', 'zsh': 'sh', 'console': 'sh', 'terminal': 'sh', 'java': 'java', 'kotlin': 'java', 'kt': 'java',
  'swift': 'java', 'go': 'c', 'rust': 'c', 'rs': 'c', 'c': 'c', 'cpp': 'c', 'c++': 'c', 'cs': 'java', 'csharp': 'java', 'css': 'css', 'scss': 'css',
  'sql': 'sql', 'html': 'html', 'xml': 'html', 'svg': 'html', 'dart': 'dart', 'flutter': 'dart',
};
const _names = {'js': 'JavaScript', 'py': 'Python', 'sh': 'Shell', 'json': 'JSON', 'html': 'HTML', 'java': 'Code', 'c': 'Code', 'css': 'CSS', 'sql': 'SQL', 'dart': 'Dart'};

String detectLang(String code, String label) {
  final l = label.toLowerCase();
  if (_alias.containsKey(l)) return _alias[l]!;
  final t = code.trimLeft();
  if (RegExp(r'^[{\[]').hasMatch(t) && RegExp(r'"\s*:').hasMatch(t)) return 'json';
  if (RegExp(r'^<[a-z!]', caseSensitive: false).hasMatch(t)) return 'html';
  if (RegExp(r'^(\$ |#!|sudo |pkg |apt |npm |pip |git |cd |ls |mkdir )', multiLine: true).hasMatch(t)) return 'sh';
  if (RegExp(r'^\s*(def |from \w+ import|print\()', multiLine: true).hasMatch(t)) return 'py';
  if (RegExp(r'\b(const|let|function|console\.)\b|=>').hasMatch(t)) return 'js';
  if (RegExp(r'\b(public|private|fun|val|class)\b').hasMatch(t)) return 'java';
  if (RegExp(r'^\s*(select|insert|update|create)\b', caseSensitive: false, multiLine: true).hasMatch(t)) return 'sql';
  return '';
}

/// Syntax colours taken from the current Material scheme so they always match the theme.
class CodeColors {
  CodeColors(ColorScheme cs, bool dark)
      : keyword = dark ? cs.primary : cs.primary,
        string = dark ? cs.tertiary : cs.tertiary,
        number = cs.secondary,
        comment = cs.outline,
        type = dark ? Color.lerp(cs.primary, cs.tertiary, .5)! : Color.lerp(cs.primary, cs.tertiary, .5)!,
        fn = dark ? Color.lerp(cs.secondary, cs.primary, .35)! : Color.lerp(cs.secondary, cs.primary, .35)!,
        text = cs.onSurface;
  final Color keyword, string, number, comment, type, fn, text;
}

TextSpan highlight(String code, String lang, CodeColors k, TextStyle base) {
  if (lang.isEmpty || lang == 'text' || code.length > 60000) return TextSpan(text: code, style: base);
  final kw = (_kw[lang] ?? '').split(' ').toSet();
  final com = lang == 'py' || lang == 'sh'
      ? r'#[^\n]*'
      : lang == 'html'
          ? r'<!--[\s\S]*?(?:-->|$)'
          : lang == 'sql'
              ? r'--[^\n]*'
              : lang == 'json'
                  ? r'(?!)'
                  : r'//[^\n]*|/\*[\s\S]*?(?:\*/|$)';
  final re = RegExp('($com)|("(?:\\\\.|[^"\\\\\\n])*"?|\'(?:\\\\.|[^\'\\\\\\n])*\'?|`(?:\\\\.|[^`\\\\])*`?)|(\\b\\d[\\d_.xXa-fA-F]*\\b)|(</?[A-Za-z][\\w:-]*|\\b[A-Za-z_\$][\\w\$]*\\b)');
  final spans = <TextSpan>[];
  var last = 0;
  TextSpan s(String t, Color c, {FontStyle? italic, FontWeight? w}) => TextSpan(text: t, style: TextStyle(color: c, fontStyle: italic, fontWeight: w));
  for (final m in re.allMatches(code)) {
    if (m.start > last) spans.add(TextSpan(text: code.substring(last, m.start)));
    final g4 = m.group(4);
    if (m.group(1) != null) {
      spans.add(s(m.group(1)!, k.comment, italic: FontStyle.italic));
    } else if (m.group(2) != null) {
      final isKey = lang == 'json' && RegExp(r'^\s*:').hasMatch(code.substring(m.end));
      spans.add(s(m.group(2)!, isKey ? k.keyword : k.string));
    } else if (m.group(3) != null) {
      spans.add(s(m.group(3)!, k.number));
    } else if (g4 != null && (kw.contains(lang == 'sql' ? g4.toLowerCase() : g4) || (lang == 'html' && g4.startsWith('<')))) {
      spans.add(s(g4, k.keyword, w: FontWeight.w600));
    } else if (g4 != null && RegExp(r'^[A-Z]').hasMatch(g4) && lang != 'sh') {
      spans.add(s(g4, k.type));
    } else if (g4 != null && m.end < code.length && code[m.end] == '(') {
      spans.add(s(g4, k.fn));
    } else {
      spans.add(TextSpan(text: m.group(0)));
    }
    last = m.end;
  }
  if (last < code.length) spans.add(TextSpan(text: code.substring(last)));
  return TextSpan(style: base, children: spans);
}

/// A rounded, syntax-coloured code (or any fenced) block with a header and copy button.
class CodeCard extends StatelessWidget {
  const CodeCard({super.key, required this.code, this.lang = '', this.maxLines});
  final String code, lang;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final l = detectLang(code, lang);
    final label = lang.isNotEmpty ? lang : (_names[l] ?? 'Text');
    final base = TextStyle(fontFamily: 'JetBrainsMono', fontSize: 13, height: 1.55, color: cs.onSurface);
    // The copy button copies [code] exactly; only the display drops trailing blank lines.
    var shown = code.trimRight();
    if (maxLines != null) {
      final lines = code.split('\n');
      if (lines.length > maxLines!) shown = '${lines.take(maxLines!).join('\n')}\n…';
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: dark ? cs.surfaceContainerHigh : cs.surfaceContainerHighest.withValues(alpha: .7),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: cs.surfaceContainerHighest.withValues(alpha: dark ? .55 : .9),
          padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
          child: Row(children: [
            Icon(l == 'sh' ? Icons.terminal_rounded : l.isEmpty ? Icons.notes_rounded : Icons.code_rounded, size: 16, color: cs.primary),
            const SizedBox(width: 8),
            Text(label, style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
            const Spacer(),
            IconButton(
              tooltip: 'Copy',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                HapticFeedback.selectionClick();
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)));
              },
              icon: const Icon(Icons.content_copy_rounded),
            ),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: SelectableText.rich(highlight(shown, l, CodeColors(cs, dark), base)),
        ),
      ]),
    );
  }
}

/// Markdown-lite for replies: headings, lists, quotes, rules, **bold**, *italic*, ==highlight==, `code`, fenced blocks.
class RichReply extends StatelessWidget {
  const RichReply({super.key, required this.text, this.special});
  final String text;
  /// Renders fenced blocks with a special language (e.g. fusion-ui); null falls back to code.
  final Widget? Function(String lang, String body, bool closed)? special;

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    for (final seg in splitFences(text)) {
      if (seg.lang == null) {
        _blocks(context, seg.body, parts);
        continue;
      }
      final custom = special?.call(seg.lang!, seg.body, seg.closed);
      if (custom != null) {
        parts.add(custom);
      } else if (seg.body.trim().isNotEmpty) {
        parts.add(CodeCard(code: seg.body, lang: seg.lang!));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Space between blocks only, so a one-line reply sits evenly in its bubble.
      for (var i = 0; i < parts.length; i++) Padding(padding: EdgeInsets.only(bottom: i == parts.length - 1 ? 0 : 12), child: parts[i]),
    ]);
  }

  void _blocks(BuildContext context, String src, List<Widget> out) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    // Replies read like an article: a touch larger, airy line height, softer than pure white.
    final body = t.bodyLarge?.copyWith(fontSize: 16.5, height: 1.62, letterSpacing: -0.15, color: cs.onSurface.withValues(alpha: .92));
    final lines = src.trim().split('\n');
    final para = <String>[];
    void flush() {
      if (para.isEmpty) return;
      out.add(SelectableText.rich(inline(context, para.join('\n'), body)));
      para.clear();
    }
    var i = 0;
    while (i < lines.length) {
      final l = lines[i];
      final h = RegExp(r'^(#{1,4})\s+(.*)').firstMatch(l);
      final bullet = RegExp(r'^\s*([-*•]|\d+[.)])\s+(.*)').firstMatch(l);
      if (l.trim().isEmpty) {
        flush();
      } else if (h != null) {
        flush();
        final style = h.group(1)!.length <= 1 ? t.headlineSmall : h.group(1)!.length == 2 ? t.titleLarge : t.titleMedium;
        out.add(Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText.rich(inline(context, h.group(2)!, style?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3)))));
      } else if (l.trimLeft().startsWith('|') && i + 1 < lines.length && RegExp(r'^\s*\|?\s*:?-{3,}').hasMatch(lines[i + 1])) {
        flush();
        final rows = <List<String>>[];
        rows.add(_cells(l));
        i += 2;
        while (i < lines.length && lines[i].trimLeft().startsWith('|')) { rows.add(_cells(lines[i])); i++; }
        out.add(MdTable(rows: rows, body: body));
        continue;
      } else if (RegExp(r'^\s*(-{3,}|\*{3,})\s*$').hasMatch(l)) {
        flush();
        out.add(Divider(color: cs.outlineVariant));
      } else if (l.startsWith('>')) {
        flush();
        final q = <String>[];
        while (i < lines.length && lines[i].startsWith('>')) { q.add(lines[i].replaceFirst(RegExp(r'^>\s?'), '')); i++; }
        out.add(Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(color: cs.secondaryContainer.withValues(alpha: .5), borderRadius: BorderRadius.circular(20)),
          child: SelectableText.rich(inline(context, q.join('\n'), body?.copyWith(color: cs.onSecondaryContainer))),
        ));
        continue;
      } else if (bullet != null) {
        flush();
        final num = RegExp(r'\d').hasMatch(bullet.group(1)!);
        out.add(Padding(
          padding: EdgeInsets.only(left: 4 + (l.length - l.trimLeft().length) * 6.0),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // The marker column grows with long numbers ("100.") instead of overflowing.
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 22),
              child: num
                  ? Padding(padding: const EdgeInsets.only(right: 6), child: Text(bullet.group(1)!, style: body?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)))
                  : Padding(padding: const EdgeInsets.only(top: 11, right: 16), child: Container(width: 6, height: 6, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle))),
            ),
            Expanded(child: SelectableText.rich(inline(context, bullet.group(2)!, body))),
          ]),
        ));
      } else {
        para.add(l);
      }
      i++;
    }
    flush();
  }
}

TextSpan inline(BuildContext context, String s, TextStyle? base) {
  final cs = Theme.of(context).colorScheme;
  final re = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`|(?<![\w*])\*(?!\s)(.+?)\*(?!\w)|\[([^\]]+)\]\(([^)]+)\)|==(?!\s)(.+?)==|<mark>(.+?)</mark>');
  final spans = <InlineSpan>[];
  var last = 0;
  for (final m in re.allMatches(s)) {
    if (m.start > last) spans.add(TextSpan(text: s.substring(last, m.start)));
    if (m.group(1) != null) {
      spans.add(TextSpan(text: m.group(1), style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurface)));
    } else if (m.group(2) != null) {
      spans.add(TextSpan(
        text: m.group(2),
        style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: (base?.fontSize ?? 16) * .85, letterSpacing: 0, color: cs.primary, backgroundColor: cs.surfaceContainerHighest),
      ));
    } else if (m.group(3) != null) {
      spans.add(TextSpan(text: m.group(3), style: const TextStyle(fontStyle: FontStyle.italic)));
    } else if (m.group(6) != null || m.group(7) != null) {
      // ==highlighted== (or <mark>): a marker-pen tint for what matters most.
      spans.add(TextSpan(text: m.group(6) ?? m.group(7), style: TextStyle(backgroundColor: cs.tertiaryContainer, color: cs.onTertiaryContainer, fontWeight: FontWeight.w500)));
    } else {
      final url = m.group(5)!.trim();
      final safe = RegExp(r'^(https?://|mailto:)', caseSensitive: false).hasMatch(url);
      spans.add(TextSpan(
        text: m.group(4),
        style: TextStyle(color: cs.primary, decoration: safe ? TextDecoration.underline : null, decorationColor: cs.primary),
        recognizer: safe ? (TapGestureRecognizer()..onTap = () => openLink(context, url)) : null,
        semanticsLabel: safe ? '${m.group(4)}, link' : null,
      ));
    }
    last = m.end;
  }
  if (last < s.length) spans.add(TextSpan(text: s.substring(last)));
  return TextSpan(style: base, children: spans);
}

/// Asks before leaving the app, showing where the link goes, then opens it.
Future<void> openLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return;
  final where = uri.scheme == 'mailto' ? uri.path : uri.host;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Open link?'),
      content: Text(url, maxLines: 6, overflow: TextOverflow.ellipsis),
      actions: [
        TextButton(onPressed: () { Clipboard.setData(ClipboardData(text: url)); Navigator.pop(ctx, false); }, child: const Text('Copy')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Open $where')),
      ],
    ),
  );
  if (go == true) await Native.raw('openUrl', [url]);
}

/// One piece of a reply: plain Markdown (lang == null) or a fenced block.
class Fence {
  const Fence(this.lang, this.body, this.closed);
  final String? lang;
  final String body;
  final bool closed;
}

/// Splits Markdown into text and fenced blocks, CommonMark-style: a fence opens with three or
/// more backticks (or tildes) at the start of a line and closes only with a line of the same
/// character at least as long. So ````writing can hold ``` code inside it. The body is kept
/// exactly, without the newline that belongs to the closing fence.
List<Fence> splitFences(String text) {
  final out = <Fence>[];
  final lines = text.split('\n');
  final open = RegExp(r'^ {0,3}(`{3,}|~{3,})[ \t]*([^`\s]*)[^`]*$');
  final buf = <String>[];
  var i = 0;
  while (i < lines.length) {
    final m = open.firstMatch(lines[i]);
    if (m == null) { buf.add(lines[i]); i++; continue; }
    if (buf.isNotEmpty) { out.add(Fence(null, buf.join('\n'), true)); buf.clear(); }
    final fence = m.group(1)!;
    final close = RegExp('^ {0,3}${RegExp.escape(fence[0])}{${fence.length},}[ \t]*\$');
    final body = <String>[];
    var closed = false;
    i++;
    while (i < lines.length) {
      if (close.hasMatch(lines[i])) { closed = true; i++; break; }
      body.add(lines[i]);
      i++;
    }
    out.add(Fence(m.group(2) ?? '', body.join('\n'), closed));
  }
  if (buf.isNotEmpty) out.add(Fence(null, buf.join('\n'), true));
  return [for (final f in out) ...(f.lang == null ? unfencedUi(f.body) : [f])];
}

/// A fusion-ui block whose fence was lost on the way (copied from the page as plain text it
/// reads "fusion-ui {"blocks": …}") is still a view: the label followed by a JSON object
/// becomes a fusion-ui fence, so the raw JSON is never shown. A label with an object that is
/// not finished yet (still streaming) becomes an open fence.
List<Fence> unfencedUi(String text) {
  final label = RegExp(r'(^|\n)[ \t]*(fusion-ui|fusion_ui)[ \t]*\n?[ \t]*(?=\{)');
  final out = <Fence>[];
  var rest = text;
  while (true) {
    final m = label.firstMatch(rest);
    if (m == null) break;
    final start = m.end;
    final end = _objectEnd(rest, start);
    final before = rest.substring(0, m.start + m.group(1)!.length);
    if (end == null) {
      if (before.trim().isNotEmpty) out.add(Fence(null, before, true));
      out.add(Fence('fusion-ui', rest.substring(start), false));
      return out;
    }
    final json = rest.substring(start, end);
    try {
      jsonDecode(json);
    } catch (_) {
      // Not JSON after all: leave it as text.
      out.add(Fence(null, rest.substring(0, end), true));
      rest = rest.substring(end);
      continue;
    }
    if (before.trim().isNotEmpty) out.add(Fence(null, before, true));
    out.add(Fence('fusion-ui', json, true));
    rest = rest.substring(end);
  }
  if (out.isEmpty) return [Fence(null, text, true)];
  if (rest.trim().isNotEmpty) out.add(Fence(null, rest, true));
  return out;
}

/// The index just after the JSON object starting at [i], or null when it is not closed.
int? _objectEnd(String t, int i) {
  var depth = 0, inStr = false, esc = false;
  for (var j = i; j < t.length; j++) {
    final ch = t[j];
    if (inStr) {
      if (esc) { esc = false; } else if (ch == '\\') { esc = true; } else if (ch == '"') { inStr = false; }
      continue;
    }
    if (ch == '"') { inStr = true; } else if (ch == '{') { depth++; } else if (ch == '}' && --depth == 0) { return j + 1; }
  }
  return null;
}

List<String> _cells(String line) {
  var t = line.trim();
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|') && !t.endsWith('\\|')) t = t.substring(0, t.length - 1);
  return t.split(RegExp(r'(?<!\\)\|')).map((c) => c.trim().replaceAll('\\|', '|')).toList();
}

/// A markdown table as a rounded card: a tinted header row, thin row lines, text that wraps.
class MdTable extends StatelessWidget {
  const MdTable({super.key, required this.rows, this.body});
  final List<List<String>> rows;
  final TextStyle? body;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    final style = (body ?? Theme.of(context).textTheme.bodyMedium)?.copyWith(fontSize: 14.5, height: 1.45);
    List<String> pad(List<String> r) => [...r, for (var k = r.length; k < n; k++) ''];
    // Each column gets at least 120 px; wider tables scroll sideways instead of squeezing.
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth.isFinite ? (n * 120.0 > box.maxWidth ? n * 120.0 : box.maxWidth) : n * 120.0;
      return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(18), border: Border.all(color: cs.outlineVariant.withValues(alpha: .5))),
      child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
      width: width,
      child: Table(
        defaultVerticalAlignment: TableCellVerticalAlignment.top,
        columnWidths: {for (var k = 0; k < n; k++) k: FlexColumnWidth(k == 0 ? 1 : 1.3)},
        border: TableBorder(horizontalInside: BorderSide(color: cs.outlineVariant.withValues(alpha: .45))),
        children: [
          for (final (ri, r) in rows.indexed)
            TableRow(
              decoration: ri == 0 ? BoxDecoration(color: cs.surfaceContainerHigh) : null,
              children: [
                for (final c in pad(r))
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: SelectableText.rich(inline(context, c, ri == 0 ? style?.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface) : style)),
                  ),
              ],
            ),
        ],
      ),
      ),
      ),
    );
    });
  }
}
