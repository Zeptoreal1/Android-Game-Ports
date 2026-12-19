import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';
import 'expressive.dart';
import 'gallery.dart';
import 'live.dart';
import 'genui.dart';
import 'markdown.dart';
import 'sheets.dart';
import 'space.dart' show saveToDownloads;
import 'shell.dart' show KeyboardState;
import 'writing.dart';
import 'steps.dart';
import 'look.dart';
import 'sidebar.dart';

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
  /// Unsent text and picked files, per chat: switching chats keeps each chat's own draft.
  final _drafts = <String, (String, List<Map<String, dynamic>>)>{};
  String? _draftFor;
  /// Follow new output only while the reader is at the bottom; scrolling up stops following
  /// until they come back down or tap "Latest".
  bool _pinned = true;
  /// The draft as it was when dictation started: recognised speech is added after it.
  String _dictBase = '';

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
    _input.addListener(_onInput);
    speech.addListener(_onSpeech);
    _scroll.addListener(_onScroll);
    composerFill.addListener(_onFill);
    _draftFor = engine.current?.id;
  }

  void _onFill() {
    final v = composerFill.value;
    if (v == null) return;
    composerFill.value = null;
    _input.text = v;
    _input.selection = TextSelection.collapsed(offset: v.length);
  }

  @override
  void dispose() {
    engine.removeListener(_onEngine);
    speech.removeListener(_onSpeech);
    _input.removeListener(_onInput);
    _scroll.removeListener(_onScroll);
    composerFill.removeListener(_onFill);
    if (_listening) engine.stopListening();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onInput() => setState(() {});

  void _onSpeech() {
    if (_listening && speech.value.isNotEmpty) _setDictation(speech.value);
  }

  void _setDictation(String said) {
    final base = _dictBase;
    final sep = base.isEmpty || base.endsWith(' ') || base.endsWith('\n') ? '' : ' ';
    _input.value = TextEditingValue(text: '$base$sep$said', selection: TextSelection.collapsed(offset: '$base$sep$said'.length));
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final atEnd = _scroll.position.maxScrollExtent - _scroll.offset < 72;
    if (atEnd != _pinned) setState(() => _pinned = atEnd);
  }

  void _toLatest({bool animate = true}) {
    if (!_scroll.hasClients) return;
    final end = _scroll.position.maxScrollExtent;
    animate ? _scroll.animateTo(end, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic) : _scroll.jumpTo(end);
  }

  /// Saves the draft of the chat being left and loads the one of the chat being opened.
  void _switchDraft(String? to) {
    if (to == _draftFor) return;
    final from = _draftFor;
    if (from != null) {
      if (_input.text.isEmpty && _files.isEmpty) {
        _drafts.remove(from);
      } else {
        _drafts[from] = (_input.text, List.of(_files));
      }
    }
    if (_listening) { engine.stopListening(); _listening = false; }
    final d = to == null ? null : _drafts[to];
    _input.text = d?.$1 ?? '';
    _files..clear()..addAll(d?.$2 ?? const []);
    _redirect = false;
    _draftFor = to;
    _pinned = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _toLatest(animate: false));
  }

  void _onEngine() {
    final c = engine.current;
    if (c?.id != _draftFor) {
      setState(() => _switchDraft(c?.id));
      return;
    }
    final n = c == null ? 0 : c.items.length * 100000 + (c.items.isEmpty ? 0 : c.items.last.text.length) + c.thinking.length;
    if (n != _lastCount) {
      _lastCount = n;
      if (_pinned) WidgetsBinding.instance.addPostFrameCallback((_) { if (_pinned) _toLatest(); });
    }
  }

  void _send() {
    final t = _input.text.trim();
    if (t.isEmpty && _files.isEmpty) return;
    if (!engine.settings.signedIn && !engine.useApi) { engine.showPage(null); return; }
    final c = engine.current ?? engine.newChat();
    if (_listening) { engine.stopListening(); _listening = false; }
    final files = List<Map<String, dynamic>>.from(_files);
    _input.clear();
    _files.clear();
    _drafts.remove(c.id);
    _draftFor = c.id;
    _pinned = true;
    HapticFeedback.lightImpact();
    if (c.running) {
      engine.steerChat(c, t, interrupt: _redirect, files: files);
      setState(() => _redirect = false);
      return;
    }
    engine.sendMessage(c, t.isEmpty ? 'See the attached file(s).' : t, files: files);
  }

  Future<void> _mic() async {
    if (_listening) {
      // Stop really stops: the recogniser is cancelled and a late result is ignored.
      engine.stopListening();
      setState(() => _listening = false);
      return;
    }
    _dictBase = _input.text;
    setState(() => _listening = true);
    final text = await engine.listen();
    if (!mounted || !_listening) return;
    setState(() => _listening = false);
    if (text != null && text.isNotEmpty) _setDictation(text);
  }

  /// The + button: a rounded menu with Camera, Photos (Chat Fusion's own gallery) and Files.
  Future<void> _attach(BuildContext button) async {
    final forChat = _draftFor;
    final choice = await showAttachMenu(button);
    if (!mounted || choice == null) return;
    var f = <Map<String, dynamic>>[];
    switch (choice) {
      case 'camera':
        f = await engine.takePhoto();
      case 'photos':
        final pick = await showGallery(context);
        if (pick == null) return;
        f = pick.browse ? await engine.pickFiles() : await engine.mediaAttach(pick.ids);
      case 'files':
        f = await engine.pickFiles();
    }
    if (!mounted || f.isEmpty) return;
    setState(() {
      if (forChat == _draftFor) {
        _files.addAll(f);
      } else if (forChat != null) {
        // The user switched chats while picking: the files go to the chat they were picked for.
        final d = _drafts[forChat];
        _drafts[forChat] = (d?.$1 ?? '', [...?d?.$2, ...f]);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final c = engine.current;
        return Scaffold(
          backgroundColor: surfaceOf(context),
          appBar: _appBar(context, c),
          body: Column(children: [
            if (c != null && engine.workersOf(c).isNotEmpty) _Helpers(chat: c),
            if (c != null && c.plan.isNotEmpty) PlanCard(chat: c),
            Expanded(
              child: c == null || c.items.isEmpty
                  ? _Empty(onPick: (s) { _input.text = s; })
                  : Stack(children: [
                      _Timeline(chat: c, scroll: _scroll),
                      Positioned(
                        bottom: 8, left: 0, right: 0,
                        child: Center(
                          child: AnimatedScale(
                            scale: _pinned ? 0 : 1,
                            duration: const Duration(milliseconds: 260),
                            curve: Curves.easeOutBack,
                            child: ActionChip(
                              avatar: const Icon(Icons.arrow_downward_rounded, size: 18),
                              label: const Text('Latest'),
                              shape: const StadiumBorder(),
                              onPressed: () { setState(() => _pinned = true); _toLatest(); },
                            ),
                          ),
                        ),
                      ),
                    ]),
            ),
            if (c != null && c.status == 'plan') _PlanBanner(chat: c, onRevise: () => FocusScope.of(context).requestFocus()),
            HighlightTarget(id: 'composer', child: _Composer(
              chat: c, input: _input, files: _files, listening: _listening, redirect: _redirect,
              onSend: _send, onMic: _mic,
              onAttach: _attach,
              onRemoveFile: (f) => setState(() => _files.remove(f)),
              onRedirect: () => setState(() => _redirect = !_redirect),
            )),
          ]),
        );
      },
    );
  }

  /// Chat On Steroids' chat header: the sidebar button, a live status dot, the chat's name
  /// with a small mono subtitle (project · mode · model), a new-chat button and the menu.
  PreferredSizeWidget _appBar(BuildContext context, Chat? c) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final m = modelById(c?.model ?? 'current');
    final waiting = c != null && c.items.any((i) => engine.approvalFor(i) != null);
    return AppBar(
      leading: const SidebarButton(),
      titleSpacing: 4,
      toolbarHeight: 60,
      shape: Border(bottom: BorderSide(color: cs.outlineVariant)),
      title: Row(children: [
        if (c != null) Padding(
          padding: const EdgeInsets.only(right: 10),
          child: LiveDot(busy: c.running, color: waiting ? cs.primary : c.status == 'error' ? cs.error : null),
        ),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: Text(c?.title ?? 'New chat', key: ValueKey(c?.title), maxLines: 1, overflow: TextOverflow.ellipsis,
                style: t.titleSmall?.copyWith(fontSize: 15, letterSpacing: -.2)),
          ),
          if (c != null)
            Text(
              '${engine.projectOf(c).name} · ${modeLabels[c.mode] ?? c.mode} · ${m.short}${c.effort.isEmpty ? '' : ' ${c.effort}'}${c.parent != null ? ' · helper' : ''}',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: t.labelSmall?.copyWith(color: cs.outline, fontFamily: 'JetBrainsMono', fontSize: 11, letterSpacing: 0),
            ),
        ])),
      ]),
      actions: [
        IconButton(tooltip: 'New chat', icon: const Icon(Icons.edit_note_rounded, size: 28), onPressed: () { HapticFeedback.selectionClick(); engine.newChat(); }),
        IconButton(
          tooltip: 'Chat settings',
          icon: const Icon(Icons.more_horiz_rounded),
          onPressed: () => c == null ? engine.newChat() : showChatMenu(context, c, onRename: () => renameDialog(context, c)),
        ),
        const SizedBox(width: 4),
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

/// The conversation: user bubbles, full-width replies, and each run of tool calls as one
/// step group (like a coding agent's activity log), then the changes made in the turn.
class _Timeline extends StatelessWidget {
  const _Timeline({required this.chat, required this.scroll});
  final Chat chat;
  final ScrollController scroll;

  /// The timeline as cheap entries (key + builder); only the visible ones are built.
  List<(Key, Widget Function())> _entries() {
    final out = <(Key, Widget Function())>[];
    final items = chat.items;
    var i = 0;
    while (i < items.length) {
      final it = items[i];
      if (it.kind == 'tool') {
        final run = <Item>[];
        while (i < items.length && items[i].kind == 'tool') { run.add(items[i]); i++; }
        final live = chat.running && i == items.length;
        final key = ValueKey('g${run.first.at.microsecondsSinceEpoch}');
        // One step needs no summary header: show the step itself.
        out.add((key, () => run.length == 1
            ? Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: StepRow(chat: chat, item: run.first))
            : StepGroup(key: key, chat: chat, items: run, live: live)));
        continue;
      }
      // The name is shown at the start of each of ChatGPT's turns (after your message).
      var head = it.kind == 'assistant';
      for (var k = i - 1; head && k >= 0; k--) {
        if (items[k].kind == 'user' || items[k].kind == 'steer') break;
        if (items[k].kind == 'assistant') head = false;
      }
      out.add((ValueKey('i${it.at.microsecondsSinceEpoch}:$i'), () => switch (it.kind) {
            'user' => _UserBubble(item: it),
            'steer' => _UserBubble(item: it, steer: true),
            'assistant' => _Reply(chat: chat, item: it, head: head, actions: _turnEnd(items, i) && !(chat.running && _lastReply(items, i))),
            'changes' => ChangesCard(chat: chat, item: it),
            _ => _Note(item: it),
          }));
      i++;
    }
    // While it works, what it is doing is always shown: reasoning before the reply, and
    // ChatGPT's activity line (browsing, running code, checking something) during it.
    if (chat.status == 'paused') out.add((const ValueKey('paused'), () => const _Note.paused()));
    if (chat.running) out.add((const ValueKey('thinking'), () => ThinkingView(chat: chat)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries();
    return ListView.builder(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 56),
      itemCount: entries.length,
      findChildIndexCallback: (k) {
        final i = entries.indexWhere((e) => e.$1 == k);
        return i < 0 ? null : i;
      },
      itemBuilder: (context, n) => KeyedSubtree(key: entries[n].$1, child: FadeIn(child: entries[n].$2())),
    );
  }
}

/// Whether the reply at [i] is the last one before the next message of yours.
bool _turnEnd(List<Item> items, int i) {
  for (var k = i + 1; k < items.length; k++) {
    if (items[k].kind == 'user' || items[k].kind == 'steer') return true;
    if (items[k].kind == 'assistant') return false;
  }
  return true;
}

bool _lastReply(List<Item> items, int i) => !items.skip(i + 1).any((x) => x.kind == 'assistant' || x.kind == 'user');

/// Asks the composer to take this text (Edit on one of your messages).
final composerFill = ValueNotifier<String?>(null);

Future<void> _copy(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  HapticFeedback.selectionClick();
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)));
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.item, this.steer = false});
  final Item item;
  final bool steer;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final look = Look.current;
    final r = look.bubbleRadius;
    // Chat On Steroids: a soft grey bubble with round corners; a bubble colour set in the look
    // keeps its own colour and tail.
    final plain = engine.settings.steroids && look.bubble == null;
    final fill = steer ? cs.secondaryContainer : look.bubble ?? (plain ? cs.surfaceContainerHighest : cs.primaryContainer);
    // A custom bubble colour picks its own readable ink.
    final ink = steer ? cs.onSecondaryContainer : look.bubble == null ? (plain ? cs.onSurface : cs.onPrimaryContainer)
        : (ThemeData.estimateBrightnessForColor(fill) == Brightness.dark ? Colors.white : Colors.black);
    return Align(
      alignment: Alignment.centerRight,
      child: GestureDetector(
        // Hold for Copy, Edit and Select text; the text itself is not selectable by accident.
        onLongPressStart: (d) => _menu(context, d.globalPosition),
        child: Container(
        margin: const EdgeInsets.only(left: 48, top: 10, bottom: 6),
        padding: plain ? const EdgeInsets.fromLTRB(18, 13, 18, 13) : const EdgeInsets.fromLTRB(17, 12, 17, 12),
        // Rounded, with the little tail at the bottom right (custom bubble colours).
        decoration: ShapeDecoration(
          color: fill,
          shadows: plain ? const [] : const [BoxShadow(color: Color(0x1A000000), blurRadius: 10, offset: Offset(0, 2))],
          shape: plain ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(r)) : BubbleBorder(radius: r),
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
          if (item.files != null && item.files!.any((f) => f['thumb'] != null))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final f in item.files!)
                  if (f['thumb'] != null) ImageThumb(data: '${f['thumb']}', width: item.files!.length == 1 ? 160 : 96),
              ]),
            )
          else if (item.image != null)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: ImageThumb(data: item.image!, width: 160)),
          Text(item.text, style: t.bodyLarge?.copyWith(color: ink, height: 1.45)),
          if (item.meta != null) Text(item.meta!, style: t.labelSmall?.copyWith(color: ink.withValues(alpha: .7))),
        ]),
      ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, Offset at) async {
    HapticFeedback.mediumImpact();
    final cs = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, size.width - at.dx, size.height - at.dy),
      color: cs.surfaceContainerHigh,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: cs.outlineVariant.withValues(alpha: .6), width: .6)),
      items: [
        for (final (v, icon, label) in const [
          ('copy', Icons.content_copy_rounded, 'Copy'),
          ('edit', Icons.edit_outlined, 'Edit'),
          ('select', Icons.text_fields_rounded, 'Select text'),
        ])
          PopupMenuItem(value: v, height: 48, child: Row(children: [Icon(icon, size: 20), const SizedBox(width: 14), Text(label)])),
      ],
    );
    if (!context.mounted) return;
    switch (v) {
      case 'copy':
        await _copy(context, item.text);
      case 'edit':
        composerFill.value = item.text;
      case 'select':
        await showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (c) => Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
            child: SelectableText(item.text, autofocus: true, style: Theme.of(c).textTheme.bodyLarge),
          ),
        );
    }
  }
}

/// A reply, full width like a document. ```fusion-ui blocks render as real app UI, ```writing
/// blocks as editable document cards.
class _Reply extends StatelessWidget {
  const _Reply({required this.chat, required this.item, this.head = false, this.actions = false});
  final Chat chat;
  final Item item;
  final bool head, actions;
  @override
  Widget build(BuildContext context) {
    final text = Engine.stripTools(item.text);
    // Nothing to show: an empty reply, or a Live watch turn that had nothing to say.
    if (text.isEmpty || (chat.mode == 'live' && isQuiet(text))) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final look = Look.current;
    final r = look.bubbleRadius;
    final flat = engine.settings.steroids && !look.hasBackground && look.colors['reply'] == null;
    var writing = 0; // which writing block of this reply (blocks are built in document order)
    final name = engine.useApi ? (engine.settings.apiModel.isEmpty ? 'AI' : engine.settings.apiModel) : 'ChatGPT';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (head)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Row(children: [
              Container(
                width: 26, height: 26,
                decoration: ShapeDecoration(color: cs.primaryContainer, shape: const StarBorder(points: 8, innerRadiusRatio: .78, pointRounding: .6, valleyRounding: .3)),
                child: Icon(Icons.auto_awesome_rounded, size: 15, color: cs.onPrimaryContainer),
              ),
              const SizedBox(width: 8),
              Text(name, style: t.labelLarge?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w700)),
            ]),
          ),
        if (item.thought.isNotEmpty) ThoughtFold(item: item),
        // Chat On Steroids writes replies as flat text on the page. A background picture or a
        // reply colour from the look puts them on a soft tonal card, so they stay readable.
        Container(
          width: double.infinity,
          padding: flat ? const EdgeInsets.fromLTRB(4, 2, 4, 2) : const EdgeInsets.fromLTRB(17, 11, 17, 11),
          decoration: flat ? null : BoxDecoration(
            color: look.replyFill(cs),
            borderRadius: BorderRadius.circular(r),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: .35)),
          ),
          child: RichReply(
            text: text,
            special: (lang, body, closed) => switch (lang) {
              'fusion-ui' => GenUi(source: body, chat: chat, closed: closed || !item.streaming),
              'writing' => WritingCard(chat: chat, item: item, source: body, closed: closed || !item.streaming, index: writing++),
              _ => null,
            },
          ),
        ),
        if (item.images != null)
          for (final path in item.images!) _MadeImage(path: path),
        if (actions && !item.streaming)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 2),
            child: Row(children: [
              IconButton(tooltip: 'Copy', visualDensity: VisualDensity.compact, iconSize: 19,
                  onPressed: () => _copy(context, text), icon: const Icon(Icons.content_copy_rounded)),
              IconButton(tooltip: 'Retry', visualDensity: VisualDensity.compact, iconSize: 20,
                  onPressed: chat.running ? null : () {
                    final ask = chat.items.lastWhere((x) => x.kind == 'user' && x.at.isBefore(item.at), orElse: () => Item(kind: 'user', text: ''));
                    if (ask.text.trim().isNotEmpty) engine.sendMessage(chat, ask.text);
                  },
                  icon: const Icon(Icons.refresh_rounded)),
            ]),
          ),
      ]),
    );
  }
}

/// What ChatGPT thought before a reply: "Thought for 12 s", tap to read all of it.
class ThoughtFold extends StatefulWidget {
  const ThoughtFold({super.key, required this.item});
  final Item item;
  @override
  State<ThoughtFold> createState() => _ThoughtFoldState();
}

class _ThoughtFoldState extends State<ThoughtFold> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final it = widget.item;
    final lines = it.thought.split('\n');
    final head = it.streaming && it.text.trim().isEmpty ? 'Thinking' : it.thoughtSecs > 0 ? 'Thought for ${it.thoughtSecs} s' : 'Thoughts';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => setState(() => open = !open),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.psychology_alt_rounded, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              Text(head, style: t.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
              AnimatedRotation(
                turns: open ? .5 : 0,
                duration: const Duration(milliseconds: 220),
                child: Icon(Icons.expand_more_rounded, size: 18, color: cs.onSurfaceVariant),
              ),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: !open ? const SizedBox(width: double.infinity) : Container(
            margin: const EdgeInsets.only(left: 14, top: 4),
            padding: const EdgeInsets.only(left: 16),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 2))),
            child: SelectableText(lines.join('\n'), style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.5)),
          ),
        ),
      ]),
    );
  }
}

/// An image ChatGPT made: rounded, tap to view full screen, with a save-to-Downloads button.
class _MadeImage extends StatelessWidget {
  const _MadeImage({required this.path});
  final String path;
  @override
  Widget build(BuildContext context) {
    final f = File(path);
    if (!f.existsSync()) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Stack(children: [
        GestureDetector(
          onTap: () => showDialog<void>(context: context, builder: (c) => GestureDetector(
            onTap: () => Navigator.pop(c),
            child: InteractiveViewer(child: Image.file(f)),
          )),
          child: ClipRRect(borderRadius: BorderRadius.circular(22), child: Image.file(f, fit: BoxFit.cover)),
        ),
        Positioned(
          right: 10, bottom: 10,
          child: IconButton.filledTonal(
            tooltip: 'Save to Downloads',
            onPressed: () => saveToDownloads(f),
            icon: const Icon(Icons.download_rounded),
          ),
        ),
      ]),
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
  final VoidCallback onSend, onMic, onRedirect;
  final ValueChanged<BuildContext> onAttach;
  final ValueChanged<Map<String, dynamic>> onRemoveFile;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = chat;
    final running = c?.running ?? false;
    // From the shell, as a dependency: this rebuilds the moment the keyboard opens or closes.
    final keyboard = KeyboardState.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(10, 4, 10, keyboard ? 8 : 10 + MediaQuery.paddingOf(context).bottom),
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
        // Chat On Steroids' composer: one rounded card, the text on top and the controls in a
        // row below (attach, mode, model … mic, send).
        AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: listening ? cs.primary : cs.outlineVariant, width: listening ? 1.5 : 1),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: input,
              minLines: 1,
              maxLines: 7,
              textCapitalization: TextCapitalization.sentences,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 15.5, height: 1.5),
              decoration: InputDecoration(
                hintText: listening ? 'Listening…' : running ? (redirect ? 'Redirect now…' : 'Steer it…') : 'Ask anything…',
                hintMaxLines: 1,
                border: InputBorder.none,
                isCollapsed: true,
                contentPadding: const EdgeInsets.fromLTRB(2, 2, 6, 12),
              ),
            ),
            Row(children: [
              HighlightTarget(id: 'attach', child: Builder(builder: (bc) => _RoundIcon(
                tooltip: running ? 'Attach to the steering message' : 'Add photos & files',
                icon: Icons.add_rounded, outlined: true, onTap: () => onAttach(bc)))),
              const SizedBox(width: 6),
              if (c != null) HighlightTarget(id: 'mode', child: _ComposerChip(
                icon: modeIcons[c.mode] ?? Icons.chat_bubble_outline_rounded,
                label: '', // the mode is named in the header
                onTap: () => showModeSheet(context, c),
              )),
              const SizedBox(width: 4),
              Expanded(child: Align(alignment: Alignment.centerLeft, child: c == null ? null : HighlightTarget(id: 'model', child: _ComposerChip(
                icon: modelIcon(c.model),
                label: '${modelById(c.model).short}${c.effort.isEmpty ? '' : ' · ${c.effort}'}',
                onTap: () => showModelSheet(context, c),
              )))),
              HighlightTarget(id: 'mic', child: _RoundIcon(
                tooltip: listening ? 'Stop dictation' : 'Start dictation',
                icon: listening ? Icons.graphic_eq_rounded : Icons.mic_none_rounded,
                selected: listening,
                onTap: onMic,
              )),
              const SizedBox(width: 6),
              HighlightTarget(id: 'send', child: MorphSendButton(
                size: 42,
                running: running && input.text.trim().isEmpty,
                enabled: input.text.trim().isNotEmpty || files.isNotEmpty || running,
                onSend: onSend,
                onStop: () { if (c != null) engine.stop(c); },
              )),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// A round composer control (attach, mic).
class _RoundIcon extends StatelessWidget {
  const _RoundIcon({required this.icon, required this.tooltip, required this.onTap, this.outlined = false, this.selected = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool outlined, selected;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? cs.primaryContainer : Colors.transparent,
        shape: CircleBorder(side: outlined ? BorderSide(color: cs.outlineVariant) : BorderSide.none),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () { HapticFeedback.selectionClick(); onTap(); },
          child: SizedBox(width: 38, height: 38, child: Icon(icon, size: 21, color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant)),
        ),
      ),
    );
  }
}

/// A small pill in the composer row that opens a picker (mode, model).
class _ComposerChip extends StatelessWidget {
  const _ComposerChip({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return Material(
      color: Colors.transparent,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () { HapticFeedback.selectionClick(); onTap(); },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 17, color: cs.onSurfaceVariant),
            if (label.isNotEmpty) const SizedBox(width: 6),
            if (label.isNotEmpty) Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w500))),
          ]),
        ),
      ),
    );
  }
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
      final d = chat.workUntil!.difference(DateTime.now());
      final left = d.inMinutes;
      status = d.inSeconds <= 0 ? 'Finishing' : d.inSeconds < 60 ? '${d.inSeconds}s left' : '${left >= 60 ? '${left ~/ 60}h ${left % 60}m' : '${left}m'} left';
    } else if (chat.mode != 'normal' && chat.mode != 'live') {
      status = '${chat.continuations}/${engine.settings.alwaysBudget}';
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      // Narrow screens and large text: the controls scroll sideways instead of overflowing,
      // and the progress chip stays visible at the end.
      child: Row(children: [
        Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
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
        ]))),
        const SizedBox(width: 8),
        if (status != null)
          _EverySecond(active: chat.timed, builder: (_) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(chat.timed ? Icons.timer_outlined : modeIcons[chat.mode], size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Text(_timeLeft(chat) ?? status!, style: t.labelLarge),
            ]),
          )),
      ]),
    );
  }
}

String? _timeLeft(Chat chat) {
  if (!chat.timed || chat.workUntil == null) return null;
  final d = chat.workUntil!.difference(DateTime.now());
  final left = d.inMinutes;
  return d.inSeconds <= 0 ? 'Finishing' : d.inSeconds < 60 ? '${d.inSeconds}s left' : '${left >= 60 ? '${left ~/ 60}h ${left % 60}m' : '${left}m'} left';
}

/// Rebuilds its child every second while [active] (a countdown that moves on its own).
class _EverySecond extends StatefulWidget {
  const _EverySecond({required this.active, required this.builder});
  final bool active;
  final WidgetBuilder builder;
  @override
  State<_EverySecond> createState() => _EverySecondState();
}

class _EverySecondState extends State<_EverySecond> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_EverySecond old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.active && _t == null) _t = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
    if (!widget.active) { _t?.cancel(); _t = null; }
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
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
