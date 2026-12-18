import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/diff.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/native.dart';
import '../main.dart';
import 'expressive.dart';
import 'space.dart';
import 'markdown.dart';

/// What a step did, in words: a title ("Ran a command"), a detail line (the command, the path)
/// shown in monospace when it is code, and +/− counts for file changes.
class StepInfo {
  const StepInfo(this.icon, this.title, this.detail, {this.mono = false, this.added = 0, this.removed = 0});
  final IconData icon;
  final String title, detail;
  final bool mono;
  final int added, removed;
}

String _base(Object? p) {
  final s = '${p ?? ''}';
  final i = s.lastIndexOf('/');
  return i < 0 ? s : s.substring(i + 1);
}

String _one(Object? s, [int n = 160]) {
  final t = '${s ?? ''}'.trim().split('\n').first;
  return t.length > n ? '${t.substring(0, n)}…' : t;
}

StepInfo stepInfo(Item it) {
  final a = it.args ?? {};
  final t = it.tool ?? '';
  final running = it.ok == null;
  final d = it.diffs?.firstOrNull;
  return switch (t) {
    'read' => StepInfo(Icons.description_outlined, 'Read ${_base(a['path'])}', '${a['path'] ?? ''}', mono: true),
    'find' => StepInfo(Icons.search_rounded, 'Searched files', [if (a['name'] != null) a['name'], if (a['text'] != null) '“${a['text']}”', if (a['path'] != null) 'in ${a['path']}'].join(' '), mono: true),
    'write' => StepInfo(Icons.note_add_outlined, '${d?.isNew ?? false ? 'Created' : running ? 'Writing' : 'Wrote'} ${_base(a['path'])}', '${a['path'] ?? ''}',
        mono: true, added: d?.added ?? 0, removed: d?.removed ?? 0),
    'edit' => StepInfo(Icons.edit_outlined, '${running ? 'Editing' : 'Edited'} ${_base(a['path'])}', '${a['path'] ?? ''}', mono: true, added: d?.added ?? 0, removed: d?.removed ?? 0),
    'run_code' => StepInfo(Icons.code_rounded, '${running ? 'Running' : 'Ran'} ${a['language'] ?? 'code'}', _one(a['file'] ?? a['code']), mono: true),
    'exec' => StepInfo(Icons.terminal_rounded, running ? 'Running a command' : 'Ran a command', _one(a['command']), mono: true),
    'shizuku_exec' => StepInfo(Icons.admin_panel_settings_outlined, running ? 'Running through Shizuku' : 'Ran through Shizuku', _one(a['command']), mono: true),
    'ask_user_to_run' => StepInfo(Icons.front_hand_outlined, 'A step for you', '${a['purpose'] ?? _one(a['command'])}'),
    'update_plan' => StepInfo(Icons.checklist_rounded, 'Updated the plan', it.meta ?? ''),
    'session_finish' => StepInfo(Icons.flag_outlined, 'Marked the task done', _one(a['summary'])),
    'agents' => StepInfo(Icons.groups_2_outlined, switch ('${a['action']}') {
        'spawn' => 'Started helper ${a['name'] ?? ''}',
        'wait' => running ? 'Waiting for helpers' : 'Helpers finished',
        'send' => 'Messaged helper ${a['name'] ?? ''}',
        'read' => 'Read helper ${a['name'] ?? ''}',
        _ => 'Checked helpers',
      }, _one(a['task'] ?? a['message'] ?? '')),
    'phone_observe' => StepInfo(Icons.screenshot_monitor_rounded,
        running ? 'Looking at the screen' : it.ok == false ? "Couldn't see the screen" : 'Looked at the screen',
        it.meta == 'needs-accessibility' ? '' : it.meta ?? ''),
    'phone_media' => StepInfo(Icons.photo_library_outlined, a['action'] == 'copy' ? 'Gallery · copy' : 'Gallery', '${a['id'] ?? a['query'] ?? a['kind'] ?? ''}'),
    'phone_files' => StepInfo(Icons.folder_open_rounded, 'Phone files · ${a['action'] ?? 'list'}', '${a['path'] ?? ''}', mono: true),
    'github_pr' => StepInfo(Icons.merge_type_rounded, running ? 'Opening a pull request' : 'Pull request', it.meta ?? _one(a['title'])),
    'theme_set' => StepInfo(Icons.palette_outlined, 'Restyled the app', '${a['accent'] ?? ''}'),
    'app_customize' => StepInfo(Icons.format_paint_outlined, a['reset'] == true ? 'Reset the app look' : 'Customised the app',
        [for (final k in const ['background', 'font', 'font_scale', 'radius', 'bubble', 'accent']) if (a[k] != null) '$k ${a[k]}',
          if (a['colors'] is Map) 'colours: ${(a['colors'] as Map).keys.join(', ')}'].join(' · ')),
    'app_mod' => StepInfo(Icons.html_rounded, switch ('${a['action']}') { 'add' => 'Added a mod', 'update' => 'Updated a mod', 'remove' => 'Removed a mod', _ => 'Listed mods' },
        '${a['title'] ?? a['id'] ?? ''}'),
    'app_highlight' => StepInfo(Icons.highlight_alt_rounded, running ? 'Pointing something out' : 'Pointed at ${a['target'] ?? '"${a['find'] ?? ''}"'}', '${a['text'] ?? ''}'),
    'app_navigate' => StepInfo(Icons.open_in_new_rounded, 'Opened ${a['to'] ?? ''}', ''),
    'app_setting' => StepInfo(Icons.tune_rounded, 'Changed a setting', '${a['name'] ?? ''} → ${a['value'] ?? ''}', mono: true),
    _ when t.startsWith('phone_') => StepInfo(_phoneIcon(t), engine.describePhone({...a, 'tool': t}), it.meta ?? ''),
    _ when t.startsWith('tool_') => StepInfo(Icons.construction_rounded, 'Tool builder · ${t.substring(5)}', '${a['name'] ?? ''}', mono: true),
    _ => StepInfo(Icons.extension_outlined, 'Used $t', it.meta ?? ''),
  };
}

IconData _phoneIcon(String t) => switch (t) {
      'phone_tap' || 'phone_double_tap' || 'phone_long_press' => Icons.touch_app_outlined,
      'phone_swipe' || 'phone_drag' => Icons.swipe_rounded,
      'phone_type' => Icons.keyboard_alt_outlined,
      'phone_open_app' || 'phone_list_apps' => Icons.apps_rounded,
      'phone_wait' || 'phone_wait_for' => Icons.hourglass_bottom_rounded,
      'phone_find' => Icons.manage_search_rounded,
      'phone_state' => Icons.battery_std_rounded,
      'phone_sequence' => Icons.playlist_play_rounded,
      _ => Icons.smartphone_rounded,
    };

/// "Created 2 files, edited 1 file, ran 3 commands and 4 more steps".
String groupSummary(List<Item> items) {
  var created = 0, edited = 0, cmds = 0, looked = 0, fileSteps = 0;
  // Files are counted once each, however many times they were edited.
  final newFiles = <String>{}, editedFiles = <String>{};
  for (final it in items) {
    final d = it.diffs?.firstOrNull;
    // Count only finished, successful steps by kind; the rest fall into "more steps".
    if (it.ok != true) continue;
    if (it.tool == 'write' || it.tool == 'edit') {
      fileSteps++;
      final path = '${it.args?['path'] ?? d?.path ?? ''}';
      if (it.tool == 'write' && (d?.isNew ?? false)) {
        newFiles.add(path);
      } else if (!newFiles.contains(path)) {
        editedFiles.add(path);
      }
    } else if (it.tool == 'exec' || it.tool == 'shizuku_exec') {
      cmds++;
    } else if (it.tool == 'phone_observe') {
      looked++;
    }
  }
  created = newFiles.length;
  edited = editedFiles.length;
  String n(int k, String one, String many) => '$k ${k == 1 ? one : many}';
  final parts = [
    if (created > 0) 'created ${n(created, 'file', 'files')}',
    if (edited > 0) 'edited ${n(edited, 'file', 'files')}',
    if (cmds > 0) 'ran ${n(cmds, 'command', 'commands')}',
    if (looked > 0) 'looked at the screen${looked > 1 ? ' $looked times' : ''}',
  ];
  final rest = items.length - fileSteps - cmds - looked;
  if (rest > 0) parts.add(parts.isEmpty ? n(rest, 'step', 'steps') : n(rest, 'more step', 'more steps'));
  if (parts.isEmpty) return '';
  final s = parts.length == 1 ? parts.first : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
  return s[0].toUpperCase() + s.substring(1);
}

String fmtSecs(int s) => s < 60 ? '${s}s' : s < 3600 ? '${s ~/ 60}m ${s % 60}s' : '${s ~/ 3600}h ${(s % 3600) ~/ 60}m';

/// Seconds since [from], ticking once a second.
class Elapsed extends StatefulWidget {
  const Elapsed({super.key, required this.from, this.style, this.prefix = ''});
  final DateTime from;
  final TextStyle? style;
  final String prefix;
  @override
  State<Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<Elapsed> {
  late Timer _t;
  @override
  void initState() {
    super.initState();
    // Started with the widget (not lazily), so the count moves on its own every second.
    _t = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text('${widget.prefix}${fmtSecs(DateTime.now().difference(widget.from).inSeconds.clamp(0, 1 << 30))}', style: widget.style);
}

/// A run of tool calls: a header that sums it up, then the steps on a thin connected rail.
/// Live runs stay open; finished runs fold to the header.
class StepGroup extends StatefulWidget {
  const StepGroup({super.key, required this.chat, required this.items, required this.live});
  final Chat chat;
  final List<Item> items;
  final bool live;
  @override
  State<StepGroup> createState() => _StepGroupState();
}

class _StepGroupState extends State<StepGroup> {
  bool? _open;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final items = widget.items;
    final waiting = items.any((i) => engine.approvalFor(i) != null);
    final failed = items.where((i) => i.ok == false).length;
    // A pending approval always shows, even in a group the user folded.
    final open = waiting || (_open ?? widget.live);
    // From the first step's start to the last step's end (or now, while it runs).
    final end = items.map((i) => i.ok == null ? DateTime.now() : (i.endedAt ?? i.at)).reduce((a, b) => a.isAfter(b) ? a : b);
    final secs = end.difference(items.first.at).inSeconds;
    final summary = groupSummary(items);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () { HapticFeedback.selectionClick(); setState(() => _open = !open); },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    if (waiting) TextSpan(text: 'Needs your OK · ', style: t.titleSmall?.copyWith(color: cs.primary)),
                    TextSpan(text: summary, style: t.titleSmall),
                    TextSpan(
                      text: '${secs > 0 ? ' · ${fmtSecs(secs)}' : ''}${failed > 0 ? ' · $failed failed' : ''}',
                      style: t.bodyMedium?.copyWith(color: failed > 0 ? cs.error : cs.onSurfaceVariant),
                    ),
                  ]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              AnimatedRotation(
                turns: open ? .25 : 0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
              ),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: open
              ? Column(children: [for (final (n, it) in items.indexed) StepRow(chat: widget.chat, item: it, last: n == items.length - 1)])
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }
}

class StepRow extends StatelessWidget {
  const StepRow({super.key, required this.chat, required this.item, this.last = true});
  final Chat chat;
  final Item item;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final it = item;
    final info = stepInfo(it);
    final ap = engine.approvalFor(it);
    final running = it.ok == null && ap == null;
    final mono = TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12.5, height: 1.4, color: cs.onSurfaceVariant);
    Widget dot;
    if (running) {
      dot = SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary));
    } else {
      dot = Icon(it.ok == false ? Icons.close_rounded : info.icon, size: 18, color: it.ok == false ? cs.error : ap != null ? cs.primary : cs.onSurfaceVariant);
    }
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 30,
          child: Column(children: [
            Padding(padding: const EdgeInsets.only(top: 12), child: dot),
            if (!last) Expanded(child: Container(width: 1.5, margin: const EdgeInsets.only(top: 6), color: cs.outlineVariant)),
          ]),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => showStepSheet(context, chat, it),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 9, 0, 9),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text.rich(
                        TextSpan(children: [
                          TextSpan(text: info.title, style: t.titleSmall?.copyWith(color: it.ok == false ? cs.error : cs.onSurface)),
                          if (info.added > 0) TextSpan(text: '  +${info.added}', style: t.labelLarge?.copyWith(color: diffAddInk(cs))),
                          if (info.removed > 0) TextSpan(text: '  −${info.removed}', style: t.labelLarge?.copyWith(color: diffDelInk(cs))),
                        ]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (info.detail.isNotEmpty && !(it.tool == 'write' || it.tool == 'edit'))
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(info.detail, maxLines: 2, overflow: TextOverflow.ellipsis,
                              style: info.mono ? mono : t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                        ),
                      if (it.ok == false && (it.status ?? '').isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(it.status!, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: cs.error)),
                        ),
                      if (running) Padding(padding: const EdgeInsets.only(top: 2), child: Elapsed(from: it.at, style: t.labelSmall?.copyWith(color: cs.primary))),
                    ]),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 20, color: cs.onSurfaceVariant.withValues(alpha: .7)),
                ]),
              ),
            ),
            if ((it.tool == 'write' || it.tool == 'edit') && it.diffs != null && it.diffs!.isNotEmpty)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: DiffPreview(diff: it.diffs!.first, onTap: () => showStepSheet(context, chat, it))),
            if ((it.tool == 'exec' || it.tool == 'shizuku_exec') && running && it.text.trim().isNotEmpty)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: _LiveOutput(text: it.text)),
            if (it.image != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(alignment: Alignment.centerLeft, child: GestureDetector(onTap: () => showStepSheet(context, chat, it), child: ImageThumb(data: it.image!, width: 120))),
              ),
            if (it.tool == 'ask_user_to_run' && it.text.isNotEmpty)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: CodeCard(code: it.text, lang: 'sh')),
            if (it.meta == 'needs-accessibility')
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(
                    onPressed: () => Native.raw('openAccessibilitySettings'),
                    icon: const Icon(Icons.accessibility_new_rounded, size: 18),
                    label: const Text('Turn on phone control'),
                  ),
                ),
              ),
            if (ap != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: ApprovalBar(approval: ap)),
          ]),
        ),
      ]),
    );
  }
}

class _LiveOutput extends StatelessWidget {
  const _LiveOutput({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = text.trimRight().split('\n');
    final tail = lines.length > 6 ? lines.sublist(lines.length - 6) : lines;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
      child: Text(tail.join('\n'), maxLines: 6, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12, height: 1.4, color: cs.onSurfaceVariant)),
    );
  }
}

class ImageThumb extends StatelessWidget {
  const ImageThumb({super.key, required this.data, this.width = 140});
  final String data;
  final double width;
  @override
  Widget build(BuildContext context) {
    final b64 = data.contains(',') ? data.substring(data.indexOf(',') + 1) : data;
    Widget broken() {
      final cs = Theme.of(context).colorScheme;
      return Container(
        width: width, height: width * .6,
        decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
          const SizedBox(height: 4),
          Text('Image unavailable', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      );
    }
    try {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.memory(base64Decode(b64), width: width, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => broken()),
      );
    } catch (_) {
      return broken();
    }
  }
}

class ApprovalBar extends StatelessWidget {
  const ApprovalBar({super.key, required this.approval});
  final Approval approval;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final handoff = approval.item.tool == 'ask_user_to_run';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(18), border: Border.all(color: cs.primary.withValues(alpha: .45))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.shield_outlined, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(handoff ? 'Your turn' : 'Needs your OK', style: t.labelLarge?.copyWith(color: cs.primary))),
        ]),
        const SizedBox(height: 6),
        Text(approval.what, style: t.bodyMedium),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(onPressed: () { HapticFeedback.lightImpact(); approval.resolve(false); }, child: Text(handoff ? 'Skip' : 'Deny')),
          const SizedBox(width: 6),
          FilledButton(onPressed: () { HapticFeedback.mediumImpact(); approval.resolve(true); }, child: Text(handoff ? 'Done' : 'Allow')),
        ]),
      ]),
    );
  }
}

// ------------------------------------------------------------------ diffs

Color diffAddInk(ColorScheme cs) => cs.brightness == Brightness.dark ? const Color(0xFF8FD694) : const Color(0xFF1E7B34);
Color diffDelInk(ColorScheme cs) => cs.brightness == Brightness.dark ? const Color(0xFFF2A39E) : const Color(0xFFB3261E);
Color diffAddBg(ColorScheme cs) => cs.brightness == Brightness.dark ? const Color(0xFF1F3A26) : const Color(0xFFE3F4E3);
Color diffDelBg(ColorScheme cs) => cs.brightness == Brightness.dark ? const Color(0xFF45201F) : const Color(0xFFFBE4E2);

/// The first lines of a change, faded at the bottom (tap for the whole diff).
class DiffPreview extends StatelessWidget {
  const DiffPreview({super.key, required this.diff, this.onTap, this.lines = 7});
  final FileDiff diff;
  final VoidCallback? onTap;
  final int lines;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = diff.lines.where((l) => l.op != '@').take(lines).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.black, Colors.black, shown.length >= lines ? Colors.transparent : Colors.black], stops: const [0, .65, 1]).createShader(r),
          child: Padding(padding: const EdgeInsets.all(6), child: DiffLines(lines: shown, compact: true)),
        ),
      ),
    );
  }
}

/// Diff lines with changed runs drawn as rounded blocks, a little air between them, and the
/// line number and +/− marker in a quiet gutter.
class DiffLines extends StatelessWidget {
  const DiffLines({super.key, required this.lines, this.compact = false});
  final List<DiffLine> lines;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final runs = <List<DiffLine>>[];
    for (final l in lines) {
      if (runs.isNotEmpty && runs.last.first.op == l.op) {
        runs.last.add(l);
      } else {
        runs.add([l]);
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final r in runs)
        if (r.first.op == '@')
          for (final l in r) _Hunk(text: l.text)
        else if (r.first.op == ' ')
          for (final l in r) DiffLineRow(line: l, compact: compact)
        else
          Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(color: r.first.op == '+' ? diffAddBg(cs) : diffDelBg(cs), borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final l in r) DiffLineRow(line: l, compact: compact)]),
          ),
    ]);
  }
}

class _Hunk extends StatelessWidget {
  const _Hunk({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
          child: Text(text.trim().isEmpty ? '⋯' : '⋯  ${text.trim()}',
              style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 11.5, color: cs.onSurfaceVariant)),
        ),
        const SizedBox(width: 8),
        Expanded(child: Divider(color: cs.outlineVariant.withValues(alpha: .5), height: 1)),
      ]),
    );
  }
}

class DiffLineRow extends StatelessWidget {
  const DiffLineRow({super.key, required this.line, this.compact = false});
  final DiffLine line;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(fontFamily: 'JetBrainsMono', fontSize: compact ? 12 : 13, height: 1.55);
    final add = line.op == '+', del = line.op == '-';
    final no = add ? line.newNo : line.oldNo ?? line.newNo;
    final ink = add ? diffAddInk(cs) : del ? diffDelInk(cs) : cs.onSurface;
    final quiet = cs.onSurfaceVariant.withValues(alpha: .55);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 0.5 : 1),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: compact ? 32 : 38, child: Text('${no ?? ''}', textAlign: TextAlign.right, style: style.copyWith(color: add || del ? ink.withValues(alpha: .7) : quiet))),
        SizedBox(width: 22, child: Text(add ? '+' : del ? '−' : '', textAlign: TextAlign.center, style: style.copyWith(color: ink, fontWeight: FontWeight.w700))),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text(line.text.isEmpty ? ' ' : line.text, softWrap: !compact, maxLines: compact ? 1 : null, overflow: compact ? TextOverflow.clip : null,
                style: style.copyWith(color: add || del ? ink : cs.onSurface.withValues(alpha: .85))),
          ),
        ),
      ]),
    );
  }
}

/// A whole file diff (used in the step sheet and the changes page): a header with the file and
/// its counts, then the lines.
class DiffView extends StatelessWidget {
  const DiffView({super.key, required this.diff, this.header = true});
  final FileDiff diff;
  final bool header;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final name = diff.path.split('/').last;
    final dir = diff.path.length > name.length ? diff.path.substring(0, diff.path.length - name.length) : '';
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(24)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (header)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 14, 10),
            child: Row(children: [
              Container(
                width: 34, height: 34,
                decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(11)),
                child: Icon(diff.isNew ? Icons.note_add_outlined : diff.deleted ? Icons.delete_outline_rounded : Icons.edit_note_rounded, size: 19, color: cs.onSecondaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall),
                  if (dir.isNotEmpty || diff.isNew || diff.deleted)
                    Text('${diff.isNew ? 'New file · ' : diff.deleted ? 'Deleted · ' : ''}$dir', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              DiffCounts(added: diff.added, removed: diff.removed),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
          child: diff.lines.isEmpty ? const Padding(padding: EdgeInsets.all(12), child: Text('No line changes')) : DiffLines(lines: diff.lines),
        ),
      ]),
    );
  }
}

/// "+8  −3" as two small rounded badges.
class DiffCounts extends StatelessWidget {
  const DiffCounts({super.key, required this.added, required this.removed});
  final int added, removed;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    Widget b(String s, Color bg, Color fg) => Container(
          margin: const EdgeInsets.only(left: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
          child: Text(s, style: t.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w600)),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      b('+$added', diffAddBg(cs), diffAddInk(cs)),
      b('−$removed', diffDelBg(cs), diffDelInk(cs)),
    ]);
  }
}

/// The task's changed files at the end of a run: totals, a row per file, and a pull request
/// button when the project is linked to GitHub.
class ChangesCard extends StatelessWidget {
  const ChangesCard({super.key, required this.chat, required this.item});
  final Chat chat;
  final Item item;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final diffs = item.diffs ?? const [];
    final add = diffs.fold<int>(0, (a, d) => a + d.added), del = diffs.fold<int>(0, (a, d) => a + d.removed);
    final project = engine.projectOf(chat);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(26)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Row(children: [
            Icon(Icons.difference_outlined, size: 20, color: cs.primary),
            const SizedBox(width: 10),
            Expanded(child: Text('${diffs.length} file${diffs.length == 1 ? '' : 's'} changed', style: t.titleSmall)),
            DiffCounts(added: add, removed: del),
          ]),
        ),
        for (final d in diffs.take(8))
          InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DiffPage(diffs: diffs, initial: d))),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              child: Row(children: [
                Icon(d.isNew ? Icons.add_box_outlined : d.deleted ? Icons.indeterminate_check_box_outlined : Icons.edit_note_rounded, size: 18, color: cs.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(child: Text(d.path, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 13))),
                Text('+${d.added}', style: t.labelMedium?.copyWith(color: diffAddInk(cs))),
                const SizedBox(width: 8),
                Text('−${d.removed}', style: t.labelMedium?.copyWith(color: diffDelInk(cs))),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 18, color: cs.onSurfaceVariant),
              ]),
            ),
          ),
        if (diffs.length > 8)
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 6), child: Text('and ${diffs.length - 8} more', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
          child: Row(children: [
            TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DiffPage(diffs: diffs, initial: diffs.firstOrNull))),
              icon: const Icon(Icons.unfold_more_rounded),
              label: const Text('View diff'),
            ),
            const Spacer(),
            if (project.repo != null)
              FilledButton.icon(onPressed: () => showPullRequestSheet(context, project), icon: const Icon(Icons.merge_type_rounded), label: const Text('Pull request')),
          ]),
        ),
      ]),
    );
  }
}

class DiffPage extends StatefulWidget {
  const DiffPage({super.key, required this.diffs, this.initial, this.title = 'Changes', this.root = ''});
  /// The workspace folder the diffs' paths are relative to ('' = the workspace itself;
  /// a project folder for GitHub diffs, whose paths are repository-relative).
  final String root;
  final List<FileDiff> diffs;
  final FileDiff? initial;
  final String title;
  @override
  State<DiffPage> createState() => _DiffPageState();
}

class _DiffPageState extends State<DiffPage> {
  late FileDiff? cur = widget.initial ?? widget.diffs.firstOrNull;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final add = widget.diffs.fold<int>(0, (a, d) => a + d.added), del = widget.diffs.fold<int>(0, (a, d) => a + d.removed);
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.title),
          Text.rich(TextSpan(children: [
            TextSpan(text: '${widget.diffs.length} files  '),
            TextSpan(text: '+$add', style: TextStyle(color: diffAddInk(cs))),
            const TextSpan(text: '  '),
            TextSpan(text: '−$del', style: TextStyle(color: diffDelInk(cs))),
          ]), style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        ]),
        actions: [
          if (cur != null && File('${Store.workspace.path}/${widget.root.isEmpty ? '' : '${widget.root}/'}${cur!.path}').existsSync())
            TextButton.icon(
              onPressed: () {
                final rel = '${widget.root.isEmpty ? '' : '${widget.root}/'}${cur!.path}', parts = rel.split('/');
                final p = parts.length > 2 && parts[0] == 'projects' ? engine.projects.where((x) => x.id == parts[1]).firstOrNull : null;
                openFilePreview(context, File('${Store.workspace.path}/$rel'), p);
              },
              icon: const Icon(Icons.visibility_outlined),
              label: const Text('Preview'),
            ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(children: [
        if (widget.diffs.length > 1)
          SizedBox(
            height: 52,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), children: [
              for (final d in widget.diffs)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(d.path.split('/').last),
                    selected: d == cur,
                    shape: const StadiumBorder(),
                    onSelected: (_) => setState(() => cur = d),
                  ),
                ),
            ]),
          ),
        Expanded(
          child: cur == null
              ? const Center(child: Text('No changes'))
              : ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 40), children: [DiffView(diff: cur!)]),
        ),
      ]),
    );
  }
}

/// Opens a pull request with the project's changes since it was imported from GitHub.
Future<void> showPullRequestSheet(BuildContext context, Project p) async {
  final title = TextEditingController(text: 'Changes from Chat Fusion');
  final body = TextEditingController();
  List<RepoChange>? changes;
  String? error, url;
  var busy = false, loaded = false, open = true;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setRaw) {
      // Network answers can arrive after the sheet was dismissed: they are ignored then.
      void set(VoidCallback f) { if (open) setRaw(f); }
      final cs = Theme.of(ctx).colorScheme, t = Theme.of(ctx).textTheme;
      if (!loaded) {
        loaded = true;
        engine.githubChanges(p).then((c) => set(() => changes = c)).catchError((e) { set(() => error = '$e'); });
      }
      final diffs = [for (final c in changes ?? const <RepoChange>[]) diffText(c.path, c.before, c.after, maxLines: 400)];
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Pull request', style: t.headlineSmall),
          const SizedBox(height: 4),
          Text('${p.repo} · into ${p.branch}', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 16),
          if (url != null) ...[
            Row(children: [Icon(Icons.check_circle_rounded, color: cs.primary), const SizedBox(width: 10), Expanded(child: Text('Opened', style: t.titleMedium))]),
            const SizedBox(height: 8),
            SelectableText(url!, style: const TextStyle(fontFamily: 'JetBrainsMono')),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: () { Clipboard.setData(ClipboardData(text: url!)); engine.toast('Link copied'); }, icon: const Icon(Icons.copy_rounded), label: const Text('Copy link')),
          ] else ...[
            if (changes == null && error == null) const Padding(padding: EdgeInsets.all(20), child: Center(child: SizedBox(width: 36, height: 36, child: LoadingIndicator()))),
            if (changes != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.difference_outlined, color: cs.primary),
                title: Text('${changes!.length} file${changes!.length == 1 ? '' : 's'} changed'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: diffs.isEmpty ? null : () => Navigator.of(ctx).push(MaterialPageRoute(builder: (_) => DiffPage(diffs: diffs, title: 'Pull request changes', root: p.folder))),
              ),
            TextField(controller: title, decoration: InputDecoration(labelText: 'Title', border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
            const SizedBox(height: 10),
            TextField(controller: body, minLines: 2, maxLines: 5, decoration: InputDecoration(labelText: 'Description', border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
            if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error!, style: TextStyle(color: cs.error))),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: busy || (changes?.isEmpty ?? true)
                  ? null
                  : () async {
                      set(() { busy = true; error = null; });
                      try {
                        final r = await engine.githubPullRequest(p, title: title.text.trim().isEmpty ? 'Changes from Chat Fusion' : title.text.trim(), body: body.text);
                        set(() { url = '${r['url']}'; busy = false; });
                      } catch (e) {
                        set(() { error = '$e'; busy = false; });
                      }
                    },
              icon: busy ? const SizedBox(width: 18, height: 18, child: LoadingIndicator()) : const Icon(Icons.merge_type_rounded),
              label: Text(busy ? 'Opening…' : changes?.isEmpty ?? false ? 'Nothing changed' : 'Open pull request'),
            ),
          ],
        ]),
      );
    }),
  );
  open = false;
}

// ------------------------------------------------------------------ step detail

void showStepSheet(BuildContext context, Chat chat, Item it) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ListenableBuilder(
      listenable: engine,
      builder: (ctx, _) {
        final cs = Theme.of(ctx).colorScheme, t = Theme.of(ctx).textTheme;
        final info = stepInfo(it);
        final args = Map<String, dynamic>.of(it.args ?? {})..remove('tool')..remove('chat');
        final running = it.ok == null;
        final waiting = running && engine.approvalFor(it) != null;
        String pretty(String s) {
          try { return const JsonEncoder.withIndent('  ').convert(jsonDecode(s)); } catch (_) { return s; }
        }
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: .7,
          maxChildSize: .95,
          builder: (ctx, sc) => ListView(controller: sc, padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
            Row(children: [
              Container(
                width: 40, height: 40,
                decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
                child: Icon(info.icon, color: it.ok == false ? cs.error : cs.primary, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(info.title, style: t.titleLarge)),
            ]),
            const SizedBox(height: 8),
            Text(waiting ? 'Waiting for you' : running ? 'Running' : it.ok == false ? 'Failed${it.status != null ? ' · ${it.status}' : ''}' : 'Done${it.meta != null && it.meta != 'needs-accessibility' ? ' · ${it.meta}' : ''}',
                style: t.labelLarge?.copyWith(color: it.ok == false ? cs.error : cs.onSurfaceVariant)),
            const SizedBox(height: 16),
            if (it.image != null) ...[ImageThumb(data: it.image!, width: double.infinity), const SizedBox(height: 16)],
            if (it.diffs != null) for (final d in it.diffs!) ...[
              DiffView(diff: d),
              const SizedBox(height: 16),
            ],
            if ((it.tool == 'exec' || it.tool == 'shizuku_exec') && args['command'] != null) ...[
              CodeCard(code: '${args['command']}', lang: 'sh'),
              const SizedBox(height: 12),
              if (it.text.isNotEmpty) ...[CodeCard(code: it.text.trimRight(), lang: 'Output', maxLines: 400), const SizedBox(height: 12)],
            ] else if (it.diffs == null && args.isNotEmpty) ...[
              _ArgTable(args: args),
              const SizedBox(height: 12),
            ],
            if (it.result != null && it.result!.isNotEmpty) ...[
              Text('Result', style: t.titleSmall),
              const SizedBox(height: 8),
              CodeCard(code: pretty(it.result!), lang: 'json', maxLines: 200),
            ],
          ]),
        );
      },
    ),
  );
}

class _ArgTable extends StatelessWidget {
  const _ArgTable({required this.args});
  final Map<String, dynamic> args;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final short = args.entries.where((e) => e.value is! Map && e.value is! List && '${e.value}'.length <= 80 && !'${e.value}'.contains('\n')).toList();
    final long = args.entries.where((e) => !short.contains(e)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (short.isNotEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(16)),
          child: Column(children: [
            for (final e in short)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 96, child: Text(e.key, style: t.labelLarge?.copyWith(color: cs.onSurfaceVariant))),
                  Expanded(child: SelectableText('${e.value}', style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 13))),
                ]),
              ),
          ]),
        ),
      for (final e in long) ...[
        const SizedBox(height: 10),
        CodeCard(code: e.value is String ? e.value as String : const JsonEncoder.withIndent('  ').convert(e.value), lang: e.key, maxLines: 120),
      ],
    ]);
  }
}

/// While ChatGPT works: the live status, its visible reasoning (when the page shows it) and
/// the elapsed time. Tap to read all of the reasoning.
class ThinkingView extends StatefulWidget {
  const ThinkingView({super.key, required this.chat});
  final Chat chat;
  @override
  State<ThinkingView> createState() => _ThinkingViewState();
}

class _ThinkingViewState extends State<ThinkingView> with SingleTickerProviderStateMixin {
  late final _shimmer = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();
  // Open by default: the full reasoning and the code being written show without a tap.
  bool _open = true;

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final c = widget.chat;
    final last = c.items.lastOrNull;
    final writing = last?.kind == 'assistant' && last!.streaming && last.text.trim().isNotEmpty;
    final what = c.status == 'paused'
        ? 'Paused'
        : last?.kind == 'tool' && last?.ok == null
            ? (engine.approvalFor(last!) != null ? 'Waiting for you' : 'Working')
            : last?.kind == 'tool'
                ? 'Reading the results'
                : writing
                    ? 'Writing'
                    : 'Thinking';
    final reasoning = c.thinking.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty &&
        !RegExp(r'^(thinking|reasoning)…?$|^thought for\b|^\d+\s*s$|^(stop|skip|answer now)$', caseSensitive: false).hasMatch(l)).toList();
    // What ChatGPT says it is doing right now ("Checking the browser environment") replaces
    // the plain "Thinking" headline, like on chatgpt.com.
    // A tool call being written: name it and count its lines ("Writing app_mod · 120 lines"),
    // and keep the newest lines of the code to show when the line is tapped.
    final draft = writing ? toolDraft(last.text) : null;
    final activity = draft != null
        ? 'Writing ${draft.$1}${draft.$2.isEmpty ? '' : ' · ${draft.$2.length} lines'}'
        : what == 'Thinking' && reasoning.isNotEmpty && reasoning.last.length <= 90 ? reasoning.last : null;
    final code = draft == null || draft.$2.isEmpty ? '' : draft.$2.sublist((draft.$2.length - (_open ? 40 : 4)).clamp(0, draft.$2.length)).join('\n');
    final canOpen = reasoning.isNotEmpty || code.isNotEmpty;
    final m = modelById(c.model);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: canOpen ? () => setState(() => _open = !_open) : null,
          child: Row(children: [
            SizedBox(width: 22, height: 22, child: LoadingIndicator(color: cs.primary)),
            const SizedBox(width: 12),
            Expanded(child: AnimatedBuilder(
              animation: _shimmer,
              builder: (_, child) => ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (r) => LinearGradient(
                  colors: [cs.onSurfaceVariant, cs.onSurface, cs.onSurfaceVariant],
                  stops: const [0, .5, 1],
                  begin: Alignment(-2 + _shimmer.value * 4, 0),
                  end: Alignment(-1 + _shimmer.value * 4, 0),
                ).createShader(r),
                child: child,
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
                transitionBuilder: (w, a) => FadeTransition(opacity: a, child: SlideTransition(
                    position: Tween(begin: const Offset(0, .35), end: Offset.zero).animate(a), child: w)),
                child: Text(activity ?? what, key: ValueKey(activity ?? what), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall),
              ),
            )),
            const SizedBox(width: 8),
            Elapsed(from: c.turnStarted ?? last?.at ?? DateTime.now(), style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(width: 8),
            Text('${m.short}${c.effort.isEmpty ? '' : ' · ${c.effort}'}', style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            if (canOpen) Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: cs.onSurfaceVariant),
          ]),
        ),
        if (reasoning.isNotEmpty)
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: Container(
              margin: const EdgeInsets.only(left: 10, top: 8),
              padding: const EdgeInsets.only(left: 22),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 1.5))),
              child: Text(
                (_open ? reasoning : reasoning.sublist((reasoning.length - 3).clamp(0, reasoning.length))).join('\n'),
                maxLines: _open ? null : 3,
                overflow: _open ? null : TextOverflow.ellipsis,
                style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic, height: 1.45),
              ),
            ),
          ),
        if (code.isNotEmpty)
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
              child: Text(code, maxLines: _open ? 40 : 4, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12, height: 1.4, color: cs.onSurfaceVariant)),
            ),
          ),
      ]),
    );
  }
}

/// The tool call ChatGPT is writing at the end of [text]: its name and the code lines so far
/// (JSON string escapes turned back into real lines), or null when none is open.
(String, List<String>)? toolDraft(String text) {
  final i = text.lastIndexOf('```fusion-tool');
  if (i < 0 || RegExp('```').allMatches(text.substring(i + 3)).isNotEmpty) return null;
  final body = text.substring(i + 14);
  final name = RegExp(r'"tool"\s*:\s*"([\w-]+)"').firstMatch(body)?.group(1) ?? 'a tool call';
  final code = body.replaceAll(r'\n', '\n').replaceAll(r'\t', '  ').replaceAll(r'\"', '"');
  final lines = code.split('\n').where((l) => l.trim().isNotEmpty).toList();
  return (name, lines.length <= 1 ? const <String>[] : lines);
}

/// A short springy entrance for new timeline blocks.
class FadeIn extends StatelessWidget {
  const FadeIn({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        builder: (_, v, c) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 8 * (1 - v)), child: c)),
        child: child,
      );
}

// Keep the spring curves reachable for callers that import this file only.
const stepSpring = springDefault;
