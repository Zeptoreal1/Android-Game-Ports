import 'package:flutter_test/flutter_test.dart';
import 'package:chat_fusion/engine/engine.dart';

void main() {
  test('connector failure reply gets the fusion-tool hint', () {
    expect(Engine.connectorHint('Current blocker: the connector is still returning Tunnel-client has not been seen for 300 seconds.'), contains('fusion-tool'));
    expect(Engine.connectorHint('All done, here is the summary.'), isEmpty);
    expect(Engine.connectorHint('tunnel\n```fusion-tool\n{"tool":"read","path":"a"}\n```'), isEmpty);
  });
}
