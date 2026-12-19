import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// Material 3 Expressive pieces that the Material library does not ship yet, built to the
/// spec: spring motion, connected button groups and a shape-morphing send/stop button.
/// (The loading indicator, shapes and button variants come from material_ui itself.)

/// A curve that follows a damped spring (M3 Expressive "spatial" springs).
class SpringCurve extends Curve {
  const SpringCurve({this.damping = 0.8, this.stiffness = 380});
  final double damping, stiffness;
  @override
  double transformInternal(double t) {
    final sim = SpringSimulation(SpringDescription.withDampingRatio(mass: 1, stiffness: stiffness, ratio: damping), 0, 1, 0);
    return sim.x(t * 0.6);
  }
}

const springFast = SpringCurve(damping: 0.9, stiffness: 1400);
const springDefault = SpringCurve(damping: 0.8, stiffness: 380);
const springBouncy = SpringCurve(damping: 0.6, stiffness: 500);

/// A connected button group (M3 Expressive): segments share small inner corners and full
/// outer corners; the pressed segment widens and its corners morph.
class ButtonGroup extends StatelessWidget {
  const ButtonGroup({super.key, required this.children, this.expand = false});
  final List<GroupButton> children;
  /// Share the full width equally (labels shrink with an ellipsis).
  final bool expand;
  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const SizedBox(width: 2),
        if (expand)
          Expanded(child: _Segment(b: children[i], first: i == 0, last: i == children.length - 1, compact: true))
        else
          _Segment(b: children[i], first: i == 0, last: i == children.length - 1),
      ],
    ]);
  }
}

class GroupButton {
  const GroupButton({required this.label, this.icon, required this.onPressed, this.primary = false, this.danger = false});
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary, danger;
}

class _Segment extends StatefulWidget {
  const _Segment({required this.b, required this.first, required this.last, this.compact = false});
  final GroupButton b;
  final bool first, last, compact;
  @override
  State<_Segment> createState() => _SegmentState();
}

class _SegmentState extends State<_Segment> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final b = widget.b;
    final bg = b.primary ? cs.primary : b.danger ? cs.errorContainer : cs.secondaryContainer;
    final fg = b.primary ? cs.onPrimary : b.danger ? cs.onErrorContainer : cs.onSecondaryContainer;
    const full = Radius.circular(24), inner = Radius.circular(8), pressed = Radius.circular(16);
    final l = widget.first ? full : (_down ? pressed : inner);
    final r = widget.last ? full : (_down ? pressed : inner);
    return GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: b.onPressed,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        curve: springBouncy,
        height: 48,
        padding: EdgeInsets.symmetric(horizontal: widget.compact ? 8 : (_down ? 24 : 18)),
        decoration: BoxDecoration(color: b.onPressed == null ? cs.onSurface.withValues(alpha: .12) : bg,
            borderRadius: BorderRadius.horizontal(left: l, right: r)),
        alignment: Alignment.center,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (b.icon != null) ...[Icon(b.icon, size: 18, color: fg), const SizedBox(width: 6)],
          Flexible(child: Text(b.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg))),
        ]),
      ),
    );
  }
}

/// Send ↔ stop button that morphs its shape: a circle to send, a rounded square while
/// ChatGPT works (stop), and it squishes under the finger.
class MorphSendButton extends StatefulWidget {
  const MorphSendButton({super.key, required this.running, required this.enabled, required this.onSend, required this.onStop, this.size = 56});
  final bool running, enabled;
  final double size;
  final VoidCallback onSend, onStop;
  @override
  State<MorphSendButton> createState() => _MorphSendButtonState();
}

class _MorphSendButtonState extends State<MorphSendButton> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = widget.running || widget.enabled;
    final z = widget.size;
    final radius = _down ? z * .22 : widget.running ? z * .3 : z / 2;
    return Semantics(
      button: true,
      label: widget.running ? 'Stop' : 'Send',
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: !on ? null : (widget.running ? widget.onStop : widget.onSend),
        child: AnimatedScale(
          scale: _down ? .92 : 1,
          duration: const Duration(milliseconds: 260),
          curve: springBouncy,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 420),
            curve: springBouncy,
            width: z,
            height: z,
            decoration: BoxDecoration(
              color: on ? (widget.running ? cs.secondaryContainer : cs.primary) : cs.onSurface.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              transitionBuilder: (c, a) => RotationTransition(turns: Tween(begin: .75, end: 1.0).animate(a), child: ScaleTransition(scale: a, child: c)),
              child: Icon(widget.running ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                  key: ValueKey(widget.running), size: z * .48,
                  color: on ? (widget.running ? cs.onSecondaryContainer : cs.onPrimary) : cs.onSurface.withValues(alpha: .38)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Slides and fades a child in with a spring the first time it appears.
class EnterSpring extends StatelessWidget {
  const EnterSpring({super.key, required this.child, this.fromRight = false});
  final Widget child;
  final bool fromRight;
  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 520),
      curve: springDefault,
      builder: (_, v, c) => Opacity(
        opacity: v.clamp(0, 1),
        child: Transform.translate(
          offset: Offset(fromRight ? (1 - v) * 24 : 0, (1 - v) * 14),
          child: Transform.scale(scale: .94 + .06 * v, alignment: fromRight ? Alignment.bottomRight : Alignment.bottomLeft, child: c),
        ),
      ),
      child: child,
    );
  }
}

/// M3 Expressive grouped list: segments with large outer and small inner corners.
class Group extends StatelessWidget {
  const Group({super.key, required this.title, required this.children, this.icon});
  final String title;
  final IconData? icon;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(children: [
            if (icon != null) Padding(padding: const EdgeInsets.only(right: 8), child: Icon(icon, size: 18, color: cs.primary)),
            Text(title, style: t.titleSmall?.copyWith(color: cs.primary)),
          ]),
        ),
        for (var i = 0; i < children.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Material(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.vertical(top: Radius.circular(i == 0 ? 24 : 6), bottom: Radius.circular(i == children.length - 1 ? 24 : 6)),
              clipBehavior: Clip.antiAlias,
              child: children[i],
            ),
          ),
      ]),
    );
  }
}

/// Ask / Auto / Off for one kind of action.
class AskAutoOff extends StatelessWidget {
  const AskAutoOff({super.key, required this.title, required this.subtitle, required this.value, required this.onChanged});
  final String title, subtitle, value;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: t.titleMedium),
        Text(subtitle, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'ask', label: Text('Ask'), icon: Icon(Icons.front_hand_outlined)),
              ButtonSegment(value: 'auto', label: Text('Auto'), icon: Icon(Icons.bolt_rounded)),
              ButtonSegment(value: 'off', label: Text('Off'), icon: Icon(Icons.block_rounded)),
            ],
            selected: {value},
            onSelectionChanged: (v) => onChanged(v.first),
          ),
        ),
      ]),
    );
  }
}

/// A status row: shaped icon (filled when ready), title, subtitle and an action.
class StatusTile extends StatelessWidget {
  const StatusTile({super.key, required this.icon, required this.title, required this.subtitle, required this.ok, this.action, this.onAction});
  final IconData icon;
  final String title, subtitle;
  final bool ok;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 450),
          curve: springBouncy,
          width: 42, height: 42,
          decoration: ShapeDecoration(color: ok ? cs.primary : cs.surfaceContainerHighest, shape: MaterialShapeBorder(shape: ok ? MaterialShapes.cookie6Sided : MaterialShapes.circle)),
          child: Icon(ok ? Icons.check_rounded : icon, size: 21, color: ok ? cs.onPrimary : cs.onSurfaceVariant),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.titleMedium),
            Text(subtitle, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        if (action != null) Padding(padding: const EdgeInsets.only(left: 8), child: FilledButton.tonal(onPressed: onAction, child: Text(action!))),
      ]),
    );
  }
}
