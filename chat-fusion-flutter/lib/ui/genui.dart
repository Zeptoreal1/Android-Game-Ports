import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../engine/models.dart';
import '../main.dart';
import 'markdown.dart';

const _icons = <String, IconData>{
  'file': Icons.description_outlined, 'folder': Icons.folder_outlined, 'image': Icons.image_outlined, 'code': Icons.code_rounded,
  'check': Icons.check_circle_outline_rounded, 'warning': Icons.warning_amber_rounded, 'error': Icons.error_outline_rounded,
  'phone': Icons.smartphone_rounded, 'app': Icons.apps_rounded, 'link': Icons.link_rounded, 'star': Icons.star_outline_rounded,
  'time': Icons.schedule_rounded, 'download': Icons.download_rounded, 'music': Icons.music_note_outlined, 'video': Icons.movie_outlined,
  'game': Icons.sports_esports_outlined,
};

/// Renders a ```fusion-ui``` block: a small, safe set of native widgets that ChatGPT can compose
/// to show results. Nothing in it runs tools; buttons only send a message as the user.
class GenUi extends StatelessWidget {
  const GenUi({super.key, required this.source, this.chat, this.closed = true});
  final String source;
  final Chat? chat;
  final bool closed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    Map<String, dynamic>? spec;
    try {
      final v = jsonDecode(source);
      if (v is Map) spec = Map<String, dynamic>.from(v);
    } catch (_) {}
    if (spec == null) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(22)),
        child: Row(children: [
          if (!closed) const SizedBox(width: 20, height: 20, child: LoadingIndicator()) else Icon(Icons.dashboard_customize_outlined, color: cs.onSurfaceVariant),
          const SizedBox(width: 12),
          Text(closed ? 'This view could not be read' : 'Building a view…', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      );
    }
    final rawBlocks = spec['blocks'];
    final blocks = [for (final b in (rawBlocks is List ? rawBlocks : const [])) if (b is Map) Map<String, dynamic>.from(b)];
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(24), border: Border.all(color: cs.outlineVariant.withValues(alpha: .5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (spec['title'] != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('${spec['title']}', style: t.titleMedium)),
        for (final (i, b) in blocks.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 12), child: _safeBlock(context, b)),
      ]),
    );
  }

  /// A malformed block (wrong types from the model) shows a small note instead of breaking the reply.
  Widget _safeBlock(BuildContext context, Map<String, dynamic> b) {
    try {
      return _block(context, b);
    } catch (e) {
      final cs = Theme.of(context).colorScheme;
      return Text('A "${b['type']}" block could not be shown.', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant));
    }
  }

  Widget _block(BuildContext context, Map<String, dynamic> b) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    List<Map<String, dynamic>> items() {
      final raw = b['items'];
      return [for (final x in (raw is List ? raw : const [])) if (x is Map) Map<String, dynamic>.from(x) else {'title': '$x', 'label': '$x'}];
    }
    switch ('${b['type']}') {
      case 'text':
        return RichReply(text: '${b['text'] ?? ''}');
      case 'stats':
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in items())
            Container(
              constraints: const BoxConstraints(minWidth: 96),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text('${s['value'] ?? ''}', style: t.headlineSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
                Text('${s['label'] ?? ''}', style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
              ]),
            ),
        ]);
      case 'list':
        final all = items();
        return _Capped(count: all.length, limit: 60, noun: 'items', builder: (n) => Column(children: [
          for (final x in all.take(n))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 34, height: 34,
                  decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                  child: Icon(_icons['${x['icon']}'] ?? Icons.circle_outlined, size: 18, color: cs.onSurfaceVariant),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${x['title'] ?? ''}', style: t.bodyLarge),
                    if (x['subtitle'] != null) Text('${x['subtitle']}', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
              ]),
            ),
        ]));
      case 'progress':
        final v = (b['value'] is num ? (b['value'] as num).toDouble() : double.tryParse('${b['value']}') ?? 0).clamp(0.0, 1.0);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${b['label'] ?? ''}', style: t.bodyMedium)),
            Text('${(v * 100).round()}%', style: t.labelLarge?.copyWith(color: cs.primary)),
          ]),
          const SizedBox(height: 6),
          ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: v, minHeight: 8)),
        ]);
      case 'table':
        final rc = b['columns'], rr = b['rows'];
        final cols = [for (final c in (rc is List ? rc : const [])) '$c'];
        final rows = [for (final r in (rr is List ? rr : const [])) if (r is List) [for (final c in r) '$c'] else if (r is Map) [for (final c in cols) '${r[c] ?? ''}']];
        if (cols.isEmpty) return const SizedBox.shrink();
        return _Capped(count: rows.length, limit: 100, noun: 'rows', builder: (n) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 40,
            dataRowMinHeight: 36,
            dataRowMaxHeight: 52,
            columnSpacing: 22,
            horizontalMargin: 4,
            columns: [for (final c in cols) DataColumn(label: Text(c, style: t.labelLarge))],
            rows: [
              for (final r in rows.take(n))
                DataRow(cells: [for (var i = 0; i < cols.length; i++) DataCell(Text(i < r.length ? r[i] : ''))]),
            ],
          ),
        ));
      case 'callout':
        final tone = '${b['tone'] ?? 'info'}';
        final (icon, fg, bg) = switch (tone) {
          'success' => (Icons.check_circle_outline_rounded, cs.onPrimaryContainer, cs.primaryContainer),
          'warning' => (Icons.warning_amber_rounded, cs.onTertiaryContainer, cs.tertiaryContainer),
          'error' => (Icons.error_outline_rounded, cs.onErrorContainer, cs.errorContainer),
          _ => (Icons.info_outline_rounded, cs.onSecondaryContainer, cs.secondaryContainer),
        };
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 20, color: fg),
            const SizedBox(width: 10),
            Expanded(child: Text.rich(inline(context, '${b['text'] ?? ''}', t.bodyMedium?.copyWith(color: fg)))),
          ]),
        );
      case 'chips':
        return Wrap(spacing: 6, runSpacing: 6, children: [
          for (final x in (b['items'] as List? ?? [])) Chip(label: Text(x is Map ? '${x['label'] ?? x['title'] ?? ''}' : '$x'), shape: const StadiumBorder(), visualDensity: VisualDensity.compact),
        ]);
      case 'buttons':
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (i, x) in items().take(6).indexed)
            (i == 0 ? FilledButton.new : FilledButton.tonal)(
              onPressed: chat == null || '${x['send'] ?? ''}'.isEmpty
                  ? null
                  : () {
                      HapticFeedback.lightImpact();
                      engine.sendMessage(chat!, '${x['send']}');
                    },
              child: Text('${x['label'] ?? ''}'),
            ),
        ]);
      case 'code':
        return CodeCard(code: '${b['text'] ?? ''}', lang: '${b['lang'] ?? ''}', maxLines: 60);
      case 'image':
        final f = chat == null ? null : _file(chat!, '${b['path'] ?? ''}');
        if (f == null || !f.existsSync()) return Text('Image not found: ${b['path']}', style: t.bodySmall?.copyWith(color: cs.error));
        return ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.file(f, fit: BoxFit.cover));
      case 'web':
        final f = chat == null ? null : _file(chat!, '${b['path'] ?? ''}');
        return _WebCard(file: f, title: '${b['title'] ?? (b['path'] ?? 'Preview')}');
      default:
        return Text('${b['text'] ?? ''}', style: t.bodyMedium);
    }
  }

  static File? _file(Chat c, String p) {
    if (p.isEmpty) return null;
    var rel = p.replaceAll(RegExp(r'^/+'), '');
    final folder = engine.folderOf(c);
    if (!rel.startsWith('projects/')) rel = '$folder/$rel';
    final f = File('${Store.workspace.path}/$rel');
    final norm = Uri.file(f.absolute.path).normalizePath().toFilePath();
    return norm.startsWith(Store.workspace.path) ? File(norm) : null;
  }
}

class _WebCard extends StatelessWidget {
  const _WebCard({required this.file, required this.title});
  final File? file;
  final String title;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final ok = file != null && file!.existsSync();
    return Material(
      color: cs.primaryContainer,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: ok ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WebPreviewPage(file: file!, title: title))) : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Icon(Icons.play_circle_fill_rounded, size: 36, color: cs.primary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.titleMedium?.copyWith(color: cs.onPrimaryContainer), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(ok ? 'Open the live preview' : 'File not found yet', style: t.bodySmall?.copyWith(color: cs.onPrimaryContainer)),
              ]),
            ),
            Icon(Icons.open_in_full_rounded, color: cs.onPrimaryContainer),
          ]),
        ),
      ),
    );
  }
}

/// Shows the first [limit] entries and says how many are hidden, with a button to show them all.
class _Capped extends StatefulWidget {
  const _Capped({required this.count, required this.limit, required this.noun, required this.builder});
  final int count, limit;
  final String noun;
  final Widget Function(int shown) builder;
  @override
  State<_Capped> createState() => _CappedState();
}

class _CappedState extends State<_Capped> {
  bool all = false;
  @override
  Widget build(BuildContext context) {
    final hidden = widget.count - widget.limit;
    if (hidden <= 0 || all) return widget.builder(widget.count);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      widget.builder(widget.limit),
      const SizedBox(height: 6),
      TextButton.icon(
        onPressed: () => setState(() => all = true),
        icon: const Icon(Icons.expand_more_rounded),
        label: Text('Showing ${widget.limit} of ${widget.count} ${widget.noun} · Show all'),
      ),
    ]);
  }
}

/// A full-screen preview of an HTML file from the workspace (a web page or game ChatGPT built).
/// It can load files next to it but nothing from the app; the page has no bridge to the app.
class WebPreviewPage extends StatefulWidget {
  const WebPreviewPage({super.key, required this.file, required this.title});
  final File file;
  final String title;
  @override
  State<WebPreviewPage> createState() => _WebPreviewPageState();
}

class _WebPreviewPageState extends State<WebPreviewPage> {
  late final WebViewController _c;
  @override
  void initState() {
    super.initState();
    _c = WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted);
    final p = _c.platform;
    if (p is AndroidWebViewController) {
      p.setAllowFileAccess(true);
      p.setMediaPlaybackRequiresUserGesture(false);
    }
    _c.setNavigationDelegate(NavigationDelegate(
      onPageStarted: (_) { if (mounted) setState(() { _loading = true; _error = null; }); },
      onPageFinished: (_) { if (mounted) setState(() => _loading = false); },
      onWebResourceError: (e) {
        // Only a failure of the page itself replaces the view; a missing image inside it does not.
        if (e.isForMainFrame == false || !mounted) return;
        setState(() { _loading = false; _error = e.description.isEmpty ? 'Error ${e.errorCode}' : e.description; });
      },
    ));
    _load();
  }

  bool _loading = true;
  String? _error;

  Future<void> _load() async {
    setState(() { _error = null; _loading = true; });
    if (!await widget.file.exists()) {
      if (mounted) setState(() { _loading = false; _error = 'The file is gone: ${widget.file.path}'; });
      return;
    }
    try {
      await _c.loadFile(widget.file.path);
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = '$e'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [IconButton(tooltip: 'Reload', icon: const Icon(Icons.refresh_rounded), onPressed: _load)],
      ),
      body: SafeArea(
        top: false,
        child: Stack(children: [
          WebViewWidget(controller: _c),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Positioned.fill(
              child: ColoredBox(
                color: cs.surface,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.error_outline_rounded, size: 40, color: cs.error),
                      const SizedBox(height: 12),
                      Text('This page could not be opened', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                      const SizedBox(height: 16),
                      FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Retry')),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
