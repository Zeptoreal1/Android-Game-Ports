import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter/foundation.dart' show listEquals;

import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/native.dart';
import '../main.dart';
import 'genui.dart';
import 'markdown.dart';
import 'shell.dart';
import 'writing.dart';
import 'look.dart';
import 'storage.dart';

/// Space: every project's folder and the files ChatGPT made or changed in it, as a tree.
/// Tap a folder to open it in place, a file to open it in the editor; hold a file to save a
/// copy to Downloads.
class SpaceScreen extends StatefulWidget {
  const SpaceScreen({super.key});
  @override
  State<SpaceScreen> createState() => _SpaceScreenState();
}

class _SpaceScreenState extends State<SpaceScreen> {
  Project? _project;
  final _open = <String>{};
  final _search = TextEditingController();
  bool _searching = false;
  bool _newestFirst = false;

  @override
  void initState() {
    super.initState();
    engine.openPath.addListener(_onOpenPath);
  }

  @override
  void dispose() {
    engine.openPath.removeListener(_onOpenPath);
    _search.dispose();
    super.dispose();
  }

  /// "Take me to this file": a project file opens in its project, anything else in storage.
  void _onOpenPath() {
    final p = engine.openPath.value;
    if (p == null || !mounted) return;
    engine.openPath.value = null;
    final ws = Store.workspace.path;
    final abs = p.startsWith('/') ? p : '$ws/$p';
    if (abs.startsWith('$ws/')) {
      final proj = engine.projects.where((x) => abs.startsWith('$ws/${x.folder}/') || abs == '$ws/${x.folder}').firstOrNull;
      if (proj != null) {
        _openProject(proj);
        if (FileSystemEntity.isFileSync(abs)) openFilePreview(context, File(abs), proj);
        return;
      }
    }
    openStorage(context, abs);
  }

  Directory _root(Project p) => Directory('${Store.workspace.path}/${p.folder}');

  /// File counts and sizes, computed off the UI thread and cached for 15 s per folder.
  static final _statCache = <String, (int, int, bool, DateTime)>{};
  static final _statBusy = <String>{};
  static const _statLimit = 50000;

  void _openProject(Project? p) => setState(() { _project = p; _open.clear(); _search.clear(); _searching = false; });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        // A project removed elsewhere is not kept open here.
        if (_project != null && !engine.projects.any((x) => x.id == _project!.id)) {
          _project = null;
          _open.clear();
        }
        final p = _project;
        return PopScope(
          canPop: p == null,
          onPopInvokedWithResult: (did, _) { if (!did) _openProject(null); },
          child: Scaffold(
            backgroundColor: surfaceOf(context),
            body: SafeArea(
              bottom: false,
              child: CustomScrollView(slivers: [
                SliverToBoxAdapter(child: _header(context, p)),
                if (_searching) SliverToBoxAdapter(child: _searchField(context)),
                if (p == null) ..._projects(context) else ..._tree(context, p),
                const SliverToBoxAdapter(child: SizedBox(height: 120)),
              ]),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------- header

  Widget _header(BuildContext context, Project? p) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final stats = p == null ? _allStats() : _stats(_root(p));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (p != null) ...[
            RoundAction(icon: Icons.arrow_back_rounded, tooltip: 'All projects', onTap: () => _openProject(null)),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p?.name ?? 'Space', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: (p == null ? t.headlineLarge : t.headlineSmall)?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.6)),
              Text(
                p == null
                    ? '${engine.projects.length} project${engine.projects.length == 1 ? '' : 's'} · ${_fmtStats(stats)}'
                    : '${p.repo != null ? '${p.repo} · ' : ''}${_fmtStats(stats)}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: t.labelLarge?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
          ),
          ActionPill(children: [
            IconButton(
              tooltip: 'Search files',
              isSelected: _searching,
              selectedIcon: const Icon(Icons.search_off_rounded),
              icon: const Icon(Icons.search_rounded),
              onPressed: () => setState(() { _searching = !_searching; if (!_searching) _search.clear(); }),
            ),
            if (p != null)
              IconButton(tooltip: 'New', icon: const Icon(Icons.add_rounded), onPressed: () => _newSheet(context, p, _root(p))),
            PopupMenuButton<String>(
              tooltip: 'More',
              icon: const Icon(Icons.more_vert_rounded),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              onSelected: (v) => switch (v) {
                'sort' => setState(() => _newestFirst = !_newestFirst),
                'collapse' => setState(_open.clear),
                'chat' => _chatIn(p!),
                _ => setState(() {}),
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'sort', child: ListTile(leading: const Icon(Icons.sort_rounded), title: Text(_newestFirst ? 'Sort by name' : 'Newest first'))),
                if (p != null) ...[
                  const PopupMenuItem(value: 'collapse', child: ListTile(leading: Icon(Icons.unfold_less_rounded), title: Text('Collapse all'))),
                  const PopupMenuItem(value: 'chat', child: ListTile(leading: Icon(Icons.chat_bubble_outline_rounded), title: Text('New chat in this project'))),
                ],
                const PopupMenuItem(value: 'refresh', child: ListTile(leading: Icon(Icons.refresh_rounded), title: Text('Refresh'))),
              ],
            ),
          ]),
        ]),
      ]),
    );
  }

  Widget _searchField(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        controller: _search,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: _project == null ? 'Search every project' : 'Search ${_project!.name}',
          prefixIcon: const Icon(Icons.search_rounded),
          filled: true,
          fillColor: cs.surfaceContainerHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
        ),
      ),
    );
  }

  void _chatIn(Project p) {
    final c = engine.newChat(projectId: p.id);
    engine.currentId = c.id;
    tab.value = 0;
  }

  // ---------------------------------------------------------------- projects

  /// (files, bytes, partial, known): from the cache; a missing or old entry is (re)computed
  /// on a background isolate and the screen updates when it is ready.
  (int, int, bool, bool) _stats(Directory d) {
    final have = _statCache[d.path];
    final fresh = have != null && DateTime.now().difference(have.$4) < const Duration(seconds: 15);
    if (!fresh && _statBusy.add(d.path)) {
      final path = d.path;
      _scanInBackground(path, _statLimit).then((r) {
        _statCache[path] = (r.$1, r.$2, r.$3, DateTime.now());
      }).whenComplete(() {
        _statBusy.remove(path);
        if (mounted) setState(() {});
      });
    }
    return have == null ? (0, 0, false, false) : (have.$1, have.$2, have.$3, true);
  }

  (int, int, bool, bool) _allStats() {
    var n = 0, b = 0, partial = false, known = true;
    for (final p in engine.projects) {
      final s = _stats(_root(p));
      n += s.$1; b += s.$2; partial |= s.$3; known &= s.$4;
    }
    return (n, b, partial, known);
  }

  /// "1,204 files · 3.2 MB", "at least 50000 files · …" when the count stopped at the limit.
  static String _fmtStats((int, int, bool, bool) s) =>
      !s.$4 ? 'Counting files…' : '${s.$3 ? 'at least ' : ''}${s.$1} file${s.$1 == 1 ? '' : 's'} · ${s.$3 ? '≥ ' : ''}${fmtBytes(s.$2)}';

  List<Widget> _projects(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      final all = [for (final p in engine.projects) ..._results(context, p, q, alone: false)];
      return all.isEmpty ? [_noMatches(context, q)] : all;
    }
    final cs = Theme.of(context).colorScheme;
    return [
      // The phone's own storage, next to the projects.
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        sliver: SliverToBoxAdapter(
          child: Material(
            color: cs.surfaceContainerHigh,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
              leading: Icon(Icons.smartphone_rounded, color: cs.primary),
              title: const Text('Internal storage'),
              subtitle: const Text('Browse your phone, open files, ask ChatGPT about them'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openStorage(context),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        sliver: SliverGrid.count(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.1,
          children: [for (final x in engine.projects) _ProjectCard(project: x, stats: _fmtStats(_stats(_root(x))), onTap: () => _openProject(x))],
        ),
      ),
    ];
  }

  // ---------------------------------------------------------------- tree

  List<FileSystemEntity> _kids(Directory d) {
    if (!d.existsSync()) return [];
    final l = d.listSync().where((e) => !e.path.split('/').last.startsWith('.')).toList();
    l.sort((a, b) {
      final da = a is Directory ? 0 : 1, db = b is Directory ? 0 : 1;
      if (da != db) return da - db;
      if (_newestFirst) return b.statSync().modified.compareTo(a.statSync().modified);
      return a.path.toLowerCase().compareTo(b.path.toLowerCase());
    });
    return l;
  }

  /// Flattens the open part of the tree into rows; `lines[i]` says whether depth i still has
  /// siblings below, so the guide line continues.
  void _flatten(Directory d, int depth, List<bool> lines, List<_Row> out) {
    final kids = _kids(d);
    for (var i = 0; i < kids.length; i++) {
      final e = kids[i];
      final last = i == kids.length - 1;
      out.add(_Row(e, depth, [...lines], last));
      if (e is Directory && _open.contains(e.path)) _flatten(e, depth + 1, [...lines, !last], out);
    }
  }

  List<Widget> _tree(BuildContext context, Project p) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty) return _results(context, p, q);
    final rows = <_Row>[];
    _flatten(_root(p), 0, const [], rows);
    if (rows.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
            child: Column(children: [
              Container(
                width: 88, height: 88,
                decoration: ShapeDecoration(color: cs.secondaryContainer, shape: MaterialShapeBorder(shape: MaterialShapes.cookie7Sided)),
                child: Icon(Icons.folder_open_rounded, size: 40, color: cs.onSecondaryContainer),
              ),
              const SizedBox(height: 16),
              Text('Nothing here yet', style: t.titleLarge),
              const SizedBox(height: 6),
              Text('Ask ChatGPT in a chat in this project to make a file, or add one with +.', textAlign: TextAlign.center,
                  style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(onPressed: () => _chatIn(p), icon: const Icon(Icons.chat_bubble_outline_rounded), label: const Text('New chat here')),
            ]),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        sliver: SliverToBoxAdapter(
          child: Material(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(28),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(children: [for (final r in rows) _treeRow(context, p, r)]),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _treeRow(BuildContext context, Project p, _Row r) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final e = r.entity;
    final name = e.path.split('/').last;
    final isDir = e is Directory;
    final open = isDir && _open.contains(e.path);
    final st = e.statSync();
    // Indentation stops growing after 6 levels (deeper rows show their level instead), so
    // deep trees never push names off the screen.
    const step = 22.0, maxDepth = 6;
    final shown = r.depth > maxDepth ? maxDepth : r.depth;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        if (isDir) {
          setState(() => open ? _open.remove(e.path) : _open.add(e.path));
        } else {
          openFilePreview(context, File(e.path), p);
        }
      },
      onLongPress: isDir ? () => _newSheet(context, p, e) : () => saveToDownloads(File(e.path)),
      child: SizedBox(
        height: 52,
        child: Row(children: [
          const SizedBox(width: 8),
          // Guide lines: one per open ancestor, plus the elbow into this row.
          SizedBox(
            width: step * shown,
            height: 52,
            child: CustomPaint(painter: _Guides(r.lines.length > maxDepth ? r.lines.sublist(r.lines.length - maxDepth) : r.lines, r.last, step, cs.outlineVariant)),
          ),
          if (r.depth > maxDepth)
            Padding(padding: const EdgeInsets.only(right: 4), child: Text('${r.depth}', style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant))),
          SizedBox(
            width: 28,
            child: isDir
                ? AnimatedRotation(
                    turns: open ? .25 : 0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                  )
                : null,
          ),
          Container(
            width: 34, height: 34,
            decoration: BoxDecoration(
              color: isDir ? (open ? cs.primary : cs.primaryContainer) : cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(isDir ? (open ? Icons.folder_open_rounded : Icons.folder_rounded) : fileIcon(name), size: 19,
                color: isDir ? (open ? cs.onPrimary : cs.onPrimaryContainer) : cs.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: t.bodyLarge?.copyWith(fontWeight: isDir ? FontWeight.w600 : FontWeight.w500)),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 16),
            child: Text(isDir ? _count(e) : '${fmtBytes(st.size)} · ${_ago(st.modified)}', style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
          ),
        ]),
      ),
    );
  }

  String _count(Directory d) {
    final n = _kids(d).length;
    return '$n item${n == 1 ? '' : 's'}';
  }

  static const _maxHits = 200;

  List<Widget> _results(BuildContext context, Project p, String q, {bool alone = true}) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final root = _root(p);
    final hits = <File>[];
    var more = false;
    if (root.existsSync()) {
      for (final e in root.listSync(recursive: true, followLinks: false)) {
        if (e is File && !e.path.contains('/.') && e.path.split('/').last.toLowerCase().contains(q)) {
          if (hits.length >= _maxHits) { more = true; break; }
          hits.add(e);
        }
      }
    }
    if (hits.isEmpty) {
      // Searching one project: say so. Across projects, only the overall empty state shows.
      return alone ? [_noMatches(context, q)] : [];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
          child: Text('${p.name} · ${more ? 'first $_maxHits matches — type more to narrow it' : '${hits.length} match${hits.length == 1 ? '' : 'es'}'}',
              style: t.labelLarge?.copyWith(color: cs.primary)),
        ),
      ),
      SliverList.builder(
        itemCount: hits.length,
        itemBuilder: (context, i) {
          final f = hits[i];
          final rel = f.path.substring(root.path.length + 1);
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: Icon(fileIcon(rel)),
            title: Text(rel.split('/').last),
            subtitle: Text(rel, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => openFilePreview(context, f, p),
            onLongPress: () => saveToDownloads(f),
          );
        },
      ),
    ];
  }

  Widget _noMatches(BuildContext context, String q) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
        child: Column(children: [
          Icon(Icons.search_off_rounded, size: 40, color: cs.onSurfaceVariant),
          const SizedBox(height: 12),
          Text('No file names contain "$q"', style: t.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          TextButton.icon(onPressed: () => setState(_search.clear), icon: const Icon(Icons.clear_rounded), label: const Text('Clear search')),
        ]),
      ),
    );
  }

  /// New file or folder inside [dir].
  Future<void> _newSheet(BuildContext context, Project p, Directory dir) async {
    final name = TextEditingController();
    var folder = false;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final t = Theme.of(ctx).textTheme;
        final where = dir.path == _root(p).path ? p.name : dir.path.substring(_root(p).path.length + 1);
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('New in $where', style: t.headlineSmall),
            const SizedBox(height: 16),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.description_outlined), label: Text('File')),
                ButtonSegment(value: true, icon: Icon(Icons.create_new_folder_outlined), label: Text('Folder')),
              ],
              selected: {folder},
              onSelectionChanged: (v) => set(() => folder = v.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              autofocus: true,
              decoration: InputDecoration(hintText: folder ? 'Folder name' : 'notes.md', border: OutlineInputBorder(borderRadius: BorderRadius.circular(18))),
              onSubmitted: (_) => Navigator.pop(ctx, true),
            ),
            const SizedBox(height: 12),
            SizedBox(height: 52, child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create'))),
          ]),
        );
      }),
    );
    final n = name.text.trim();
    if (ok != true || n.isEmpty || n.contains('/') || n.startsWith('.') || !context.mounted) return;
    final path = '${dir.path}/$n';
    final type = FileSystemEntity.typeSync(path);
    if (type != FileSystemEntityType.notFound && (folder || type != FileSystemEntityType.file)) {
      engine.toast(type == FileSystemEntityType.directory ? 'A folder named "$n" already exists here' : 'A file named "$n" already exists here');
      return;
    }
    try {
      if (folder) {
        await Directory(path).create(recursive: true);
      } else {
        final f = File(path);
        if (!await f.exists()) await f.create(recursive: true);
        if (context.mounted) openFilePreview(context, f, p);
      }
    } on FileSystemException catch (e) {
      engine.toast('Could not create "$n": ${e.osError?.message ?? e.message}');
      return;
    }
    if (mounted) setState(() => _open.add(dir.path));
  }
}

class _Row {
  _Row(this.entity, this.depth, this.lines, this.last);
  final FileSystemEntity entity;
  final int depth;
  final List<bool> lines;
  final bool last;
}

/// Draws the tree's guide lines: a vertical line for each ancestor level that continues, and
/// an elbow into the row itself.
class _Guides extends CustomPainter {
  _Guides(this.lines, this.last, this.step, this.color);
  final List<bool> lines;
  final bool last;
  final double step;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (lines.isEmpty) return;
    final p = Paint()..color = color..strokeWidth = 1.5..style = PaintingStyle.stroke..strokeCap = StrokeCap.round;
    for (var i = 0; i < lines.length - 1; i++) {
      if (lines[i + 1]) canvas.drawLine(Offset(step * i + 14, 0), Offset(step * i + 14, size.height), p);
    }
    final x = step * (lines.length - 1) + 14;
    final mid = size.height / 2;
    final path = Path()
      ..moveTo(x, 0)
      ..lineTo(x, last ? mid - 8 : size.height);
    if (last) path.quadraticBezierTo(x, mid, x + 8, mid);
    canvas.drawPath(path, p);
    if (!last) canvas.drawLine(Offset(x, mid), Offset(size.width + 6, mid), p);
    if (last) canvas.drawLine(Offset(x + 8, mid), Offset(size.width + 6, mid), p);
  }

  @override
  bool shouldRepaint(_Guides o) => !listEquals(o.lines, lines) || o.last != last || o.color != color || o.step != step;
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({required this.project, required this.stats, required this.onTap});
  final Project project;
  final String stats;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final repo = project.repo != null;
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: () { HapticFeedback.selectionClick(); onTap(); },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 48, height: 48,
                decoration: ShapeDecoration(color: repo ? cs.tertiaryContainer : cs.primaryContainer, shape: MaterialShapeBorder(shape: repo ? MaterialShapes.cookie6Sided : MaterialShapes.square)),
                child: Icon(repo ? Icons.cloud_outlined : Icons.folder_rounded, color: repo ? cs.onTertiaryContainer : cs.onPrimaryContainer),
              ),
              const Spacer(),
              Icon(Icons.arrow_outward_rounded, color: cs.onSurfaceVariant, size: 20),
            ]),
            const Spacer(),
            Text(project.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(repo ? project.repo! : stats, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

String _ago(DateTime d) {
  final s = DateTime.now().difference(d);
  if (s.inMinutes < 1) return 'now';
  if (s.inHours < 1) return '${s.inMinutes}m';
  if (s.inDays < 1) return '${s.inHours}h';
  if (s.inDays < 7) return '${s.inDays}d';
  return '${d.day}/${d.month}';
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

void openFilePreview(BuildContext context, File f, Project? p) {
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => FilePreviewPage(file: f, project: p)));
}

/// Opens a file: text and code in an editor that saves as you type (undo/redo, copy, share,
/// Markdown and web previews in the menu), images in a zoomable viewer. The bar at the bottom
/// asks ChatGPT to change the file.
class FilePreviewPage extends StatefulWidget {
  const FilePreviewPage({super.key, required this.file, this.project});
  final File file;
  final Project? project;
  @override
  State<FilePreviewPage> createState() => _FilePreviewPageState();
}

class _FilePreviewPageState extends State<FilePreviewPage> {
  File get file => widget.file;
  String get _name => file.path.split('/').last;
  late final String _kind; // image | text | binary | large | missing
  final _text = TextEditingController();
  final _undo = UndoHistoryController();
  final _ask = TextEditingController();
  bool _preview = false;
  Timer? _save;
  /// The text on disk as this editor last read or wrote it, and that file's size and time:
  /// a save first checks the file still matches, so edits made elsewhere are never overwritten.
  String _saved = '';
  (int, DateTime)? _disk;
  bool _saving = false;
  String? _error;
  bool _conflict = false;
  Future<void>? _inFlight;

  @override
  void initState() {
    super.initState();
    final ext = _ext(_name);
    if (!file.existsSync()) {
      _kind = 'missing';
    } else if (_imageExt.contains(ext)) {
      _kind = 'image';
    } else if (file.lengthSync() > 400 * 1024) {
      _kind = 'large';
    } else {
      String? s;
      try { s = utf8.decode(file.readAsBytesSync()); } catch (_) {}
      _kind = s == null ? 'binary' : 'text';
      _text.text = _saved = s ?? '';
      _disk = _stamp();
      _preview = ext == 'md' && s != null && s.trim().isNotEmpty;
    }
    _text.addListener(_changed);
  }

  (int, DateTime)? _stamp() {
    try {
      final st = file.statSync();
      return st.type == FileSystemEntityType.notFound ? null : (st.size, st.modified);
    } catch (_) {
      return null;
    }
  }

  bool get _dirty => _kind == 'text' && _text.text != _saved;

  void _changed() {
    _save?.cancel();
    if (_dirty && !_conflict) _save = Timer(const Duration(milliseconds: 600), _flush);
    setState(() {}); // the status line says "Unsaved changes" at once
  }

  /// Saves the editor's text if it changed: refused (and shown as a conflict) when the file
  /// changed on disk since it was opened; written to a temporary file and renamed into place,
  /// so a failure never leaves a half-written file; failures keep the edits and offer Retry.
  Future<bool> _flush({bool force = false}) async {
    if (_inFlight != null) await _inFlight;
    if (!_dirty) return true;
    if (_conflict && !force) return false;
    final text = _text.text;
    final c = Completer<void>();
    _inFlight = c.future;
    if (mounted) setState(() { _saving = true; _error = null; });
    try {
      final now = _stamp();
      if (!force && now != _disk) {
        String? onDisk;
        try { onDisk = now == null ? null : await file.readAsString(); } catch (_) {}
        if (onDisk != _saved) {
          if (mounted) setState(() => _conflict = true);
          return false;
        }
      }
      final tmp = File('${file.path}.fusion-${DateTime.now().microsecondsSinceEpoch}.tmp');
      try {
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(file.path);
      } catch (_) {
        try { if (await tmp.exists()) await tmp.delete(); } catch (_) {}
        rethrow;
      }
      _saved = text;
      _disk = _stamp();
      _conflict = false;
      return true;
    } catch (e) {
      _error = e is FileSystemException ? (e.osError?.message ?? e.message) : '$e';
      return false;
    } finally {
      _saving = false;
      _inFlight = null;
      c.complete();
      if (mounted) setState(() {});
    }
  }

  /// The file changed elsewhere: load that version (dropping these edits) or keep these.
  Future<void> _resolve(bool keepMine) async {
    if (keepMine) {
      await _flush(force: true);
    } else {
      try {
        final s = await file.readAsString();
        _text.removeListener(_changed);
        _text.text = _saved = s;
        _text.addListener(_changed);
        _disk = _stamp();
        setState(() { _conflict = false; _error = null; });
      } catch (e) {
        setState(() => _error = '$e');
      }
    }
  }

  @override
  void dispose() {
    _save?.cancel();
    // Pending edits are written on the way out (not over a conflicting change).
    if (_dirty && !_conflict) _flush();
    _text.removeListener(_changed);
    _undo.dispose();
    _ask.dispose();
    // The controller is released after the last save has read it.
    final ctl = _text;
    (_inFlight ?? Future.value()).whenComplete(ctl.dispose);
    super.dispose();
  }

  String get _status => _conflict
      ? 'Changed elsewhere — not saved'
      : _error != null
          ? 'Not saved'
          : _saving
              ? 'Saving…'
              : _dirty
                  ? 'Unsaved changes'
                  : 'Saved';

  /// The path inside the project folder, as ChatGPT sees it.
  String get _rel {
    final p = widget.project;
    if (p == null) return _name;
    final root = '${Store.workspace.path}/${p.folder}/';
    return file.path.startsWith(root) ? file.path.substring(root.length) : _name;
  }

  Future<void> _askChatGPT() async {
    final what = _ask.text.trim();
    final p = widget.project;
    if (what.isEmpty || p == null) return;
    if (!engine.settings.signedIn && !engine.useApi) { engine.showPage(null); return; }
    if (!await _flush()) { engine.toast('Save the file first (${_conflict ? 'it changed elsewhere' : _error ?? 'not saved'})'); return; }
    if (!mounted) return;
    final c = engine.newChat(projectId: p.id, title: 'Change $_name');
    engine.sendMessage(c, 'Change the file `$_rel` in this project: $what\n\nRead it first, make the change with the edit or write tool, then tell me briefly what changed.');
    Navigator.of(context).popUntil((r) => r.isFirst);
    tab.value = 0;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final ext = _ext(_name);
    final text = _kind == 'text';
    Widget body;
    switch (_kind) {
      case 'image':
        body = InteractiveViewer(maxScale: 6, child: Center(child: Image.file(file)));
      case 'text':
        body = _preview
            ? MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(engine.settings.fileFont / 16.5)),
                child: ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [RichReply(text: _text.text)]),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
                child: TextField(
                  controller: _text,
                  undoController: _undo,
                  maxLines: null,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: TextStyle(fontFamily: _prose(ext) ? null : 'JetBrainsMono', fontSize: _prose(ext) ? engine.settings.fileFont : engine.settings.fileFont - 1.5, height: 1.6, color: cs.onSurface),
                  decoration: const InputDecoration(border: InputBorder.none, isCollapsed: true, hintText: 'Empty file. Start typing.'),
                ),
              );
      default:
        body = Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(fileIcon(_name), size: 56, color: cs.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(switch (_kind) { 'missing' => 'This file no longer exists', 'large' => 'Too large to open here', _ => "Can't open this kind of file" },
                  style: t.titleMedium),
              const SizedBox(height: 4),
              if (_kind != 'missing')
                Text('Save it to Downloads to open it in another app.', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        );
    }
    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(children: [
              RoundAction(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: () => Navigator.pop(context)),
              Expanded(
                child: Column(children: [
                  Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(
                    text ? _status : (widget.project?.name ?? ''),
                    style: t.labelSmall?.copyWith(color: _conflict || _error != null ? cs.error : cs.onSurfaceVariant),
                  ),
                ]),
              ),
              if (text && !_preview)
                ActionPill(children: [
                  ValueListenableBuilder(
                    valueListenable: _undo,
                    builder: (_, v, _) => IconButton(tooltip: 'Undo', onPressed: v.canUndo ? _undo.undo : null, icon: const Icon(Icons.undo_rounded)),
                  ),
                  ValueListenableBuilder(
                    valueListenable: _undo,
                    builder: (_, v, _) => IconButton(tooltip: 'Redo', onPressed: v.canRedo ? _undo.redo : null, icon: const Icon(Icons.redo_rounded)),
                  ),
                ])
              else
                const SizedBox(width: 48),
              const SizedBox(width: 8),
              Material(
                color: cs.surfaceContainerLow,
                shape: CircleBorder(side: BorderSide(color: cs.outlineVariant.withValues(alpha: .6))),
                child: PopupMenuButton<String>(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert_rounded),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  onSelected: (v) async {
                    switch (v) {
                      case 'preview': setState(() => _preview = !_preview);
                      case 'web':
                        // The page shows the latest edits: saved first, or else a snapshot of them.
                        var show = file;
                        if (!await _flush()) {
                          show = File('${Directory.systemTemp.path}/preview-${DateTime.now().millisecondsSinceEpoch}-$_name');
                          await show.writeAsString(_text.text);
                          engine.toast('Showing your unsaved edits (the file itself was not saved)');
                        }
                        if (!context.mounted) return;
                        Navigator.of(context).push(MaterialPageRoute(builder: (_) => WebPreviewPage(file: show, title: _name)));
                      case 'size': await _textSize(context); if (mounted) setState(() {});
                      case 'copy': Clipboard.setData(ClipboardData(text: _text.text)); engine.toast('Copied');
                      case 'share': shareText(_text.text, _name);
                      case 'save':
                        if (_kind == 'text' && !await _flush()) { engine.toast('Not saved yet, so Downloads would get the old version'); return; }
                        saveToDownloads(file);
                    }
                  },
                  itemBuilder: (_) => [
                    if (text && ext == 'md')
                      PopupMenuItem(value: 'preview', child: ListTile(leading: Icon(_preview ? Icons.edit_outlined : Icons.visibility_outlined), title: Text(_preview ? 'Edit' : 'Preview'))),
                    if (ext == 'html' || ext == 'htm')
                      const PopupMenuItem(value: 'web', child: ListTile(leading: Icon(Icons.play_arrow_rounded), title: Text('Open the page'))),
                    if (text) const PopupMenuItem(value: 'copy', child: ListTile(leading: Icon(Icons.copy_rounded), title: Text('Copy all'))),
                    if (text) const PopupMenuItem(value: 'size', child: ListTile(leading: Icon(Icons.format_size_rounded), title: Text('Text size'))),
                    if (text) const PopupMenuItem(value: 'share', child: ListTile(leading: Icon(Icons.share_outlined), title: Text('Share'))),
                    if (_kind != 'missing') const PopupMenuItem(value: 'save', child: ListTile(leading: Icon(Icons.download_rounded), title: Text('Save to Downloads'))),
                  ],
                ),
              ),
            ]),
          ),
          if (_conflict || _error != null)
            MaterialBanner(
              leading: Icon(_conflict ? Icons.sync_problem_rounded : Icons.error_outline_rounded, color: cs.error),
              content: Text(_conflict
                  ? 'This file was changed outside the editor (perhaps by ChatGPT) since you opened it. Your edits are kept here.'
                  : 'Could not save: $_error. Your edits are kept here.'),
              actions: _conflict
                  ? [
                      TextButton(onPressed: () => _resolve(false), child: const Text('Load theirs')),
                      TextButton(onPressed: () => _resolve(true), child: const Text('Keep mine')),
                    ]
                  : [TextButton(onPressed: _flush, child: const Text('Retry'))],
            ),
          Expanded(child: body),
          if (widget.project != null && _kind != 'missing') AskBar(controller: _ask, onSend: _askChatGPT, hint: 'Ask ChatGPT to change it'),
        ]),
      ),
    );
  }
}

/// Counts files and bytes under [path] (hidden entries skipped), stopping at [limit] files.
/// Top level on purpose: a closure made inside a State method can carry the widget tree with
/// it, which cannot be sent to another isolate.
Future<(int, int, bool)> _scanInBackground(String path, int limit) => Isolate.run(() => _scan(path, limit));

(int, int, bool) _scan(String path, int limit) {
  final d = Directory(path);
  var n = 0, b = 0;
  if (!d.existsSync()) return (0, 0, false);
  for (final e in d.listSync(recursive: true, followLinks: false)) {
    if (e is File && !e.path.contains('/.')) {
      if (n >= limit) return (n, b, true);
      n++;
      try { b += e.lengthSync(); } catch (_) {}
    }
  }
  return (n, b, false);
}


bool _prose(String ext) => const {'md', 'txt', 'text', 'markdown', 'rtf', 'log', 'csv', ''}.contains(ext);

/// The file viewer's text size, with a live sample; saved in Settings.
Future<void> _textSize(BuildContext context) => showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final s = engine.settings, t = Theme.of(ctx).textTheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Text size', style: t.titleMedium),
            const SizedBox(height: 12),
            Text('The quick brown fox jumps over the lazy dog.', style: TextStyle(fontSize: s.fileFont, height: 1.6)),
            Row(children: [
              const Icon(Icons.text_decrease_rounded, size: 20),
              Expanded(
                child: Slider(
                  value: s.fileFont, min: 12, max: 30, divisions: 18, label: s.fileFont.round().toString(),
                  onChanged: (v) { engine.update((x) => x.fileFont = v); set(() {}); },
                ),
              ),
              const Icon(Icons.text_increase_rounded, size: 24),
            ]),
          ]),
        );
      }),
    );
