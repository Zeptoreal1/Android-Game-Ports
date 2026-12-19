import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/native.dart';
import '../main.dart';
import 'expressive.dart';
import 'look.dart';
import 'sidebar.dart';

/// Phone control, screenshots, Shizuku, phone files, persistent mode, voice and Android permissions.
class PhoneScreen extends StatefulWidget {
  const PhoneScreen({super.key});
  @override
  State<PhoneScreen> createState() => _PhoneScreenState();
}

class _PhoneScreenState extends State<PhoneScreen> {
  Map<String, dynamic> perms = {};
  Map<String, dynamic>? bench;
  bool benching = false;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _refresh();
    _sub = Native.events.where((e) => e.type == 'resume' || e.type == 'permsChanged').listen((_) => _refresh());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    await engine.refreshPhone();
    final p = await Native.json('permStatus');
    if (mounted) setState(() => perms = p);
  }

  Future<void> _bench() async {
    setState(() { benching = true; bench = null; });
    final r = await engine.benchmarkScreenshots();
    if (mounted) setState(() { benching = false; bench = r; });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final s = engine.settings, cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
        final on = engine.phone['enabled'] == true;
        final shz = engine.shz;
        return Scaffold(
          backgroundColor: surfaceOf(context),
          body: RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(slivers: [
              SliverAppBar.large(leading: const SidebarButton(), title: const Text('Phone'), backgroundColor: surfaceOf(context), actions: [
                IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
              ]),
              SliverList.list(children: [
                _Hero(on: on),
                Group(title: 'Control', icon: Icons.touch_app_outlined, children: [
                  StatusTile(
                    icon: Icons.accessibility_new_rounded,
                    title: on ? 'Phone control is on' : 'Phone control is off',
                    subtitle: on
                        ? 'ChatGPT can see the screen and act, within the permissions in Settings.'
                        : 'Turn on "Chat Fusion 4 phone control" under Accessibility → Installed apps (not the older Chat Fusion app entry). Android shows its own warning; the service only acts while a chat asks it to.',
                    ok: on,
                    action: on ? 'Settings' : 'Turn on',
                    onAction: () => Native.raw('openAccessibilitySettings'),
                  ),
                  StatusTile(
                    icon: Icons.terminal_rounded,
                    title: shz['granted'] == true ? 'Shizuku connected' : shz['running'] == true ? 'Shizuku is running' : shz['installed'] == true ? 'Shizuku is not running' : 'Shizuku not installed',
                    subtitle: shz['granted'] == true
                        ? 'shizuku_exec runs as the ${shz['as'] ?? 'shell'} user (uid ${shz['uid'] ?? '?'}).'
                        : 'Shizuku lets ChatGPT run shell-user commands (input, am, pm, settings) without root. Start it in the Shizuku app, then allow Chat Fusion.',
                    ok: shz['granted'] == true,
                    action: shz['granted'] == true ? null : shz['running'] == true ? 'Allow' : shz['installed'] == true ? 'Open' : null,
                    onAction: shz['running'] == true
                        ? () => Native.raw('shizukuRequest')
                        : () => Native.raw('openPackage', ['moe.shizuku.privileged.api']),
                  ),
                  StatusTile(
                    icon: Icons.folder_open_rounded,
                    title: files['granted'] == true ? 'Phone files: allowed' : 'Phone files: off',
                    subtitle: files['supported'] == false
                        ? 'Needs Android 11 or newer.'
                        : 'All files access lets phone_files list, read and write /sdcard. Android/data stays off-limits; deleting always asks.',
                    ok: files['granted'] == true,
                    action: files['granted'] == true ? 'Change' : 'Allow',
                    onAction: () => Native.raw('sdGrant'),
                  ),
                ]),
                Group(title: 'Screenshots', icon: Icons.screenshot_monitor_rounded, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Latency benchmark', style: t.titleMedium),
                      const SizedBox(height: 4),
                      Text('Takes 5 real screenshots the old way (new thread each time, 150 ms wait) and 5 the new way (shared thread, 40 ms wait, faster encode), 1.1 s apart because Android allows about one per second.',
                          style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                      const SizedBox(height: 14),
                      if (bench != null) _BenchResult(r: bench!),
                      const SizedBox(height: 10),
                      FilledButton.tonalIcon(
                        onPressed: !on || benching ? null : _bench,
                        icon: benching ? const SizedBox(width: 18, height: 18, child: LoadingIndicator()) : const Icon(Icons.speed_rounded),
                        label: Text(benching ? 'Measuring…' : on ? 'Run benchmark' : 'Turn on phone control first'),
                      ),
                    ]),
                  ),
                ]),
                Group(title: 'Background', icon: Icons.bolt_rounded, children: [
                  SwitchListTile(
                    title: const Text('Keep the app alive'),
                    subtitle: const Text('A notification keeps Chat Fusion running so tasks and the MCP server continue with the screen off'),
                    value: s.persistent,
                    onChanged: (v) {
                      engine.update((x) => x.persistent = v);
                      Native.raw('persistent', [v]);
                    },
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 380),
                    curve: springDefault,
                    child: !s.persistent
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text('Check-ins', style: t.titleMedium)),
                                Text(s.checkinMin == 0 ? 'Off' : 'Every ${s.checkinMin} min', style: t.labelLarge?.copyWith(color: cs.primary)),
                              ]),
                              Text('When nothing is running, ChatGPT looks over your chats and notifies you only if something is worth saying.',
                                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                              Slider(value: s.checkinMin.toDouble().clamp(0, 240), min: 0, max: 240, divisions: 16,
                                  onChanged: (v) => engine.update((x) => x.checkinMin = v.round())),
                            ]),
                          ),
                  ),
                  SwitchListTile(
                    title: const Text('Floating bubble'),
                    subtitle: const Text('Ask ChatGPT about any screen, with a screenshot, from a bubble over other apps'),
                    value: s.bubble,
                    onChanged: (v) {
                      engine.update((x) => x.bubble = v);
                      Native.raw('bubble', [v]);
                    },
                  ),
                ]),
                Group(title: 'Voice', icon: Icons.graphic_eq_rounded, children: [
                  SwitchListTile(
                    title: const Text('Read replies aloud'),
                    subtitle: const Text("Uses the phone's text-to-speech; the mic button in a chat dictates"),
                    value: s.speakReplies,
                    onChanged: (v) {
                      engine.update((x) => x.speakReplies = v);
                      if (!v) Native.raw('stopSpeaking');
                    },
                  ),
                ]),
                Group(title: 'Android permissions', icon: Icons.verified_user_outlined, children: [
                  for (final (key, icon, title, sub) in const [
                    ('mic', Icons.mic_none_rounded, 'Microphone', 'Voice input'),
                    ('notifications', Icons.notifications_none_rounded, 'Notifications', 'Finished tasks, check-ins, keeping the app alive'),
                    ('battery', Icons.battery_saver_outlined, 'No battery limits', 'Keeps long tasks alive in the background'),
                  ])
                    StatusTile(
                      icon: icon, title: title, subtitle: sub, ok: perms[key] == true,
                      action: perms[key] == true ? null : 'Allow',
                      onAction: () => Native.raw('permRequest', [key]),
                    ),
                ]),
                const SizedBox(height: 120),
              ]),
            ]),
          ),
        );
      },
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.on});
  final bool on;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: on ? cs.primaryContainer : cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(32)),
        child: Row(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            curve: springBouncy,
            width: 64, height: 64,
            decoration: ShapeDecoration(
              color: on ? cs.primary : cs.surfaceContainerHighest,
              shape: MaterialShapeBorder(shape: on ? MaterialShapes.sunny : MaterialShapes.pill),
            ),
            child: Icon(on ? Icons.smartphone_rounded : Icons.phonelink_off_rounded, color: on ? cs.onPrimary : cs.onSurfaceVariant, size: 30),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(on ? 'ChatGPT can use this phone' : 'Give ChatGPT hands', style: t.titleLarge?.copyWith(color: on ? cs.onPrimaryContainer : cs.onSurface)),
              const SizedBox(height: 4),
              Text(on ? 'See, tap, swipe, type and open apps — each step shows here and can be stopped from the notification bar.'
                      : 'Turn on phone control to let chats see the screen and act for you.',
                  style: t.bodyMedium?.copyWith(color: on ? cs.onPrimaryContainer : cs.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _BenchResult extends StatelessWidget {
  const _BenchResult({required this.r});
  final Map<String, dynamic> r;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    if (r['ok'] != true) return Text('Benchmark failed: ${r['error']}', style: t.bodyMedium?.copyWith(color: cs.error));
    final b = (r['beforeMedian'] as num).toInt(), a = (r['afterMedian'] as num).toInt();
    final pct = b == 0 ? 0 : ((b - a) * 100 / b).round();
    Widget col(String label, int ms, List l, Color bg, Color fg) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: t.labelLarge?.copyWith(color: fg)),
              Text('$ms ms', style: t.headlineSmall?.copyWith(color: fg, fontWeight: FontWeight.w600)),
              Text('median · ${l.join(', ')}', style: t.bodySmall?.copyWith(color: fg)),
            ]),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        col('Before', b, r['beforeMs'] as List, cs.surfaceContainerHighest, cs.onSurface),
        const SizedBox(width: 8),
        col('After', a, r['afterMs'] as List, cs.secondaryContainer, cs.onSecondaryContainer),
      ]),
      const SizedBox(height: 8),
      Text(pct >= 0 ? '$pct% faster on this phone' : '${-pct}% slower on this phone', style: t.titleSmall?.copyWith(color: cs.primary)),
    ]);
  }
}
