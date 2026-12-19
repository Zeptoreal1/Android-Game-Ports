import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/diff.dart';
import '../engine/engine.dart';
import '../main.dart';
import 'expressive.dart';
import 'steps.dart';

/// GitHub on the Tools page: connect with a token, import a repository as a project, and
/// see changes or open a pull request for imported projects.
class GitHubGroup extends StatefulWidget {
  const GitHubGroup({super.key});
  @override
  State<GitHubGroup> createState() => _GitHubGroupState();
}

class _GitHubGroupState extends State<GitHubGroup> {
  final _token = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _connect() async {
    if (_token.text.trim().isEmpty) return;
    setState(() { _busy = true; _error = null; });
    try {
      final who = await engine.githubConnect(_token.text);
      _token.clear();
      engine.toast('Connected as $who');
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final user = engine.settings.githubUser;
    final linked = engine.projects.where((p) => p.repo != null).toList();
    return Group(title: 'GitHub', icon: Icons.merge_type_rounded, children: [
      if (user.isEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(
            'Import a repository as a project, let ChatGPT work on it, then review the diff and open a pull request. '
            'Make a fine-grained token on github.com (Settings, Developer settings, Personal access tokens) with '
            'Contents and Pull requests set to read and write, for the repositories you choose. It is kept in the Android Keystore.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _token,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Token',
                  hintText: 'github_pat_…',
                  errorText: _error,
                  errorMaxLines: 3,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _busy ? null : _connect,
              child: _busy ? const SizedBox(width: 18, height: 18, child: LoadingIndicator()) : const Text('Connect'),
            ),
          ]),
        ),
      ] else ...[
        ListTile(
          leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(Icons.person_outline_rounded, color: cs.onPrimaryContainer)),
          title: Text(user),
          subtitle: const Text('Connected'),
          trailing: TextButton(onPressed: () => engine.githubDisconnect(), child: const Text('Disconnect')),
        ),
        ListTile(
          leading: const Icon(Icons.download_rounded),
          title: const Text('Import a repository'),
          subtitle: const Text('Downloads it into a new project'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _importSheet(context),
        ),
      ],
      for (final p in linked)
        ListTile(
          leading: const Icon(Icons.folder_special_outlined),
          title: Text(p.name),
          subtitle: Text('${p.repo} · ${p.branch ?? ''}${p.importNote != null ? '\nPartial import: ${p.importNote}' : ''}', maxLines: 3, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Changes',
              icon: const Icon(Icons.difference_outlined),
              onPressed: () async {
                try {
                  final ch = await engine.githubChanges(p);
                  if (!context.mounted) return;
                  if (ch.isEmpty) { engine.toast('No changes since import'); return; }
                  final diffs = [for (final x in ch) await diffTextAsync(x.path, x.before, x.after, maxLines: 400)];
                  if (!context.mounted) return;
                  // Paths are relative to the project: the page resolves them under its folder.
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => DiffPage(title: 'Changes in ${p.name}', diffs: diffs, root: p.folder)));
                } catch (e) {
                  engine.toast('$e');
                }
              },
            ),
            IconButton(tooltip: 'Pull request', icon: const Icon(Icons.merge_type_rounded), onPressed: user.isEmpty ? null : () => showPullRequestSheet(context, p)),
          ]),
        ),
    ]);
  }
}

void _importSheet(BuildContext context) {
  showModalBottomSheet(context: context, isScrollControlled: true, builder: (_) => const _ImportSheet());
}

class _ImportSheet extends StatefulWidget {
  const _ImportSheet();
  @override
  State<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<_ImportSheet> {
  List<Map<String, dynamic>>? _repos;
  bool _partial = false;
  String? _error, _importing;
  String _q = '';
  int _done = 0, _total = 0;
  /// Closing the sheet (or Cancel) cancels a running import; its staged files are removed.
  bool _cancel = false;

  @override
  void initState() {
    super.initState();
    engine.githubRepos().then((r) { if (mounted) setState(() { _repos = r.repos; _partial = r.partial; }); }, onError: (e) { if (mounted) setState(() => _error = '$e'); });
  }

  @override
  void dispose() {
    _cancel = true;
    super.dispose();
  }

  Future<void> _import(String full, String branch) async {
    HapticFeedback.selectionClick();
    setState(() { _importing = full; _done = 0; _total = 0; _error = null; _cancel = false; });
    try {
      final (p, report) = await engine.githubImport(full, branch: branch, cancelled: () => _cancel,
          progress: (d, n) { if (mounted) setState(() { _done = d; _total = n; }); });
      engine.newChat(projectId: p.id);
      engine.toast(report.partial ? 'Imported $full — partial: ${report.summary()}' : 'Imported $full (${report.imported} files)');
      if (mounted) Navigator.pop(context);
    } on ImportCancelled {
      if (mounted) setState(() { _importing = null; _error = 'Import cancelled. Nothing was kept.'; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _importing = null; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final list = (_repos ?? []).where((r) => '${r['full']}'.toLowerCase().contains(_q.toLowerCase())).toList();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .8,
      maxChildSize: .95,
      builder: (ctx, sc) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Row(children: [Text('Import a repository', style: t.headlineSmall)]),
        ),
        if (_importing != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Downloading $_importing', style: t.titleSmall),
              const SizedBox(height: 10),
              ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: _total == 0 ? null : _done / _total, minHeight: 6)),
              const SizedBox(height: 6),
              Text(_total == 0 ? 'Reading the file list' : '$_done of $_total files', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: Text('Closing this sheet cancels the import.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
                TextButton(onPressed: () => setState(() => _cancel = true), child: const Text('Cancel')),
              ]),
            ]),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SearchBar(hintText: 'Search your repositories', leading: const Icon(Icons.search_rounded), elevation: const WidgetStatePropertyAll(0), onChanged: (v) => setState(() => _q = v)),
          ),
        if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: Text(_error!, style: TextStyle(color: cs.error))),
        Expanded(
          child: _repos == null && _error == null
              ? const Center(child: SizedBox(width: 40, height: 40, child: LoadingIndicator()))
              : ListView(controller: sc, children: [
                  if (_partial)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                      child: Text('Showing the ${_repos!.length} most recently pushed repositories; search narrows this list.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ),
                  if (list.isEmpty && _repos != null)
                    Padding(padding: const EdgeInsets.all(24), child: Text(_q.isEmpty ? 'No repositories.' : 'No repository matches "$_q".', textAlign: TextAlign.center)),
                  for (final r in list)
                    ListTile(
                      enabled: _importing == null,
                      leading: Icon(r['private'] == true ? Icons.lock_outline_rounded : Icons.public_rounded),
                      title: Text('${r['full']}'),
                      subtitle: '${r['description']}'.isEmpty ? null : Text('${r['description']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => _import('${r['full']}', '${r['branch']}'),
                    ),
                ]),
        ),
      ]),
    );
  }
}
