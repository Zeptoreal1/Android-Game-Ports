// Renders the real app screens to PNGs (flutter test --update-goldens test/screens).
// The ChatGPT page is not created here (no WebView in tests); everything else is the app.
import 'dart:io';

import 'package:chat_fusion/engine/engine.dart';
import 'package:chat_fusion/engine/models.dart';
import 'package:chat_fusion/main.dart';
import 'package:chat_fusion/ui/home.dart';
import 'package:chat_fusion/ui/settings.dart';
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
    await shot(t, '1-home');
    final c = sampleChat();
    engine.chats..clear()..add(c);
    engine.currentId = c.id;
    engine.approvals['w'] = Approval(c.items.last, 'Write notes/INDEX.md (24 lines)');
    await shot(t, '2-chat');
    await shot(t, '3-chat-light', dark: false);
    engine.chats.add(Chat(id: 'b', title: 'Fix the login bug')..status = 'done');
    engine.chats.add(Chat(id: 'c', title: 'Weather app plan'));
    await shot(t, '4-drawer', act: (t) async {
      t.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await t.pump(const Duration(milliseconds: 600));
    });
    await shot(t, '5-model', act: (t) async {
      showModelSheet(t.element(find.byType(HomeScreen)), c);
      await t.pump(const Duration(milliseconds: 600));
    });
    engine.settings.seed = 0xFF006A60;
    await shot(t, '6-settings', act: (t) async {
      Navigator.of(t.element(find.byType(HomeScreen))).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
      await t.pump(const Duration(milliseconds: 800));
    });
    engine.approvals.clear();
    c.status = 'idle';
  });
}
