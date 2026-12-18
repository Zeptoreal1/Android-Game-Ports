import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';
import 'expressive.dart';
import 'live.dart';
import 'genui.dart';
import 'markdown.dart';
import 'sheets.dart';
import 'writing.dart';
import 'steps.dart';

export 'sheets.dart';
export 'steps.dart' show ImageThumb, DiffPage, ChangesCard, StepGroup, StepRow, ThinkingView;

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _files = <Map<String, dynamic>>[];
  bool _listening = false, _redirect = false;
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
    _input.addListener(() => setState(() {}));
    speech.addListener(() { if (_listening && speech.value.isNotEmpty) _input.text = speech.value; });
  }

  @override
  void dispose() {
    engine.removeListener(_onEngine);
    super.dispose();
  }

  void _onEngine() {
    final c = engine.current;
    final n = c == null ? 0 : c.items.length * 100000 + (c.items.isEmpty ? 0 : c.items.last.text.length) + c.thinking.length;
    if (n != _lastCount) {
      _lastCount = n;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients && _scroll.position.maxScrollExtent - _scroll.offset < 900) {
          _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
        }
      });
    }
  }

  void _send() {
    final t = _input.text.trim();
    if (t.isEmpty && _files.isEmpty) return;
    if (!engine.settings.signedIn) { engine.showPage(null); return; }
    final c = engine.current ?? engine.newChat();
    _input.clear();
    HapticFeedback.lightImpact();
    if (c.running) {
      engine.steerChat(c, t, interrupt: _redirect);
      setState(() => _redirect = false);
      return;
    }
    final files = List<Map<String, dynamic>>.from(_files);
    _files.clear();
    engine.sendMessage(c, t.isEmpty ? 'See the attached file(s).' : t, files: files);
  }

  Future<void> _mic() async {
    if (_listening) { setState(() => _listening = false); return; }
    setState(() => _listening = true);
    final text = await engine.listen();
    if (!mounted) return;
    setState(() => _listening = false);
    if (text != null && text.isNotEmpty) _input.text = text;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final c = engine.current;
        final cs = Theme.of(context).colorScheme;
        return Scaffold(
          backgroundColor: cs.surface,
          appBar: _appBar(context, c),
          body: Column(children: [
            if (c != null && engine.workersOf(c).isNotEmpty) _Helpers(chat: c),
            if (c != null && c.plan.isNotEmpty) PlanCard(chat: c),
            Expanded(
              child: c == null || c.items.isEmpty
                  ? _Empty(onPick: (s) { _input.text = s; })
                  : _Timeline(chat: c, scroll: _scroll),
            ),
            if (c != null && c.status == 'plan') _PlanBanner(chat: c, onRevise: () => FocusScope.of(context).requestFocus()),
            _Composer(
              chat: c, input: _input, files: _files, listening: _listening, redirect: _redirect,
              onSend: _send, onMic: _mic,
              onAttach: () async { final f = await engine.pickFiles(); setState(() => _files.addAll(f)); },
              onRemoveFile: (f) => setState(() => _files.remove(f)),
              onRedirect: () => setState(() => _redirect = !_redirect),
            ),
          ]),
        );
      },
    );
  }

  /// The chat's name, with its project and mode below; the glowing model chip and the menu.
  PreferredSizeWidget _appBar(BuildContext context, Chat? c) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final m = modelById(c?.model ?? 'current');
    return AppBar(
      titleSpacing: 20,
      toolbarHeight: 68,
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(c?.title ?? 'New chat', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.3)),
        if (c != null)
          Text(
            '${engine.projectOf(c).name} · ${modeLabels[c.mode] ?? c.mode}${c.parent != null ? ' · helper' : ''}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
      ]),
      actions: [
        if (c != null)
          _ModelChip(label: c.effort.isEmpty ? m.short : '${m.short} · ${c.effort}', icon: modelIcon(m.id), onTap: () => showModelSheet(context, c)),
        IconButton(
          tooltip: 'Menu',
          icon: const Icon(Icons.more_horiz_rounded),
          onPressed: () => c == null ? engine.newChat() : showChatMenu(context, c, onRename: () => renameDialog(context, c)),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

class _ModelChip extends StatelessWidget {
  const _ModelChip({required this.label, required this.icon, required this.onTap});
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return GlowEdge(child: Material(
      color: cs.surfaceContainerHigh,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () { HapticFeedback.selectionClick(); onTap(); },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16, color: cs.primary),
            const SizedBox(width: 6),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 120), child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelLarge)),
            Icon(Icons.unfold_more_rounded, size: 16, color: cs.onSurfaceVariant),
          ]),
        ),
      ),
    ));
  }
}

Future<void> renameDialog(BuildContext context, Chat c) async {
  final ctl = TextEditingController(text: c.title);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Rename chat'),
      content: TextField(controller: ctl, autofocus: true, decoration: const InputDecoration(border: OutlineInputBorder())),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Rename')),
      ],
    ),
  );
  if (ok == true) engine.renameChat(c, ctl.text);
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onPick});
  final ValueChanged<String> onPick;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final ideas = [
      (Icons.folder_copy_outlined, 'Tidy my Downloads folder and tell me what you moved'),
      (Icons.screenshot_monitor_rounded, 'Look at my screen and explain what this app is showing'),
      (Icons.code_rounded, 'Write a small script in this project and run its tests'),
      (Icons.account_tree_outlined, 'Research three options in parallel and compare them'),
    ];
    return ListView(padding: const EdgeInsets.fromLTRB(24, 32, 24, 24), children: [
      Center(
        child: EnterSpring(
          child: Container(
            width: 96, height: 96,
            decoration: ShapeDecoration(color: cs.primaryContainer, shape: MaterialShapeBorder(shape: MaterialShapes.cookie9Sided)),
            child: Icon(Icons.auto_awesome_rounded, size: 44, color: cs.onPrimaryContainer),
          ),
        ),
      ),
      const SizedBox(height: 24),
      Text('What should we do?', textAlign: TextAlign.center, style: t.headlineMedium),
      const SizedBox(height: 8),
      Text(engine.settings.signedIn ? 'ChatGPT with real tools on your phone.' : 'Sign in to ChatGPT to start.',
          textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
      const SizedBox(height: 28),
      if (!engine.settings.signedIn)
        Center(child: FilledButton.icon(onPressed: () => engine.showPage(null), icon: const Icon(Icons.login_rounded), label: const Text('Sign in to ChatGPT'))),
      for (final (i, s) in ideas)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: cs.surfaceContainerLow,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            child: InkWell(
              customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              onTap: () => onPick(s),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(children: [
                  Icon(i, color: cs.primary),
                  const SizedBox(width: 14),
                  Expanded(child: Text(s, style: t.bodyLarge)),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// The conversation: user bubbles, full-width replies, and each run of tool calls as one
/// step group (like a coding agent's activity log), then the changes made in the turn.
class _Timeline extends StatelessWidget {
  const _Timeline({required this.chat, required this.scroll});
  final Chat chat;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final blocks = <Widget>[];
    final items = chat.items;
    var i = 0;
    while (i < items.length) {
      final it = items[i];
      if (it.kind == 'tool') {
        final run = <Item>[];
        while (i < items.length && items[i].kind == 'tool') { run.add(items[i]); i++; }
        // One step needs no summary header: show the step itself.
        blocks.add(run.length == 1
            ? Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: StepRow(chat: chat, item: run.first))
            : StepGroup(key: ValueKey('g${run.first.at.microsecondsSinceEpoch}'), chat: chat, items: run, live: chat.running && i == items.length));
        continue;
      }
      blocks.add(switch (it.kind) {
        'user' => _UserBubble(item: it),
        'steer' => _UserBubble(item: it, steer: true),
        'assistant' => _Reply(chat: chat, item: it),
        'changes' => ChangesCard(chat: chat, item: it),
        _ => _Note(item: it),
      });
      i++;
    }
    final last = items.lastOrNull;
    final thinking = chat.status == 'running' && (last == null || last.kind != 'assistant' || (last.streaming && Engine.stripTools(last.text).isEmpty));
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        for (final (n, b) in blocks.indexed) FadeIn(key: ValueKey('b$n'), child: b),
        if (thinking) ThinkingView(chat: chat),
        if (chat.status == 'paused') const _Note.paused(),
      ],
    );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.item, this.steer = false});
  final Item item;
  final bool steer;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(left: 48, top: 8, bottom: 8),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        decoration: BoxDecoration(
          color: steer ? cs.secondaryContainer : cs.primaryContainer,
          borderRadius: const BorderRadius.only(topLeft: Radius.circular(26), topRight: Radius.circular(26), bottomLeft: Radius.circular(26), bottomRight: Radius.circular(8)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (steer)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.alt_route_rounded, size: 16, color: cs.onSecondaryContainer),
                const SizedBox(width: 6),
                Text(item.status == 'sent' ? 'Steering · delivered' : item.status == 'redirect' ? 'Steering · redirecting now' : 'Steering · at the next step',
                    style: t.labelMedium?.copyWith(color: cs.onSecondaryContainer)),
              ]),
            ),
          if (item.image != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: ImageThumb(data: item.image!, width: 160)),
          SelectableText(item.text, style: t.bodyLarge?.copyWith(color: steer ? cs.onSecondaryContainer : cs.onPrimaryContainer, height: 1.45)),
          if (item.meta != null) Text(item.meta!, style: t.labelSmall?.copyWith(color: cs.onPrimaryContainer.withValues(alpha: .7))),
        ]),
      ),
    );
  }
}

/// A reply, full width like a document. ```fusion-ui blocks render as real app UI, ```writing
/// blocks as editable document cards.
class _Reply extends StatelessWidget {
  const _Reply({required this.chat, required this.item});
  final Chat chat;
  final Item item;
  @override
  Widget build(BuildContext context) {
    final text = Engine.stripTools(item.text);
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: RichReply(
        text: text,
        special: (lang, body, closed) => switch (lang) {
          'fusion-ui' => GenUi(source: body, chat: chat, closed: closed || !item.streaming),
          'writing' => WritingCard(chat: chat, item: item, source: body, closed: closed || !item.streaming),
          _ => null,
        },
      ),
    );
  }
}

/// Small centred status lines: continuing, finished, errors, paused.
class _Note extends StatelessWidget {
  const _Note({required this.item}) : paused = false;
  const _Note.paused() : item = null, paused = true;
  final Item? item;
  final bool paused;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final err = item?.error ?? false;
    final kind = item?.status;
    final icon = paused
        ? Icons.pause_rounded
        : err ? Icons.error_outline_rounded : kind == 'continue' ? Icons.all_inclusive_rounded : kind == 'finished' ? Icons.check_circle_outline_rounded : kind == 'plan' ? Icons.map_outlined : Icons.info_outline_rounded;
    final fg = err ? cs.error : kind == 'finished' ? cs.primary : cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        Expanded(child: Divider(color: cs.outlineVariant.withValues(alpha: .6), height: 1)),
        const SizedBox(width: 10),
        Icon(icon, size: 15, color: fg),
        const SizedBox(width: 6),
        Flexible(
          flex: 6,
          child: Text(paused ? 'Paused at a step boundary' : item!.text, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis,
              style: t.labelMedium?.copyWith(color: fg)),
        ),
        const SizedBox(width: 10),
        Expanded(child: Divider(color: cs.outlineVariant.withValues(alpha: .6), height: 1)),
      ]),
    );
  }
}

class PlanCard extends StatefulWidget {
  const PlanCard({super.key, required this.chat});
  final Chat chat;
  @override
  State<PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends State<PlanCard> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final plan = widget.chat.plan;
    final done = plan.where((s) => s.status == 'completed').length;
    final now = plan.where((s) => s.status == 'in_progress').firstOrNull;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() => _open = !_open),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.checklist_rounded, size: 20, color: cs.onSecondaryContainer),
              const SizedBox(width: 10),
              Expanded(child: Text(now?.text ?? (done == plan.length ? 'Plan complete' : 'Plan'), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: t.titleSmall?.copyWith(color: cs.onSecondaryContainer))),
              Text('$done/${plan.length}', style: t.labelLarge?.copyWith(color: cs.onSecondaryContainer)),
              Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: cs.onSecondaryContainer),
            ]),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: plan.isEmpty ? 0 : done / plan.length),
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 6, color: cs.primary, backgroundColor: cs.surface.withValues(alpha: .5)),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
              child: !_open
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Column(children: [
                        for (final s in plan)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(children: [
                              Icon(
                                s.status == 'completed' ? Icons.check_circle_rounded : s.status == 'in_progress' ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                                size: 18, color: s.status == 'pending' ? cs.onSecondaryContainer.withValues(alpha: .5) : cs.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(child: Text(s.text, style: t.bodyMedium?.copyWith(
                                color: cs.onSecondaryContainer,
                                decoration: s.status == 'completed' ? TextDecoration.lineThrough : null,
                                decorationColor: cs.onSecondaryContainer.withValues(alpha: .5),
                              ))),
                            ]),
                          ),
                      ]),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _PlanBanner extends StatelessWidget {
  const _PlanBanner({required this.chat, required this.onRevise});
  final Chat chat;
  final VoidCallback onRevise;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(24)),
      child: Row(children: [
        Icon(Icons.map_outlined, color: cs.onPrimaryContainer),
        const SizedBox(width: 10),
        Expanded(child: Text('Approve the plan to start', style: TextStyle(color: cs.onPrimaryContainer))),
        TextButton(onPressed: onRevise, child: const Text('Revise')),
        FilledButton(onPressed: () => engine.approvePlan(chat), child: const Text('Approve')),
      ]),
    );
  }
}

class _Helpers extends StatelessWidget {
  const _Helpers({required this.chat});
  final Chat chat;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ws = engine.workersOf(chat);
    return SizedBox(
      height: 48,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
        for (final w in ws)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              avatar: w.running
                  ? SizedBox(width: 18, height: 18, child: LoadingIndicator(color: cs.primary))
                  : Icon(w.finished != null ? Icons.check_circle_rounded : w.status == 'error' ? Icons.error_outline_rounded : Icons.smart_toy_outlined, size: 18),
              label: Text(w.workerName ?? w.title),
              shape: const StadiumBorder(),
              onPressed: () => engine.open(w),
            ),
          ),
      ]),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.chat, required this.input, required this.files, required this.listening, required this.redirect,
    required this.onSend, required this.onMic, required this.onAttach, required this.onRemoveFile, required this.onRedirect,
  });
  final Chat? chat;
  final TextEditingController input;
  final List<Map<String, dynamic>> files;
  final bool listening, redirect;
  final VoidCallback onSend, onMic, onAttach, onRedirect;
  final ValueChanged<Map<String, dynamic>> onRemoveFile;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = chat;
    final running = c?.running ?? false;
    // The shell's Scaffold strips the keyboard inset from MediaQuery, so ask the view itself.
    final keyboard = View.of(context).viewInsets.bottom > 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 4, 12, keyboard ? 8 : 88),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (c != null && c.mode == 'live') LiveBar(chat: c),
        if (running && c != null) RunControls(chat: c, redirect: redirect, onRedirect: onRedirect),
        if (files.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final f in files)
                Padding(
                  padding: const EdgeInsets.only(right: 6, bottom: 6),
                  child: InputChip(label: Text('${f['name']}'), avatar: const Icon(Icons.attach_file_rounded, size: 18), onDeleted: () => onRemoveFile(f)),
                ),
            ]),
          ),
        Container(
          decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(30)),
          padding: const EdgeInsets.all(5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            // Every control is 56 tall, so icons, text and the send button share one centre line.
            _Slot(IconButton(tooltip: 'Mode', onPressed: c == null ? null : () => showModeSheet(context, c), icon: Icon(modeIcons[c?.mode ?? 'normal'], color: cs.primary))),
            if (!running) _Slot(IconButton(tooltip: 'Attach files', onPressed: onAttach, icon: const Icon(Icons.add_circle_outline_rounded))),
            Expanded(
              child: TextField(
                controller: input,
                minLines: 1,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: listening ? 'Listening…' : running ? (redirect ? 'Redirect now…' : 'Steer it…') : 'Message ChatGPT',
                  hintMaxLines: 1,
                  border: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
                ),
              ),
            ),
            _Slot(IconButton(
              tooltip: 'Voice',
              onPressed: onMic,
              style: listening ? IconButton.styleFrom(backgroundColor: cs.secondaryContainer, foregroundColor: cs.onSecondaryContainer) : null,
              icon: Icon(listening ? Icons.graphic_eq_rounded : Icons.mic_none_rounded),
            )),
            MorphSendButton(
              running: running && input.text.trim().isEmpty,
              enabled: input.text.trim().isNotEmpty || files.isNotEmpty || running,
              onSend: onSend,
              onStop: () { if (c != null) engine.stop(c); },
            ),
          ]),
        ),
      ]),
    );
  }
}

/// A 56-tall box that centres a composer control on the send button's line.
class _Slot extends StatelessWidget {
  const _Slot(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 56,
        child: Center(child: IconButtonTheme(data: IconButtonThemeData(style: IconButton.styleFrom(visualDensity: VisualDensity.compact)), child: child)),
      );
}

/// While a task runs: a round pause / resume button, redirect and stop, and how far along it is
/// (time left in a timed run, or continuations used).
class RunControls extends StatelessWidget {
  const RunControls({super.key, required this.chat, required this.redirect, required this.onRedirect});
  final Chat chat;
  final bool redirect;
  final VoidCallback onRedirect;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final paused = chat.status == 'paused';
    String? status;
    if (chat.timed && chat.workUntil != null) {
      final left = chat.workUntil!.difference(DateTime.now()).inMinutes;
      status = left <= 0 ? 'Finishing' : '${left >= 60 ? '${left ~/ 60}h ${left % 60}m' : '${left}m'} left';
    } else if (chat.mode != 'normal' && chat.mode != 'live') {
      status = '${chat.continuations}/${engine.settings.alwaysBudget}';
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        // Round pause: morphs to a play button when paused.
        Material(
          color: paused ? cs.primary : cs.secondaryContainer,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () { HapticFeedback.mediumImpact(); paused ? engine.resume(chat) : engine.pause(chat); },
            child: SizedBox(
              width: 48, height: 48,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
                child: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, key: ValueKey(paused),
                    color: paused ? cs.onPrimary : cs.onSecondaryContainer),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _Pill(
          icon: Icons.alt_route_rounded,
          label: redirect ? 'Redirecting' : 'Redirect',
          selected: redirect,
          onTap: onRedirect,
        ),
        const SizedBox(width: 8),
        _Pill(icon: Icons.stop_rounded, label: 'Stop', onTap: () { HapticFeedback.mediumImpact(); engine.stop(chat); }),
        const Spacer(),
        if (status != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(chat.timed ? Icons.timer_outlined : modeIcons[chat.mode], size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Text(status, style: t.labelLarge),
            ]),
          ),
      ]),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.onTap, this.selected = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      decoration: ShapeDecoration(color: selected ? cs.primary : cs.surfaceContainerHigh, shape: const StadiumBorder()),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 18, color: selected ? cs.onPrimary : cs.onSurface),
              const SizedBox(width: 6),
              Text(label, style: t.labelLarge?.copyWith(color: selected ? cs.onPrimary : cs.onSurface)),
            ]),
          ),
        ),
      ),
    );
  }
}

// Kept for callers that blur behind floating chrome.
final frostedBlur = ImageFilter.blur(sigmaX: 14, sigmaY: 14);
