import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';
import 'expressive.dart';
import 'settings.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _scaffold = GlobalKey<ScaffoldState>();
  bool _showPage = false;
  int _lastCount = 0;
  Timer? _signInWatch;

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    engine.removeListener(_onEngine);
    _signInWatch?.cancel();
    super.dispose();
  }

  void _onEngine() {
    final c = engine.current;
    final n = c == null ? 0 : c.items.length + (c.items.isEmpty ? 0 : c.items.last.text.length);
    if (n != _lastCount) {
      _lastCount = n;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
      });
    }
  }

  void _send() {
    final t = _input.text.trim();
    if (t.isEmpty) return;
    if (!engine.settings.signedIn) { _openPage(signIn: true); return; }
    final c = engine.current ?? engine.newChat();
    _input.clear();
    HapticFeedback.lightImpact();
    engine.sendMessage(c, t);
  }

  /// Shows chatgpt.com full screen (sign-in, or to look at what the app is driving).
  void _openPage({bool signIn = false}) {
    setState(() => _showPage = true);
    if (signIn) {
      _signInWatch?.cancel();
      _signInWatch = Timer.periodic(const Duration(seconds: 2), (t) async {
        final st = await engine.page!.status();
        if (st['ok'] == true && st['signedIn'] == true) {
          t.cancel();
          engine.update((s) => s.signedIn = true);
          if (mounted) {
            setState(() => _showPage = false);
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Signed in to ChatGPT')));
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final c = engine.current;
        return PopScope(
          canPop: !_showPage,
          onPopInvokedWithResult: (did, _) { if (!did && _showPage) setState(() => _showPage = false); },
          child: Stack(children: [
            // The ChatGPT page stays attached under the app so it keeps running at full speed.
            if (engine.page != null) Positioned.fill(child: WebViewWidget(controller: engine.page!.controller)),
            AnimatedSlide(
              offset: _showPage ? const Offset(0, 1) : Offset.zero,
              duration: const Duration(milliseconds: 480),
              curve: _showPage ? Curves.easeInCubic : springDefault,
              child: Scaffold(
                key: _scaffold,
                drawer: _drawer(context),
                appBar: AppBar(
                  titleSpacing: 0,
                  title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c?.title ?? 'Chat Fusion', maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(c == null ? 'ChatGPT with tools' : _statusText(c), style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                  actions: [
                    IconButton(tooltip: 'New chat', onPressed: () => engine.newChat(), icon: const Icon(Icons.edit_square)),
                    IconButton(tooltip: 'ChatGPT page', onPressed: () => _openPage(), icon: const Icon(Icons.public_rounded)),
                  ],
                ),
                body: Column(children: [
                  Expanded(child: c == null || c.items.isEmpty ? _empty(context) : _timeline(context, c)),
                  if (c != null && c.plan.isNotEmpty) _PlanCard(chat: c),
                  _composer(context, c),
                ]),
              ),
            ),
            if (_showPage) _pageBar(context),
          ]),
        );
      },
    );
  }

  String _statusText(Chat c) => switch (c.status) {
        'running' => 'Working…',
        'error' => 'Failed',
        'done' => c.finished != null ? 'Finished' : 'Done',
        _ => modelById(c.model).label,
      };

  Widget _pageBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Positioned(
      left: 16, right: 16, bottom: MediaQuery.paddingOf(context).bottom + 16,
      child: EnterSpring(
        child: Material(
          color: cs.inverseSurface,
          borderRadius: BorderRadius.circular(28),
          elevation: 3,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
            child: Row(children: [
              Expanded(child: Text(engine.settings.signedIn ? 'ChatGPT page' : 'Sign in to ChatGPT here. Passkeys don\'t work in apps: use email or password.',
                  style: TextStyle(color: cs.onInverseSurface))),
              FilledButton(onPressed: () => setState(() => _showPage = false), child: const Text('Back to app')),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _drawer(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chats = engine.chats;
    final sel = chats.indexWhere((c) => c.id == engine.currentId);
    return NavigationDrawer(
      selectedIndex: sel < 0 ? null : sel,
      onDestinationSelected: (i) { engine.open(chats[i]); Navigator.pop(context); },
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 20, 16, 12),
          child: Row(children: [
            Expanded(child: Text('Chat Fusion', style: Theme.of(context).textTheme.headlineSmall)),
            IconButton.filledTonal(onPressed: () { Navigator.pop(context); Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())); }, icon: const Icon(Icons.settings_rounded)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: FloatingActionButton.extended(
            heroTag: 'new',
            elevation: 0,
            backgroundColor: cs.primaryContainer,
            foregroundColor: cs.onPrimaryContainer,
            onPressed: () { engine.newChat(); Navigator.pop(context); },
            icon: const Icon(Icons.edit_square),
            label: const Text('New chat'),
          ),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(28, 4, 16, 8), child: Text('Chats', style: Theme.of(context).textTheme.titleSmall?.copyWith(color: cs.primary))),
        for (final c in chats)
          NavigationDrawerDestination(
            icon: Icon(c.status == 'running' ? Icons.autorenew_rounded : Icons.chat_bubble_outline_rounded),
            selectedIcon: const Icon(Icons.chat_bubble_rounded),
            label: Expanded(child: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ),
        if (chats.isEmpty) Padding(padding: const EdgeInsets.all(28), child: Text('No chats yet', style: TextStyle(color: cs.onSurfaceVariant))),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 28, vertical: 8), child: Divider()),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 28),
          leading: Icon(engine.settings.signedIn ? Icons.verified_user_rounded : Icons.login_rounded),
          title: Text(engine.settings.signedIn ? 'ChatGPT account' : 'Sign in to ChatGPT'),
          onTap: () { Navigator.pop(context); _openPage(signIn: !engine.settings.signedIn); },
        ),
      ],
    );
  }

  Widget _empty(BuildContext context) {
    final t = Theme.of(context).textTheme, cs = Theme.of(context).colorScheme;
    const ideas = [
      (Icons.description_rounded, 'Write a README for a new project'),
      (Icons.terminal_rounded, 'List the biggest files in this project'),
      (Icons.checklist_rounded, 'Make a plan for a to-do app, then start it'),
    ];
    return ListView(padding: const EdgeInsets.fromLTRB(24, 40, 24, 24), children: [
      EnterSpring(child: Text('What should we\nwork on?', style: t.displaySmall)),
      const SizedBox(height: 12),
      Text('ChatGPT works on your files and runs commands through this app.', style: t.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
      const SizedBox(height: 28),
      for (final (icon, text) in ideas)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: EnterSpring(
            child: Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () { _input.text = text; },
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(children: [
                    Container(width: 40, height: 40, decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(12)),
                        child: Icon(icon, color: cs.onSecondaryContainer, size: 20)),
                    const SizedBox(width: 16),
                    Expanded(child: Text(text, style: t.bodyLarge)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      if (!engine.settings.signedIn) ...[
        const SizedBox(height: 16),
        FilledButton.icon(onPressed: () => _openPage(signIn: true), icon: const Icon(Icons.login_rounded), label: const Text('Sign in to ChatGPT')),
      ],
    ]);
  }

  Widget _timeline(BuildContext context, Chat c) {
    final items = c.items;
    final working = c.status == 'running' && (items.isEmpty || !(items.last.kind == 'assistant' && items.last.streaming));
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: items.length + (working ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == items.length) return const _Working();
        final it = items[i];
        return Padding(
          key: ObjectKey(it),
          padding: const EdgeInsets.only(bottom: 14),
          child: EnterSpring(fromRight: it.kind == 'user', child: _ItemView(chat: c, item: it)),
        );
      },
    );
  }

  Widget _composer(BuildContext context, Chat? c) {
    final cs = Theme.of(context).colorScheme;
    final running = c?.status == 'running';
    final m = modelById(c?.model ?? 'current');
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.fromLTRB(20, 6, 8, 8),
          decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(32)),
          child: Column(children: [
            TextField(
              controller: _input,
              minLines: 1,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(border: InputBorder.none, hintText: running ? 'ChatGPT is working…' : 'Ask anything'),
            ),
            Row(children: [
              ActionChip(
                avatar: Icon(Icons.auto_awesome_rounded, size: 18, color: cs.primary),
                label: Text(c?.effort.isNotEmpty == true ? '${m.short} · ${c!.effort}' : m.short),
                shape: const StadiumBorder(),
                side: BorderSide(color: cs.outlineVariant),
                onPressed: () => showModelSheet(context, c ?? engine.newChat()),
              ),
              const Spacer(),
              MorphSendButton(running: running, enabled: _input.text.trim().isNotEmpty, onSend: _send, onStop: () { HapticFeedback.mediumImpact(); engine.stop(c!); }),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _Working extends StatelessWidget {
  const _Working();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        const SizedBox.square(dimension: 48, child: LoadingIndicator.contained()),
        const SizedBox(width: 14),
        Text('Working…', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

class _ItemView extends StatelessWidget {
  const _ItemView({required this.chat, required this.item});
  final Chat chat;
  final Item item;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    switch (item.kind) {
      case 'user':
        return Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .82),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(color: cs.primaryContainer,
                  borderRadius: const BorderRadius.only(topLeft: Radius.circular(24), topRight: Radius.circular(24), bottomLeft: Radius.circular(24), bottomRight: Radius.circular(6))),
              child: SelectableText(item.text, style: t.bodyLarge?.copyWith(color: cs.onPrimaryContainer)),
            ),
          ),
        );
      case 'assistant':
        final text = Engine.stripTools(item.text);
        if (text.isEmpty) return const SizedBox.shrink();
        return RichReply(text: text);
      case 'tool':
        return _ToolCard(chat: chat, item: item);
      default:
        return Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(color: item.error ? cs.errorContainer : cs.surfaceContainer, borderRadius: BorderRadius.circular(16)),
            child: Text(item.text, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: item.error ? cs.onErrorContainer : cs.onSurfaceVariant)),
          ),
        );
    }
  }
}

/// Reply text with fenced code blocks shown as code cards.
class RichReply extends StatelessWidget {
  const RichReply({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final parts = <Widget>[];
    final re = RegExp(r'```([\w+#.-]*)[ \t]*\n?([\s\S]*?)(```|$)');
    var last = 0;
    for (final m in re.allMatches(text)) {
      final plain = text.substring(last, m.start).trim();
      if (plain.isNotEmpty) parts.add(SelectableText(plain, style: t.bodyLarge?.copyWith(height: 1.55)));
      parts.add(CodeCard(code: m.group(2)!.trimRight(), lang: m.group(1)!));
      last = m.end;
    }
    final rest = text.substring(last).trim();
    if (rest.isNotEmpty) parts.add(SelectableText(rest, style: t.bodyLarge?.copyWith(height: 1.55)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final p in parts) Padding(padding: const EdgeInsets.only(bottom: 8), child: p),
    ]);
  }
}

class CodeCard extends StatelessWidget {
  const CodeCard({super.key, required this.code, this.lang = ''});
  final String code, lang;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
          child: Row(children: [
            Text(lang.isEmpty ? 'code' : lang, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            const Spacer(),
            IconButton(
              tooltip: 'Copy',
              iconSize: 18,
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
              },
              icon: const Icon(Icons.content_copy_rounded),
            ),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: SelectableText(code, style: TextStyle(fontFamily: 'monospace', fontSize: 13.5, height: 1.5, color: cs.onSurface)),
        ),
      ]),
    );
  }
}

class _ToolCard extends StatefulWidget {
  const _ToolCard({required this.chat, required this.item});
  final Chat chat;
  final Item item;
  @override
  State<_ToolCard> createState() => _ToolCardState();
}

class _ToolCardState extends State<_ToolCard> {
  bool _open = false;

  static IconData _icon(String? t) => switch (t) {
        'read' || 'find' => Icons.search_rounded,
        'write' || 'edit' => Icons.edit_note_rounded,
        'exec' => Icons.terminal_rounded,
        'ask_user_to_run' => Icons.front_hand_rounded,
        'update_plan' => Icons.checklist_rounded,
        'session_finish' => Icons.flag_rounded,
        _ => Icons.build_rounded,
      };

  static RoundedPolygon _shape(String? t) => switch (t) {
        'read' || 'find' => MaterialShapes.cookie9Sided,
        'write' || 'edit' => MaterialShapes.cookie4Sided,
        'exec' => MaterialShapes.pentagon,
        'update_plan' => MaterialShapes.clover4Leaf,
        'session_finish' => MaterialShapes.flower,
        _ => MaterialShapes.cookie6Sided,
      };

  String _summary(Item it) {
    final a = it.args ?? {};
    return switch (it.tool) {
      'read' => 'Read ${a['path'] ?? ''}',
      'find' => 'Find ${a['name'] ?? a['text'] ?? ''}',
      'write' => 'Write ${a['path'] ?? ''}',
      'edit' => 'Edit ${a['path'] ?? ''}',
      'exec' => 'Run ${a['command'] ?? ''}',
      'ask_user_to_run' => 'Step for you',
      'update_plan' => 'Updated the plan',
      'session_finish' => 'Finished',
      _ => it.tool ?? 'Tool',
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final it = widget.item;
    final approval = engine.approvalFor(it);
    final running = it.ok == null && approval == null;
    final failed = it.ok == false;
    final shapeColor = approval != null ? cs.tertiaryContainer : failed ? cs.errorContainer : cs.secondaryContainer;
    final shapeInk = approval != null ? cs.onTertiaryContainer : failed ? cs.onErrorContainer : cs.onSecondaryContainer;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: springDefault,
      decoration: BoxDecoration(
        color: approval != null ? cs.surfaceContainerHigh : cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(approval != null ? 28 : 20),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: it.result == null ? null : () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              // M3 Expressive shapes morph with the state: working → done / waiting / failed.
              AnimatedContainer(
                duration: const Duration(milliseconds: 600),
                curve: springBouncy,
                width: 44, height: 44,
                decoration: ShapeDecoration(color: running ? Colors.transparent : shapeColor, shape: MaterialShapeBorder(shape: running ? MaterialShapes.circle
                    : approval != null ? MaterialShapes.sunny : failed ? MaterialShapes.softBoom : _shape(it.tool))),
                child: running ? const LoadingIndicator() : Icon(_icon(it.tool), color: shapeInk, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_summary(it), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall),
                  if (it.status != null && it.status != 'Done')
                    Text(it.status!, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: failed ? cs.error : cs.onSurfaceVariant)),
                ]),
              ),
              if (it.result != null) AnimatedRotation(turns: _open ? .5 : 0, duration: const Duration(milliseconds: 300), curve: springDefault, child: const Icon(Icons.expand_more_rounded)),
            ]),
          ),
        ),
        if (approval != null) ...[
          if (it.tool == 'ask_user_to_run' && it.text.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: CodeCard(code: it.text, lang: 'command')),
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(approval.what, style: t.bodyMedium)),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
            child: ButtonGroup(children: [
              GroupButton(label: it.tool == 'ask_user_to_run' ? 'I did it' : 'Allow', icon: Icons.check_rounded, primary: true, onPressed: () { HapticFeedback.selectionClick(); approval.resolve(true); }),
              GroupButton(label: it.tool == 'ask_user_to_run' ? 'Skip' : 'Deny', icon: Icons.close_rounded, danger: true, onPressed: () => approval.resolve(false)),
            ]),
          ),
        ],
        if (it.tool == 'exec' && it.text.isNotEmpty && it.ok == null)
          Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), child: CodeCard(code: it.text.length > 2000 ? it.text.substring(it.text.length - 2000) : it.text, lang: 'output')),
        AnimatedSize(
          duration: const Duration(milliseconds: 380),
          curve: springDefault,
          child: _open && it.result != null
              ? Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), child: CodeCard(code: it.result!, lang: 'result'))
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }
}

class _PlanCard extends StatefulWidget {
  const _PlanCard({required this.chat});
  final Chat chat;
  @override
  State<_PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends State<_PlanCard> {
  bool _open = true;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final plan = widget.chat.plan;
    final done = plan.where((s) => s.status == 'completed').length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Material(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(Icons.checklist_rounded, color: cs.primary),
                const SizedBox(width: 10),
                Text('Plan', style: t.titleSmall),
                const SizedBox(width: 10),
                Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: plan.isEmpty ? 0 : done / plan.length, minHeight: 6))),
                const SizedBox(width: 10),
                Text('$done/${plan.length}', style: t.labelMedium),
              ]),
              AnimatedSize(
                duration: const Duration(milliseconds: 350),
                curve: springDefault,
                child: !_open ? const SizedBox(width: double.infinity) : Column(children: [
                  const SizedBox(height: 8),
                  for (final s in plan)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: [
                        Icon(s.status == 'completed' ? Icons.check_circle_rounded : s.status == 'in_progress' ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                            size: 20, color: s.status == 'pending' ? cs.outline : cs.primary),
                        const SizedBox(width: 10),
                        Expanded(child: Text(s.text, style: t.bodyMedium?.copyWith(
                            decoration: s.status == 'completed' ? TextDecoration.lineThrough : null,
                            color: s.status == 'completed' ? cs.onSurfaceVariant : cs.onSurface,
                            fontWeight: s.status == 'in_progress' ? FontWeight.w600 : null))),
                      ]),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The model picker: ChatGPT's models as a list, with the thinking effort as a segmented button.
void showModelSheet(BuildContext context, Chat c) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(builder: (context, set) {
      final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
      final m = modelById(c.model);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), child: Text('Model', style: t.headlineSmall)),
            for (final x in models)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Material(
                  color: x.id == c.model ? cs.secondaryContainer : Colors.transparent,
                  borderRadius: BorderRadius.circular(x.id == c.model ? 28 : 16),
                  child: ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                    title: Text(x.label),
                    subtitle: x.id == 'instant' ? const Text('Used automatically when your usage runs out') : x.id == 'current' ? const Text('Whatever ChatGPT has selected') : null,
                    trailing: x.id == c.model ? Icon(Icons.check_rounded, color: cs.onSecondaryContainer) : null,
                    onTap: () { engine.setModel(c, x.id); set(() {}); },
                  ),
                ),
              ),
            if (m.efforts.isNotEmpty) ...[
              Padding(padding: const EdgeInsets.fromLTRB(8, 12, 8, 8), child: Text('Thinking', style: t.titleSmall?.copyWith(color: cs.primary))),
              SegmentedButton<String>(
                segments: [for (final e in m.efforts) ButtonSegment(value: e, label: Text(e))],
                selected: {c.effort.isEmpty ? m.efforts.first : c.effort},
                onSelectionChanged: (v) { engine.setModel(c, c.model, v.first); set(() {}); },
                showSelectedIcon: false,
              ),
            ],
          ]),
        ),
      );
    }),
  );
}
