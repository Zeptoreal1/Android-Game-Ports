// Renders the real app screens to PNGs (flutter test --update-goldens test/screens).
// The ChatGPT page is not created here (no WebView in tests); everything else is the app.
import 'dart:io';

import 'package:chat_fusion/engine/engine.dart';
import 'package:chat_fusion/engine/models.dart';
import 'package:chat_fusion/main.dart';
import 'package:chat_fusion/ui/chat.dart';
import 'package:chat_fusion/ui/shell.dart';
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

Chat sampleChat() {
  final c = Chat(id: 'demo', title: 'Organise my notes folder', model: 'sol62', effort: 'High');
  c.status = 'running';
  c.items = [
    Item(kind: 'user', text: 'Sort the notes in this project into folders by topic and write an index'),
    Item(kind: 'assistant', text: "I'll look at what's there first, then make a plan.\n\n```fusion-tool\n{\"tool\":\"find\",\"name\":\"*.md\"}\n```"),
    Item(kind: 'tool', tool: 'find', args: {'name': '*.md'}, status: 'Done', ok: true, result: '{"ok": true, "files": ["notes/a.md"]}'),
    Item(kind: 'tool', tool: 'update_plan', args: {}, status: 'Done', ok: true, result: '{"ok": true}'),
    Item(kind: 'assistant', text: 'Found 14 notes. Creating the folders now:\n\n```sh\nmkdir -p notes/work notes/ideas notes/recipes\n```'),
    Item(kind: 'tool', tool: 'exec', args: {'command': 'mkdir -p notes/work notes/ideas notes/recipes'}, status: 'Done', ok: true, result: '{"ok": true, "exitCode": 0}'),
    Item(kind: 'tool', tool: 'write', args: {'path': 'notes/INDEX.md', 'content': '# Index'}, status: 'Waiting for you'),
  ];
  c.plan = [PlanStep('List the notes', 'completed'), PlanStep('Make topic folders', 'completed'), PlanStep('Write INDEX.md', 'in_progress'), PlanStep('Move each note', 'pending')];
  return c;
}

void main() {
  setUpAll(() async {
    await loadFont('Roboto', ['$fonts/Roboto-Regular.ttf', '$fonts/Roboto-Medium.ttf', '$fonts/Roboto-Bold.ttf']);
    await loadFont('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
    await loadFont('monospace', ['/root/.pub-cache/hosted/pub.dev/provider-6.1.5+1/extension/devtools/build/assets/packages/devtools_app_shared/fonts/Roboto_Mono/RobotoMono-Regular.ttf']);
    Store.root = Directory.systemTemp.createTempSync('cf');
  });

  Future<void> shot(WidgetTester t, String name, {bool dark = true, Future<void> Function(WidgetTester)? act}) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.625;
    engine.settings.dark = dark;
    engine.settings.dynamicColor = false;
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const ChatFusionApp());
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
    engine.projects.add(Project('p1', 'Website'));
    engine.currentId = c.id;
    engine.approvals['w'] = Approval(c.items.last, 'Write notes/INDEX.md (24 lines)');
    tab.value = 0;
    await shot(t, '1-chat');
    await shot(t, '2-chat-light', dark: false);
    await shot(t, '3-model', act: (t) async {
      showModelSheet(t.element(find.byType(ChatScreen)), c);
      await t.pump(const Duration(milliseconds: 800));
    });
    await shot(t, '4-modes', act: (t) async {
      showModeSheet(t.element(find.byType(ChatScreen)), c);
      await t.pump(const Duration(milliseconds: 800));
    });
    engine.approvals.clear();
    tab.value = 1;
    await shot(t, '5-chats');
    engine.phone = {'enabled': true};
    engine.shz = {'ok': true, 'installed': true, 'running': true, 'granted': false};
    tab.value = 2;
    await shot(t, '6-phone');
    tab.value = 3;
    await shot(t, '7-tools');
    tab.value = 4;
    await shot(t, '8-settings', dark: false);
    tab.value = 0;
    c.status = 'idle';
  });
}
