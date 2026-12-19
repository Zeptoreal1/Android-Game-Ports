import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../engine/native.dart';
import '../main.dart';
import 'chat.dart' show composerFill;
import 'space.dart' show openFilePreview, saveToDownloads;

/// The phone's own storage (/sdcard), next to the projects in Space: browse folders, open
/// files, save them to Downloads or ask ChatGPT about one. Needs "All files access".
const storageRoot = '/storage/emulated/0';

/// Opens the storage browser at [path] (a folder, or a file whose folder opens and which then
/// opens itself), e.g. from app_navigate {to: "space", path}.
void openStorage(BuildContext context, [String path = storageRoot]) {
  var p = path.startsWith('/sdcard') ? path.replaceFirst('/sdcard', storageRoot) : path;
  if (!p.startsWith('/')) p = '$storageRoot/$p';
  final isFile = FileSystemEntity.isFileSync(p);
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoragePage(path: isFile ? File(p).parent.path : p)));
  if (isFile) openFilePreview(context, File(p), null);
}

class StoragePage extends StatefulWidget {
  const StoragePage({super.key, this.path = storageRoot});
  final String path;
  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  late String _path = widget.path;
  List<FileSystemEntity>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = Directory(_path).listSync().where((e) => !e.path.split('/').last.startsWith('.')).toList()
        ..sort((a, b) => a is Directory != b is Directory ? (a is Directory ? -1 : 1) : a.path.toLowerCase().compareTo(b.path.toLowerCase()));
      setState(() { _items = l; _error = null; });
    } catch (e) {
      setState(() { _items = null; _error = '$e'; });
    }
  }

  void _go(String p) { _path = p; _load(); }

  void _ask(String path) {
    composerFill.value = 'About ${path.replaceFirst(storageRoot, '/sdcard')}: ';
    engine.navRequest.value = (0, DateTime.now().microsecondsSinceEpoch);
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  String _size(int b) => b < 1024 ? '$b B' : b < 1 << 20 ? '${(b / 1024).toStringAsFixed(0)} KB' : '${(b / (1 << 20)).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final rel = _path == storageRoot ? 'Internal storage' : _path.split('/').last;
    return PopScope(
      canPop: _path == widget.path || _path == storageRoot,
      onPopInvokedWithResult: (did, _) { if (!did) _go(Directory(_path).parent.path); },
      child: Scaffold(
        appBar: AppBar(
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(rel, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(_path.replaceFirst(storageRoot, '/sdcard'), style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
          actions: [
            IconButton(tooltip: 'Ask ChatGPT about this folder', icon: const Icon(Icons.auto_awesome_outlined), onPressed: () => _ask(_path)),
          ],
        ),
        body: _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Chat Fusion needs “All files access” to show your phone storage.', style: t.titleMedium),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () async { await Native.raw('sdGrant'); },
                    icon: const Icon(Icons.lock_open_rounded),
                    label: const Text('Allow access'),
                  ),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ]),
              )
            : _items == null
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 120),
                      itemCount: _items!.length,
                      itemBuilder: (_, i) {
                        final e = _items![i];
                        final name = e.path.split('/').last;
                        final dir = e is Directory;
                        final st = dir ? null : (e as File).statSync();
                        return ListTile(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                          leading: Icon(dir ? Icons.folder_rounded : Icons.insert_drive_file_outlined, color: dir ? cs.primary : cs.onSurfaceVariant),
                          title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: st == null ? null : Text(_size(st.size)),
                          onTap: () => dir ? _go(e.path) : openFilePreview(context, e as File, null),
                          trailing: PopupMenuButton<String>(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                            onSelected: (v) => v == 'ask' ? _ask(e.path) : saveToDownloads(File(e.path)),
                            itemBuilder: (_) => [
                              const PopupMenuItem(value: 'ask', child: Text('Ask ChatGPT about this')),
                              if (!dir) const PopupMenuItem(value: 'save', child: Text('Save a copy to Downloads')),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
      ),
    );
  }
}
