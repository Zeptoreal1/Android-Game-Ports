part of 'engine.dart';

/// GitHub through its REST API with the user's own token (a fine-grained personal access token
/// with Contents and Pull requests read/write on the repos they choose). The token is sealed in
/// the Android Keystore by NativeBridge and only sent to api.github.com and
/// raw.githubusercontent.com.
///
/// A project imported from a repo keeps a pristine copy of the imported files (outside the
/// workspace), so its changes can be shown as diffs and turned into a pull request: one commit
/// on a new branch from the imported commit, then the PR against the branch it came from.
class GitHubError implements Exception {
  GitHubError(this.message);
  final String message;
  @override
  String toString() => message;
}

class RepoChange {
  RepoChange(this.path, this.before, this.after);
  /// Repository-relative (inside the project folder).
  final String path;
  final String? before, after; // null = absent on that side
}

/// What an import fetched and what it left out (limits, skipped folders, a truncated tree).
class ImportReport {
  int imported = 0;
  final skipped = <String, String>{}; // path → reason
  bool treeTruncated = false;
  bool get partial => skipped.isNotEmpty || treeTruncated;
  String summary() => [
        '$imported files imported',
        if (skipped.isNotEmpty) '${skipped.length} skipped',
        if (treeTruncated) 'GitHub cut the file list short, so some files may be missing',
      ].join(' · ');
  Map<String, dynamic> toJson() => {'imported': imported, 'skipped': skipped, 'treeTruncated': treeTruncated};
}

/// The repository list, and whether it stopped before the end.
class RepoList {
  RepoList(this.repos, this.partial);
  final List<Map<String, dynamic>> repos;
  final bool partial;
}

/// Thrown when an import is cancelled (its staging folder is removed).
class ImportCancelled implements Exception {
  @override
  String toString() => 'Import cancelled';
}

const _ghSkipDirs = {'.git', 'node_modules', '.dart_tool', 'build', '.gradle', '.fusion'};
const _ghMaxFile = 1024 * 1024, _ghMaxFiles = 1500, _ghMaxTotal = 40 * 1024 * 1024;

extension GitHub on Engine {
  Future<String> _ghToken() async => '${await Native.raw('githubToken') ?? ''}';

  Future<bool> githubConnected() async => (await _ghToken()).isNotEmpty;

  Future<dynamic> _gh(String method, String path, {Object? body, bool raw = false, String? host}) async {
    final token = await _ghToken();
    if (token.isEmpty) throw GitHubError('Connect GitHub first (Tools → GitHub).');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final uri = Uri.parse('https://${host ?? 'api.github.com'}$path');
      final req = await client.openUrl(method, uri);
      req.headers
        ..set('Authorization', 'Bearer $token')
        ..set('Accept', raw ? 'application/vnd.github.raw' : 'application/vnd.github+json')
        ..set('X-GitHub-Api-Version', '2022-11-28')
        ..set('User-Agent', 'ChatFusion-Android');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(const Duration(seconds: 60));
      // The body has its own bounds: at most 30 s without data, 5 minutes and 60 MB in all.
      final bytes = BytesBuilder(copy: false);
      final started = DateTime.now();
      await for (final chunk in res.timeout(const Duration(seconds: 30), onTimeout: (sink) {
        sink.addError(GitHubError('GitHub stopped sending data for 30 s'));
        sink.close();
      })) {
        bytes.add(chunk);
        if (bytes.length > 60 << 20) throw GitHubError('GitHub response is larger than 60 MB');
        if (DateTime.now().difference(started) > const Duration(minutes: 5)) throw GitHubError('GitHub download took longer than 5 minutes');
      }
      final data = bytes.takeBytes();
      if (res.statusCode >= 300) {
        var msg = 'GitHub answered ${res.statusCode}';
        try {
          final j = jsonDecode(utf8.decode(data));
          if (j is Map && j['message'] != null) msg += ': ${j['message']}';
        } catch (_) {}
        if (res.statusCode == 401) msg += ' (the token is wrong or expired)';
        if (res.statusCode == 403 || res.statusCode == 404) msg += ' (check the token can read/write this repo)';
        throw GitHubError(msg);
      }
      if (raw) return data;
      return data.isEmpty ? null : jsonDecode(utf8.decode(data));
    } finally {
      client.close(force: true);
    }
  }

  /// Saves the token after checking it with GitHub; returns the account name.
  Future<String> githubConnect(String token) async {
    await Native.raw('setGithubToken', [token.trim()]);
    try {
      final me = await _gh('GET', '/user');
      settings.githubUser = '${me['login']}';
      touch();
      return settings.githubUser;
    } catch (e) {
      await Native.raw('setGithubToken', ['']);
      rethrow;
    }
  }

  Future<void> githubDisconnect() async {
    await Native.raw('setGithubToken', ['']);
    settings.githubUser = '';
    touch();
  }

  /// Every repository the token can see, up to [maxPages] pages of 100; [RepoList.partial]
  /// says when there were more.
  Future<RepoList> githubRepos({int maxPages = 50}) async {
    final out = <Map<String, dynamic>>[];
    var partial = false;
    for (var page = 1; ; page++) {
      if (page > maxPages) { partial = true; break; }
      final list = await _gh('GET', '/user/repos?per_page=100&sort=pushed&page=$page');
      if (list is! List || list.isEmpty) break;
      for (final r in list) {
        out.add({'full': r['full_name'], 'private': r['private'] == true, 'branch': r['default_branch'], 'description': r['description'] ?? ''});
      }
      if (list.length < 100) break;
    }
    return RepoList(out, partial);
  }

  Directory _baseDir(Project p) => Directory('${Store.root.path}/github-base/${p.id}');

  /// Imports a repo's default branch (or [branch]) into a new project. [progress] gets
  /// (done, total). Files download into a staging folder that becomes the project only when
  /// every file arrived; a failure or [cancelled] removes it, so nothing is left behind.
  Future<(Project, ImportReport)> githubImport(String full, {String? branch, void Function(int, int)? progress, bool Function()? cancelled}) async {
    void check() { if (cancelled?.call() ?? false) throw ImportCancelled(); }
    final repo = await _gh('GET', '/repos/$full');
    final br = branch ?? '${repo['default_branch']}';
    final commit = await _gh('GET', '/repos/$full/commits/${Uri.encodeComponent(br)}');
    final sha = '${commit['sha']}';
    final tree = await _gh('GET', '/repos/$full/git/trees/${commit['commit']['tree']['sha']}?recursive=1');
    check();
    final report = ImportReport()..treeTruncated = tree['truncated'] == true;
    final files = <Map>[];
    var total = 0;
    for (final t in (tree['tree'] as List)) {
      if (t['type'] != 'blob') continue;
      final path = '${t['path']}';
      if (path.split('/').any(_ghSkipDirs.contains)) { report.skipped[path] = 'skipped folder'; continue; }
      final size = (t['size'] as num?)?.toInt() ?? 0;
      if (size > _ghMaxFile) { report.skipped[path] = 'larger than 1 MB'; continue; }
      if (files.length >= _ghMaxFiles) { report.skipped[path] = 'over the $_ghMaxFiles-file limit'; continue; }
      if (total + size > _ghMaxTotal) { report.skipped[path] = 'over the 40 MB total limit'; continue; }
      total += size;
      files.add(t);
    }
    final p = Project('gh${DateTime.now().millisecondsSinceEpoch}', '${repo['name']}')
      ..repo = full
      ..branch = br
      ..baseSha = sha;
    final stage = Directory('${Store.root.path}/github-staging/${p.id}');
    final work = Directory('${stage.path}/work'), base = Directory('${stage.path}/base');
    try {
      final modes = {for (final t in files) '${t['path']}': '${t['mode'] ?? '100644'}'};
      await File('${base.path}/.fusion/modes.json').create(recursive: true).then((f) => f.writeAsString(jsonEncode(modes)));
      var done = 0;
      progress?.call(0, files.length);
      Future<void> fetch(Map t) async {
        check();
        final path = '${t['path']}';
        final bytes = await _gh('GET', '/repos/$full/contents/${path.split('/').map(Uri.encodeComponent).join('/')}?ref=$sha', raw: true) as List<int>;
        for (final dir in [work, base]) {
          final f = File('${dir.path}/$path');
          await f.parent.create(recursive: true);
          await f.writeAsBytes(bytes, flush: true);
        }
        progress?.call(++done, files.length);
      }
      // Six downloads at a time.
      for (var i = 0; i < files.length; i += 6) {
        await Future.wait(files.sublist(i, (i + 6).clamp(0, files.length)).map(fetch));
      }
      check();
      report.imported = files.length;
      if (report.partial) {
        await File('${base.path}/.fusion/import-report.json').writeAsString(const JsonEncoder.withIndent('  ').convert(report.toJson()));
      }
      // Commit: the staged folders become the project and its pristine copy.
      final root = Directory('${Store.workspace.path}/${p.folder}');
      await root.parent.create(recursive: true);
      if (await root.exists()) await root.delete(recursive: true);
      await work.rename(root.path);
      final baseDir = _baseDir(p);
      await baseDir.parent.create(recursive: true);
      if (await baseDir.exists()) await baseDir.delete(recursive: true);
      await base.rename(baseDir.path);
      await stage.delete(recursive: true).catchError((_) => stage);
    } catch (e) {
      try { if (await stage.exists()) await stage.delete(recursive: true); } catch (_) {}
      rethrow;
    }
    p.importNote = report.partial ? report.summary() : null;
    projects.add(p);
    touch();
    return (p, report);
  }

  static bool _isText(List<int> b) => !b.take(8000).contains(0);

  /// Every file under [dir] (relative path → File), without reading contents.
  Future<Map<String, File>> _walk(Directory dir) async {
    final out = <String, File>{};
    if (!await dir.exists()) return out;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final rel = e.path.substring(dir.path.length + 1);
      if (rel.split('/').any(_ghSkipDirs.contains)) continue;
      out[rel] = e;
    }
    return out;
  }

  /// Whether two files hold the same bytes: sizes first, then both streamed side by side in
  /// 64 KB pieces, so neither tree is ever held in memory.
  static Future<bool> _sameFile(File a, File b) async {
    if (await a.length() != await b.length()) return false;
    final ra = await a.open(), rb = await b.open();
    try {
      while (true) {
        final x = await ra.read(65536), y = await rb.read(65536);
        if (x.length != y.length) return false;
        if (x.isEmpty) return true;
        for (var i = 0; i < x.length; i++) {
          if (x[i] != y[i]) return false;
        }
      }
    } finally {
      await ra.close();
      await rb.close();
    }
  }

  /// A file as diff text: its text, or for a binary file its size and SHA-256 (so two
  /// same-size binaries that differ never look alike).
  static Future<String> _asText(File f) async {
    final len = await f.length();
    final head = await f.openRead(0, len < 8000 ? len : 8000).fold<List<int>>([], (a, b) => a..addAll(b));
    if (_isText(head) && len <= 2 << 20) return utf8.decode(await f.readAsBytes(), allowMalformed: true);
    final digest = await sha256.bind(f.openRead()).first;
    return '(binary file · $len bytes · sha256 $digest)';
  }

  /// What changed in an imported project since the import. Paths are relative to the
  /// project folder; only changed files are read.
  Future<List<RepoChange>> githubChanges(Project p) async {
    final now = await _walk(Directory('${Store.workspace.path}/${p.folder}'));
    final was = await _walk(_baseDir(p));
    final out = <RepoChange>[];
    for (final path in {...now.keys, ...was.keys}.toList()..sort()) {
      final a = was[path], b = now[path];
      if (a != null && b != null && await _sameFile(a, b)) continue;
      out.add(RepoChange(path, a == null ? null : await _asText(a), b == null ? null : await _asText(b)));
    }
    return out;
  }

  /// One commit with every change on a new branch from the imported commit, then a pull request.
  Future<Map<String, dynamic>> githubPullRequest(Project p, {required String title, String body = '', String? branch}) async {
    if (p.repo == null || p.baseSha == null) throw GitHubError('This project is not linked to a GitHub repo. Import a repo in Tools → GitHub.');
    final full = p.repo!;
    final now = await _walk(Directory('${Store.workspace.path}/${p.folder}'));
    final was = await _walk(_baseDir(p));
    final entries = <Map<String, dynamic>>[];
    Map modes = {};
    try { modes = jsonDecode(await File('${_baseDir(p).path}/.fusion/modes.json').readAsString()); } catch (_) {}
    String mode(String path) => '${modes[path] ?? '100644'}';
    for (final path in {...now.keys, ...was.keys}) {
      final a = was[path], b = now[path];
      if (a != null && b != null && await _sameFile(a, b)) continue;
      if (b == null) {
        entries.add({'path': path, 'mode': mode(path), 'type': 'blob', 'sha': null});
      } else {
        final blob = await _gh('POST', '/repos/$full/git/blobs', body: {'content': base64Encode(await b.readAsBytes()), 'encoding': 'base64'});
        entries.add({'path': path, 'mode': mode(path), 'type': 'blob', 'sha': blob['sha']});
      }
    }
    if (entries.isEmpty) throw GitHubError('Nothing changed since the import.');
    final baseCommit = await _gh('GET', '/repos/$full/git/commits/${p.baseSha}');
    final tree = await _gh('POST', '/repos/$full/git/trees', body: {'base_tree': baseCommit['tree']['sha'], 'tree': entries});
    final commit = await _gh('POST', '/repos/$full/git/commits', body: {'message': title, 'tree': tree['sha'], 'parents': [p.baseSha]});
    final name = (branch == null || branch.trim().isEmpty) ? 'chat-fusion/${DateTime.now().millisecondsSinceEpoch ~/ 1000}' : branch.trim();
    await _gh('POST', '/repos/$full/git/refs', body: {'ref': 'refs/heads/$name', 'sha': commit['sha']});
    final pr = await _gh('POST', '/repos/$full/pulls', body: {'title': title, 'head': name, 'base': p.branch, 'body': body});
    return {'ok': true, 'url': pr['html_url'], 'number': pr['number'], 'branch': name, 'files': entries.length};
  }

  /// The github_pr tool: ChatGPT proposes, the user approves every PR.
  Future<Map<String, dynamic>> githubTool(Chat c, Item card, Map<String, dynamic> a) async {
    final p = projectOf(c);
    if (p.repo == null) return {'ok': false, 'error': 'This project is not linked to a GitHub repo'};
    final changes = await githubChanges(p);
    if (changes.isEmpty) return {'ok': false, 'error': 'Nothing changed since the import'};
    // Every changed file is listed (paths include the project folder, so previews resolve).
    card.diffs = [for (final ch in changes) await diffTextAsync('${p.folder}/${ch.path}', ch.before, ch.after, maxLines: changes.length > 30 ? 60 : 200)];
    final title = '${a['title'] ?? 'Changes from Chat Fusion'}';
    if (!await _approve(c, card, 'Open a pull request on ${p.repo}: "$title" (${changes.length} files)', 'ask')) {
      return {'ok': false, 'error': 'The user declined the pull request'};
    }
    try {
      final r = await githubPullRequest(p, title: title, body: '${a['body'] ?? ''}', branch: a['branch'] as String?);
      card.meta = 'PR #${r['number']}';
      return r;
    } on GitHubError catch (e) {
      return {'ok': false, 'error': e.message};
    }
  }
}
