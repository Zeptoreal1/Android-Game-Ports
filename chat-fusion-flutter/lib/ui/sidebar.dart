import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';
import 'expressive.dart';
import 'look.dart';
import 'shell.dart';
import 'learn.dart';

/// The shell's Scaffold, so any screen's menu button can open the sidebar.
final shellKey = GlobalKey<ScaffoldState>();
void openSidebar() {
  HapticFeedback.selectionClick();
  shellKey.currentState?.openDrawer();
}

/// A menu button that opens the sidebar (the leading button of every top-level screen).
class SidebarButton extends StatelessWidget {
  const SidebarButton({super.key});
  @override
  Widget build(BuildContext context) => HighlightTarget(
        id: 'sidebar',
        child: IconButton(tooltip: 'Toggle sidebar', onPressed: openSidebar, icon: const Icon(Icons.view_sidebar_outlined)),
      );
}

/// Chat On Steroids' sidebar, for a phone: brand and search, the primary links, the chat list
/// with live status, and Settings with the connection capsule at the bottom.
class Sidebar extends StatefulWidget {
  const Sidebar({super.key});
  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  bool _chatsOpen = true;

  void _go(int i) {
    HapticFeedback.selectionClick();
    Navigator.of(context).pop();
    if (engine.shownPage != null) engine.hidePage();
    tab.value = i;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final width = (MediaQuery.sizeOf(context).width * .84).clamp(260.0, 340.0);
    return Drawer(
      width: width,
      backgroundColor: cs.surfaceContainerLow,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(24))),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([engine, tab]),
          builder: (context, _) {
            final chats = engine.chats.where((c) => c.parent == null).toList()
              ..sort((a, b) => b.updated.compareTo(a.updated));
            final waiting = engine.approvals.length;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
                child: Row(children: [
                  Expanded(child: Text('Chat Fusion', style: t.titleMedium?.copyWith(fontSize: 17, letterSpacing: -.4))),
                  IconButton(tooltip: 'Search chats', onPressed: () => _go(1), icon: const Icon(Icons.search_rounded)),
                ]),
              ),
              _Link(icon: Icons.edit_square, label: 'New chat', id: 'sidebar.new', onTap: () {
                engine.newChat();
                _go(0);
              }),
              _Link(icon: Icons.forum_outlined, label: 'All chats', id: 'tab.chats', selected: tab.value == 1, onTap: () => _go(1)),
              _Link(icon: Icons.folder_outlined, label: 'Space', id: 'tab.space', selected: tab.value == 2, onTap: () => _go(2)),
              _Link(icon: Icons.phone_android_outlined, label: 'Phone', id: 'tab.phone', selected: tab.value == 3, onTap: () => _go(3)),
              _Link(icon: Icons.school_outlined, label: 'Learn to code', id: 'sidebar.learn', onTap: () {
                final nav = Navigator.of(context)..pop();
                nav.push(MaterialPageRoute<void>(builder: (_) => const LearnScreen()));
              }),
              _Link(icon: Icons.extension_outlined, label: 'Tools', id: 'tab.tools', selected: tab.value == 4, onTap: () => _go(4)),
              const SizedBox(height: 10),
              InkWell(
                onTap: () => setState(() => _chatsOpen = !_chatsOpen),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 16, 6),
                  child: Row(children: [
                    Text('Chats', style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: _chatsOpen ? .25 : 0,
                      duration: const Duration(milliseconds: 130),
                      child: Icon(Icons.chevron_right_rounded, size: 16, color: cs.onSurfaceVariant),
                    ),
                    const Spacer(),
                    if (waiting > 0) _Count(n: waiting, color: cs.primary, ink: cs.onPrimary),
                  ]),
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: !_chatsOpen
                      ? const SizedBox.expand()
                      : chats.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(22, 6, 22, 0),
                              child: Text('No chats yet.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                              itemCount: chats.length,
                              itemBuilder: (context, i) => EnterSpring(
                                key: ValueKey(chats[i].id),
                                child: _ChatRow(chat: chats[i], selected: tab.value == 0 && engine.currentId == chats[i].id, onTap: () {
                                  engine.open(chats[i]);
                                  _go(0);
                                }),
                              ),
                            ),
                ),
              ),
              Divider(height: 1, color: cs.outlineVariant),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 12, 10),
                child: Row(children: [
                  Expanded(child: _Link(icon: Icons.settings_outlined, label: 'Settings', id: 'tab.settings', selected: tab.value == 5, onTap: () => _go(5), inset: 0)),
                  const SizedBox(width: 8),
                  const _Capsule(),
                ]),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({required this.icon, required this.label, required this.onTap, required this.id, this.selected = false, this.inset = 10});
  final IconData icon;
  final String label, id;
  final VoidCallback onTap;
  final bool selected;
  final double inset;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return HighlightTarget(
      id: id,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: inset, vertical: 1),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: const SpringCurve(damping: .8),
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: selected ? cs.surfaceContainerHighest : Colors.transparent,
                borderRadius: BorderRadius.circular(selected ? 22 : 12),
              ),
              child: Row(children: [
                Icon(icon, size: 20, color: selected ? cs.onSurface : cs.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(child: Text(label, style: t.bodyMedium?.copyWith(fontWeight: selected ? FontWeight.w600 : FontWeight.w500))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({required this.chat, required this.selected, required this.onTap});
  final Chat chat;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final waiting = chat.items.any((i) => engine.approvalFor(i) != null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: const SpringCurve(damping: .8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? cs.surfaceContainerHighest : Colors.transparent,
              borderRadius: BorderRadius.circular(selected ? 22 : 12),
            ),
            child: Row(children: [
              Expanded(child: Text(chat.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: t.bodyMedium?.copyWith(color: selected ? cs.onSurface : cs.onSurfaceVariant, fontWeight: selected ? FontWeight.w600 : FontWeight.w400))),
              if (waiting) Icon(Icons.front_hand_rounded, size: 15, color: cs.primary)
              else if (chat.running) const LiveDot(busy: true)
              else if (chat.mode == 'live') Icon(Icons.graphic_eq_rounded, size: 15, color: cs.onSurfaceVariant),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.n, required this.color, required this.ink});
  final int n;
  final Color color, ink;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: ShapeDecoration(shape: const StadiumBorder(), color: color),
        child: Text('$n', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: ink, fontWeight: FontWeight.w700)),
      );
}

/// The connection capsule: which AI the app talks to and whether it is connected.
class _Capsule extends StatelessWidget {
  const _Capsule();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final api = engine.useApi;
    final ok = api || engine.settings.signedIn;
    final label = api ? 'API' : ok ? 'ChatGPT' : 'Connect';
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: cs.outlineVariant)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.of(context).pop();
          if (!ok) { engine.showPage(null); } else { tab.value = 5; }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: ok ? const Color(0xFF63C795) : cs.error)),
            const SizedBox(width: 8),
            Text(label, style: t.labelLarge),
          ]),
        ),
      ),
    );
  }
}

/// Chat On Steroids' live status dot: green when ready, blinking while busy (1.1 s).
class LiveDot extends StatefulWidget {
  const LiveDot({super.key, this.busy = false, this.color});
  final bool busy;
  final Color? color;
  @override
  State<LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<LiveDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  @override
  void initState() {
    super.initState();
    if (widget.busy) _c.repeat();
  }

  @override
  void didUpdateWidget(LiveDot old) {
    super.didUpdateWidget(old);
    if (widget.busy && !_c.isAnimating) _c.repeat();
    if (!widget.busy && _c.isAnimating) { _c.stop(); _c.value = 0; }
  }

  @override
  void dispose() { _c.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = widget.color ?? (widget.busy ? cs.primary : const Color(0xFF63C795));
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) {
        // opacity 1 → .25 → 1, eased (Chat On Steroids' "blink").
        final v = _c.value;
        final o = widget.busy ? 1 - .75 * Curves.easeInOut.transform(v < .5 ? v * 2 : 2 - v * 2) : 1.0;
        return Opacity(opacity: o, child: Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: color)));
      },
    );
  }
}
