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
    final blocks = [for (final b in (spec['blocks'] as List? ?? [])) if (b is Map) Map<String, dynamic>.from(b)];
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(24), border: Border.all(color: cs.outlineVariant.withValues(alpha: .5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (spec['title'] != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('${spec['title']}', style: t.titleMedium)),
        for (final (i, b) in blocks.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 12), child: _block(context, b)),
      ]),
    );
  }

  Widget _block(BuildContext context, Map<String, dynamic> b) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    List<Map<String, dynamic>> items() => [for (final x in (b['items'] as List? ?? [])) if (x is Map) Map<String, dynamic>.from(x) else {'title': '$x', 'label': '$x'}];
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
        return Column(children: [
          for (final x in items().take(60))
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
        ]);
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
        final cols = [for (final c in (b['columns'] as List? ?? [])) '$c'];
        final rows = [for (final r in (b['rows'] as List? ?? [])) if (r is List) [for (final c in r) '$c']];
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 40,
            dataRowMinHeight: 36,
            dataRowMaxHeight: 52,
            columnSpacing: 22,
            horizontalMargin: 4,
            columns: [for (final c in cols) DataColumn(label: Text(c, style: t.labelLarge))],
            rows: [
              for (final r in rows.take(100))
                DataRow(cells: [for (var i = 0; i < cols.length; i++) DataCell(Text(i < r.length ? r[i] : ''))]),
            ],
          ),
        );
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
            Expanded(child: Text('${b['text'] ?? ''}', style: t.bodyMedium?.copyWith(color: fg))),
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
    _c.loadFile(widget.file.path);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [IconButton(tooltip: 'Reload', icon: const Icon(Icons.refresh_rounded), onPressed: () => _c.reload())],
      ),
      body: SafeArea(top: false, child: WebViewWidget(controller: _c)),
    );
  }
}
