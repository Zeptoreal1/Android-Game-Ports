// Renders the real app screens to PNGs (flutter test --update-goldens test/screens).
// The ChatGPT page is not created here (no WebView in tests); everything else is the app.
import 'dart:io';

import 'package:chat_fusion/engine/diff.dart';
import 'package:chat_fusion/engine/engine.dart';
import 'package:chat_fusion/engine/models.dart';
import 'package:chat_fusion/main.dart';
import 'package:chat_fusion/ui/chat.dart';
import 'package:chat_fusion/ui/shell.dart';
import 'package:chat_fusion/ui/sidebar.dart';
import 'package:chat_fusion/ui/writing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const fonts = '/tmp/claude-0/s/008325873270/scratchpad/fl/flutter/bin/cache/artifacts/material_fonts';

Future<void> loadFont(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
  }
  await l.load();
}

const _before = '# Notes\n\nwork.md\nideas.md\nrecipes.md\n';
const _after = '# Notes index\n\n## Work\n- work/standup.md\n- work/roadmap.md\n\n## Ideas\n- ideas/app.md\n\nrecipes.md\n';

Chat sampleChat() {
  final c = Chat(id: 'demo', title: 'Organise my notes folder', model: 'sol62', effort: 'High');
  c.status = 'running';
  final write = Item(kind: 'tool', tool: 'write', args: {'path': 'notes/INDEX.md', 'content': _after}, status: 'Done', ok: true, result: '{"ok": true}')
    ..diffs = [diffText('notes/INDEX.md', _before, _after, maxLines: 160)];
  final edit = Item(kind: 'tool', tool: 'edit', args: {'path': 'notes/work/standup.md'}, status: 'Done', ok: true, result: '{"ok": true}')
    ..diffs = [diffText('notes/work/standup.md', 'Monday\n- ship it\n', 'Monday\n- ship the login fix\n- review PR\n')];
  c.items = [
    Item(kind: 'user', text: 'Sort the notes in this project into folders by topic and write an index'),
    Item(kind: 'assistant', text: "I'll look at what's there first, then make a plan.\n\n```fusion-tool\n{\"tool\":\"find\",\"name\":\"*.md\"}\n```"),
    Item(kind: 'tool', tool: 'find', args: {'name': '*.md', 'path': 'notes'}, status: 'Done', ok: true, result: '{"ok": true, "files": ["notes/a.md"]}'),
    Item(kind: 'tool', tool: 'exec', args: {'command': 'mkdir -p notes/work notes/ideas notes/recipes && mv notes/standup.md notes/work/'}, status: 'Done', ok: true, result: '{"ok": true, "exitCode": 0}'),
    write,
    edit,
    Item(kind: 'assistant', text: 'Done. The notes are sorted into three topics.\n\n| Folder | Notes | Example |\n| --- | --- | --- |\n| work | 6 | standup.md |\n| ideas | 5 | app.md |\n| recipes | 3 | **pasta.md** |\n\n```fusion-ui\n{"title":"Notes sorted","blocks":[{"type":"stats","items":[{"label":"Notes","value":"14"},{"label":"Folders","value":"3"},{"label":"Moved","value":"11"}]},{"type":"progress","label":"Indexed","value":0.8},{"type":"chips","items":["work","ideas","recipes"]},{"type":"buttons","items":[{"label":"Show the index","send":"Show me INDEX.md"},{"label":"Undo","send":"Undo the move"}]}]}\n```\n\nWant me to tag each note as well?'),
    Item(kind: 'changes', text: '2 files changed')..diffs = [write.diffs!.first, edit.diffs!.first],
    Item(kind: 'user', text: 'Yes, tag them, and check the recipes for duplicates'),
    Item(kind: 'tool', tool: 'phone_observe', args: {}, status: 'Phone control is off', ok: false, meta: 'needs-accessibility'),
    Item(kind: 'tool', tool: 'exec', args: {'command': 'grep -l "^# " notes/recipes/*.md | sort | uniq -d'}, status: 'Running'),
  ];
  c.thinking = 'The user wants tags on each note.\nI should read the front matter of every file first so I do not overwrite existing tags.\nThen compare recipe titles to find duplicates.';
  c.turnStarted = DateTime.now().subtract(const Duration(seconds: 23));
  c.plan = [PlanStep('List the notes', 'completed'), PlanStep('Make topic folders', 'completed'), PlanStep('Write INDEX.md', 'completed'), PlanStep('Tag each note', 'in_progress')];
  return c;
}

void main() {
  setUpAll(() async {
    await loadFont('Roboto', ['$fonts/Roboto-Regular.ttf', '$fonts/Roboto-Medium.ttf', '$fonts/Roboto-Bold.ttf']);
    await loadFont('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
    await loadFont('Inter', [for (final w in ['Regular', 'Italic', 'Medium', 'SemiBold', 'Bold']) 'assets/fonts/Inter-$w.ttf']);
    await loadFont('JetBrainsMono', ['assets/fonts/JetBrainsMono-Regular.ttf', 'assets/fonts/JetBrainsMono-Bold.ttf']);
    Store.root = Directory.systemTemp.createTempSync('cf');
  });

  Future<void> shot(WidgetTester t, String name, {bool dark = true, Future<void> Function(WidgetTester)? act}) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.625;
    engine.settings.dark = dark;
    engine.settings.dynamicColor = false;
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const ChatFusionApp(start: false));
    engine.touch();
    await t.pump(const Duration(seconds: 1));
    if (act != null) await act(t);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await expectLater(find.byType(ChatFusionApp), matchesGoldenFile('out/$name.png'));
  }

  testWidgets('screens', (t) async {
    engine.settings.signedIn = true;
    engine.settings.seed = 0xFF486F9D;
    final c = sampleChat();
    c.mode = 'always';
    c.continuations = 2;
    final w = Chat(id: 'w1', title: 'Helper · research', parent: c.id, workerName: 'research')..status = 'running';
    engine.chats..clear()..addAll([
      c,
      w,
      Chat(id: 'b', title: 'Fix the login bug')..status = 'done'..pinned = true,
      Chat(id: 'd', title: 'Book a table for Friday')..status = 'done',
      Chat(id: 'e', title: 'Weather app plan'),
    ]);
    engine.projects.add(Project('p1', 'Website')..repo = 'octo/website'..branch = 'main');
    engine.settings.githubUser = 'octo';
    engine.currentId = c.id;
    tab.value = 0;
    c.workMinutes = 240;
    c.workUntil = DateTime.now().add(const Duration(minutes: 133));
    await shot(t, '1-chat');
    await shot(t, '2-chat-light', dark: false);
    await shot(t, '2b-reply-ui', act: (t) async {
      await t.dragFrom(const Offset(200, 500), const Offset(0, 500));
    });
    // Approval waiting on a write, with its diff preview.
    final pending = Item(kind: 'tool', tool: 'write', args: {'path': 'notes/tags.json'}, status: 'Waiting for you')
      ..diffs = [diffText('notes/tags.json', '', '{\n  "work": ["standup", "roadmap"],\n  "ideas": ["app"]\n}\n')];
    c.items.add(pending);
    engine.approvals['w'] = Approval(pending, 'Write notes/tags.json (5 lines)');
    // A writing block, its editor and version history.
    final wr = Item(kind: 'assistant', text: "Here's a draft you can edit.\n\n```writing\n# Project instructions\n\nImplement a message editor with copy and editing controls.\n\n**Requirements**\n\n- Editable text content.\n- Markdown formatting support.\n- Copy the whole text with one tap.\n- Edits save on their own.\n- Works in light and dark themes.\n```", at: DateTime(2026, 12, 18, 17, 8));
    final wc = Chat(id: 'wr', title: 'Project instructions', model: 'sol62')
      ..items = [Item(kind: 'user', text: 'Write the instructions for the message editor'), wr];
    wc.writings['w0'] = WritingDoc('w0', 'Project instructions')..versions = [
      WritingVersion("Implement a message editor with copy and editing controls.\n\n**Requirements**\n\n- Editable text content.\n- Markdown formatting support.\n- Copy the whole text with one tap.\n- Edits save on their own.\n- Works in light and dark themes.", 'agent', DateTime(2026, 12, 18, 17, 8)),
      WritingVersion("Implement a fully functional message editor with native copy and editing controls.\n\n**Requirements**\n\n- Editable text content.\n- Markdown formatting support.\n- Copy the whole text with one tap.\n- Automatic saving of edits.\n- Responsive mobile and desktop layout.\n\nThe component must support both light and dark themes.", 'you', DateTime(2026, 12, 18, 17, 9)),
    ];
    wc.writingRefs['${wr.at.microsecondsSinceEpoch}:0'] = 'w0';
    wc.writings['w0']!.versions.first.src = '${wr.at.microsecondsSinceEpoch}:0';
    engine.chats.add(wc);
    engine.currentId = wc.id;
    await shot(t, '2c-writing');
    await shot(t, '2d-writing-editor', act: (t) async {
      openWriting(t.element(find.byType(ChatScreen)), wc, 'w0');
      await t.pump(const Duration(milliseconds: 800));
    }, dark: false);
    await shot(t, '2e-writing-history', act: (t) async {
      openWriting(t.element(find.byType(ChatScreen)), wc, 'w0');
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.byIcon(Icons.history_rounded));
      await t.pump(const Duration(milliseconds: 800));
    }, dark: false);
    engine.currentId = c.id;
    await shot(t, '3-approval', act: (t) async {
      await t.dragFrom(const Offset(200, 500), const Offset(0, -3000));
    });
    engine.approvals.clear();
    c.items.remove(pending);
    await shot(t, '4-model', act: (t) async {
      showModelSheet(t.element(find.byType(ChatScreen)), c);
      await t.pump(const Duration(milliseconds: 800));
    });
    await shot(t, '5-modes', act: (t) async {
      showModeSheet(t.element(find.byType(ChatScreen)), c);
      await t.pump(const Duration(milliseconds: 800));
    });
    // Live Assist: a Live chat before starting, and while a session runs (app UI only; the
    // on-screen pointer, ink and pill are native overlays and only render on a phone).
    final lv = Chat(id: 'lv', title: 'Turn on dark mode', model: 'sol62')
      ..mode = 'live'
      ..items = [
        Item(kind: 'note', text: 'Live Assist started · sharing the screen and microphone. End it from the pill or the notification.', status: 'live'),
        Item(kind: 'user', text: 'How do I turn on dark mode?'),
        Item(kind: 'tool', tool: 'live_highlight', args: {'tool': 'live_highlight', 'bounds': [40, 610, 680, 700], 'label': 'Display'}, status: 'Done')..ok = true..meta = '38 ms',
        Item(kind: 'assistant', text: "Open Display. I've outlined it for you, it's the fourth item."),
      ];
    engine.chats.add(lv);
    engine.currentId = lv.id;
    await shot(t, '14-live-start', act: (t) async {});
    live
      ..on = true
      ..chatId = lv.id
      ..status = 'Listening'
      ..heard = 'and make the text bigger too';
    await shot(t, '14b-live-on');
    live.heard = '';
    live.observing = false;
    await shot(t, '14c-live-paused', dark: false);
    live
      ..on = false
      ..observing = true;
    engine.currentId = c.id;
    await shot(t, '7-menu', act: (t) async {
      showChatMenu(t.element(find.byType(ChatScreen)), c);
      await t.pump(const Duration(milliseconds: 800));
    });
    await shot(t, '8-diff', act: (t) async {
      Navigator.of(t.element(find.byType(ChatScreen))).push(MaterialPageRoute(builder: (_) => DiffPage(diffs: c.items.firstWhere((i) => i.kind == 'changes').diffs!)));
      await t.pump(const Duration(milliseconds: 800));
    });
    engine.approvals.clear();
    tab.value = 1;
    await shot(t, '9-chats');
    engine.phone = {'enabled': true};
    engine.shz = {'ok': true, 'installed': true, 'running': true, 'granted': false};
    // Space: files written in the Scratch project.
    final ws = '${Store.workspace.path}/projects/scratch';
    Directory('$ws/notes').createSync(recursive: true);
    File('$ws/notes/INDEX.md').writeAsStringSync(_after);
    File('$ws/index.html').writeAsStringSync('<!doctype html><title>Tip calculator</title><h1>Tip calculator</h1>');
    File('$ws/tip.js').writeAsStringSync('// Splits a bill with a tip.\nfunction split(total, people, tip = 0.15) {\n  const each = (total * (1 + tip)) / people;\n  return Math.round(each * 100) / 100;\n}\n\nconsole.log(split(84.5, 3));\n');
    File('$ws/budget.csv').writeAsStringSync('month,spent\nJan,420\nFeb,388\n');
    tab.value = 2;
    await shot(t, '10-space');
    Directory('$ws/notes/work').createSync(recursive: true);
    File('$ws/notes/work/standup.md').writeAsStringSync('Monday\n- ship the login fix\n');
    File('$ws/notes/ideas.md').writeAsStringSync('# Ideas\n');
    await shot(t, '10b-space-folder', act: (t) async {
      await t.tap(find.text('Scratch'));
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(find.text('notes'));
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.text('work'));
      await t.pump(const Duration(milliseconds: 400));
    });
    await shot(t, '10c-space-preview', act: (t) async {
      await t.tap(find.text('Scratch'));
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(find.text('tip.js'));
      await t.pump(const Duration(milliseconds: 800));
    }, dark: false);
    File('$ws/notes.txt').writeAsStringSync('Shopping\n- milk\n- eggs\n- bread\n\nCall the dentist on Friday at 10.\nPay the phone bill before the 20th.\n');
    await shot(t, '10d-space-text', act: (t) async {
      await t.tap(find.text('Scratch'));
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(find.text('notes.txt'));
      await t.pump(const Duration(milliseconds: 800));
    }, dark: false);
    tab.value = 3;
    await shot(t, '11-phone');
    tab.value = 4;
    await shot(t, '12-tools');
    tab.value = 5;
    await shot(t, '13-settings', dark: false);
    engine.settings.provider = 'api';
    engine.settings.apiBase = 'http://127.0.0.1:11434/v1';
    engine.settings.apiModel = 'qwen2.5vl';
    await shot(t, '13b-settings-provider', dark: false, act: (t) async {
      await t.drag(find.byType(CustomScrollView).last, const Offset(0, -300));
      await t.pump(const Duration(milliseconds: 400));
    });
    engine.settings.provider = 'chatgpt';
    // Settings → Customise, brought into view by app_highlight (as ChatGPT would point at it).
    await shot(t, '13c-settings-customise', dark: false, act: (t) async {
      engine.highlight.value = HighlightRequest('settings.customize', 'Reset appearance is here', 8);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    });
    // A reply whose fusion-ui fence was lost on the way still renders as a view, and
    // ==highlights== mark what matters.
    final fu = Chat(id: 'fu', title: 'Settings tour', model: 'sol62')
      ..items = [
        Item(kind: 'user', text: 'Where is the settings button?'),
        Item(kind: 'assistant', text: 'I found it: the ==Settings== tab is the last one in the pill.\nfusion-ui {"blocks":[{"type":"callout","tone":"info","text":"Tap **Settings** at the right end of the bar."},{"type":"stats","items":[{"label":"Tabs","value":"6"},{"label":"Settings","value":"6th"}]}]}'),
      ];
    engine.chats.add(fu);
    engine.currentId = fu.id;
    tab.value = 0;
    await shot(t, '15-fusion-ui-fallback');
    // The live activity line from ChatGPT replaces the plain "Thinking".
    final th = Chat(id: 'th', title: 'Automate the browser', model: 'sol62')
      ..status = 'running'
      ..turnStarted = DateTime.now().subtract(const Duration(seconds: 53))
      ..thinking = 'Thinking\nLooking at the request\nChecking browser automation environment'
      ..items = [Item(kind: 'user', text: 'Open the site and fill in the form')];
    engine.chats.add(th);
    engine.currentId = th.id;
    await shot(t, '16-thinking-activity');
    th.status = 'idle';
    // A look set by app_customize, and a highlight ring pointing at a tab.
    engine.currentId = fu.id;
    engine.settings.look = {
      'background': {'type': 'gradient', 'colors': [0xFF1B2A4A, 0xFF4A1B45]},
      'bubble': 0xFFF2B8D4,
      'radius': 14,
    };
    await shot(t, '17-customised');
    await shot(t, '18-highlight', act: (t) async {
      engine.highlight.value = HighlightRequest('tab.settings', 'Settings is here', 8);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    });
    engine.settings.look = {};
    await shot(t, '18b-highlight-find', act: (t) async {
      engine.highlight.value = HighlightRequest('', 'Switch this on for a dark look', 8, find: 'Dark theme', tab: 5);
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    });
    await shot(t, '13d-live-rules', act: (t) async {
      engine.highlight.value = HighlightRequest('settings.live_rules', 'Your Live Assist rules', 8);
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    });
    engine.settings.dynamicColor = false;
    await shot(t, '18c-highlight-accent', act: (t) async {
      engine.highlight.value = HighlightRequest('settings.accent', 'Pick an accent colour', 8);
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    });
    tab.value = 0;
        // Colours set by app_customize {colors}: buttons, chips, nav bar and composer.
    engine.settings.look = {'colors': {'primary': 0xFFFF6D00, 'secondaryContainer': 0xFF5D2A00, 'surfaceContainerHighest': 0xFF2A1400, 'surfaceContainerHigh': 0xFF3A1E05}};
    await shot(t, '19-colours');
    // Rounded bubbles with a tail; replies take a tint of the (pink) bubble colour.
    final bub = Chat(id: 'bub', title: 'K', model: 'auto')
      ..items = [
        Item(kind: 'user', text: 'K'),
        Item(kind: 'assistant', text: 'What are we doing next?'),
        Item(kind: 'user', text: 'open up gpt and make me a workout plan'),
        Item(kind: 'assistant', text: 'On it. I will open ChatGPT on your phone first.\n\nThen I will write the plan into **workout.md**.'),
      ];
    engine.chats.add(bub);
    engine.currentId = bub.id;
    tab.value = 0;
    engine.settings.look = {'bubble': 0xFFF48FB1};
    await shot(t, '20-bubbles');
    engine.settings.look = {};
    await shot(t, '20b-bubbles-default');
    await shot(t, '21-attach-menu', act: (t) async {
      await t.tap(find.byTooltip('Add photos & files'));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    });
    engine.settings.look = {};
    tab.value = 0;
    await shot(t, '22-sidebar', act: (t) async {
      shellKey.currentState!.openDrawer();
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    });
    shellKey.currentState!.closeDrawer();
    await t.pump(const Duration(milliseconds: 400));
    c.status = 'idle';
  });
}
