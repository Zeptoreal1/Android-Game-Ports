import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';
import 'chat.dart';
import 'expressive.dart';
import 'shell.dart';
import 'look.dart';
import 'sidebar.dart';

/// All chats: search, project filter, pinned and date groups, helpers nested under their lead.
class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});
  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  String _q = '';
  String? _project;

  void _open(Chat c) {
    HapticFeedback.selectionClick();
    engine.open(c);
    tab.value = 0;
  }

  String _group(DateTime d) {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    if (!d.isBefore(day)) return 'Today';
    if (!d.isBefore(day.subtract(const Duration(days: 1)))) return 'Yesterday';
    if (!d.isBefore(day.subtract(const Duration(days: 7)))) return 'This week';
    if (!d.isBefore(day.subtract(const Duration(days: 30)))) return 'This month';
    return 'Older';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final q = _q.toLowerCase();
        // A chat matches on its title, any user or assistant message, or a helper's name or messages;
        // a matching helper is shown under its lead so the context stays visible.
        bool hit(Chat c) => c.title.toLowerCase().contains(q) ||
            c.items.any((i) => (i.kind == 'user' || i.kind == 'assistant') && i.text.toLowerCase().contains(q));
        final leads = engine.chats.where((c) => c.parent == null && (_project == null || c.projectId == _project) &&
            (q.isEmpty || hit(c) || engine.workersOf(c).any(hit))).toList()
          ..sort((a, b) => b.updated.compareTo(a.updated));
        final pinned = leads.where((c) => c.pinned).toList();
        final groups = <String, List<Chat>>{};
        for (final c in leads.where((c) => !c.pinned)) { groups.putIfAbsent(_group(c.updated), () => []).add(c); }
        return Scaffold(
          backgroundColor: surfaceOf(context),
          floatingActionButton: Padding(
            padding: const EdgeInsets.only(bottom: 76),
            child: HighlightTarget(id: 'chats.new', child: FloatingActionButton.extended(
              heroTag: 'newChat',
              backgroundColor: cs.primary,
              foregroundColor: cs.onPrimary,
              onPressed: () { engine.newChat(projectId: _project); tab.value = 0; },
              icon: const Icon(Icons.edit_square),
              label: const Text('New chat'),
            )),
          ),
          body: CustomScrollView(slivers: [
            SliverAppBar.large(leading: const SidebarButton(), title: const Text('Chats'), backgroundColor: surfaceOf(context)),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: HighlightTarget(id: 'chats.search', child: SearchBar(
                  hintText: 'Search chats, replies and helpers',
                  leading: const Icon(Icons.search_rounded),
                  elevation: const WidgetStatePropertyAll(0),
                  backgroundColor: WidgetStatePropertyAll(cs.surfaceContainerHigh),
                  onChanged: (v) => setState(() => _q = v),
                )),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 52,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(label: const Text('All'), selected: _project == null, onSelected: (_) => setState(() => _project = null), shape: const StadiumBorder()),
                  ),
                  for (final p in engine.projects)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onLongPress: p.id == 'scratch' ? null : () => _projectMenu(context, p),
                        child: ChoiceChip(
                          avatar: Icon(Icons.folder_outlined, size: 18, color: _project == p.id ? cs.onSecondaryContainer : cs.primary),
                          label: Text(p.name),
                          selected: _project == p.id,
                          onSelected: (_) => setState(() => _project = p.id),
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                  ActionChip(avatar: const Icon(Icons.add_rounded, size: 18), label: const Text('Project'), shape: const StadiumBorder(), onPressed: () => _newProject(context)),
                ]),
              ),
            ),
            // Mods the AI or the user placed on the Chats tab.
            for (final m in engine.settings.mods.where((m) => m['place'] == 'chats'))
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: ModCard(mod: m))),
            if (leads.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 88, height: 88,
                      decoration: ShapeDecoration(color: cs.secondaryContainer, shape: MaterialShapeBorder(shape: MaterialShapes.clover4Leaf)),
                      child: Icon(Icons.forum_outlined, size: 40, color: cs.onSecondaryContainer),
                    ),
                    const SizedBox(height: 16),
                    Text(_q.isEmpty ? 'No chats yet' : 'Nothing matches “$_q”', style: t.titleMedium),
                  ]),
                ),
              ),
            if (pinned.isNotEmpty) ..._section(context, 'Pinned', pinned),
            for (final e in groups.entries) ..._section(context, e.key, e.value),
            const SliverToBoxAdapter(child: SizedBox(height: 170)),
          ]),
        );
      },
    );
  }

  List<Widget> _section(BuildContext context, String title, List<Chat> list) {
    final cs = Theme.of(context).colorScheme;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 18, 16, 8),
          child: Text(title, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverList.list(children: [
          for (final (i, c) in list.indexed) ...[
            _ChatTile(chat: c, first: i == 0, last: i == list.length - 1 && engine.workersOf(c).isEmpty, onOpen: () => _open(c), onMenu: () => _menu(context, c)),
            for (final (j, w) in engine.workersOf(c).indexed)
              _ChatTile(chat: w, helper: true, first: false, last: i == list.length - 1 && j == engine.workersOf(c).length - 1, onOpen: () => _open(w), onMenu: () => _menu(context, w)),
          ],
        ]),
      ),
    ];
  }

  Future<void> _newProject(BuildContext context) async {
    final ctl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.create_new_folder_outlined),
        title: const Text('New project'),
        content: TextField(controller: ctl, autofocus: true, decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
        ],
      ),
    );
    if (ok == true && ctl.text.trim().isNotEmpty) {
      final p = engine.newProject(ctl.text);
      setState(() => _project = p.id);
    }
  }

  void _projectMenu(BuildContext context, Project p) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(p.name), subtitle: Text('workspace/${p.folder}')),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            title: const Text('Remove project'),
            subtitle: const Text('Its chats move to Scratch; files stay on the phone'),
            onTap: () { engine.deleteProject(p); setState(() => _project = null); Navigator.pop(ctx); },
          ),
        ]),
      ),
    );
  }

  void _menu(BuildContext context, Chat c) => showChatMenu(context, c, onRename: () => renameDialog(context, c));
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({required this.chat, required this.first, required this.last, required this.onOpen, required this.onMenu, this.helper = false});
  final Chat chat;
  final bool first, last, helper;
  final VoidCallback onOpen, onMenu;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final selected = engine.currentId == chat.id;
    final lastText = chat.items.lastWhere((i) => i.kind == 'assistant' || i.kind == 'user', orElse: () => Item(kind: 'note')).text;
    final preview = Engine.stripTools(lastText).replaceAll(RegExp(r'\s+'), ' ');
    final waiting = chat.items.any((i) => engine.approvalFor(i) != null);
    final r = BorderRadius.vertical(top: Radius.circular(first ? 24 : 6), bottom: Radius.circular(last ? 24 : 6));
    final (shape, color, icon) = switch (chat.status) {
      _ when waiting => (MaterialShapes.softBoom, cs.secondary, Icons.front_hand_rounded),
      'running' => (MaterialShapes.sunny, cs.primary, Icons.bolt_rounded),
      'paused' => (MaterialShapes.square, cs.secondary, Icons.pause_rounded),
      'error' => (MaterialShapes.square, cs.error, Icons.priority_high_rounded),
      'plan' => (MaterialShapes.pentagon, cs.secondary, Icons.map_outlined),
      'stalled' => (MaterialShapes.square, cs.tertiary, Icons.hourglass_disabled_rounded),
      'stopped' => (MaterialShapes.square, cs.tertiary, Icons.stop_circle_outlined),
      _ => (helper ? MaterialShapes.pill : MaterialShapes.cookie4Sided, cs.secondaryContainer, helper ? Icons.smart_toy_outlined : modeIcons[chat.mode] ?? Icons.chat_outlined),
    };
    final ink = const {'idle', 'done', 'interrupted', 'cancelled'}.contains(chat.status) ? cs.onSecondaryContainer : cs.surface;
    return Padding(
      padding: EdgeInsets.only(bottom: 2, left: helper ? 28 : 0),
      child: Material(
        color: selected ? cs.secondaryContainer : cs.surfaceContainerLow,
        borderRadius: r,
        child: InkWell(
          borderRadius: r,
          onTap: onOpen,
          onLongPress: onMenu,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
            child: Row(children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 500),
                curve: const SpringCurve(damping: .7),
                width: helper ? 36 : 44, height: helper ? 36 : 44,
                decoration: ShapeDecoration(color: color, shape: MaterialShapeBorder(shape: shape)),
                child: chat.status == 'running'
                    ? Padding(padding: const EdgeInsets.all(8), child: LoadingIndicator(color: cs.onPrimary))
                    : Icon(icon, size: 20, color: ink),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (chat.pinned) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.push_pin_rounded, size: 14, color: cs.primary)),
                    Expanded(child: Text(chat.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium)),
                    Text(_ago(chat.updated), style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                  const SizedBox(height: 2),
                  Text(
                    waiting ? 'Needs your OK' : chat.status == 'running' ? 'Working · ${modeLabels[chat.mode]}' : preview.isEmpty ? 'No messages yet' : preview,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: t.bodyMedium?.copyWith(color: waiting ? cs.secondary : cs.onSurfaceVariant),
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

String _ago(DateTime d) {
  final s = DateTime.now().difference(d);
  if (s.inMinutes < 1) return 'now';
  if (s.inHours < 1) return '${s.inMinutes}m';
  if (s.inDays < 1) return '${s.inHours}h';
  if (s.inDays < 7) return '${s.inDays}d';
  return '${d.day}/${d.month}';
}
