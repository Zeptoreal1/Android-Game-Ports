import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/diff.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';
import 'expressive.dart';
import 'steps.dart';

const modeIcons = {
  'normal': Icons.chat_bubble_outline_rounded, 'live': Icons.screen_share_outlined, 'always': Icons.all_inclusive_rounded, 'steer': Icons.alt_route_rounded,
  'parallel': Icons.account_tree_outlined, 'plan': Icons.map_outlined,
};
const modeBlurbs = {
  'normal': 'Answers and runs tools until the reply ends',
  'live': 'Sees your screen, talks with you, points and acts while you use the phone',
  'always': 'Works for hours: until the task is done, or for as long as you set (up to 24 h)',
  'steer': 'Keeps working; what you send redirects it at the next step',
  'parallel': 'Splits independent work across helper chats',
  'plan': 'Writes a plan first and waits for your approval',
};

// ------------------------------------------------------------------ glowing edge

/// A slowly turning glow around a pill-shaped child (the model chip). Presses scale it down.
class GlowEdge extends StatefulWidget {
  const GlowEdge({super.key, required this.child, this.radius = 20});
  final Widget child;
  final double radius;
  @override
  State<GlowEdge> createState() => _GlowEdgeState();
}

class _GlowEdgeState extends State<GlowEdge> with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat();
  bool _down = false;

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down ? .93 : 1,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: AnimatedBuilder(
          animation: _spin,
          builder: (context, child) => Container(
            padding: const EdgeInsets.all(1.4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              gradient: SweepGradient(
                transform: GradientRotation(_spin.value * 6.2832),
                colors: [cs.primary, cs.onSurface.withValues(alpha: .12), cs.tertiary, cs.onSurface.withValues(alpha: .12), cs.primary],
              ),
              boxShadow: [BoxShadow(color: cs.primary.withValues(alpha: .25), blurRadius: 14, spreadRadius: -2)],
            ),
            child: child,
          ),
          child: ClipRRect(borderRadius: BorderRadius.circular(widget.radius - 1.4), child: widget.child),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ modes

const workPresets = [0, 30, 60, 120, 240, 480, 720, 1440];

void showModeSheet(BuildContext context, Chat c) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ListenableBuilder(
      listenable: engine,
      builder: (ctx, _) {
        final cs = Theme.of(ctx).colorScheme, t = Theme.of(ctx).textTheme;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: c.mode == 'always' ? .86 : .66,
          maxChildSize: .95,
          builder: (ctx, sc) => ListView(controller: sc, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
            Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 4), child: Text('How it works', style: t.headlineSmall)),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
              child: Text(c.running ? 'Changes apply from the next step.' : 'For this chat. Set the default in Settings.',
                  style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ),
            for (final m in modes) ...[
              _ModeRow(chat: c, mode: m),
              if (m == 'always')
                AnimatedSize(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: c.mode == 'always' ? _WorkFor(chat: c) : const SizedBox(width: double.infinity),
                ),
              const SizedBox(height: 6),
            ],
          ]),
        );
      },
    ),
  );
}

class _ModeRow extends StatelessWidget {
  const _ModeRow({required this.chat, required this.mode});
  final Chat chat;
  final String mode;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final sel = chat.mode == mode;
    return Material(
      color: sel ? cs.secondaryContainer : cs.surfaceContainer,
      borderRadius: BorderRadius.circular(sel ? 26 : 18),
      child: InkWell(
        borderRadius: BorderRadius.circular(sel ? 26 : 18),
        onTap: () { HapticFeedback.selectionClick(); engine.setMode(chat, mode); },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              width: 44, height: 44,
              decoration: ShapeDecoration(color: sel ? cs.primary : cs.surfaceContainerHighest,
                  shape: MaterialShapeBorder(shape: sel ? MaterialShapes.cookie6Sided : MaterialShapes.circle)),
              child: Icon(modeIcons[mode], color: sel ? cs.onPrimary : cs.onSurfaceVariant, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(modeLabels[mode]!, style: t.titleMedium?.copyWith(color: sel ? cs.onSecondaryContainer : null)),
                Text(modeBlurbs[mode]!, style: t.bodySmall?.copyWith(color: sel ? cs.onSecondaryContainer : cs.onSurfaceVariant)),
              ]),
            ),
            AnimatedOpacity(opacity: sel ? 1 : 0, duration: const Duration(milliseconds: 180), child: Icon(Icons.check_rounded, color: cs.onSecondaryContainer)),
          ]),
        ),
      ),
    );
  }
}

/// Persistent: keep working until done (budget) or for a set time, up to 24 hours.
class _WorkFor extends StatelessWidget {
  const _WorkFor({required this.chat});
  final Chat chat;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final cur = chat.workMinutes;
    String label(int m) => m == 0 ? 'Until done' : fmtMinutes(m);
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(22)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.timer_outlined, size: 20, color: cs.primary),
          const SizedBox(width: 8),
          Text('Work for', style: t.titleSmall),
          const Spacer(),
          if (chat.running && chat.workUntil != null)
            Text('ends ${TimeOfDay.fromDateTime(chat.workUntil!).format(context)}', style: t.labelMedium?.copyWith(color: cs.primary)),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final m in workPresets)
            ChoiceChip(
              label: Text(label(m)),
              selected: cur == m,
              showCheckmark: false,
              shape: const StadiumBorder(),
              onSelected: (_) { HapticFeedback.selectionClick(); engine.setWorkMinutes(chat, m); },
            ),
          ChoiceChip(
            label: Text(!workPresets.contains(cur) ? fmtMinutes(cur) : 'Custom'),
            avatar: const Icon(Icons.tune_rounded, size: 18),
            selected: !workPresets.contains(cur),
            showCheckmark: false,
            shape: const StadiumBorder(),
            onSelected: (_) async {
              final m = await _customMinutes(context, cur == 0 ? 90 : cur);
              if (m != null) engine.setWorkMinutes(chat, m);
            },
          ),
        ]),
        const SizedBox(height: 10),
        Text(
          cur == 0
              ? 'Stops when ChatGPT says the task is done, or after ${engine.settings.alwaysBudget} continuations.'
              : 'Every time ChatGPT stops, the app sends "Continue working from where you left off…" with a checkpoint, until ${fmtMinutes(cur)} have passed. The app stays awake with a notification. Stop any time.',
          style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
        ),
      ]),
    );
  }
}

Future<int?> _customMinutes(BuildContext context, int start) {
  var v = start.clamp(15, 1440).toDouble();
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final t = Theme.of(ctx).textTheme;
      return AlertDialog(
        title: const Text('Work for'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(fmtMinutes(v.round()), style: t.displaySmall),
          const SizedBox(height: 12),
          Slider(value: v, min: 15, max: 1440, divisions: 95, onChanged: (x) => set(() => v = x)),
          Text('15 minutes to 24 hours', style: t.bodySmall),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, v.round()), child: const Text('Set')),
        ],
      );
    }),
  );
}

// ------------------------------------------------------------------ models

const effortIcons = {
  'Instant': Icons.bolt_rounded, 'Medium': Icons.psychology_outlined, 'High': Icons.psychology_rounded, 'Extra High': Icons.psychology_alt_rounded,
  'Default': Icons.bolt_rounded, 'Think': Icons.psychology_rounded,
};
const effortBlurbs = {
  'Instant': 'Answers straight away', 'Medium': 'Thinks briefly first', 'High': 'Thinks carefully. Best for most tool work',
  'Extra High': 'Thinks the longest. Slow but thorough', 'Default': 'Quick answers', 'Think': 'Takes time to reason',
};
const effortTime = {
  'Instant': 'usually seconds', 'Medium': 'usually under a minute', 'High': 'often a minute or more', 'Extra High': 'can take several minutes',
  'Default': 'usually seconds', 'Think': 'often a minute or more',
};
IconData modelIcon(String id) => switch (id) {
      'current' => Icons.auto_awesome_outlined,
      'instant' => Icons.bolt_rounded,
      'pro6' => Icons.workspace_premium_outlined,
      'luna' => Icons.nightlight_outlined,
      _ => Icons.auto_awesome_rounded,
    };
List<String> modelTags(ModelInfo m) => [
      if (m.id == 'current') 'Follows ChatGPT',
      if (m.id == 'instant' || m.id == 'luna') 'Fast',
      if (m.efforts.length > 2) 'Adjustable reasoning',
      if (m.id == 'pro6') 'Deepest',
      if (m.id == 'sol62') 'Newest',
    ];

void showModelSheet(BuildContext context, Chat c) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ListenableBuilder(
      listenable: engine,
      builder: (ctx, _) {
        final cs = Theme.of(ctx).colorScheme, t = Theme.of(ctx).textTheme;
        final m = modelById(c.model);
        final effort = m.efforts.contains(c.effort) ? c.effort : (m.efforts.isEmpty ? '' : m.efforts.first);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: .9,
          maxChildSize: .95,
          builder: (ctx, sc) => Column(children: [
            Expanded(
              child: ListView(controller: sc, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
                // The current choice, large.
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(28)),
                  child: Row(children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 400),
                      curve: Curves.easeOutBack,
                      width: 56, height: 56,
                      decoration: ShapeDecoration(color: cs.primary, shape: MaterialShapeBorder(shape: MaterialShapes.cookie9Sided)),
                      child: Icon(modelIcon(m.id), color: cs.onPrimary, size: 28),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: Text(effort.isEmpty ? m.label : '${m.label} · $effort', key: ValueKey('${m.id}$effort'),
                              style: t.titleLarge?.copyWith(color: cs.onPrimaryContainer)),
                        ),
                        const SizedBox(height: 2),
                        Text(effort.isEmpty ? m.blurb : '${effortBlurbs[effort] ?? m.blurb} · ${effortTime[effort] ?? ''}',
                            style: t.bodyMedium?.copyWith(color: cs.onPrimaryContainer)),
                      ]),
                    ),
                  ]),
                ),
                if (m.efforts.isNotEmpty) ...[
                  Padding(padding: const EdgeInsets.fromLTRB(8, 20, 8, 10), child: Text('Reasoning', style: t.titleMedium)),
                  EffortTrack(efforts: m.efforts, value: effort, onChanged: (e) { HapticFeedback.selectionClick(); engine.setModel(c, c.model, e); }),
                ],
                Padding(padding: const EdgeInsets.fromLTRB(8, 22, 8, 10), child: Text('Models', style: t.titleMedium)),
                for (final x in models)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _ModelCard(
                      model: x,
                      selected: x.id == c.model,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        engine.setModel(c, x.id, x.efforts.isEmpty ? '' : (x.efforts.contains(c.effort) ? c.effort : x.efforts[x.efforts.length > 2 ? 2 : 0]));
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                  child: Text('Chat Fusion picks the model on the ChatGPT page before each message. What you can use depends on your ChatGPT plan.',
                      style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ),
              ]),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SizedBox(width: double.infinity, height: 52, child: FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))),
              ),
            ),
          ]),
        );
      },
    ),
  );
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({required this.model, required this.selected, required this.onTap});
  final ModelInfo model;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: selected ? cs.secondaryContainer : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(selected ? 26 : 20),
        border: Border.all(color: selected ? cs.primary : Colors.transparent, width: 1.5),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(selected ? 26 : 20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                width: 44, height: 44,
                decoration: ShapeDecoration(color: selected ? cs.primary : cs.surfaceContainerHighest, shape: MaterialShapeBorder(shape: selected ? MaterialShapes.sunny : MaterialShapes.circle)),
                child: Icon(modelIcon(model.id), size: 22, color: selected ? cs.onPrimary : cs.onSurfaceVariant),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(model.label, style: t.titleMedium?.copyWith(color: selected ? cs.onSecondaryContainer : null)),
                  Text(model.blurb, style: t.bodySmall?.copyWith(color: selected ? cs.onSecondaryContainer : cs.onSurfaceVariant)),
                  if (modelTags(model).isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(spacing: 4, runSpacing: 4, children: [
                      for (final tag in modelTags(model))
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: (selected ? cs.surface : cs.surfaceContainerHighest).withValues(alpha: .7), borderRadius: BorderRadius.circular(8)),
                          child: Text(tag, style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                        ),
                    ]),
                  ],
                ]),
              ),
              AnimatedScale(
                scale: selected ? 1 : 0,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutBack,
                child: Icon(Icons.check_circle_rounded, color: cs.primary),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Reasoning effort as a track with a thumb that slides to the chosen level.
class EffortTrack extends StatelessWidget {
  const EffortTrack({super.key, required this.efforts, required this.value, required this.onChanged});
  final List<String> efforts;
  final String value;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final i = efforts.indexOf(value).clamp(0, efforts.length - 1);
    final n = efforts.length;
    return Column(children: [
      LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth / n;
        return GestureDetector(
          onHorizontalDragUpdate: (d) {
            final k = (d.localPosition.dx / w).floor().clamp(0, n - 1);
            if (efforts[k] != value) onChanged(efforts[k]);
          },
          child: Container(
            height: 76,
            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(26)),
            child: Stack(children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 340),
                curve: Curves.easeOutBack,
                left: i * w + 4, top: 4, bottom: 4, width: w - 8,
                child: Container(decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(22))),
              ),
              Row(children: [
                for (final (k, e) in efforts.indexed)
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(22),
                      onTap: () => onChanged(e),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        AnimatedScale(
                          scale: k == i ? 1.12 : 1,
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeOutBack,
                          child: Icon(effortIcons[e] ?? Icons.psychology_outlined, size: 22, color: k == i ? cs.onPrimary : cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 4),
                        Text(e, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelLarge?.copyWith(color: k == i ? cs.onPrimary : cs.onSurface)),
                      ]),
                    ),
                  ),
              ]),
            ]),
          ),
        );
      }),
      const SizedBox(height: 10),
      // How much thinking: a meter that fills with the level.
      Row(children: [
        Text('Speed', style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(width: 10),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: n <= 1 ? 1 : (i + 1) / n),
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 6),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text('Depth', style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    ]);
  }
}

// ------------------------------------------------------------------ chat menu

void showChatMenu(BuildContext context, Chat c, {void Function()? onRename}) {
  HapticFeedback.mediumImpact();
  final p = engine.projectOf(c);
  showModalBottomSheet(
    context: context,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme, t = Theme.of(ctx).textTheme;
      Widget row(IconData i, String label, VoidCallback on, {bool danger = false, String? sub}) => ListTile(
            leading: Icon(i, color: danger ? cs.error : cs.onSurfaceVariant),
            title: Text(label, style: danger ? TextStyle(color: cs.error) : null),
            subtitle: sub == null ? null : Text(sub),
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            onTap: () { Navigator.pop(ctx); on(); },
          );
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleLarge),
                Text('${p.name}${p.repo != null ? ' · ${p.repo}' : ''} · ${modeLabels[c.mode]}', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              ]),
            ),
            row(Icons.add_comment_outlined, 'New chat', () => engine.newChat(projectId: c.projectId)),
            row(Icons.open_in_browser_rounded, 'Open in ChatGPT', () => engine.showPage(c)),
            if (c.parent != null) row(Icons.arrow_upward_rounded, 'Back to lead chat', () => engine.open(engine.byId(c.parent)!)),
            // Helpers always sit under their lead, so pinning is offered on the lead only.
            if (c.parent == null) row(c.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, c.pinned ? 'Unpin' : 'Pin', () => engine.pin(c))
            else if (engine.byId(c.parent) case final lead?) row(lead.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, lead.pinned ? 'Unpin lead chat' : 'Pin lead chat', () => engine.pin(lead)),
            row(Icons.drive_file_rename_outline_rounded, 'Rename', () => onRename?.call()),
            if (engine.projects.length > 1) row(Icons.drive_file_move_outline, 'Move to project', () => _moveSheet(context, c)),
            if (p.repo != null) ...[
              row(Icons.difference_outlined, 'Changes since import', () async {
                try {
                  final ch = await engine.githubChanges(p);
                  if (!context.mounted) return;
                  final diffs = [for (final x in ch) await diffTextAsync(x.path, x.before, x.after, maxLines: 400)];
                  if (!context.mounted) return;
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => DiffPage(diffs: diffs, title: 'Changes in ${p.name}', root: p.folder)));
                } catch (e) {
                  engine.toast('$e');
                }
              }),
              row(Icons.merge_type_rounded, 'Open a pull request', () => showPullRequestSheet(context, p), sub: p.repo),
            ],
            row(Icons.delete_outline_rounded, 'Delete chat', () => confirmDeleteChat(context, c), danger: true),
            const SizedBox(height: 8),
          ]),
        ),
      );
    },
  );
}

/// Asks before deleting a chat (and says how many helpers go with it), then offers Undo.
Future<void> confirmDeleteChat(BuildContext context, Chat c) async {
  final helpers = engine.workersOf(c).length;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.delete_outline_rounded),
      title: const Text('Delete this chat?'),
      content: Text('"${c.title}"${helpers > 0 ? ' and its $helpers helper chat${helpers == 1 ? '' : 's'}' : ''} will be removed from Chat Fusion. '
          'The conversation on chatgpt.com and the project files are not touched.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
      ],
    ),
  );
  if (ok != true) return;
  final gone = engine.deleteChat(c);
  messenger?.showSnackBar(SnackBar(
    content: Text('Deleted "${c.title}"'),
    duration: const Duration(seconds: 8),
    action: SnackBarAction(label: 'Undo', onPressed: () => engine.restoreChats(gone)),
  ));
}

void _moveSheet(BuildContext context, Chat c) {
  final q = ValueNotifier('');
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .6,
      maxChildSize: .92,
      builder: (ctx, sc) => ValueListenableBuilder(
        valueListenable: q,
        builder: (ctx, query, _) {
          final list = engine.projects.where((p) => query.isEmpty || p.name.toLowerCase().contains(query.toLowerCase()) || (p.repo ?? '').toLowerCase().contains(query.toLowerCase())).toList();
          return ListView(controller: sc, children: [
            if (engine.projects.length > 6)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SearchBar(hintText: 'Find a project', leading: const Icon(Icons.search_rounded), elevation: const WidgetStatePropertyAll(0), onChanged: (v) => q.value = v),
              ),
            for (final p in list)
              ListTile(
                leading: Icon(p.repo != null ? Icons.cloud_outlined : Icons.folder_outlined),
                title: Text(p.name),
                subtitle: p.repo != null ? Text(p.repo!) : null,
                selected: p.id == c.projectId,
                onTap: () { c.projectId = p.id; engine.touch(c); Navigator.pop(ctx); },
              ),
            if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No project matches.', textAlign: TextAlign.center)),
          ]);
        },
      ),
    ),
  );
}

// Re-exported so screens can use the spring curves with this file alone.
const sheetSpring = springDefault;
