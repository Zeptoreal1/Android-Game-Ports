// Timing of the real task loop on the API provider, pointed at a local server on this
// machine that streams a reply like a model does. It shows when a tool call starts relative
// to the end of the reply that asked for it.
import 'dart:convert';
import 'dart:io';

import 'package:chat_fusion/engine/engine.dart';
import 'package:chat_fusion/engine/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding blocks real HTTP; this test talks to its own server on 127.0.0.1.
  HttpOverrides.global = null;
  test('a tool runs while the reply is still streaming, not after it', () async {
    Store.root = Directory.systemTemp.createTempSync('speed');
    var turn = 0;
    DateTime? replyEnded;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      turn++;
      req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
      req.response.bufferOutput = false;
      void chunk(String s) => req.response.write('data: ${jsonEncode({'choices': [{'delta': {'content': s}}]})}\n\n');
      if (turn == 1) {
        chunk('Reading it now.\n```fusion-tool\n{"tool":"read","path":"note.txt"}\n```\n');
        await req.response.flush();
        // The model keeps writing for another 1.5 s after the tool block.
        for (var i = 0; i < 15; i++) {
          await Future.delayed(const Duration(milliseconds: 100));
          chunk('.');
          await req.response.flush();
        }
        replyEnded = DateTime.now();
      } else {
        chunk('Done.');
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });

    final e = Engine();
    e.settings
      ..provider = 'api'
      ..apiBase = 'http://127.0.0.1:${server.port}/v1'
      ..apiModel = 'local-test';
    final c = Chat(id: 'speed', title: 'speed', model: 'auto');
    e.chats.add(c);
    final dir = Directory('${Store.workspace.path}/${e.folderOf(c)}')..createSync(recursive: true);
    File('${dir.path}/note.txt').writeAsStringSync('hello');

    await e.sendMessage(c, 'read note.txt');
    await server.close(force: true);

    final tool = c.items.firstWhere((x) => x.kind == 'tool' && x.tool == 'read');
    expect(tool.ok, isTrue);
    expect(replyEnded, isNotNull);
    final ahead = replyEnded!.difference(tool.endedAt ?? tool.at).inMilliseconds;
    // ignore: avoid_print
    print('read started ${replyEnded!.difference(tool.at).inMilliseconds} ms and finished $ahead ms before the reply ended (endedAt ${tool.endedAt}, turns: $turn)');
    expect(ahead, greaterThan(1000));
    expect(c.items.where((x) => x.kind == 'tool' && x.tool == 'read').length, 1); // never run twice
  });
}
