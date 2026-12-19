import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:chat_fusion/engine/diff.dart';
import 'package:chat_fusion/engine/engine.dart';
import 'package:chat_fusion/engine/models.dart';
import 'package:chat_fusion/ui/look.dart';
import 'package:chat_fusion/ui/gallery.dart';
import 'package:chat_fusion/ui/steps.dart' show toolDraft;
import 'package:chat_fusion/ui/markdown.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression tests for the 4.4.0 source audit fixes.
void main() {
  group('fences', () {
    test('a fusion-ui block that lost its fence becomes a view, not raw JSON', () {
      const raw = 'Here you go.\nfusion-ui {"blocks":[{"type":"callout","tone":"info","text":"Hi {there}"}]}\nDone.';
      final f = splitFences(raw);
      expect(f.map((x) => x.lang), [null, 'fusion-ui', null]);
      expect(jsonDecode(f[1].body)['blocks'][0]['type'], 'callout');
      expect(f[1].closed, isTrue);
      expect(f.any((x) => x.lang == null && x.body.contains('"blocks"')), isFalse);
    });

    test('the label on its own line, JSON below, also works', () {
      final f = splitFences('fusion-ui\n{"title":"T","blocks":[]}');
      expect(f.single.lang, 'fusion-ui');
    });

    test('an unfinished object while streaming is an open view', () {
      final f = splitFences('Look:\nfusion-ui {"blocks":[{"type":"text"');
      expect(f.last.lang, 'fusion-ui');
      expect(f.last.closed, isFalse);
    });

    test('ordinary text mentioning fusion-ui is left alone', () {
      final f = splitFences('Use a fusion-ui block to show stats.');
      expect(f.single.lang, isNull);
    });

    test('real fences keep longer inner fences', () {
      final f = splitFences('````writing\n```js\nx\n```\n````');
      expect(f.single.lang, 'writing');
      expect(f.single.body, '```js\nx\n```');
    });
  });

  group('tool schemas', () {
    test('update_plan keeps nested object fields out of the top level (the "missing text/status" bug)', () {
      final s = schemaFromLine('update_plan {steps:[{text, status: pending|in_progress|completed}]} — show the plan');
      expect(s['required'], ['steps']);
      expect((s['properties'] as Map).keys, isNot(contains('text')));
      expect((s['properties'] as Map).keys, isNot(contains('status')));
      expect(schemaErrors(s, {'steps': [{'text': 'a', 'status': 'pending'}]}), isEmpty);
    });

    test('live_arrow takes arrays for its points', () {
      final s = schemaFromLine('live_arrow {from: [x, y], to: [x, y], label?} — point');
      expect(s['properties']['from']['type'], 'array');
      expect(s['properties']['to']['type'], 'array');
      expect(s['required'], ['from', 'to']);
    });

    test('schemaErrors names missing fields, wrong types and enums', () {
      final schema = {
        'type': 'object',
        'required': ['n', 'mode'],
        'properties': {'n': {'type': 'number'}, 'mode': {'type': 'string', 'enum': ['a', 'b']}},
      };
      expect(schemaErrors(schema, {'n': 1, 'mode': 'a'}), isEmpty);
      final e = schemaErrors(schema, {'n': 'x', 'mode': 'c'});
      expect(e.length, 2);
      expect(schemaErrors(schema, {'mode': 'a'}).single, contains('n'));
    });
  });

  group('files', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('cf'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('readLines reads a range and says where to continue', () async {
      final f = File('${tmp.path}/a.txt')..writeAsStringSync(List.generate(1000, (i) => 'line ${i + 1}').join('\n'));
      final r = await readLines(f, from: 10, to: 12);
      expect(r['text'], 'line 10\nline 11\nline 12');
      final cut = await readLines(f, maxChars: 50);
      expect(cut['truncated'], isTrue);
      expect(cut['next_from'], greaterThan(1));
      final next = await readLines(f, from: cut['next_from'] as int, to: cut['next_from'] as int);
      expect(next['text'], 'line ${cut['next_from']}');
    });

    test('a corrupt state file is kept and the backup restored', () async {
      Store.root = tmp;
      File('${tmp.path}/state.bak.json').writeAsStringSync('{"chats":[{"id":"x"}]}');
      File('${tmp.path}/state.json').writeAsStringSync('{"chats":[{"id":');
      final j = await Store.load();
      expect(j['chats'], isA<List>());
      expect(Store.notice, contains('backup'));
      expect(tmp.listSync().any((e) => e.path.contains('state.unreadable-')), isTrue);
    });

    test('saves are queued and atomic: the last snapshot wins and parses', () async {
      Store.root = tmp;
      final all = [for (var i = 0; i < 20; i++) Store.save({'n': i})];
      await Future.wait(all);
      final j = jsonDecode(File('${tmp.path}/state.json').readAsStringSync());
      expect(j['n'], 19);
      expect(tmp.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
    });
  });

  group('models', () {
    test('titles are cut on whole characters (emoji stay intact)', () {
      final t = Engine.titleFrom('👩‍👩‍👧‍👦' * 60);
      expect(t.runes.isNotEmpty, isTrue);
      // Each family emoji is 7 code points; a cut inside one would leave a stray joiner.
      expect(t.endsWith('\u200d'), isFalse);
    });

    test('an unreadable chat item is kept verbatim and saved back', () {
      final c = Chat.fromJson({
        'id': 'c1', 'projectId': 'scratch',
        'items': [{'kind': 'user', 'text': 'hi'}, 42, {'kind': 'user', 'text': 'there'}],
      });
      expect(c.items.length, 2);
      final back = c.toJson();
      expect((back['items'] as List).length + (back['badItems'] as List).length, 3);
    });

    test('an unfinished tool is marked interrupted when loaded', () {
      final c = Chat.fromJson({
        'id': 'c1', 'projectId': 'scratch',
        'items': [{'kind': 'tool', 'tool': 'exec', 'text': ''}],
      });
      expect(c.items.single.ok, isFalse);
    });

    test('writing documents round-trip with versions', () {
      final d = WritingDoc('w0', 'Plan')..versions.add(WritingVersion.fromJson({'text': 'v1', 'by': 'agent'}));
      final back = WritingDoc.fromJson(jsonDecode(jsonEncode(d.toJson())));
      expect(back.id, 'w0');
      expect(back.versions.single.text, 'v1');
    });

    test('settings keep the look and mods', () {
      final s = Settings()..look = {'fontScale': 1.2}..mods = [{'id': 'm', 'place': 'panel', 'html': '<b>x</b>'}];
      final t = Settings()..load(jsonDecode(jsonEncode(s.toJson())));
      expect(t.look['fontScale'], 1.2);
      expect(t.mods.single['id'], 'm');
    });
  });

  group('diff', () {
    test('random edits always reconstruct both sides', () {
      final r = Random(7);
      for (var round = 0; round < 60; round++) {
        final a = [for (var i = 0; i < r.nextInt(60); i++) 'l${r.nextInt(12)}'];
        final b = [...a];
        for (var k = 0; k < r.nextInt(8); k++) {
          final op = r.nextInt(3);
          if (op == 0 && b.isNotEmpty) b.removeAt(r.nextInt(b.length));
          if (op == 1) b.insert(b.isEmpty ? 0 : r.nextInt(b.length), 'n${r.nextInt(5)}');
          if (op == 2 && b.isNotEmpty) b[r.nextInt(b.length)] = 'c${r.nextInt(5)}';
        }
        if (a.join('\n') == b.join('\n')) continue; // no change: no diff lines
        final d = diffText('x', a.join('\n'), b.join('\n'), context: 100000, maxLines: 100000);
        final old = [for (final l in d.lines) if (l.op == ' ' || l.op == '-') l.text];
        final neu = [for (final l in d.lines) if (l.op == ' ' || l.op == '+') l.text];
        expect(old, a, reason: 'round $round');
        expect(neu, b, reason: 'round $round');
      }
    });

    test('a newline change at the end of the file is shown', () {
      final d = diffText('x', 'a\nb', 'a\nb\n');
      expect(d.lines.any((l) => l.op == '@'), isTrue);
    });
  });

  group('app control', () {
    test('parseHex reads 3, 6 and 8 digit colours', () {
      expect(parseHex('#fff'), 0xFFFFFFFF);
      expect(parseHex('#102030'), 0xFF102030);
      expect(parseHex('80102030'), 0x80102030);
      expect(parseHex('nope'), isNull);
    });

    test('every highlight target names a real tab', () {
      for (final v in appTargets.values) {
        expect(appTabs.values, contains(v));
      }
    });
  
    test('colour names paint the matching roles, with readable text on them', () {
      final base = ColorScheme.fromSeed(seedColor: Colors.blue);
      final s = applyLookColors(base, {
        colorAliases['buttons']!: 0xFFFFEB3B, // light yellow buttons
        colorAliases['nav']!: 0xFF101010,
        colorAliases['chips']!: 0xFF4A148C,
      });
      expect(s.primary, const Color(0xFFFFEB3B));
      expect(s.onPrimary.computeLuminance(), lessThan(.1)); // dark text on yellow
      expect(s.surfaceContainerHighest, const Color(0xFF101010));
      expect(s.onSecondaryContainer, Colors.white);
      expect(applyLookColors(base, {}), base);
    });

    test('every colour alias maps to a role the theme or the pill uses', () {
      const roles = {'primary', 'onPrimary', 'primaryContainer', 'onPrimaryContainer', 'secondary', 'secondaryContainer',
        'onSecondaryContainer', 'tertiary', 'tertiaryContainer', 'onTertiaryContainer', 'surface', 'surfaceContainerHighest',
        'surfaceContainerHigh', 'surfaceContainer', 'surfaceContainerLow', 'onSurface', 'onSurfaceVariant', 'outlineVariant',
        'outline', 'error', 'pill', 'pillAccent', 'reply'};
      for (final r in colorAliases.values) { expect(roles, contains(r)); }
    });

    test('file text size is saved and kept in range', () {
      final s = Settings();
      expect(s.fileFont, 17);
      s.load({...s.toJson(), 'fileFont': 22});
      expect(s.fileFont, 22);
      s.load({...s.toJson(), 'fileFont': 99});
      expect(s.fileFont, 30);
    });
  
    test('page chrome never shows in a reply', () {
      const raw = 'ChatGPT said:ChatGPT\n\nfusion-tool\n\n``\n\nfusion-tool\n\n``\n\n6/6 tests passed.';
      expect(Engine.stripTools(raw), '6/6 tests passed.');
      expect(Engine.stripTools('Use `x` here.'), 'Use `x` here.');
    });
  
    test('Live rules have defaults, are saved and go to the AI in Live mode', () {
      final s = Settings();
      expect(s.liveRules, defaultLiveRules);
      s.load({...s.toJson(), 'liveRules': ['Always say the app name', '  ']});
      expect(s.liveRules, ['Always say the app name']);
      final e = Engine()..settings.liveRules = ['Always say the app name'];
      final c = Chat(id: 'lr', title: 'x', model: 'auto')..mode = 'live';
      expect(e.liveText(c), contains('1. Always say the app name'));
    });
  
    test('reply bubbles take a tint of the bubble colour, or the colour set for replies', () {
      final cs = ColorScheme.fromSeed(seedColor: Colors.green, brightness: Brightness.dark);
      final pink = Look({'bubble': 0xFFE91E63});
      final tinted = pink.replyFill(cs);
      expect(tinted, isNot(cs.surfaceContainerLow));
      expect(tinted.r, greaterThan(cs.surfaceContainerLow.r)); // pinker, not grey
      expect(Look({'colors': {'reply': 0xFF123456}}).replyFill(cs), const Color(0xFF123456));
      expect(const Look({}).bubbleRadius, 22);
    });

    test('bubble shape has a tail on the chosen side and room for it', () {
      const r = BubbleBorder(radius: 22);
      expect(r.dimensions, const EdgeInsets.only(right: BubbleBorder.tailWidth));
      final path = r.getOuterPath(const Rect.fromLTWH(0, 0, 200, 60));
      expect(path.contains(const Offset(199, 59.5)), isTrue); // the tail tip
      expect(path.contains(const Offset(1, 59)), isFalse); // the rounded bottom-left
      final left = const BubbleBorder(tailRight: false).getOuterPath(const Rect.fromLTWH(0, 0, 200, 60));
      expect(left.contains(const Offset(1, 59.5)), isTrue);
    });

    test('photo and video backgrounds are told apart', () async {
      expect(isVideoPath('/x/clip.MP4'), isTrue);
      expect(isVideoPath('a.webm'), isTrue);
      expect(isVideoPath('a.jpg'), isFalse);
      final e = Engine();
      e.setBackgroundFile('/data/media/clip.mov', dim: .4);
      expect(e.settings.look['background'], {'type': 'video', 'path': '/data/media/clip.mov', 'dim': .4});
      e.setBackgroundFile('/data/media/p.png');
      expect(e.settings.look['background'], {'type': 'image', 'path': '/data/media/p.png'});
    });

    test('phone_media copies need approval; listing is read-only', () {
      expect(readOnlyCall({'tool': 'phone_media', 'action': 'list'}), isTrue);
      expect(readOnlyCall({'tool': 'phone_media', 'action': 'copy', 'id': 'image:1'}), isFalse);
      expect(GalleryTile.length(65000), '1:05');
      expect(GalleryTile.length(null), '');
    });
  
    test('a lone backtick from a streaming tool block is never shown', () {
      expect(Engine.stripTools('`'), '');
      expect(Engine.stripTools('``\n'), '');
      expect(Engine.stripTools('Making it now.\n`'), 'Making it now.');
      expect(Engine.stripTools('Use `x` here.'), 'Use `x` here.');
    });

    test('a mod written as files gets its local scripts and styles inlined', () {
      final d = Directory.systemTemp.createTempSync('mod');
      File('${d.path}/game.js').writeAsStringSync('let s = 1;');
      File('${d.path}/style.css').writeAsStringSync('body{margin:0}');
      final out = inlineLocalAssets('<link rel="stylesheet" href="style.css"><script src="game.js"></script><script src="https://x/y.js"></script>', d.path);
      expect(out, contains('<style>\nbody{margin:0}\n</style>'));
      expect(out, contains('let s = 1;'));
      expect(out, contains('src="https://x/y.js"'));
      expect(inlineLocalAssets('<script src="../secret.js"></script>', d.path), contains('src="../secret.js"'));
    });

    test('the tool call being written is named and its code shown line by line', () {
      final d = toolDraft('Building it.\n```fusion-tool\n{"tool":"write","path":"g/index.html","content":"<html>\\n<body>\\n<canvas>');
      expect(d!.$1, 'write');
      expect(d.$2.length, greaterThan(2));
      expect(toolDraft('done\n```fusion-tool\n{"tool":"read"}\n```'), isNull);
    });
  
    test('tool calls are picked up the moment each block is complete while streaming', () {
      const a = 'Opening the camera.\n```fusion-tool\n{"tool":"live_key","key":"home"}\n```\n';
      expect(Engine.completeCalls(a).map((x) => x['tool']), ['live_key']);
      // The second block is still being written: only the first is ready.
      const b = '$a```fusion-tool\n{"tool":"live_tap","x":120,"y":8';
      expect(Engine.completeCalls(b).length, 1);
      const c = '$a```fusion-tool\n{"tool":"live_tap","x":120,"y":800,"what":"Camera"}\n```';
      expect(Engine.completeCalls(c).map((x) => x['tool']), ['live_key', 'live_tap']);
      // A block whose JSON is broken stops the scan (later blocks wait for the full reply).
      expect(Engine.completeCalls('```fusion-tool\n{oops}\n```\n```fusion-tool\n{"tool":"read"}\n```'), isEmpty);
    });

    test('only phone, Live and read-only tools start early', () {
      expect(Engine.earlyOk({'tool': 'live_tap'}), isTrue);
      expect(Engine.earlyOk({'tool': 'phone_open_app'}), isTrue);
      expect(Engine.earlyOk({'tool': 'read'}), isTrue);
      expect(Engine.earlyOk({'tool': 'write'}), isFalse);
      expect(Engine.earlyOk({'tool': 'session_finish'}), isFalse);
      expect(Engine.earlyOk({'tool': 'phone_files', 'action': 'delete'}), isFalse);
      expect(Engine.earlyOk({'tool': 'shizuku_exec'}), isFalse);
    });

    test('Live switches a thinking model to its fast setting', () {
      expect(liveFastSetting('sol62', 'High'), ('sol62', 'Instant'));
      expect(liveFastSetting('sol62', 'Instant'), isNull);
      expect(liveFastSetting('instant', ''), isNull);
      expect(liveFastSetting('pro6', ''), ('instant', ''));
      expect(liveFastSetting('luna', 'Think'), ('luna', 'Default'));
    });
    test('Live sends a picture only when it adds something', () {
    final rich = [for (var i = 0; i < 12; i++) <String, dynamic>{'i': i, 'text': 'Item $i'}];
    final bare = [for (var i = 0; i < 12; i++) <String, dynamic>{'i': i, 'cls': 'View'}];
    expect(liveNeedsPicture(rich, force: false, newApp: false), isFalse);
    expect(liveNeedsPicture(rich, force: false, newApp: true), isTrue);
    expect(liveNeedsPicture(rich, force: true, newApp: false), isTrue);
    expect(liveNeedsPicture(bare, force: false, newApp: false), isTrue);
  });
  test('Live quiet replies are never spoken or shown', () {
    expect(isQuiet('(quiet)'), isTrue);
    expect(isQuiet('Quiet.'), isTrue);
    expect(isQuiet('Queen trade: still up a bishop.'), isFalse);
  });
  test('reasoning keeps every line except bare status labels', () {
    expect(Engine.reasoningOf('Thinking\nThought for 12s\nCompare the two moves\nStop\nKnight takes'), 'Compare the two moves\nKnight takes');
  });
  test('a reply keeps its thought across save and load', () {
    final it = Item(kind: 'assistant', text: 'Hi')..thought = 'Plan the reply'..thoughtSecs = 7;
    final back = Item.fromJson(Map<String, dynamic>.from(it.toJson()));
    expect(back.thought, 'Plan the reply');
    expect(back.thoughtSecs, 7);
  });
});
}
