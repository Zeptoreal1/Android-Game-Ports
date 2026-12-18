import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../main.dart';
import 'chat.dart' show modeIcons, modeBlurbs;
import 'expressive.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const seeds = [0xFF486F9D, 0xFF6750A4, 0xFF006A60, 0xFF8B5000, 0xFF9C4146, 0xFF3F6837, 0xFF7D5260, 0xFF4A6363];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final s = engine.settings, cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
        Widget slider(String title, String value, double v, double min, double max, int div, ValueChanged<double> on) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [Expanded(child: Text(title, style: t.titleMedium)), Text(value, style: t.labelLarge?.copyWith(color: cs.primary))]),
                Slider(value: v.clamp(min, max), min: min, max: max, divisions: div, onChanged: on),
              ]),
            );
        return Scaffold(
          backgroundColor: cs.surface,
          body: CustomScrollView(slivers: [
            SliverAppBar.large(title: const Text('Settings'), backgroundColor: cs.surface),
            SliverList.list(children: [
              Group(title: 'ChatGPT account', icon: Icons.account_circle_outlined, children: [
                StatusTile(
                  icon: Icons.login_rounded,
                  title: s.signedIn ? 'Signed in' : 'Not signed in',
                  subtitle: "Your ChatGPT sign-in stays in the app's web storage on this phone; the app never reads or sends it.",
                  ok: s.signedIn,
                  action: s.signedIn ? 'Open' : 'Sign in',
                  onAction: () => engine.showPage(null),
                ),
                SwitchListTile(title: const Text('Switch to Instant at the usage limit'), subtitle: const Text('And back when your usage returns'),
                    value: s.autoInstant, onChanged: (v) => engine.update((x) => x.autoInstant = v)),
              ]),
              Group(title: 'How tasks run', icon: Icons.all_inclusive_rounded, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Default mode for new chats', style: t.titleMedium),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final m in modes)
                        ChoiceChip(
                          avatar: Icon(modeIcons[m], size: 18),
                          label: Text(modeLabels[m]!),
                          selected: s.defaultMode == m,
                          shape: const StadiumBorder(),
                          onSelected: (_) => engine.update((x) => x.defaultMode = m),
                        ),
                    ]),
                    const SizedBox(height: 8),
                    Text(modeBlurbs[s.defaultMode]!, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
                slider('Persistent continuations per task', '${s.alwaysBudget}', s.alwaysBudget.toDouble(), 1, 100, 99, (v) => engine.update((x) => x.alwaysBudget = v.round())),
                slider('Retries after a connection problem', '${s.retryLimit}', s.retryLimit.toDouble(), 0, 10, 10, (v) => engine.update((x) => x.retryLimit = v.round())),
                slider('Time budget per task', s.taskMinutes == 0 ? 'None' : '${s.taskMinutes} min', s.taskMinutes.toDouble(), 0, 240, 48,
                    (v) => engine.update((x) => x.taskMinutes = v.round())),
                slider('Tool rounds per message', s.maxRounds == 0 ? 'No limit' : '${s.maxRounds}', s.maxRounds.toDouble(), 0, 100, 20,
                    (v) => engine.update((x) => x.maxRounds = v.round())),
              ]),
              Group(title: 'What ChatGPT may do', icon: Icons.shield_outlined, children: [
                SwitchListTile(title: const Text('Read files'), subtitle: const Text('Read and search the project folder'), value: s.read, onChanged: (v) => engine.update((x) => x.read = v)),
                AskAutoOff(title: 'Write files', subtitle: 'Create and change files in the project', value: s.write, onChanged: (v) => engine.update((x) => x.write = v)),
                AskAutoOff(title: 'Run commands', subtitle: 'Android shell, no root', value: s.exec, onChanged: (v) => engine.update((x) => x.exec = v)),
                SwitchListTile(
                  title: const Text('Come back when done'),
                  subtitle: const Text('After ChatGPT works in other apps, return to Chat Fusion when the task ends'),
                  value: s.returnToApp,
                  onChanged: (v) => engine.update((x) => x.returnToApp = v),
                ),
                AskAutoOff(title: 'See the screen', subtitle: 'Screenshots and on-screen elements', value: s.phoneSee, onChanged: (v) => engine.update((x) => x.phoneSee = v)),
                AskAutoOff(title: 'Control the phone', subtitle: 'Tap, swipe, type, open apps', value: s.phoneAct, onChanged: (v) => engine.update((x) => x.phoneAct = v)),
                AskAutoOff(title: 'Phone files', subtitle: 'Shared storage (/sdcard); deleting always asks', value: s.files, onChanged: (v) => engine.update((x) => x.files = v)),
                AskAutoOff(title: 'Shizuku commands', subtitle: 'Shell-user commands through Shizuku', value: s.shizuku, onChanged: (v) => engine.update((x) => x.shizuku = v)),
                SwitchListTile(title: const Text('Helper chats'), subtitle: const Text('Let ChatGPT start parallel helpers'), value: s.workers, onChanged: (v) => engine.update((x) => x.workers = v)),
                SwitchListTile(title: const Text('Build tools'), subtitle: const Text('Let ChatGPT create custom tools (you approve each)'), value: s.makeTools, onChanged: (v) => engine.update((x) => x.makeTools = v)),
                SwitchListTile(title: const Text('Restyle the app'), subtitle: const Text('theme_set: ChatGPT may pick the accent colour'), value: s.themeTool, onChanged: (v) => engine.update((x) => x.themeTool = v)),
                SwitchListTile(title: const Text('Session finish'), subtitle: const Text('ChatGPT says when a task is done (needed for Persistent)'), value: s.finish, onChanged: (v) => engine.update((x) => x.finish = v)),
              ]),
              Group(title: 'Appearance', icon: Icons.palette_outlined, children: [
                SwitchListTile(title: const Text('Dark theme'), value: s.dark, onChanged: (v) => engine.update((x) => x.dark = v)),
                SwitchListTile(title: const Text('Wallpaper colours'), subtitle: const Text("Material You: match your phone's colours"),
                    value: s.dynamicColor, onChanged: (v) => engine.update((x) => x.dynamicColor = v)),
                AnimatedSize(
                  duration: const Duration(milliseconds: 380),
                  curve: springDefault,
                  child: s.dynamicColor
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.all(16),
                          child: Wrap(spacing: 10, runSpacing: 10, children: [
                            for (final c in seeds) _Swatch(color: Color(c), selected: s.seed == c, onTap: () => engine.update((x) => x.seed = c)),
                          ]),
                        ),
                ),
              ]),
              const Group(title: 'About', icon: Icons.info_outline_rounded, children: [
                ListTile(
                  title: Text('Chat Fusion 4.1'),
                  subtitle: Text("Merges Chat On Steroids and Codex ChatGPT Web (both MIT). Independent and unofficial; not affiliated with OpenAI. Use it within your ChatGPT plan's terms and limits."),
                ),
              ]),
              const SizedBox(height: 120),
            ]),
          ]),
        );
      },
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.selected, required this.onTap});
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = ColorScheme.fromSeed(seedColor: color, dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 420),
        curve: springBouncy,
        width: 56, height: 56,
        decoration: ShapeDecoration(color: cs.primary, shape: MaterialShapeBorder(shape: selected ? MaterialShapes.cookie9Sided : MaterialShapes.circle)),
        child: selected ? Icon(Icons.check_rounded, color: cs.onPrimary) : null,
      ),
    );
  }
}
