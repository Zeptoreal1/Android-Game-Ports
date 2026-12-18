import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';
import 'expressive.dart';
import 'markdown.dart';
import 'shell.dart';

const toolIcons = <String, IconData>{
  'read': Icons.description_outlined, 'find': Icons.search_rounded, 'write': Icons.edit_note_rounded, 'edit': Icons.edit_rounded,
  'exec': Icons.terminal_rounded, 'ask_user_to_run': Icons.front_hand_outlined, 'update_plan': Icons.checklist_rounded,
  'session_finish': Icons.flag_rounded, 'agents': Icons.groups_2_outlined, 'phone_observe': Icons.screenshot_monitor_rounded,
  'phone_tap': Icons.touch_app_outlined, 'phone_long_press': Icons.touch_app_rounded, 'phone_swipe': Icons.swipe_rounded,
  'phone_type': Icons.keyboard_alt_outlined, 'phone_key': Icons.smartphone_rounded, 'phone_open_app': Icons.apps_rounded,
  'phone_wait': Icons.hourglass_bottom_rounded, 'phone_files': Icons.folder_open_rounded, 'shizuku_exec': Icons.admin_panel_settings_outlined,
  'phone_find': Icons.manage_search_rounded, 'phone_state': Icons.battery_std_rounded, 'phone_sequence': Icons.playlist_play_rounded,
  'theme_set': Icons.palette_outlined,
};

String toolLabel(Item it) {
  final a = it.args ?? {};
  String clip(Object? s, [int n = 48]) { final t = '${s ?? ''}'; return t.length > n ? '${t.substring(0, n)}…' : t; }
  final t = it.tool ?? '';
  return switch (t) {
    'read' => 'Read ${clip(a['path'])}',
    'find' => 'Search files${a['name'] != null ? ' ${a['name']}' : ''}${a['text'] != null ? ' for “${clip(a['text'], 24)}”' : ''}',
    'write' => 'Write ${clip(a['path'])}',
    'edit' => 'Edit ${clip(a['path'])}',
    'exec' => clip(a['command'], 60),
    'ask_user_to_run' => 'Step for you',
    'update_plan' => 'Update the plan',
    'session_finish' => 'Finish the task',
    'agents' => a['action'] == 'spawn' ? 'Start helper ${a['name'] ?? ''}' : a['action'] == 'wait' ? 'Wait for helpers' : 'Helpers: ${a['action']}',
    'phone_files' => '${a['action'] ?? 'list'} ${clip(a['path'])}',
    'shizuku_exec' => 'Shizuku: ${clip(a['command'], 50)}',
    'theme_set' => 'Restyle the app ${a['accent'] ?? ''}',
    _ when t.startsWith('phone_') => engine.describePhone({...a, 'tool': t}),
    _ when t.startsWith('tool_') => '${t.replaceFirst('tool_', 'Tool ')} ${a['name'] ?? ''}',
    _ => t,
  };
}

const modeIcons = {
  'normal': Icons.chat_outlined, 'always': Icons.all_inclusive_rounded, 'steer': Icons.alt_route_rounded,
  'parallel': Icons.account_tree_outlined, 'plan': Icons.map_outlined,
};
const modeBlurbs = {
  'normal': 'Answers and runs tools until the reply ends',
  'always': 'Keeps working until the task is done and verified',
  'steer': 'Keeps working; what you send redirects it at once',
  'parallel': 'Splits independent work across helper chats',
  'plan': 'Writes a plan first and waits for your approval',
};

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
    final n = c == null ? 0 : c.items.length * 100000 + (c.items.isEmpty ? 0 : c.items.last.text.length);
    if (n != _lastCount) {
      _lastCount = n;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients && _scroll.position.maxScrollExtent - _scroll.offset < 900) {
          _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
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

  PreferredSizeWidget _appBar(BuildContext context, Chat? c) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final m = modelById(c?.model ?? 'current');
    return AppBar(
      titleSpacing: 16,
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(c?.title ?? 'Chat Fusion', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleLarge),
        if (c != null)
          Text('${engine.projectOf(c).name} · ${modeLabels[c.mode]}${c.parent != null ? ' · helper' : ''}',
              style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
      ]),
      actions: [
        if (c != null)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: ActionChip(
              avatar: Icon(Icons.auto_awesome_rounded, size: 18, color: cs.primary),
              label: Text(c.effort.isEmpty ? m.short : '${m.short} · ${c.effort}'),
              shape: const StadiumBorder(),
              side: BorderSide(color: cs.outlineVariant),
              onPressed: () => showModelSheet(context, c),
            ),
          ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (v) {
            switch (v) {
              case 'new': engine.newChat();
              case 'page': if (c != null) engine.showPage(c);
              case 'rename': if (c != null) renameDialog(context, c);
              case 'delete': if (c != null) engine.deleteChat(c);
              case 'lead': if (c?.parent != null) engine.open(engine.byId(c!.parent)!);
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'new', child: ListTile(leading: Icon(Icons.add_rounded), title: Text('New chat'))),
            if (c != null) const PopupMenuItem(value: 'page', child: ListTile(leading: Icon(Icons.open_in_browser_rounded), title: Text('Open in ChatGPT'))),
            if (c?.parent != null) const PopupMenuItem(value: 'lead', child: ListTile(leading: Icon(Icons.arrow_upward_rounded), title: Text('Back to lead chat'))),
            if (c != null) const PopupMenuItem(value: 'rename', child: ListTile(leading: Icon(Icons.drive_file_rename_outline_rounded), title: Text('Rename'))),
            if (c != null) const PopupMenuItem(value: 'delete', child: ListTile(leading: Icon(Icons.delete_outline_rounded), title: Text('Delete'))),
          ],
        ),
      ],
    );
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

/// Groups the timeline: user and steering bubbles, replies, and runs of tool calls folded into
/// one "activity" block (the reasoning view) between them.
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
        blocks.add(ActivityGroup(chat: chat, items: run, live: chat.running && i == items.length));
        continue;
      }
      blocks.add(switch (it.kind) {
        'user' => _UserBubble(item: it),
        'steer' => _UserBubble(item: it, steer: true),
        'assistant' => _Reply(chat: chat, item: it),
        _ => _Note(item: it),
      });
      i++;
    }
    final last = items.lastOrNull;
    final thinking = chat.status == 'running' && (last == null || last.kind != 'assistant' || (last.streaming && Engine.stripTools(last.text).isEmpty));
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        for (final (n, b) in blocks.indexed) EnterSpring(key: ValueKey('b$n'), fromRight: items.isNotEmpty && false, child: b),
        if (thinking) _Thinking(chat: chat),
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
          if (item.image != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Thumb(data: item.image!, width: 160)),
          SelectableText(item.text, style: t.bodyLarge?.copyWith(color: steer ? cs.onSecondaryContainer : cs.onPrimaryContainer, height: 1.45)),
          if (item.meta != null) Text(item.meta!, style: t.labelSmall?.copyWith(color: cs.onPrimaryContainer.withValues(alpha: .7))),
        ]),
      ),
    );
  }
}

class Thumb extends StatelessWidget {
  const Thumb({super.key, required this.data, this.width = 140});
  final String data;
  final double width;
  @override
  Widget build(BuildContext context) {
    final b64 = data.contains(',') ? data.substring(data.indexOf(',') + 1) : data;
    try {
      return ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.memory(base64Decode(b64), width: width, fit: BoxFit.cover, gaplessPlayback: true));
    } catch (_) {
      return const SizedBox.shrink();
    }
  }
}

class _Reply extends StatelessWidget {
  const _Reply({required this.chat, required this.item});
  final Chat chat;
  final Item item;
  @override
  Widget build(BuildContext context) {
    final text = Engine.stripTools(item.text);
    if (text.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 30, height: 30,
          margin: const EdgeInsets.only(right: 12, top: 2),
          decoration: ShapeDecoration(color: cs.primary, shape: MaterialShapeBorder(shape: item.streaming ? MaterialShapes.softBurst : MaterialShapes.cookie7Sided)),
          child: Icon(Icons.auto_awesome_rounded, size: 16, color: cs.onPrimary),
        ),
        Expanded(child: RichReply(text: item.streaming ? '$text ●' : text)),
      ]),
    );
  }
}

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
        ? Icons.pause_circle_outline_rounded
        : err ? Icons.error_outline_rounded : kind == 'continue' ? Icons.all_inclusive_rounded : kind == 'finished' ? Icons.verified_rounded : kind == 'plan' ? Icons.map_outlined : Icons.info_outline_rounded;
    final bg = err ? cs.errorContainer : kind == 'finished' ? cs.secondaryContainer : cs.surfaceContainerHigh;
    final fg = err ? cs.onErrorContainer : kind == 'finished' ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 8),
          Flexible(child: Text(paused ? 'Paused at a step boundary' : item!.text, style: t.labelLarge?.copyWith(color: fg))),
        ]),
      ),
    );
  }
}

/// "Thinking" while ChatGPT works: an expressive loading indicator, elapsed time and the model.
class _Thinking extends StatefulWidget {
  const _Thinking({required this.chat});
  final Chat chat;
  @override
  State<_Thinking> createState() => _ThinkingState();
}

class _ThinkingState extends State<_Thinking> {
  late final Timer _t;
  final _start = DateTime.now();
  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final s = DateTime.now().difference(_start).inSeconds;
    final m = modelById(widget.chat.model);
    final last = widget.chat.items.lastOrNull;
    final what = last?.kind == 'tool' && last?.status == 'Running' ? 'Working' : last?.kind == 'tool' ? 'Reading the results' : 'Thinking';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        SizedBox(width: 30, height: 30, child: LoadingIndicator(color: cs.primary)),
        const SizedBox(width: 12),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(what, style: t.titleSmall?.copyWith(color: cs.primary)),
          Text('${s >= 60 ? '${s ~/ 60}m ' : ''}${s % 60}s · ${m.short}${widget.chat.effort.isEmpty ? '' : ' ${widget.chat.effort}'}'
              '${widget.chat.mode != 'normal' ? ' · ${modeLabels[widget.chat.mode]}' : ''}',
              style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      ]),
    );
  }
}

/// A run of tool calls as a collapsible activity timeline (connected steps with shaped icons).
class ActivityGroup extends StatefulWidget {
  const ActivityGroup({super.key, required this.chat, required this.items, required this.live});
  final Chat chat;
  final List<Item> items;
  final bool live;
  @override
  State<ActivityGroup> createState() => _ActivityGroupState();
}

class _ActivityGroupState extends State<ActivityGroup> {
  bool? _open;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final items = widget.items;
    final waiting = items.any((i) => engine.approvalFor(i) != null);
    final failed = items.where((i) => i.ok == false).length;
    final open = _open ?? (widget.live || waiting);
    final secs = items.last.at.difference(items.first.at).inSeconds;
    final shots = items.where((i) => i.image != null).toList();
    return Container(
      margin: const EdgeInsets.only(left: 42, top: 4, bottom: 8),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => setState(() => _open = !open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(children: [
              Icon(widget.live ? Icons.bolt_rounded : Icons.task_alt_rounded, size: 20, color: failed > 0 ? cs.error : cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${widget.live ? 'Working' : 'Worked'} · ${items.length} step${items.length == 1 ? '' : 's'}${secs > 0 ? ' · ${secs}s' : ''}${failed > 0 ? ' · $failed failed' : ''}',
                  style: t.titleSmall,
                ),
              ),
              if (!open)
                for (final it in items.take(5))
                  Padding(padding: const EdgeInsets.only(left: 2), child: Icon(toolIcons[it.tool] ?? Icons.build_outlined, size: 16, color: cs.onSurfaceVariant)),
              AnimatedRotation(turns: open ? .5 : 0, duration: const Duration(milliseconds: 300), child: const Icon(Icons.expand_more_rounded)),
            ]),
          ),
        ),
        if (!open && shots.isNotEmpty)
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: Align(alignment: Alignment.centerLeft, child: Thumb(data: shots.last.image!, width: 110))),
        AnimatedSize(
          duration: const Duration(milliseconds: 380),
          curve: const SpringCurve(damping: .85),
          alignment: Alignment.topCenter,
          child: open
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Column(children: [for (final (n, it) in items.indexed) ToolStep(chat: widget.chat, item: it, last: n == items.length - 1)]),
                )
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }
}

class ToolStep extends StatefulWidget {
  const ToolStep({super.key, required this.chat, required this.item, this.last = true});
  final Chat chat;
  final Item item;
  final bool last;
  @override
  State<ToolStep> createState() => _ToolStepState();
}

class _ToolStepState extends State<ToolStep> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final it = widget.item;
    final ap = engine.approvalFor(it);
    final running = it.ok == null && ap == null;
    final shape = ap != null ? MaterialShapes.softBoom : running ? MaterialShapes.sunny : it.ok == false ? MaterialShapes.square : MaterialShapes.circle;
    final fill = ap != null ? cs.secondary : it.ok == false ? cs.errorContainer : running ? cs.primary : cs.secondaryContainer;
    final ink = ap != null ? cs.onSecondary : it.ok == false ? cs.onErrorContainer : running ? cs.onPrimary : cs.onSecondaryContainer;
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 40,
          child: Column(children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 500),
              curve: const SpringCurve(damping: .7),
              width: 32, height: 32,
              margin: const EdgeInsets.only(top: 8),
              decoration: ShapeDecoration(color: fill, shape: MaterialShapeBorder(shape: shape)),
              child: Icon(it.ok == false ? Icons.close_rounded : toolIcons[it.tool] ?? Icons.build_outlined, size: 17, color: ink),
            ),
            if (!widget.last) Expanded(child: Container(width: 2, margin: const EdgeInsets.symmetric(vertical: 4), color: cs.outlineVariant)),
          ]),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 4, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _open = !_open),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(toolLabel(it), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
                        Text(
                          ap != null ? 'Needs your OK' : running ? 'Running…' : it.ok == false ? (it.status ?? 'Failed') : (it.meta ?? 'Done'),
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: t.labelMedium?.copyWith(color: it.ok == false ? cs.error : ap != null ? cs.secondary : cs.onSurfaceVariant),
                        ),
                      ]),
                    ),
                    if (running) SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
                    Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20, color: cs.onSurfaceVariant),
                  ]),
                ),
              ),
              if (it.image != null) Padding(padding: const EdgeInsets.only(top: 6), child: Thumb(data: it.image!, width: 150)),
              if (it.tool == 'exec' && it.text.isNotEmpty && (running || _open))
                Padding(padding: const EdgeInsets.only(top: 6), child: CodeCard(code: it.text.trimRight(), lang: 'Output', maxLines: running ? 12 : null)),
              if (it.tool == 'ask_user_to_run' && it.text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: CodeCard(code: it.text, lang: 'sh')),
              if (ap != null) _ApprovalBar(approval: ap),
              if (_open) ...[
                const SizedBox(height: 6),
                CodeCard(code: const JsonEncoder.withIndent('  ').convert(Map.of(it.args ?? {})..remove('tool')), lang: 'json'),
                if (it.result != null) Padding(padding: const EdgeInsets.only(top: 8), child: CodeCard(code: it.result!, lang: 'json', maxLines: 40)),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}

class _ApprovalBar extends StatelessWidget {
  const _ApprovalBar({required this.approval});
  final Approval approval;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final handoff = approval.item.tool == 'ask_user_to_run';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(approval.what, style: t.bodyMedium?.copyWith(color: cs.onSecondaryContainer)),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          OutlinedButton(
            onPressed: () { HapticFeedback.lightImpact(); approval.resolve(false); },
            style: OutlinedButton.styleFrom(foregroundColor: cs.onSecondaryContainer, side: BorderSide(color: cs.onSecondaryContainer.withValues(alpha: .4))),
            child: Text(handoff ? 'Skip' : 'Deny'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: () { HapticFeedback.mediumImpact(); approval.resolve(true); },
            style: FilledButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary),
            icon: Icon(handoff ? Icons.done_rounded : Icons.check_rounded),
            label: Text(handoff ? 'Done' : 'Allow'),
          ),
        ]),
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
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 4, 12, keyboard ? 8 : 88),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (running && c != null) _RunControls(chat: c, redirect: redirect, onRedirect: onRedirect),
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
          padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            IconButton(tooltip: 'Mode', onPressed: c == null ? null : () => showModeSheet(context, c), icon: Icon(modeIcons[c?.mode ?? 'normal'], color: cs.primary)),
            if (!running) IconButton(tooltip: 'Attach files', onPressed: onAttach, icon: const Icon(Icons.add_circle_outline_rounded)),
            Expanded(
              child: TextField(
                controller: input,
                minLines: 1,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: listening ? 'Listening…' : running ? (redirect ? 'Redirect now…' : 'Steer while it works…') : 'Message ChatGPT',
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Voice',
              onPressed: onMic,
              style: listening ? IconButton.styleFrom(backgroundColor: cs.secondaryContainer, foregroundColor: cs.onSecondaryContainer) : null,
              icon: Icon(listening ? Icons.graphic_eq_rounded : Icons.mic_none_rounded),
            ),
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

/// While a task runs: pause / resume, redirect (interrupt + steer) and stop.
class _RunControls extends StatelessWidget {
  const _RunControls({required this.chat, required this.redirect, required this.onRedirect});
  final Chat chat;
  final bool redirect;
  final VoidCallback onRedirect;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final paused = chat.status == 'paused';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Expanded(
          child: ButtonGroup(expand: true, children: [
            GroupButton(
              label: paused ? 'Resume' : 'Pause',
              icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
              primary: paused,
              onPressed: () => paused ? engine.resume(chat) : engine.pause(chat),
            ),
            GroupButton(label: redirect ? 'Redirecting' : 'Redirect', icon: Icons.alt_route_rounded, primary: redirect, onPressed: onRedirect),
            GroupButton(label: 'Stop', icon: Icons.stop_rounded, onPressed: () => engine.stop(chat)),
          ]),
        ),
        if (chat.mode != 'normal')
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Tooltip(
              message: 'Continuations used',
              child: Chip(
                avatar: Icon(modeIcons[chat.mode], size: 16, color: cs.primary),
                label: Text('${chat.continuations}/${engine.settings.alwaysBudget}'),
                shape: const StadiumBorder(),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
      ]),
    );
  }
}

void showModeSheet(BuildContext context, Chat c) {
  showModalBottomSheet(
    context: context,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      final t = Theme.of(ctx).textTheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), child: Text('How it works', style: t.titleLarge)),
            for (final m in modes)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _Choice(
                  selected: c.mode == m,
                  shape: c.mode == m ? MaterialShapes.cookie6Sided : MaterialShapes.circle,
                  icon: modeIcons[m]!,
                  title: modeLabels[m]!,
                  subtitle: modeBlurbs[m]!,
                  onTap: () { engine.setMode(c, m); Navigator.pop(ctx); },
                  cs: cs,
                ),
              ),
          ]),
        ),
      );
    },
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.selected, required this.shape, required this.icon, required this.title, required this.subtitle, required this.onTap, required this.cs});
  final bool selected;
  final RoundedPolygon shape;
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  final ColorScheme cs;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Material(
      color: selected ? cs.secondaryContainer : cs.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(selected ? 28 : 18)),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(selected ? 28 : 18)),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 450),
              curve: const SpringCurve(damping: .7),
              width: 44, height: 44,
              decoration: ShapeDecoration(color: selected ? cs.primary : cs.surfaceContainerHighest, shape: MaterialShapeBorder(shape: shape)),
              child: Icon(icon, color: selected ? cs.onPrimary : cs.onSurfaceVariant, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.titleMedium?.copyWith(color: selected ? cs.onSecondaryContainer : null)),
                Text(subtitle, style: t.bodySmall?.copyWith(color: selected ? cs.onSecondaryContainer : cs.onSurfaceVariant)),
              ]),
            ),
            selected ? Icon(Icons.check_rounded, color: cs.onSecondaryContainer) : const SizedBox.shrink(),
          ]),
        ),
      ),
    );
  }
}

const _modelShapes = ['circle', 'sunny', 'cookie9', 'clover', 'gem', 'burst'];
RoundedPolygon _shapeFor(int i) => switch (_modelShapes[i % _modelShapes.length]) {
      'sunny' => MaterialShapes.sunny,
      'cookie9' => MaterialShapes.cookie9Sided,
      'clover' => MaterialShapes.clover4Leaf,
      'gem' => MaterialShapes.gem,
      'burst' => MaterialShapes.softBurst,
      _ => MaterialShapes.circle,
    };
const _effortIcons = {'Instant': Icons.bolt_rounded, 'Medium': Icons.psychology_outlined, 'High': Icons.psychology_rounded, 'Extra High': Icons.psychology_alt_rounded,
  'Default': Icons.bolt_rounded, 'Think': Icons.psychology_rounded};
const _effortBlurbs = {
  'Instant': 'Answers right away', 'Medium': 'Thinks a little first', 'High': 'Thinks carefully — best for most tool work',
  'Extra High': 'Thinks the longest; slow but thorough', 'Default': 'Quick answers', 'Think': 'Takes time to reason',
};

/// The model picker: models as shaped cards, reasoning effort as a connected button group.
void showModelSheet(BuildContext context, Chat c) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final cs = Theme.of(ctx).colorScheme;
      final t = Theme.of(ctx).textTheme;
      final m = modelById(c.model);
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: .78,
        maxChildSize: .95,
        builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
          Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 4), child: Text('Model', style: t.titleLarge)),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
            child: Text('Chat Fusion picks it on the ChatGPT page before sending. What you can use depends on your plan.',
                style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ),
          for (final (i, x) in models.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _Choice(
                selected: x.id == c.model,
                shape: _shapeFor(i),
                icon: x.id == 'current' ? Icons.auto_awesome_outlined : x.id == 'instant' ? Icons.bolt_rounded : x.id == 'pro6' ? Icons.workspace_premium_outlined : Icons.auto_awesome_rounded,
                title: x.label,
                subtitle: x.blurb,
                cs: cs,
                onTap: () {
                  HapticFeedback.selectionClick();
                  engine.setModel(c, x.id, x.efforts.isEmpty ? '' : (x.efforts.contains(c.effort) ? c.effort : x.efforts[x.efforts.length > 2 ? 2 : 0]));
                  set(() {});
                  if (x.efforts.isEmpty) Navigator.pop(ctx);
                },
              ),
            ),
          if (m.efforts.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(8, 18, 8, 10), child: Text('Reasoning', style: t.titleMedium)),
            Row(children: [
              for (var i = 0; i < m.efforts.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(child: Builder(builder: (_) {
                  final e = m.efforts[i];
                  final sel = (m.efforts.contains(c.effort) ? c.effort : m.efforts.first) == e;
                  const big = Radius.circular(24), small = Radius.circular(10);
                  return GestureDetector(
                    onTap: () { HapticFeedback.selectionClick(); engine.setModel(c, c.model, e); set(() {}); },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 380),
                      curve: springBouncy,
                      height: 72,
                      decoration: BoxDecoration(
                        color: sel ? cs.primary : cs.surfaceContainerHighest,
                        borderRadius: sel ? BorderRadius.circular(24)
                            : BorderRadius.horizontal(left: i == 0 ? big : small, right: i == m.efforts.length - 1 ? big : small),
                      ),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(_effortIcons[e] ?? Icons.psychology_outlined, size: 22, color: sel ? cs.onPrimary : cs.onSurfaceVariant),
                        const SizedBox(height: 4),
                        Text(e, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: t.labelLarge?.copyWith(color: sel ? cs.onPrimary : cs.onSurface)),
                      ]),
                    ),
                  );
                })),
              ],
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: Text(_effortBlurbs[c.effort] ?? '', key: ValueKey(c.effort), style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              ),
            ),
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))),
          ],
        ]),
      );
    }),
  );
  // Keep the shell's tab on Chat when the model changes from elsewhere.
  tab.value = 0;
}
