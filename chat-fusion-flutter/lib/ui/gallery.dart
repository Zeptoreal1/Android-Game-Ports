import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/native.dart';
import '../main.dart';
import 'expressive.dart';

/// What the gallery returns: chosen items ("image:12", "video:7"), or a request for the
/// system file browser instead.
class GalleryPick {
  const GalleryPick(this.ids, {this.browse = false});
  final List<String> ids;
  final bool browse;
}

/// Chat Fusion's own photo and video picker: the phone's newest photos and videos in a
/// rounded grid with Photos / Videos tabs, video lengths, numbered multi-select and a
/// "Browse files" way out. [multi] = false picks one (a background).
Future<GalleryPick?> showGallery(BuildContext context, {bool multi = true, String kind = 'any', String action = 'Attach'}) {
  return showModalBottomSheet<GalleryPick>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    builder: (_) => _Gallery(multi: multi, kind: kind, action: action),
  );
}

class _Gallery extends StatefulWidget {
  const _Gallery({required this.multi, required this.kind, required this.action});
  final bool multi;
  final String kind;
  final String action;
  @override
  State<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<_Gallery> {
  late String _kind = widget.kind;
  List<Map<String, dynamic>> _items = [];
  final List<String> _picked = [];
  bool _loading = true, _needsAccess = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final r = await engine.mediaList(kind: _kind, limit: 240);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _needsAccess = r['needs'] == 'media';
      _error = r['ok'] == true || _needsAccess ? null : '${r['error'] ?? 'Could not read the gallery'}';
      _items = [for (final x in (r['items'] as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)]
        ..sort((a, b) => ((b['modified'] as num?) ?? 0).compareTo((a['modified'] as num?) ?? 0));
    });
  }

  Future<void> _allow() async {
    await Native.raw('permRequest', ['media']);
    // Android shows its dialog; check again for up to 20 s.
    for (var i = 0; i < 40 && mounted; i++) {
      await Future.delayed(const Duration(milliseconds: 500));
      if ((await Native.json('permStatus'))['media'] == true) { _load(); return; }
    }
  }

  void _tap(String id) {
    HapticFeedback.selectionClick();
    if (!widget.multi) { Navigator.pop(context, GalleryPick([id])); return; }
    setState(() {
      if (_picked.contains(id)) { _picked.remove(id); } else if (_picked.length < 10) { _picked.add(id); }
      else { engine.toast('Up to 10 at a time'); }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .78,
      minChildSize: .4,
      maxChildSize: 1,
      builder: (context, scroll) => Container(
        decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: const BorderRadius.vertical(top: Radius.circular(32))),
        child: Stack(children: [
          CustomScrollView(controller: scroll, slivers: [
            SliverToBoxAdapter(
              child: Column(children: [
                const SizedBox(height: 10),
                Container(width: 36, height: 4, decoration: BoxDecoration(color: cs.onSurfaceVariant.withValues(alpha: .4), borderRadius: BorderRadius.circular(2))),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 4),
                  child: Row(children: [
                    Expanded(child: Text(widget.multi ? 'Photos and videos' : 'Choose a photo or video', style: t.titleLarge)),
                    TextButton.icon(
                      onPressed: () => Navigator.pop(context, const GalleryPick([], browse: true)),
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('Browse files'),
                    ),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'any', label: Text('All'), icon: Icon(Icons.apps_rounded)),
                      ButtonSegment(value: 'image', label: Text('Photos'), icon: Icon(Icons.photo_outlined)),
                      ButtonSegment(value: 'video', label: Text('Videos'), icon: Icon(Icons.videocam_outlined)),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (v) { _kind = v.first; _load(); },
                  ),
                ),
              ]),
            ),
            if (_needsAccess)
              SliverToBoxAdapter(child: _Access(onAllow: _allow))
            else if (_error != null)
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: t.bodyMedium?.copyWith(color: cs.error))))
            else if (_loading && _items.isEmpty)
              const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())))
            else if (_items.isEmpty)
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(48), child: Center(child: Text('Nothing here yet', style: t.bodyLarge))))
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 110),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4),
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final it = _items[i];
                    final id = '${it['id']}';
                    final n = _picked.indexOf(id);
                    return GalleryTile(item: it, number: n < 0 ? null : n + 1, onTap: () => _tap(id));
                  },
                ),
              ),
          ]),
          // The action button rises in when something is chosen.
          Positioned(
            left: 16, right: 16, bottom: 20,
            child: AnimatedSlide(
              offset: _picked.isEmpty ? const Offset(0, 2) : Offset.zero,
              duration: const Duration(milliseconds: 380),
              curve: springBouncy,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(58), shape: const StadiumBorder()),
                onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, GalleryPick(List.of(_picked))),
                icon: const Icon(Icons.check_rounded),
                label: Text('${widget.action} ${_picked.length}', style: t.titleMedium?.copyWith(color: cs.onPrimary)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Access extends StatelessWidget {
  const _Access({required this.onAllow});
  final VoidCallback onAllow;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(28)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.photo_library_outlined, size: 32, color: cs.primary),
        const SizedBox(height: 10),
        Text('See your photos and videos here', style: t.titleMedium),
        const SizedBox(height: 4),
        Text('Allow Chat Fusion to read your photos and videos to pick them here, use them as a background, or let ChatGPT find them when you ask. Nothing is sent anywhere until you attach it.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 14),
        FilledButton.icon(onPressed: onAllow, icon: const Icon(Icons.lock_open_rounded), label: const Text('Allow access')),
      ]),
    );
  }
}

/// One gallery item: a rounded thumbnail, the video length, and a numbered badge when chosen.
class GalleryTile extends StatelessWidget {
  const GalleryTile({super.key, required this.item, required this.onTap, this.number});
  final Map<String, dynamic> item;
  final int? number;
  final VoidCallback onTap;

  static String length(num? ms) {
    if (ms == null || ms <= 0) return '';
    final s = (ms / 1000).round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final on = number != null;
    final video = item['kind'] == 'video';
    return GestureDetector(
      onTap: onTap,
      child: AnimatedScale(
        scale: on ? .88 : 1,
        duration: const Duration(milliseconds: 320),
        curve: springBouncy,
        child: Stack(fit: StackFit.expand, children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(on ? 22 : 12)),
            child: _Thumb(id: '${item['id']}'),
          ),
          if (video)
            Positioned(
              right: 6, bottom: 6,
              child: Container(
                padding: const EdgeInsets.fromLTRB(4, 2, 7, 2),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(10)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.play_arrow_rounded, size: 14, color: Colors.white),
                  Text(length(item['duration_ms'] as num?), style: t.labelSmall?.copyWith(color: Colors.white)),
                ]),
              ),
            ),
          Positioned(
            right: 6, top: 6,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 26, height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? cs.primary : Colors.black.withValues(alpha: .25),
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: on ? Text('$number', style: t.labelMedium?.copyWith(color: cs.onPrimary, fontWeight: FontWeight.w700)) : null,
            ),
          ),
        ]),
      ),
    );
  }
}

class _Thumb extends StatefulWidget {
  const _Thumb({required this.id});
  final String id;
  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  late final Future<Uint8List?> _f = engine.mediaThumb(widget.id);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
        future: _f,
        builder: (_, s) => AnimatedOpacity(
          opacity: s.data == null ? 0 : 1,
          duration: const Duration(milliseconds: 200),
          child: s.data == null ? const SizedBox.expand() : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
        ),
      );
}

/// The + menu: Camera, Photos, Files, in a rounded card above the button.
Future<String?> showAttachMenu(BuildContext button) {
  final cs = Theme.of(button).colorScheme, t = Theme.of(button).textTheme;
  final box = button.findRenderObject() as RenderBox;
  final overlay = Overlay.of(button).context.findRenderObject() as RenderBox;
  final from = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  const rows = [
    ('camera', Icons.photo_camera_rounded, 'Camera'),
    ('photos', Icons.image_rounded, 'Photos'),
    ('files', Icons.attach_file_rounded, 'Files'),
  ];
  PopupMenuItem<String> row((String, IconData, String) r) => PopupMenuItem(
        value: r.$1,
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(children: [
          // The icon sits centred in its own round chip.
          Container(
            width: 34, height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: cs.secondaryContainer, shape: BoxShape.circle),
            child: Icon(r.$2, size: 19, color: cs.onSecondaryContainer),
          ),
          const SizedBox(width: 14),
          Text(r.$3, style: t.bodyLarge),
        ]),
      );
  return showMenu<String>(
    context: button,
    // Opens above the button, like ChatGPT's model picker: a thin outline, no heavy shadow.
    position: RelativeRect.fromLTRB(from.left, from.top - 172, overlay.size.width - from.left - 200, overlay.size.height - from.top + 8),
    color: cs.surfaceContainer,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: BorderSide(color: cs.outlineVariant.withValues(alpha: .7), width: .6),
    ),
    menuPadding: const EdgeInsets.symmetric(vertical: 6),
    constraints: const BoxConstraints(minWidth: 190, maxWidth: 220),
    items: [
      for (var k = 0; k < rows.length; k++) ...[
        if (k > 0) PopupMenuDivider(height: 1, thickness: .6, indent: 62, endIndent: 14, color: cs.outlineVariant.withValues(alpha: .5)),
        row(rows[k]),
      ],
    ],
  );
}
