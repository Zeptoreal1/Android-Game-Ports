import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../engine/native.dart';
import '../main.dart';
import 'genui.dart';
import 'markdown.dart';
import 'shell.dart';

/// Space: every project's folder and the files ChatGPT made or changed in it. Tap a file to
/// preview it (and ask ChatGPT to change it); hold one to save a copy to Downloads.
class SpaceScreen extends StatefulWidget {
  const SpaceScreen({super.key});
  @override
  State<SpaceScreen> createState() => _SpaceScreenState();
}

class _SpaceScreenState extends State<SpaceScreen> {
  Project? _project;
  final _path = <String>[];

  Directory _dir(Project p) => Directory('${Store.workspace.path}/${p.folder}${_path.isEmpty ? '' : '/${_path.join('/')}'}');

  void _up() => setState(() { if (_path.isNotEmpty) { _path.removeLast(); } else { _project = null; } });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
        final p = _project;
        return Scaffold(
          backgroundColor: cs.surface,
          body: CustomScrollView(slivers: [
            SliverAppBar.large(
              backgroundColor: cs.surface,
              leading: p == null ? null : IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: _up),
              title: Text(p == null ? 'Space' : _path.isEmpty ? p.name : _path.last),
            ),
            if (p == null) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text('Files ChatGPT makes and changes, by project. Tap to preview, hold to save to Downloads.',
                      style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
                sliver: SliverGrid.count(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.15,
                  children: [for (final x in engine.projects) _ProjectCard(project: x, onTap: () => setState(() { _project = x; _path.clear(); }))],
                ),
              ),
            ] else
              ..._folder(context, p),
          ]),
        );
      },
    );
  }

  List<Widget> _folder(BuildContext context, Project p) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final dir = _dir(p);
    final entries = dir.existsSync()
        ? (dir.listSync().where((e) => !e.path.split('/').last.startsWith('.')).toList()
          ..sort((a, b) {
            final da = a is Directory ? 0 : 1, db = b is Directory ? 0 : 1;
            return da != db ? da - db : a.path.toLowerCase().compareTo(b.path.toLowerCase());
          }))
        : <FileSystemEntity>[];
    return [
      SliverToBoxAdapter(
        child: SizedBox(
          height: 44,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
            for (final (i, seg) in [p.name, ..._path].indexed) ...[
              if (i > 0) Icon(Icons.chevron_right_rounded, size: 18, color: cs.onSurfaceVariant),
              ActionChip(
                label: Text(seg),
                shape: const StadiumBorder(),
                onPressed: () => setState(() => _path.removeRange(i, _path.length)),
              ),
            ],
          ]),
        ),
      ),
      if (entries.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
            child: Column(children: [
              Icon(Icons.folder_open_rounded, size: 48, color: cs.onSurfaceVariant),
              const SizedBox(height: 12),
              Text('Nothing here yet', style: t.titleMedium),
              const SizedBox(height: 4),
              Text('Ask ChatGPT in a chat in this project to make a file.', textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        sliver: SliverList.separated(
          itemCount: entries.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (context, i) {
            final e = entries[i];
            final name = e.path.split('/').last;
            final isDir = e is Directory;
            final st = e.statSync();
            return Material(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () {
                  if (isDir) {
                    setState(() => _path.add(name));
                  } else {
                    openFilePreview(context, File(e.path), p);
                  }
                },
                onLongPress: isDir ? null : () => saveToDownloads(File(e.path)),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(children: [
                    Container(
                      width: 42, height: 42,
                      decoration: BoxDecoration(color: isDir ? cs.primaryContainer : cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(13)),
                      child: Icon(isDir ? Icons.folder_rounded : fileIcon(name), color: isDir ? cs.onPrimaryContainer : cs.onSurfaceVariant, size: 22),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall),
                        Text(
                          isDir ? 'Folder · ${_ago(st.modified)}' : '${fmtBytes(st.size)} · ${_ago(st.modified)}',
                          style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ]),
                    ),
                    Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    ];
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({required this.project, required this.onTap});
  final Project project;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final dir = Directory('${Store.workspace.path}/${project.folder}');
    var files = 0;
    if (dir.existsSync()) {
      for (final e in dir.listSync(recursive: true, followLinks: false)) {
        if (e is File && !e.path.contains('/.')) files++;
        if (files > 999) break;
      }
    }
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(26),
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: () { HapticFeedback.selectionClick(); onTap(); },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 48, height: 48,
              decoration: ShapeDecoration(color: cs.primaryContainer, shape: MaterialShapeBorder(shape: project.repo != null ? MaterialShapes.cookie6Sided : MaterialShapes.square)),
              child: Icon(project.repo != null ? Icons.cloud_outlined : Icons.folder_rounded, color: cs.onPrimaryContainer),
            ),
            const Spacer(),
            Text(project.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium),
            Text(project.repo ?? '${files > 999 ? '999+' : files} file${files == 1 ? '' : 's'}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

String _ago(DateTime d) {
  final s = DateTime.now().difference(d);
  if (s.inMinutes < 1) return 'just now';
  if (s.inHours < 1) return '${s.inMinutes} min ago';
  if (s.inDays < 1) return '${s.inHours} h ago';
  if (s.inDays < 7) return '${s.inDays} d ago';
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

String fmtBytes(int b) => b < 1024 ? '$b B' : b < 1 << 20 ? '${(b / 1024).toStringAsFixed(1)} KB' : '${(b / (1 << 20)).toStringAsFixed(1)} MB';

const _imageExt = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};
String _ext(String name) => name.contains('.') ? name.split('.').last.toLowerCase() : '';

IconData fileIcon(String name) => switch (_ext(name)) {
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' || 'svg' => Icons.image_outlined,
      'html' || 'htm' => Icons.web_rounded,
      'md' || 'txt' => Icons.description_outlined,
      'json' || 'yaml' || 'yml' || 'xml' || 'csv' => Icons.data_object_rounded,
      'pdf' => Icons.picture_as_pdf_outlined,
      'zip' || 'gz' || 'tar' => Icons.folder_zip_outlined,
      'mp3' || 'wav' || 'ogg' || 'm4a' => Icons.audio_file_outlined,
      'mp4' || 'webm' || 'mov' => Icons.video_file_outlined,
      _ => Icons.code_rounded,
    };

/// Copies the file into the phone's Downloads folder (MediaStore; no storage permission needed).
Future<void> saveToDownloads(File f) async {
  HapticFeedback.mediumImpact();
  final r = await Native.json('saveToDownloads', [f.path]);
  engine.toast(r['ok'] == true ? 'Saved to Downloads: ${r['name']}' : 'Could not save: ${r['error']}');
}

/// Opens the right preview for a file: web pages in a WebView, everything else here.
void openFilePreview(BuildContext context, File f, Project? p) {
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => FilePreviewPage(file: f, project: p)));
}

class FilePreviewPage extends StatelessWidget {
  const FilePreviewPage({super.key, required this.file, this.project});
  final File file;
  final Project? project;

  String get _name => file.path.split('/').last;

  /// The path inside the project folder, as ChatGPT sees it.
  String get _rel {
    final p = project;
    if (p == null) return _name;
    final root = '${Store.workspace.path}/${p.folder}/';
    return file.path.startsWith(root) ? file.path.substring(root.length) : _name;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final ext = _ext(_name);
    final exists = file.existsSync();
    final size = exists ? file.lengthSync() : 0;
    Widget body;
    if (!exists) {
      body = const Center(child: Text('This file no longer exists'));
    } else if (_imageExt.contains(ext)) {
      body = InteractiveViewer(maxScale: 6, child: Center(child: Image.file(file)));
    } else if (ext == 'html' || ext == 'htm') {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.web_rounded, size: 56, color: cs.primary),
          const SizedBox(height: 12),
          Text('A web page', style: t.titleMedium),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WebPreviewPage(file: file, title: _name))),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Open the page'),
          ),
        ]),
      );
    } else {
      String? text;
      if (size <= 400 * 1024) {
        try { text = utf8.decode(file.readAsBytesSync()); } catch (_) {}
      }
      if (text == null) {
        body = Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(fileIcon(_name), size: 56, color: cs.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(size > 400 * 1024 ? 'Too large to preview here' : "Can't preview this kind of file", style: t.titleMedium),
              const SizedBox(height: 4),
              Text('Save it to Downloads to open it in another app.', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        );
      } else if (ext == 'md') {
        body = ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [RichReply(text: text)]);
      } else {
        body = ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [CodeCard(code: text, lang: ext)]);
      }
    }
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis),
          Text('${project?.name ?? ''}${project != null ? ' · ' : ''}${fmtBytes(size)}', style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        ]),
        actions: [
          IconButton(tooltip: 'Save to Downloads', onPressed: exists ? () => saveToDownloads(file) : null, icon: const Icon(Icons.download_rounded)),
          const SizedBox(width: 4),
        ],
      ),
      body: body,
      bottomNavigationBar: project == null || !exists
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  height: 54,
                  child: FilledButton.icon(
                    onPressed: () => _change(context),
                    icon: const Icon(Icons.auto_awesome_rounded),
                    label: const Text('Change with ChatGPT'),
                  ),
                ),
              ),
            ),
    );
  }

  /// Asks what to change, then starts a chat in the file's project with that request.
  Future<void> _change(BuildContext context) async {
    final ctl = TextEditingController();
    final what = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final t = Theme.of(ctx).textTheme;
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Change $_name', style: t.headlineSmall),
            const SizedBox(height: 12),
            TextField(
              controller: ctl,
              autofocus: true,
              minLines: 2,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: 'What should change?', border: OutlineInputBorder(borderRadius: BorderRadius.circular(18))),
            ),
            const SizedBox(height: 12),
            SizedBox(height: 52, child: FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Send to ChatGPT'))),
          ]),
        );
      },
    );
    if (what == null || what.isEmpty || !context.mounted) return;
    if (!engine.settings.signedIn) { engine.showPage(null); return; }
    final c = engine.newChat(projectId: project!.id, title: 'Change $_name');
    engine.sendMessage(c, 'Change the file `$_rel` in this project: $what\n\nRead it first, make the change with the edit or write tool, then tell me briefly what changed.');
    Navigator.of(context).popUntil((r) => r.isFirst);
    tab.value = 0;
  }
}
