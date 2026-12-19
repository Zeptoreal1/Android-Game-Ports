import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/native.dart';
import '../main.dart';
import 'chat.dart' show modeIcons, modeBlurbs;
import 'expressive.dart';
import 'look.dart';
import 'gallery.dart';
import 'sidebar.dart';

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
          backgroundColor: surfaceOf(context),
          body: CustomScrollView(slivers: [
            SliverAppBar.large(leading: const SidebarButton(), title: const Text('Settings'), backgroundColor: surfaceOf(context)),
            // Built in full (not lazily), so app_highlight can scroll to any section.
            SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              HighlightTarget(id: 'settings.account', child: Group(title: 'ChatGPT account', icon: Icons.account_circle_outlined, children: [
                StatusTile(
                  icon: Icons.login_rounded,
                  title: s.signedIn ? 'Signed in' : 'Not signed in',
                  subtitle: "Your ChatGPT sign-in stays in the app's web storage on this phone; the app never reads or sends it.",
                  ok: s.signedIn,
                  action: s.signedIn ? 'Open' : 'Sign in',
                  onAction: () => engine.showPage(null),
                ),
                if (s.signedIn)
                  ListTile(
                    leading: const Icon(Icons.sync_problem_outlined),
                    title: const Text('Sign in again'),
                    subtitle: const Text('If ChatGPT signed you out, mark the account as signed out and open the sign-in page'),
                    onTap: () {
                      engine.update((x) => x.signedIn = false);
                      engine.showPage(null);
                    },
                  ),
                SwitchListTile(title: const Text('Switch to Instant at the usage limit'), subtitle: const Text('And back when your usage returns'),
                    value: s.autoInstant, onChanged: (v) => engine.update((x) => x.autoInstant = v)),
              ])),
              HighlightTarget(id: 'settings.provider', child: Group(title: 'AI provider', icon: Icons.hub_outlined, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'chatgpt', label: Text('ChatGPT'), icon: Icon(Icons.public_rounded)),
                      ButtonSegment(value: 'api', label: Text('API or local'), icon: Icon(Icons.dns_outlined)),
                    ],
                    selected: {s.provider},
                    onSelectionChanged: (v) => engine.update((x) => x.provider = v.first),
                  ),
                ),
                if (s.provider == 'api') const _ApiFields(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Text(
                    s.provider == 'chatgpt'
                        ? 'Uses your own ChatGPT account in the built-in page, within what your plan allows.'
                        : 'Any OpenAI-compatible endpoint: a provider you have a key for, or a model on this phone such as Ollama (http://127.0.0.1:11434/v1) or LM Studio (http://127.0.0.1:1234/v1). For Live Assist, pick a model that accepts images.',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ])),
              HighlightTarget(id: 'settings.live', child: Group(title: 'Live Assist', icon: Icons.screen_share_outlined, children: [
                SwitchListTile(title: const Text('Talk and listen'), subtitle: const Text('Continuous voice; you can interrupt it at any time'),
                    value: s.liveVoice, onChanged: (v) => engine.update((x) => x.liveVoice = v)),
                slider('End a session automatically after', s.liveMinutes == 0 ? 'Never' : '${s.liveMinutes} min', s.liveMinutes.toDouble(), 0, 120, 24,
                    (v) => engine.update((x) => x.liveMinutes = v.round())),
                HighlightTarget(id: 'settings.live_rules', child: const _LiveRules()),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    'Live Assist is free in Chat Fusion, with no subscription. The AI provider you choose above may charge for what it processes. '
                    'Screenshots are taken only while a session runs and only when the screen changed; they stay on this phone except the ones sent to your provider. '
                    'It never types passwords or codes, and asks before sending, buying or deleting.',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ])),
              HighlightTarget(id: 'settings.tasks', child: Group(title: 'How tasks run', icon: Icons.all_inclusive_rounded, children: [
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
              ])),
              HighlightTarget(id: 'settings.permissions', child: Group(title: 'What ChatGPT may do', icon: Icons.shield_outlined, children: [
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
              ])),
              HighlightTarget(id: 'settings.appearance', child: Group(title: 'Appearance', icon: Icons.palette_outlined, children: [
                HighlightTarget(id: 'settings.dark', child: SwitchListTile(title: const Text('Dark theme'), value: s.dark, onChanged: (v) => engine.update((x) => x.dark = v))),
                HighlightTarget(id: 'settings.steroids', child: SwitchListTile(title: const Text('Chat On Steroids colours'),
                    subtitle: const Text('The original greys and soft blue accent (off: your own colours)'),
                    value: s.steroids, onChanged: (v) => engine.update((x) => x.steroids = v))),
                if (!s.steroids) HighlightTarget(id: 'settings.wallpaper', child: SwitchListTile(title: const Text('Wallpaper colours'), subtitle: const Text("Material You: match your phone's colours"),
                    value: s.dynamicColor, onChanged: (v) => engine.update((x) => x.dynamicColor = v))),
                AnimatedSize(
                  duration: const Duration(milliseconds: 380),
                  curve: springDefault,
                  child: s.dynamicColor || s.steroids
                      ? const SizedBox(width: double.infinity)
                      : HighlightTarget(id: 'settings.accent', child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Wrap(spacing: 10, runSpacing: 10, children: [
                            for (final c in seeds) _Swatch(color: Color(c), selected: s.seed == c, onTap: () => engine.update((x) => x.seed = c)),
                          ]),
                        )),
                ),
              ])),
              HighlightTarget(id: 'settings.customize', child: Group(title: 'Customise', icon: Icons.format_paint_outlined, children: [
                SwitchListTile(
                  title: const Text('Let ChatGPT control the app'),
                  subtitle: const Text('Change the look, add HTML/CSS/JS mods, point at things, switch tabs and change settings (widening a permission always asks you)'),
                  value: s.appControl,
                  onChanged: (v) => engine.update((x) => x.appControl = v),
                ),
                ListTile(
                  leading: const Icon(Icons.wallpaper_rounded),
                  title: const Text('Current look'),
                  subtitle: Text(_lookSummary(s.look)),
                ),
                const _BackgroundPicker(),
                for (final m in s.mods)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: Row(children: [
                      Expanded(child: m['place'] == 'panel' ? ModCard(mod: m, height: 140) : ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.html_rounded, color: cs.primary),
                        title: Text('${m['title'] ?? m['id']}'),
                        subtitle: Text(m['place'] == 'background' ? 'Behind the app' : 'On the Chats tab'),
                      )),
                      IconButton(tooltip: 'Remove mod', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => engine.removeMod('${m['id']}')),
                    ]),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    FilledButton.tonalIcon(
                      onPressed: s.look.isEmpty && s.dynamicColor ? null : () {
                        engine.resetAppearance(mods: false);
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Appearance reset')));
                      },
                      icon: const Icon(Icons.restart_alt_rounded),
                      label: const Text('Reset appearance'),
                    ),
                    OutlinedButton.icon(
                      onPressed: s.mods.isEmpty && s.look.isEmpty ? null : () async {
                        final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
                          title: const Text('Reset everything?'),
                          content: const Text('Removes every mod and the custom look, and goes back to wallpaper colours.'),
                          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Reset'))],
                        ));
                        if (ok == true) engine.resetAppearance();
                      },
                      icon: const Icon(Icons.layers_clear_outlined),
                      label: const Text('Remove all mods'),
                    ),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    'Mods are HTML, CSS and JavaScript only. They run in a sandboxed web view with no access to the app, your files, your chats or the phone. '
                    'Android apps cannot load new Java or Kotlin code while running, so mods cannot change native behaviour.',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ])),
              const HighlightTarget(id: 'settings.about', child: Group(title: 'About', icon: Icons.info_outline_rounded, children: [_About()])),
              const SizedBox(height: 120),
            ])),
          ]),
        );
      },
    );
  }
}

String _lookSummary(Map<String, dynamic> look) {
  if (look.isEmpty) return 'Stock';
  final parts = <String>[];
  final bg = look['background'];
  if (bg is Map) {
    parts.add(switch (bg['type']) {
      'video' => 'video background',
      'image' => 'photo background',
      'mod' => 'background: mod ${bg['id']}',
      _ => 'background: ${bg['type']}',
    });
  }
  if (look['font'] != null) parts.add('font: ${look['font']}');
  if (look['fontScale'] != null) parts.add('text ×${(look['fontScale'] as num).toStringAsFixed(2)}');
  if (look['radius'] != null) parts.add('radius ${(look['radius'] as num).round()}');
  if (look['colors'] is Map && (look['colors'] as Map).isNotEmpty) parts.add('${(look['colors'] as Map).length} custom colours');
  if (look['bubble'] != null) parts.add('bubble #${(look['bubble'] as int).toRadixString(16).padLeft(8, '0').substring(2)}');
  return parts.join(' · ');
}

/// The rules the AI follows in Live Assist: edit, remove, add, or go back to the defaults.
class _LiveRules extends StatelessWidget {
  const _LiveRules();

  Future<String?> _edit(BuildContext context, String start) {
    final c = TextEditingController(text: start);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(start.isEmpty ? 'New rule' : 'Edit rule'),
        content: TextField(controller: c, autofocus: true, minLines: 2, maxLines: 5, textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'e.g. Always tell me which app you are opening')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final rules = engine.settings.liveRules;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Live rules', style: t.titleMedium)),
          TextButton(
            onPressed: () => engine.update((x) => x.liveRules = List.of(defaultLiveRules)),
            child: const Text('Defaults'),
          ),
        ]),
        Text('The AI follows these every time in Live Assist. Tap a rule to change it.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        for (final (i, r) in rules.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: ListTile(
              tileColor: cs.surfaceContainerHigh,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              dense: true,
              leading: CircleAvatar(radius: 13, backgroundColor: cs.primaryContainer,
                  child: Text('${i + 1}', style: t.labelMedium?.copyWith(color: cs.onPrimaryContainer))),
              title: Text(r, style: t.bodyMedium),
              onTap: () async {
                final v = await _edit(context, r);
                if (v != null && v.isNotEmpty) engine.update((x) => x.liveRules = [...x.liveRules]..[i] = v);
              },
              trailing: IconButton(
                tooltip: 'Remove rule',
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => engine.update((x) => x.liveRules = [...x.liveRules]..removeAt(i)),
              ),
            ),
          ),
        FilledButton.tonalIcon(
          onPressed: () async {
            final v = await _edit(context, '');
            if (v != null && v.isNotEmpty) engine.update((x) => x.liveRules = [...x.liveRules, v]);
          },
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add a rule'),
        ),
      ]),
    );
  }
}

/// Name and version as the installed package reports them, not a hard-coded string.
class _About extends StatefulWidget {
  const _About();
  @override
  State<_About> createState() => _AboutState();
}

class _AboutState extends State<_About> {
  static Map<String, dynamic>? _info;
  @override
  void initState() {
    super.initState();
    if (_info == null) {
      Native.json('appInfo').then((r) { if (mounted) setState(() => _info = r); }).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _info?['version'];
    return ListTile(
      title: Text(v == null ? 'Chat Fusion' : 'Chat Fusion $v (${_info?['build']})'),
      subtitle: const Text("Merges Chat On Steroids and Codex ChatGPT Web (both MIT). Independent and unofficial; not affiliated with OpenAI. Use it within your ChatGPT plan's terms and limits. Live Assist reuses parts of Joyride (MIT, Thomas Dimson and contributors)."),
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

/// The API provider's address, model and key (the key is stored encrypted, never shown again).
class _ApiFields extends StatefulWidget {
  const _ApiFields();
  @override
  State<_ApiFields> createState() => _ApiFieldsState();
}

class _ApiFieldsState extends State<_ApiFields> {
  late final _base = TextEditingController(text: engine.settings.apiBase);
  late final _model = TextEditingController(text: engine.settings.apiModel);
  final _key = TextEditingController();
  bool _hasKey = false;

  @override
  void initState() {
    super.initState();
    Native.raw('apiKey').then((k) { if (mounted) setState(() => _hasKey = '${k ?? ''}'.isNotEmpty); });
  }

  Future<void> _saveKey(String v) async {
    if (v.trim().isEmpty) return;
    await Native.raw('setApiKey', [v.trim()]);
    _key.clear();
    if (mounted) setState(() => _hasKey = true);
    engine.toast('API key saved');
  }

  @override
  void dispose() { _base.dispose(); _model.dispose(); _key.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    InputDecoration d(String label, [String? hint]) => InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(16))));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(children: [
        TextField(controller: _base, keyboardType: TextInputType.url, decoration: d('API address', 'https://api.openai.com/v1'),
            onChanged: (v) => engine.update((x) => x.apiBase = v.trim())),
        const SizedBox(height: 10),
        TextField(controller: _model, decoration: d('Model', 'e.g. gpt-4.1-mini, llava, qwen2.5vl'),
            onChanged: (v) => engine.update((x) => x.apiModel = v.trim())),
        const SizedBox(height: 10),
        TextField(
          controller: _key,
          obscureText: true,
          decoration: d(_hasKey ? 'API key (saved — type to replace)' : 'API key (leave empty for a local model)'),
          onSubmitted: _saveKey,
          onTapOutside: (_) { if (_key.text.trim().isNotEmpty) _saveKey(_key.text); FocusScope.of(context).unfocus(); },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Send screenshots'),
          subtitle: const Text('Turn off for models without image input'),
          value: engine.settings.apiVision,
          onChanged: (v) => engine.update((x) => x.apiVision = v),
        ),
      ]),
    );
  }
}

/// Settings → Customise: a photo or video from the gallery (or files) behind the app, how
/// dark to make it, and a way to remove it.
class _BackgroundPicker extends StatelessWidget {
  const _BackgroundPicker();

  Future<void> _choose(BuildContext context) async {
    final pick = await showGallery(context, multi: false, action: 'Use');
    if (pick == null) return;
    Map<String, dynamic> r;
    if (pick.browse) {
      r = await engine.pickMedia();
    } else if (pick.ids.isNotEmpty) {
      r = await engine.mediaCopy(pick.ids.first);
    } else {
      return;
    }
    if (r['ok'] != true) {
      if (r['cancelled'] != true) engine.toast('${r['error']}');
      return;
    }
    engine.setBackgroundFile('${r['path']}', dim: .25);
  }

  @override
  Widget build(BuildContext context) {
    final bg = engine.settings.look['background'];
    final media = bg is Map && (bg['type'] == 'image' || bg['type'] == 'video');
    final dim = media ? ((bg['dim'] as num?)?.toDouble() ?? .25) : .25;
    return Column(children: [
      ListTile(
        leading: Icon(media && bg['type'] == 'video' ? Icons.movie_outlined : Icons.photo_library_outlined),
        title: const Text('Background photo or video'),
        subtitle: Text(media ? '${bg['path']}'.split('/').last : 'Pick one from your gallery; videos play muted on a loop'),
        trailing: media
            ? IconButton(tooltip: 'Remove background', icon: const Icon(Icons.close_rounded), onPressed: () {
                engine.update((x) => x.look = {...x.look}..remove('background'));
              })
            : const Icon(Icons.chevron_right_rounded),
        onTap: () => _choose(context),
      ),
      if (media)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(children: [
            const Icon(Icons.brightness_6_outlined, size: 20),
            const SizedBox(width: 8),
            const Text('Dim'),
            Expanded(child: Slider(
              value: dim.clamp(0, .8), max: .8, divisions: 16,
              label: '${(dim * 100).round()}%',
              onChanged: (v) => engine.update((x) => x.look = {...x.look, 'background': {...bg, 'dim': v}}),
            )),
          ]),
        ),
    ]);
  }
}
