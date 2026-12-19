import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/native.dart';
import '../main.dart';
import 'expressive.dart';
import 'github_ui.dart';
import 'markdown.dart';
import 'look.dart';
import 'sidebar.dart';

/// Connect ChatGPT (MCP connector through a tunnel, as in Chat On Steroids) and the custom tool manager.
class ToolsScreen extends StatefulWidget {
  const ToolsScreen({super.key});
  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  String url = '';
  Map<String, dynamic> termux = {};
  bool checking = false;
  final tunnel = TextEditingController();

  @override
  void initState() {
    super.initState();
    tunnel.text = engine.settings.tunnelUrl;
    _load();
  }

  Future<void> _load() async {
    final u = await engine.connectorUrl();
    final tx = await Native.json('termuxStatus');
    if (mounted) setState(() { url = u; termux = tx; });
  }

  void _copy(String s, String what) {
    Clipboard.setData(ClipboardData(text: s));
    engine.toast('$what copied');
  }

  Future<void> _check() async {
    setState(() => checking = true);
    final r = await engine.setTunnel(tunnel.text);
    if (!mounted) return;
    setState(() => checking = false);
    engine.toast(r['ok'] == true ? 'Tunnel reaches this phone' : 'Tunnel check failed: ${r['error']}');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final s = engine.settings, cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
        final running = engine.mcp['running'] == true;
        final tools = engine.customTools;
        return Scaffold(
          backgroundColor: surfaceOf(context),
          body: CustomScrollView(slivers: [
            SliverAppBar.large(leading: const SidebarButton(), title: const Text('Tools'), backgroundColor: surfaceOf(context)),
            SliverList.list(children: [
              const GitHubGroup(),
              Group(title: 'Connect ChatGPT', icon: Icons.hub_outlined, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('How ChatGPT calls tools', style: t.titleMedium),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(value: 'mcp', icon: Icon(Icons.cable_rounded), label: Text('Connector')),
                          ButtonSegment(value: 'blocks', icon: Icon(Icons.data_object_rounded), label: Text('In the chat')),
                        ],
                        selected: {s.transport},
                        onSelectionChanged: (v) => engine.update((x) => x.transport = v.first),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      s.transport == 'mcp'
                          ? 'ChatGPT calls this phone\'s tools directly through a custom MCP connector (Developer mode). Needs the server and a public tunnel below.'
                          : 'ChatGPT writes tool calls in its replies and the app runs them. Works without any setup.',
                      style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ]),
                ),
                SwitchListTile(
                  title: const Text('MCP server'),
                  subtitle: Text(running ? 'Running on port ${engine.mcp['port']} · ${engine.mcp['calls'] ?? 0} calls' : 'Off'),
                  value: running,
                  onChanged: (v) async { await engine.mcpStart(v); _load(); },
                ),
                SwitchListTile(
                  title: const Text('Ask before outside calls'),
                  subtitle: const Text('Calls that no chat started need your approval, except read-only ones'),
                  value: s.mcpAskAll,
                  onChanged: (v) => engine.update((x) => x.mcpAskAll = v),
                ),
                StatusTile(
                  icon: Icons.terminal_rounded,
                  title: termux['installed'] == true ? (termux['permission'] == true ? 'Termux ready' : 'Termux needs a permission') : 'Termux not installed',
                  subtitle: 'The tunnel runs cloudflared in Termux (F-Droid or GitHub build) and sends the public URL back here.',
                  ok: termux['installed'] == true && termux['permission'] == true,
                  action: termux['installed'] != true ? null : termux['permission'] == true ? 'Start tunnel' : 'Allow',
                  onAction: () async {
                    final r = termux['permission'] == true ? await engine.startTunnel() : await Native.json('termuxPermission');
                    if (r['ok'] != true) engine.toast('${r['error']}');
                    _load();
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        controller: tunnel,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: 'Public tunnel URL',
                          hintText: 'https://….trycloudflare.com',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: checking || !running ? null : _check,
                      child: checking ? const SizedBox(width: 18, height: 18, child: LoadingIndicator()) : const Text('Check'),
                    ),
                  ]),
                ),
                _ConnectorCard(url: url, onCopy: () => _copy(url, 'Connector URL'), onNewToken: () async {
                  await Native.raw('mcpNewToken');
                  engine.toast('New secret link made — update the connector in ChatGPT');
                  _load();
                }),
                const _Steps(),
              ]),
              Group(title: 'Your tools', icon: Icons.build_circle_outlined, children: [
                if (tools.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('No custom tools yet. Ask ChatGPT in a chat: "make a tool that…". It writes, validates and tests it; you approve registering.',
                        style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                for (final x in tools) _ToolTile(x: x),
                SwitchListTile(title: const Text('Let ChatGPT build tools'), value: s.makeTools, onChanged: (v) => engine.update((x) => x.makeTools = v)),
              ]),
              const SizedBox(height: 120),
            ]),
          ]),
        );
      },
    );
  }
}

class _ConnectorCard extends StatelessWidget {
  const _ConnectorCard({required this.url, required this.onCopy, required this.onNewToken});
  final String url;
  final VoidCallback onCopy, onNewToken;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: url.isEmpty ? cs.surfaceContainerHigh : cs.secondaryContainer, borderRadius: BorderRadius.circular(24)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.link_rounded, color: url.isEmpty ? cs.onSurfaceVariant : cs.onSecondaryContainer),
            const SizedBox(width: 8),
            Expanded(child: Text('Connector URL', style: t.titleSmall?.copyWith(color: url.isEmpty ? cs.onSurface : cs.onSecondaryContainer))),
            if (url.isNotEmpty) IconButton(tooltip: 'New secret link', icon: const Icon(Icons.autorenew_rounded), onPressed: onNewToken),
          ]),
          const SizedBox(height: 6),
          if (url.isEmpty)
            Text('Start the server and a tunnel; the link appears here.', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant))
          else ...[
            SelectableText('${url.substring(0, url.lastIndexOf('/') + 1)}••••••', style: t.bodyMedium?.copyWith(fontFamily: 'JetBrainsMono', color: cs.onSecondaryContainer)),
            const SizedBox(height: 4),
            Text('The secret path is the password — share it with no one.', style: t.bodySmall?.copyWith(color: cs.onSecondaryContainer)),
            const SizedBox(height: 10),
            FilledButton.icon(onPressed: onCopy, icon: const Icon(Icons.copy_rounded), label: const Text('Copy URL')),
          ],
        ]),
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    const steps = [
      'Turn on the MCP server and start the tunnel (or paste your own tunnel URL and Check).',
      'In ChatGPT: Settings → Apps & Connectors → Advanced → turn on Developer mode.',
      'Create a connector: name "Chat Fusion", paste the Connector URL, Authentication: No authentication.',
      'In a chat, pick Developer mode and enable Chat Fusion. Switch "How ChatGPT calls tools" to Connector.',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 28, height: 28, alignment: Alignment.center,
                decoration: ShapeDecoration(color: cs.secondaryContainer, shape: MaterialShapeBorder(shape: MaterialShapes.cookie4Sided)),
                child: Text('${i + 1}', style: t.labelLarge?.copyWith(color: cs.onSecondaryContainer)),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(steps[i], style: t.bodyMedium)),
            ]),
          ),
      ]),
    );
  }
}

String toolStatusLabel(Map x) {
  final st = '${x['status'] ?? 'draft'}';
  if (st == 'registered') return x['enabled'] == true ? 'Live' : 'Disabled';
  if (st == 'test_failed') return 'Test failed';
  if (st.isEmpty) return 'Draft';
  return st[0].toUpperCase() + st.substring(1).replaceAll('_', ' ');
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.x});
  final Map<String, dynamic> x;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final live = x['status'] == 'registered' && x['enabled'] == true;
    return ListTile(
      leading: Container(
        width: 40, height: 40,
        decoration: ShapeDecoration(color: live ? cs.primaryContainer : cs.surfaceContainerHighest,
            shape: MaterialShapeBorder(shape: live ? MaterialShapes.cookie7Sided : MaterialShapes.square)),
        child: Icon(x['kind'] == 'workflow' ? Icons.account_tree_outlined : Icons.code_rounded, size: 20, color: live ? cs.onPrimaryContainer : cs.onSurfaceVariant),
      ),
      title: Text('${x['name']}'),
      subtitle: Text('${x['description'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Chip(label: Text('${toolStatusLabel(x)} · v${x['version']}'), shape: const StadiumBorder(), visualDensity: VisualDensity.compact),
      onTap: () => showModalBottomSheet(context: context, isScrollControlled: true, builder: (_) => ToolSheet(name: '${x['name']}')),
    );
  }
}

/// One custom tool: validate, test, register, enable/disable, roll back, delete, logs — the same
/// builder operations ChatGPT uses, run by the user.
class ToolSheet extends StatefulWidget {
  const ToolSheet({super.key, required this.name});
  final String name;
  @override
  State<ToolSheet> createState() => _ToolSheetState();
}

class _ToolSheetState extends State<ToolSheet> {
  String? busy;
  Map<String, dynamic>? last;
  final args = TextEditingController(text: '{}');

  Future<void> run(String op, [Map<String, dynamic> extra = const {}]) async {
    setState(() => busy = op);
    final chat = engine.current ?? engine.mcpChat();
    Map<String, dynamic> r;
    try {
      r = await engine.builderTool(chat, Item(kind: 'tool', tool: op), op, {'name': widget.name, ...extra}, byUser: true);
    } catch (e) {
      r = {'ok': false, 'error': '$e'.replaceFirst('Exception: ', '')};
    }
    if (!mounted) return;
    setState(() { busy = null; last = r; });
    if (op == 'tool_delete' && r['ok'] != false) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final x = engine.customTool(widget.name);
        final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
        if (x == null) return const SizedBox(height: 120, child: Center(child: Text('Tool deleted')));
        final registered = x['status'] == 'registered';
        Widget btn(String op, String label, IconData icon, {bool primary = false, Map<String, dynamic> extra = const {}}) {
          final child = busy == op ? const SizedBox(width: 18, height: 18, child: LoadingIndicator()) : Icon(icon);
          return primary
              ? FilledButton.icon(onPressed: busy != null ? null : () => run(op, extra), icon: child, label: Text(label))
              : FilledButton.tonalIcon(onPressed: busy != null ? null : () => run(op, extra), icon: child, label: Text(label));
        }
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: .75,
          maxChildSize: .95,
          builder: (context, sc) => ListView(controller: sc, padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
            Text('${x['name']}', style: t.headlineSmall),
            const SizedBox(height: 4),
            Text('${toolStatusLabel(x)} · version ${x['version']} · ${x['kind']}', style: t.labelLarge?.copyWith(color: cs.primary)),
            const SizedBox(height: 8),
            Text('${x['description'] ?? ''}', style: t.bodyLarge),
            if ((x['perms'] as List? ?? []).isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final p in x['perms'] as List) Chip(label: Text('$p'), shape: const StadiumBorder(), visualDensity: VisualDensity.compact),
              ]),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: args,
              maxLines: 3,
              minLines: 1,
              style: const TextStyle(fontFamily: 'JetBrainsMono'),
              decoration: InputDecoration(labelText: 'Test arguments (JSON)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              btn('tool_validate', 'Validate', Icons.rule_rounded),
              FilledButton.tonalIcon(
                onPressed: busy != null
                    ? null
                    : () {
                        final raw = args.text.trim().isEmpty ? '{}' : args.text;
                        Object? a;
                        try { a = jsonDecode(raw); } catch (e) {
                          setState(() => last = {'ok': false, 'error': 'Test arguments are not valid JSON: ${'$e'.replaceFirst('FormatException: ', '')}'});
                          return;
                        }
                        if (a is! Map) {
                          setState(() => last = {'ok': false, 'error': 'Test arguments must be a JSON object, like {"text": "hi"}.'});
                          return;
                        }
                        run('tool_test', {'args': Map<String, dynamic>.from(a)});
                      },
                icon: busy == 'tool_test' ? const SizedBox(width: 18, height: 18, child: LoadingIndicator()) : const Icon(Icons.science_outlined),
                label: const Text('Test'),
              ),
              if (!registered) btn('tool_register', 'Register', Icons.verified_rounded, primary: true),
              if (registered && x['enabled'] == true) btn('tool_disable', 'Disable', Icons.pause_circle_outline_rounded),
              if (registered && x['enabled'] != true) btn('tool_enable', 'Enable', Icons.play_circle_outline_rounded, primary: true),
              if ((x['versions'] as List? ?? []).isNotEmpty) btn('tool_rollback', 'Roll back', Icons.history_rounded),
              btn('tool_logs', 'Logs', Icons.receipt_long_outlined),
              OutlinedButton.icon(
                onPressed: busy != null
                    ? null
                    : () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: Text('Delete ${x['name']}?'),
                            content: const Text('The tool, its saved versions and its logs are removed. This cannot be undone.'),
                            actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete'))],
                          ),
                        );
                        if (ok == true) run('tool_delete');
                      },
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Delete'),
              ),
            ]),
            if (last != null) ...[
              const SizedBox(height: 16),
              CodeCard(code: const JsonEncoder.withIndent('  ').convert(last), lang: 'json', maxLines: 30),
            ],
            const SizedBox(height: 16),
            CodeCard(code: x['impl'] is String ? x['impl'] : const JsonEncoder.withIndent('  ').convert(x['impl']), lang: x['kind'] == 'script' ? 'javascript' : 'json', maxLines: 60),
          ]),
        );
      },
    );
  }
}
