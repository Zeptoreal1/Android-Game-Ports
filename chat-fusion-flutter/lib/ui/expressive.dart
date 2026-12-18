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
  const ButtonGroup({super.key, required this.children});
  final List<GroupButton> children;
  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const SizedBox(width: 2),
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
  const _Segment({required this.b, required this.first, required this.last});
  final GroupButton b;
  final bool first, last;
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
        padding: EdgeInsets.symmetric(horizontal: _down ? 24 : 18),
        decoration: BoxDecoration(color: b.onPressed == null ? cs.onSurface.withValues(alpha: .12) : bg,
            borderRadius: BorderRadius.horizontal(left: l, right: r)),
        alignment: Alignment.center,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (b.icon != null) ...[Icon(b.icon, size: 18, color: fg), const SizedBox(width: 8)],
          Text(b.label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg)),
        ]),
      ),
    );
  }
}

/// Send ↔ stop button that morphs its shape: a circle to send, a rounded square while
/// ChatGPT works (stop), and it squishes under the finger.
class MorphSendButton extends StatefulWidget {
  const MorphSendButton({super.key, required this.running, required this.enabled, required this.onSend, required this.onStop});
  final bool running, enabled;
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
    final radius = _down ? 12.0 : widget.running ? 16.0 : 28.0;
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
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: on ? (widget.running ? cs.tertiaryContainer : cs.primary) : cs.onSurface.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              transitionBuilder: (c, a) => RotationTransition(turns: Tween(begin: .75, end: 1.0).animate(a), child: ScaleTransition(scale: a, child: c)),
              child: Icon(widget.running ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                  key: ValueKey(widget.running), size: 26,
                  color: on ? (widget.running ? cs.onTertiaryContainer : cs.onPrimary) : cs.onSurface.withValues(alpha: .38)),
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
