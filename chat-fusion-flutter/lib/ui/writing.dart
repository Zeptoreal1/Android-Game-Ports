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

String joinWriting(String title, String body) => '# $title\n\n${body.trim()}\n';

/// Every version of the writing block called [title] in [chat]. ChatGPT's versions are added
/// when its reply is complete; the user's edits are saved as they type.
List<WritingVersion> writingVersions(Chat chat, String title, String agentText, DateTime at, {bool complete = true}) {
  final list = chat.writings.putIfAbsent(title, () => []);
  if (complete && !list.any((v) => v.by == 'agent' && v.text == agentText)) {
    list.add(WritingVersion(agentText, 'agent', at));
    list.sort((a, b) => a.at.compareTo(b.at));
  }
  return list;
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
  const WritingCard({super.key, required this.chat, required this.item, required this.source, required this.closed});
  final Chat chat;
  final Item item;
  final String source;
  final bool closed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final (title, agentBody) = splitWriting(source);
    final versions = writingVersions(chat, title, agentBody, item.at, complete: closed);
    final latest = versions.isEmpty ? null : versions.last;
    final body = latest?.text ?? agentBody;
    final edited = latest?.by == 'you';
    return Material(
      color: cs.surfaceContainerLowest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28), side: BorderSide(color: cs.outlineVariant.withValues(alpha: .7))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: !closed ? null : () => openWriting(context, chat, title, fallback: body),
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
                onPressed: () { Clipboard.setData(ClipboardData(text: body)); HapticFeedback.lightImpact(); engine.toast('Copied'); },
              ),
              IconButton(tooltip: 'Share', icon: const Icon(Icons.share_outlined, size: 20), onPressed: () => shareText(body, title)),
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

void openWriting(BuildContext context, Chat chat, String title, {String fallback = ''}) {
  HapticFeedback.selectionClick();
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => WritingEditor(chat: chat, title: title, fallback: fallback)));
}

/// Full-screen editor for a writing block: shows it formatted, tap the text to edit the Markdown.
/// Undo, redo, copy, share and version history at the top; "Ask ChatGPT" at the bottom
/// sends the current text with your request, and ChatGPT's revision becomes a new version.
class WritingEditor extends StatefulWidget {
  const WritingEditor({super.key, required this.chat, required this.title, this.fallback = ''});
  final Chat chat;
  final String title;
  final String fallback;
  @override
  State<WritingEditor> createState() => _WritingEditorState();
}

class _WritingEditorState extends State<WritingEditor> {
  late final List<WritingVersion> _versions = widget.chat.writings.putIfAbsent(widget.title, () => []);
  late final _text = TextEditingController(text: _versions.isEmpty ? widget.fallback : _versions.last.text);
  final _undo = UndoHistoryController();
  final _ask = TextEditingController();
  final _focus = FocusNode();
  bool _editing = false;
  Timer? _save;
  int _viewing = -1; // a past version opened from the history, read-only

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
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 700), _flush);
  }

  /// Auto-save: a run of edits within two minutes stays one version.
  void _flush() {
    final s = _text.text;
    if (_versions.isNotEmpty && _versions.last.text == s) return;
    final last = _versions.isEmpty ? null : _versions.last;
    if (last != null && last.by == 'you' && DateTime.now().difference(last.at).inMinutes < 2) {
      last.text = s;
      last.at = DateTime.now();
    } else {
      _versions.add(WritingVersion(s, 'you', DateTime.now()));
    }
    engine.touch();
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
                                Text(v.by == 'agent' ? 'Written by ChatGPT' : 'Your edit', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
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
    engine.currentId = c.id;
    engine.sendMessage(c,
        'Revise the writing block "${widget.title}": $what\n\nThis is its current text (it may include my edits):\n\n```writing\n${joinWriting(widget.title, _text.text)}```\n\nReply with the full revised text in a ```writing block that starts with "# ${widget.title}".');
    Navigator.of(context).popUntil((r) => r.isFirst);
    tab.value = 0;
  }

  @override
  Widget build(BuildContext context) {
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
                  onPressed: () { Clipboard.setData(ClipboardData(text: _shown)); HapticFeedback.lightImpact(); engine.toast('Copied'); },
                  icon: const Icon(Icons.copy_rounded),
                ),
                IconButton(tooltip: 'Share', onPressed: () => shareText(_shown, widget.title), icon: const Icon(Icons.share_outlined)),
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
                      onPressed: () => setState(() { _text.text = _versions[_viewing].text; _viewing = -1; _flush(); }),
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
                Text(widget.title, style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.6)),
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
