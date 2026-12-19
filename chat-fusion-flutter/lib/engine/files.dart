part of 'engine.dart';

/// file_download / file_import / file_open: native downloads (progress + SHA-256), ChatGPT
/// attachments pulled through the signed-in page, and Android's own handlers (APKs go to the
/// system installer, which always asks the user).
extension FileTools on Engine {
  static final Map<String, Item> _progress = {};

  /// The chat's Space folder where downloads and attachments land.
  String sharedDir(Chat c) => '${Store.workspace.path}/${projectOf(c).folder}/Shared';

  String _safeName(String n) {
    final s = n.split('/').last.split('?').first.replaceAll(RegExp(r'[^\w.\- ()\[\]]'), '_').trim();
    return s.isEmpty ? 'file' : (s.length > 120 ? s.substring(s.length - 120) : s);
  }

  String _dest(Chat c, String? path, String name) {
    final p = (path ?? '').trim();
    if (p.isEmpty) return '${sharedDir(c)}/${_safeName(name)}';
    if (p.startsWith('/')) return p.endsWith('/') ? '$p${_safeName(name)}' : p;
    return '${sharedDir(c)}/$p';
  }

  /// Saves what the user sends to ChatGPT ({name, data base64}) into Shared too.
  Future<void> keepSent(Chat c, List<Map<String, dynamic>> files) async {
    try {
      final d = Directory(sharedDir(c));
      await d.create(recursive: true);
      for (final f in files) {
        if (f['data'] is! String) continue;
        await File('${d.path}/${_safeName('${f['name'] ?? 'attachment'}')}').writeAsBytes(base64Decode(f['data'] as String));
      }
    } catch (_) {}
  }

  void onFileProgress(Map<String, dynamic> d) {
    final card = _progress[d['path']];
    if (card == null) return;
    final done = (d['done'] as num?)?.toInt() ?? 0, total = (d['total'] as num?)?.toInt() ?? -1;
    String mb(int b) => (b / 1048576).toStringAsFixed(1);
    card.meta = total > 0 ? '${(done * 100 / total).round()}% · ${mb(done)} / ${mb(total)} MB' : '${mb(done)} MB';
    changed();
  }

  Future<Map<String, dynamic>> fileTool(Chat c, Item card, String t, Map<String, dynamic> a) async {
    switch (t) {
      case 'file_download':
        final url = '${a['url'] ?? ''}'.trim();
        final u = Uri.tryParse(url);
        if (u == null || !(u.scheme == 'https' || u.scheme == 'http')) return {'ok': false, 'error': 'Give a direct http(s) URL'};
        final dest = _dest(c, a['path'] as String?, a['name'] as String? ?? (u.pathSegments.isEmpty ? 'download' : u.pathSegments.last));
        if (!await _approve(c, card, 'Download ${u.host} → ${dest.split('/').last}', settings.files == 'off' ? 'ask' : settings.files)) {
          return {'ok': false, 'error': 'The user denied this'};
        }
        _progress[dest] = card;
        try {
          final r = await Native.async('fileDownload', [url, dest, '${a['sha256'] ?? ''}'], const Duration(minutes: 30));
          if (r['ok'] == true) card.meta = '${((r['bytes'] as num? ?? 0) / 1048576).toStringAsFixed(1)} MB${r['verified'] == true ? ' · checksum ok' : ''}';
          if (r['ok'] == true) r['in_space'] = 'Space → Shared';
          return r;
        } finally {
          _progress.remove(dest);
        }
      case 'file_import':
        final page = await pageFor(c);
        final list = await page.files();
        final files = (list['files'] as List? ?? const []).cast<Map>();
        if (files.isEmpty) return {'ok': false, 'error': 'No file links in ChatGPT\'s recent replies'};
        final want = '${a['name'] ?? ''}'.toLowerCase();
        final f = want.isEmpty ? files.last : files.lastWhere((f) => '${f['name']}'.toLowerCase().contains(want), orElse: () => const {});
        if (f.isEmpty) return {'ok': false, 'error': 'No file named like "$want"', 'files': files.map((f) => f['name']).toList()};
        final dest = _dest(c, a['path'] as String?, '${f['name']}');
        card.meta = 'Importing ${f['name']}';
        changed();
        var parts = 0;
        final r = await page.fetchFile('${f['href']}', '${f['message'] ?? ''}', (part, first) async {
          final w = await Native.async('fileAppend', [dest, part, first], const Duration(seconds: 60));
          if (w['ok'] != true) throw Exception(w['error'] ?? 'write failed');
          card.meta = '${(((w['bytes'] as num?) ?? 0) / 1048576).toStringAsFixed(1)} MB';
          if (++parts % 4 == 0) changed();
        });
        if (r['ok'] != true) return r;
        final h = await Native.async('fileSha', [dest]);
        card.meta = '${f['name']} · ${(((h['bytes'] as num?) ?? 0) / 1048576).toStringAsFixed(1)} MB';
        return {'ok': true, 'path': dest, 'name': f['name'], 'type': r['type'], 'bytes': h['bytes'], 'sha256': h['sha256'], 'in_space': 'Space → Shared'};
      case 'file_open':
        final path = _dest(c, a['path'] as String?, '${a['name'] ?? ''}');
        if (!await File(path).exists()) return {'ok': false, 'error': 'No such file: $path'};
        final apk = path.toLowerCase().endsWith('.apk');
        if (!await _approve(c, card, apk ? 'Install ${path.split('/').last}' : 'Open ${path.split('/').last}', apk ? 'ask' : 'auto')) {
          return {'ok': false, 'error': 'The user denied this'};
        }
        return Native.async('fileOpen', [path]);
    }
    return {'ok': false, 'error': 'unknown tool $t'};
  }
}
