import 'package:material_ui/material_ui.dart';

import '../main.dart';
import 'expressive.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const seeds = [0xFF486F9D, 0xFF6750A4, 0xFF006A60, 0xFF8B5000, 0xFFB3261E, 0xFF1F7A4D, 0xFF7D5260, 0xFF4A6363];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final s = engine.settings, cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
        Widget group(String title, List<Widget> children) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 8), child: Text(title, style: t.titleSmall?.copyWith(color: cs.primary))),
                // M3 Expressive list: segments with large outer and small inner corners.
                for (var i = 0; i < children.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Material(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(i == 0 ? 24 : 6),
                        bottom: Radius.circular(i == children.length - 1 ? 24 : 6),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: children[i],
                    ),
                  ),
              ]),
            );
        Widget mode(String title, String sub, String value, void Function(String) set) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.titleMedium),
                Text(sub, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [ButtonSegment(value: 'ask', label: Text('Ask')), ButtonSegment(value: 'auto', label: Text('Auto')), ButtonSegment(value: 'off', label: Text('Off'))],
                  selected: {value},
                  onSelectionChanged: (v) => engine.update((x) => set(v.first)),
                ),
              ]),
            );
        return Scaffold(
          body: CustomScrollView(slivers: [
            SliverAppBar.large(title: const Text('Settings')),
            SliverList.list(children: [
              group('Appearance', [
                SwitchListTile(title: const Text('Dark theme'), value: s.dark, onChanged: (v) => engine.update((x) => x.dark = v)),
                SwitchListTile(title: const Text('Wallpaper colours'), subtitle: const Text('Material You: match your phone\'s colours'),
                    value: s.dynamicColor, onChanged: (v) => engine.update((x) => x.dynamicColor = v)),
                AnimatedSize(
                  duration: const Duration(milliseconds: 380),
                  curve: springDefault,
                  child: s.dynamicColor ? const SizedBox(width: double.infinity) : Padding(
                    padding: const EdgeInsets.all(16),
                    child: Wrap(spacing: 10, runSpacing: 10, children: [
                      for (final c in seeds) _Swatch(color: Color(c), selected: s.seed == c, onTap: () => engine.update((x) => x.seed = c)),
                    ]),
                  ),
                ),
              ]),
              group('Tools', [
                SwitchListTile(title: const Text('Read files'), subtitle: const Text('Read and search the project folder'), value: s.read, onChanged: (v) => engine.update((x) => x.read = v)),
                mode('Write files', 'Create and change files in the project', s.write, (v) => s.write = v),
                mode('Run commands', 'Android shell, no root', s.exec, (v) => s.exec = v),
                SwitchListTile(title: const Text('Session finish'), subtitle: const Text('ChatGPT says when a task is done'), value: s.finish, onChanged: (v) => engine.update((x) => x.finish = v)),
              ]),
              group('ChatGPT', [
                SwitchListTile(title: const Text('Switch to Instant at the usage limit'), subtitle: const Text('And back when your usage returns'),
                    value: s.autoInstant, onChanged: (v) => engine.update((x) => x.autoInstant = v)),
                ListTile(
                  title: const Text('Tool rounds per message'),
                  subtitle: Text(s.maxRounds == 0 ? 'No limit' : '${s.maxRounds}'),
                  trailing: SizedBox(
                    width: 160,
                    child: Slider(value: s.maxRounds.toDouble(), min: 0, max: 100, divisions: 20,
                        onChanged: (v) => engine.update((x) => x.maxRounds = v.round())),
                  ),
                ),
                ListTile(
                  title: const Text('Signed in'),
                  subtitle: Text(s.signedIn ? 'Yes' : 'No — sign in from the menu'),
                  trailing: s.signedIn ? TextButton(onPressed: () => engine.update((x) => x.signedIn = false), child: const Text('Reset')) : null,
                ),
              ]),
              group('About', [
                const ListTile(
                  title: Text('Chat Fusion 4.0 (Flutter preview)'),
                  subtitle: Text('Merges Chat On Steroids and Codex ChatGPT Web (both MIT). Independent and unofficial; not affiliated with OpenAI.'),
                ),
              ]),
              const SizedBox(height: 32),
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
    final cs = ColorScheme.fromSeed(seedColor: color, dynamicSchemeVariant: DynamicSchemeVariant.expressive);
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
