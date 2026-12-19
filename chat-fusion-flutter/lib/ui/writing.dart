import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../engine/native.dart';
import '../main.dart';
import 'markdown.dart';
import 'shell.dart';

/// A ```writing block's title: its first "# " line, else "Writing".
(String, String) splitWriting(String src) {
  final s = src.trimLeft();
  final m = RegExp(r'^#{1,3}\s+(.+)\n?').firstMatch(s);
  return m == null ? ('Writing', s) : (m.group(1)!.trim(), s.substring(m.end).trimLeft());
}

/// The full document: its heading, then the body exactly as written.
String joinWriting(String title, String body) => '# $title\n\n$body${body.endsWith('\n') ? '' : '\n'}';

/// The document a finished writing block belongs to, registering the block on first sight.
/// [ref] identifies the block ("<reply time>:<index>"). A block joins, in order: the document it
/// was already linked to; the document an "Ask ChatGPT" request targeted, if the title matches;
/// the newest document with the same title that has no block from this same reply (a
/// revision); otherwise a new document. Each block adds one agent version, once.
WritingDoc writingDoc(Chat chat, String ref, String title, String agentText, DateTime at) {
  var doc = chat.writings[chat.writingRefs[ref]];
  if (doc == null) {
    final reply = ref.split(':').first;
    final target = chat.writings[chat.writingTarget];
    if (target != null && target.title == title) {
      doc = target;
      chat.writingTarget = null;
    } else {
      final same = chat.writings.values.where((d) => d.title == title && !d.versions.any((v) => v.src?.split(':').first == reply)).toList()
        ..sort((a, b) => (a.versions.lastOrNull?.at ?? DateTime(0)).compareTo(b.versions.lastOrNull?.at ?? DateTime(0)));
      doc = same.lastOrNull;
    }
    if (doc == null) {
      var n = chat.writings.length;
      while (chat.writings.containsKey('w$n')) { n++; }
      doc = chat.writings['w$n'] = WritingDoc('w$n', title);
    }
    chat.writingRefs[ref] = doc.id;
  }
  if (!doc.versions.any((v) => v.src == ref)) {
    // A version saved before 4.5 has no source: adopt it instead of adding a copy.
    final legacy = doc.versions.where((v) => v.by == 'agent' && v.src == null && v.text == agentText).firstOrNull;
    if (legacy != null) {
      legacy.src = ref;
    } else {
      doc.versions.add(WritingVersion(agentText, 'agent', at, src: ref));
      doc.versions.sort((a, b) => a.at.compareTo(b.at));
    }
  }
  return doc;
}

void shareText(String text, String subject) => Native.raw('shareText', [text, subject]);

/// A round 48 button with a soft outline, like the editor's top bar.
class RoundAction extends StatelessWidget {
  const RoundAction({super.key, required this.icon, required this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      shape: CircleBorder(side: BorderSide(color: cs.outlineVariant.withValues(alpha: .6))),
      child: IconButton(tooltip: tooltip, onPressed: onTap, icon: Icon(icon), padding: const EdgeInsets.all(12)),
    );
  }
}

/// A group of icon buttons in one outlined pill.
class ActionPill extends StatelessWidget {
  const ActionPill({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      shape: StadiumBorder(side: BorderSide(color: cs.outlineVariant.withValues(alpha: .6))),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Row(mainAxisSize: MainAxisSize.min, children: children)),
    );
  }
}

/// The writing card in a reply: label, copy and share, the title and the start of the text.
/// Tap it to open the editor.
class WritingCard extends StatelessWidget {
  const WritingCard({super.key, required this.chat, required this.item, required this.source, required this.closed, this.index = 0});
  final Chat chat;
  final Item item;
  final String source;
  final bool closed;
  /// Which writing block of the reply this is (0 for the first).
  final int index;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final (title, agentBody) = splitWriting(source);
    // While the reply streams, show what arrives; the version is saved once the block is complete.
    final doc = closed ? writingDoc(chat, '${item.at.microsecondsSinceEpoch}:$index', title, agentBody, item.at) : null;
    final latest = doc?.versions.lastOrNull;
    final body = latest?.text ?? agentBody;
    final edited = latest?.by == 'you';
    return Material(
      color: cs.surfaceContainerLowest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28), side: BorderSide(color: cs.outlineVariant.withValues(alpha: .7))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: doc == null ? null : () => openWriting(context, chat, doc.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 8, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.article_outlined, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              Text(edited ? 'Writing · edited' : 'Writing', style: t.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
              const Spacer(),
              IconButton(
                tooltip: 'Copy',
                icon: const Icon(Icons.copy_rounded, size: 20),
                onPressed: () { Clipboard.setData(ClipboardData(text: joinWriting(title, body))); HapticFeedback.lightImpact(); engine.toast('Copied with its title'); },
              ),
              IconButton(tooltip: 'Share', icon: const Icon(Icons.share_outlined, size: 20), onPressed: () => shareText(joinWriting(title, body), title)),
            ]),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(title, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.4)),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ShaderMask(
                shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white, Colors.white, Colors.transparent], stops: [0, .6, 1]).createShader(r),
                blendMode: BlendMode.dstIn,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 170),
                  child: ClipRect(child: OverflowBox(alignment: Alignment.topLeft, maxHeight: double.infinity, child: IgnorePointer(child: RichReply(text: body)))),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(closed ? 'Tap to open and edit' : 'Writing…', style: t.labelMedium?.copyWith(color: cs.primary)),
            ),
          ]),
        ),
      ),
    );
  }
}

void openWriting(BuildContext context, Chat chat, String docId) {
  final doc = chat.writings[docId];
  if (doc == null) return;
  HapticFeedback.selectionClick();
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => WritingEditor(chat: chat, doc: doc)));
}

/// Full-screen editor for a writing block: shows it formatted, tap the text to edit the Markdown.
/// Undo, redo, copy, share and version history at the top; "Ask ChatGPT" at the bottom
/// sends the current text with your request, and ChatGPT's revision becomes a new version.
class WritingEditor extends StatefulWidget {
  const WritingEditor({super.key, required this.chat, required this.doc});
  final Chat chat;
  final WritingDoc doc;
  @override
  State<WritingEditor> createState() => _WritingEditorState();
}

class _WritingEditorState extends State<WritingEditor> {
  List<WritingVersion> get _versions => widget.doc.versions;
  String get _title => widget.doc.title;
  late final _text = TextEditingController(text: _versions.lastOrNull?.text ?? '');
  final _undo = UndoHistoryController();
  final _ask = TextEditingController();
  final _focus = FocusNode();
  bool _editing = false;
  Timer? _save;
  int _viewing = -1; // a past version opened from the history, read-only
  /// The version the editor's text started from, whether the person typed since the last
  /// save, and the version this editing session saves into (edits coalesce only into it).
  late WritingVersion? _base = _versions.lastOrNull;
  bool _dirty = false, _setting = false;
  WritingVersion? _mine;

  @override
  void initState() {
    super.initState();
    _text.addListener(_changed);
  }

  @override
  void dispose() {
    _save?.cancel();
    _flush();
    _text.dispose();
    _undo.dispose();
    _ask.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    if (_setting) return;
    _dirty = true;
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 700), _flush);
  }

  /// Saves the person's edits. Nothing is saved unless they typed, so an untouched editor never
  /// writes stale text over a newer revision. A run of edits within two minutes stays one version,
  /// but only within this session and only while it is still the newest version.
  void _flush() {
    _save?.cancel();
    if (!_dirty) return;
    _dirty = false;
    final s = _text.text;
    if (_versions.lastOrNull?.text == s) return;
    final last = _versions.lastOrNull;
    if (last != null && identical(last, _mine) && DateTime.now().difference(last.at).inMinutes < 2) {
      last.text = s;
      last.at = DateTime.now();
    } else {
      _mine = WritingVersion(s, 'you', DateTime.now());
      _versions.add(_mine!);
    }
    _base = _versions.last;
    engine.touch();
  }

  /// Restoring adds its own version, which later edits never change.
  void _restore() {
    final from = _versions[_viewing];
    _save?.cancel();
    _dirty = false;
    _versions.add(WritingVersion(from.text, 'you', DateTime.now(), restoredFrom: from.at));
    _mine = null;
    _base = _versions.last;
    _setting = true;
    _text.text = from.text;
    _setting = false;
    _viewing = -1;
    engine.touch();
  }

  /// A newer version (a ChatGPT revision) arrived while the editor was open and untouched.
  void _syncLatest() {
    final last = _versions.lastOrNull;
    if (last == null || identical(last, _base) || _dirty || _editing) return;
    _base = last;
    _setting = true;
    _text.text = last.text;
    _setting = false;
  }

  String get _shown => _viewing >= 0 ? _versions[_viewing].text : _text.text;

  void _history() {
    _flush();
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme, t = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Version history', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Flexible(
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
                for (var i = _versions.length - 1; i >= 0; i--)
                  Builder(builder: (_) {
                    final v = _versions[i];
                    final current = _viewing == -1 ? i == _versions.length - 1 : i == _viewing;
                    return Material(
                      color: current ? cs.surfaceContainerHighest : Colors.transparent,
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () { Navigator.pop(ctx); setState(() => _viewing = i == _versions.length - 1 ? -1 : i); },
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Column(children: [
                              Container(
                                width: 14, height: 14, margin: const EdgeInsets.only(top: 4),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: current ? cs.onSurface : Colors.transparent,
                                  border: Border.all(color: current ? cs.onSurface : cs.outline, width: 1.5),
                                ),
                              ),
                            ]),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Text(_when(v.at), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                                  const SizedBox(width: 10),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: v.by == 'agent' ? cs.tertiaryContainer : cs.primaryContainer,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(v.by == 'agent' ? 'ChatGPT' : 'You',
                                        style: t.labelMedium?.copyWith(color: v.by == 'agent' ? cs.onTertiaryContainer : cs.onPrimaryContainer)),
                                  ),
                                ]),
                                const SizedBox(height: 2),
                                Text(v.by == 'agent' ? 'Written by ChatGPT' : v.restoredFrom != null ? 'Restored from ${_when(v.restoredFrom!)}' : 'Your edit',
                                    style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                              ]),
                            ),
                          ]),
                        ),
                      ),
                    );
                  }),
              ]),
            ),
          ]),
        );
      },
    );
  }

  static String _when(DateTime d) {
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${d.day} ${mo[d.month - 1]}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'am' : 'pm'}';
  }

  void _askChatGPT() {
    final what = _ask.text.trim();
    if (what.isEmpty) return;
    _flush();
    final c = widget.chat;
    // Revise the version on screen: an older one from the history, or the latest.
    final old = _viewing >= 0 ? _versions[_viewing] : null;
    final text = old?.text ?? _text.text;
    c.writingTarget = widget.doc.id;
    engine.currentId = c.id;
    engine.sendMessage(c,
        'Revise the writing block "$_title": $what\n\n${old != null ? 'Start from this earlier version (${_when(old.at)}), not the latest:' : 'This is its current text (it may include my edits):'}\n\n````writing\n${joinWriting(_title, text)}````\n\nReply with the full revised text in a ```writing block that starts with "# $_title".');
    Navigator.of(context).popUntil((r) => r.isFirst);
    tab.value = 0;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: engine, builder: (context, _) { _syncLatest(); return _build(context); });

  Widget _build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final old = _viewing >= 0;
    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(children: [
              RoundAction(icon: Icons.close_fullscreen_rounded, tooltip: 'Close', onTap: () => Navigator.pop(context)),
              const Spacer(),
              ActionPill(children: [
                if (!old) ...[
                  ValueListenableBuilder(
                    valueListenable: _undo,
                    builder: (_, v, _) => IconButton(tooltip: 'Undo', onPressed: v.canUndo ? _undo.undo : null, icon: const Icon(Icons.undo_rounded)),
                  ),
                  ValueListenableBuilder(
                    valueListenable: _undo,
                    builder: (_, v, _) => IconButton(tooltip: 'Redo', onPressed: v.canRedo ? _undo.redo : null, icon: const Icon(Icons.redo_rounded)),
                  ),
                ],
                IconButton(tooltip: 'Version history', onPressed: _history, icon: const Icon(Icons.history_rounded)),
                IconButton(
                  tooltip: 'Copy',
                  onPressed: () { Clipboard.setData(ClipboardData(text: joinWriting(_title, _shown))); HapticFeedback.lightImpact(); engine.toast('Copied with its title'); },
                  icon: const Icon(Icons.copy_rounded),
                ),
                IconButton(tooltip: 'Share', onPressed: () => shareText(joinWriting(_title, _shown), _title), icon: const Icon(Icons.share_outlined)),
              ]),
            ]),
          ),
          if (old)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Material(
                color: cs.secondaryContainer,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                  child: Row(children: [
                    Expanded(child: Text('Viewing ${_when(_versions[_viewing].at)}', style: t.labelLarge?.copyWith(color: cs.onSecondaryContainer))),
                    TextButton(onPressed: () => setState(() => _viewing = -1), child: const Text('Back to latest')),
                    FilledButton(
                      onPressed: () => setState(_restore),
                      child: const Text('Restore'),
                    ),
                  ]),
                ),
              ),
            ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: old || _editing ? null : () { setState(() => _editing = true); _focus.requestFocus(); },
              child: ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
                Text(_title, style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.6)),
                const SizedBox(height: 14),
                if (_editing && !old)
                  TextField(
                    controller: _text,
                    undoController: _undo,
                    focusNode: _focus,
                    maxLines: null,
                    style: t.bodyLarge?.copyWith(fontSize: 16.5, height: 1.6),
                    decoration: const InputDecoration(border: InputBorder.none, isCollapsed: true),
                  )
                else
                  RichReply(text: _shown),
                if (!_editing && !old)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('Tap the text to edit. Changes save on their own.', style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ),
              ]),
            ),
          ),
          if (_editing && !old)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: () { _flush(); _focus.unfocus(); setState(() => _editing = false); },
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Done'),
                ),
              ),
            ),
          AskBar(controller: _ask, onSend: _askChatGPT, hint: 'Ask ChatGPT to change it'),
        ]),
      ),
    );
  }
}

/// The rounded "Ask ChatGPT" field at the bottom of the editors.
class AskBar extends StatelessWidget {
  const AskBar({super.key, required this.controller, required this.onSend, this.hint = 'Ask ChatGPT'});
  final TextEditingController controller;
  final VoidCallback onSend;
  final String hint;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Material(
        color: cs.surfaceContainerLow,
        shape: StadiumBorder(side: BorderSide(color: cs.outlineVariant.withValues(alpha: .6))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 6, 4),
          child: Row(children: [
            Icon(Icons.auto_awesome_rounded, size: 20, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => onSend(),
                decoration: InputDecoration(hintText: hint, border: InputBorder.none, isCollapsed: true, contentPadding: const EdgeInsets.symmetric(vertical: 14)),
              ),
            ),
            ListenableBuilder(
              listenable: controller,
              builder: (_, _) => AnimatedOpacity(
                opacity: controller.text.trim().isEmpty ? .35 : 1,
                duration: const Duration(milliseconds: 160),
                child: IconButton.filled(onPressed: controller.text.trim().isEmpty ? null : onSend, icon: const Icon(Icons.arrow_upward_rounded)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
