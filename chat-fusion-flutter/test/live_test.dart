import 'package:chat_fusion/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SSE parser (API provider)', () {
    test('joins content deltas across chunk boundaries and stops at [DONE]', () {
      final p = SseParser();
      final out = <String>[
        ...p.add('data: {"choices":[{"delta":{"role":"assistant"}}]}\n\ndata: {"choices":[{"delta":{"content":"Hel"}}]}\n'),
        ...p.add('\ndata: {"choices":[{"delta":{"con'),
        ...p.add('tent":"lo"}}]}\n\n: keep-alive comment\n'),
        ...p.add('data: [DONE]\n\n'),
      ];
      expect(out.join(), 'Hello');
      expect(p.done, isTrue);
    });

    test('Ollama-style finish_reason ends the stream', () {
      final p = SseParser();
      expect(p.add('data: {"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}\n'), ['ok']);
      expect(p.done, isTrue);
    });

    test('an error event is raised', () {
      expect(() => SseParser().add('data: {"error":{"message":"bad key"}}\n'), throwsA(isA<ApiError>()));
    });
  });

  group('API history', () {
    test('keeps images only on the newest message', () {
      final h = ApiHistory();
      h.user('first', [{'type': 'image/jpeg', 'data': 'AAA'}]);
      h.assistant('seen');
      h.user('second', [{'type': 'image/jpeg', 'data': 'BBB'}]);
      expect(h.messages.first['content'], 'first\n[1 earlier screenshot(s) omitted]');
      final last = h.messages.last['content'] as List;
      expect(last[1]['image_url']['url'], 'data:image/jpeg;base64,BBB');
    });

    test('keeps the instructions and the newest 40 messages', () {
      final h = ApiHistory();
      for (var i = 0; i < 60; i++) { h.user('m$i', const []); }
      expect(h.messages.length, 41);
      expect(h.messages.first['content'], 'm0');
      expect(h.messages.last['content'], 'm59');
    });
  });

  group('Live Assist', () {
    test('consequential actions pause for review, payments and deletions need an answer', () {
      expect(liveSensitivity('Send button'), 4);
      expect(liveSensitivity('Post'), 4);
      expect(liveSensitivity('Buy now'), -1);
      expect(liveSensitivity('Delete forever'), -1);
      expect(liveSensitivity('Settings · Wi-Fi'), 0);
      expect(liveSensitivity('Sender name'), 0); // whole words only
    });

    test('the element under a tap is the smallest labelled one', () {
      final nodes = [
        {'cls': 'FrameLayout', 'b': [0, 0, 720, 1600]},
        {'cls': 'Button', 'text': 'Send', 'b': [600, 1400, 700, 1480]},
        {'cls': 'View', 'desc': 'Message list', 'b': [0, 100, 720, 1380]},
      ];
      expect(liveElementAt(nodes, 650, 1440), 'Send');
      expect(liveElementAt(nodes, 300, 500), 'Message list');
      expect(liveElementAt(nodes, 300, 1500), '');
    });

    test('highlight and arrow strokes stay on the given points', () {
      expect(liveRect([100, 200, 300, 260]), [94, 194, 306, 194, 306, 266, 94, 266, 94, 194]);
      final a = liveArrow(100, 100, 400, 100);
      expect(a.sublist(0, 4), [100, 100, 400, 100]);
      expect(a.length, 10);
      expect(a[4], lessThan(400)); // the head points back from the tip
    });

    test('spoken replies drop tool calls, code and Markdown', () {
      const reply = 'Tap **Wi-Fi** at the top.\n```fusion-tool\n{"tool":"live_point","x":1,"y":2}\n```\n```js\ncode()\n```\nSee [docs](https://x.y).';
      expect(speakable(reply), 'Tap Wi-Fi at the top. See docs.');
    });
  });
}
