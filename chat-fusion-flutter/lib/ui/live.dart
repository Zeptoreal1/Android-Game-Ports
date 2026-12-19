import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../main.dart';

/// Above the composer in a Live Assist chat: start it, or, while it runs, what it is doing and
/// the same controls as the on-screen pill (watch, act, microphone, end).
class LiveBar extends StatelessWidget {
  const LiveBar({super.key, required this.chat});
  final Chat chat;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final on = live.on && live.chatId == chat.id;
    final elsewhere = live.on && live.chatId != chat.id;
    if (!on) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: cs.primaryContainer,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () async {
              HapticFeedback.mediumImpact();
              if (elsewhere) engine.endLive('switched chat');
              final r = await engine.startLive(chat);
              if (r['ok'] != true) engine.toast('${r['error'] ?? 'Live Assist did not start'}');
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(children: [
                Icon(Icons.screen_share_outlined, color: cs.onPrimaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(elsewhere ? 'Move Live Assist here' : 'Start Live Assist', style: t.titleSmall?.copyWith(color: cs.onPrimaryContainer)),
                    Text('Shares your screen${engine.settings.liveVoice ? ' and microphone' : ''} until you end it',
                        style: t.bodySmall?.copyWith(color: cs.onPrimaryContainer.withValues(alpha: .8))),
                  ]),
                ),
                Icon(Icons.arrow_forward_rounded, color: cs.onPrimaryContainer),
              ]),
            ),
          ),
        ),
      );
    }
    final status = live.heard.isNotEmpty ? '“${live.heard}”' : live.speaking ? 'Speaking' : chat.running ? 'Working' : live.status.isEmpty ? 'Listening' : live.status;
    Widget toggle(IconData onIcon, IconData offIcon, bool value, String key, String tip) => IconButton(
          tooltip: tip,
          onPressed: () { HapticFeedback.selectionClick(); engine.liveToggle(key); },
          style: IconButton.styleFrom(backgroundColor: value ? cs.surfaceContainerHighest : cs.tertiaryContainer, visualDensity: VisualDensity.compact),
          icon: Icon(value ? onIcon : offIcon, size: 20, color: value ? cs.onSurface : cs.onTertiaryContainer),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: ShapeDecoration(color: cs.surfaceContainerHigh, shape: const StadiumBorder()),
        child: Row(children: [
          _Dot(color: live.observing ? const Color(0xFF34C759) : const Color(0xFFFFB020)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(live.observing ? 'Live · sharing screen' : 'Live · paused', style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
            ]),
          ),
          toggle(Icons.visibility_outlined, Icons.visibility_off_outlined, live.observing, 'observe', live.observing ? 'Pause watching' : 'Resume watching'),
          toggle(Icons.back_hand_outlined, Icons.do_not_touch_outlined, live.interactive, 'interact', live.interactive ? 'Turn actions off' : 'Turn actions on'),
          toggle(Icons.mic_none_rounded, Icons.mic_off_outlined, !live.muted, 'mute', live.muted ? 'Unmute' : 'Mute'),
          const SizedBox(width: 2),
          IconButton(
            tooltip: 'End Live Assist',
            onPressed: () { HapticFeedback.mediumImpact(); engine.endLive(); },
            style: IconButton.styleFrom(backgroundColor: const Color(0xFFE5484D), visualDensity: VisualDensity.compact),
            icon: const Icon(Icons.stop_rounded, size: 20, color: Colors.white),
          ),
        ]),
      ),
    );
  }
}

class _Dot extends StatefulWidget {
  const _Dot({required this.color});
  final Color color;
  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  @override
  void dispose() { _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 1.0, end: .35).animate(_c),
        child: Container(width: 10, height: 10, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
      );
}
