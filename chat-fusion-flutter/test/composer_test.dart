import 'dart:io';

import 'package:chat_fusion/engine/models.dart';
import 'package:chat_fusion/main.dart';
import 'package:chat_fusion/ui/chat.dart';
import 'package:chat_fusion/ui/expressive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the composer sits right above the keyboard', (t) async {
    Store.root = Directory.systemTemp.createTempSync('cf');
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.625;
    t.view.viewInsets = const FakeViewPadding(bottom: 1000);
    addTearDown(t.view.reset);
    engine.chats.clear();
    await t.pumpWidget(const ChatFusionApp(start: false));
    await t.pump(const Duration(seconds: 1));
    // The composer card ends with its controls row (send button), right above the keyboard.
    final send = find.descendant(of: find.byType(ChatScreen), matching: find.byType(MorphSendButton)).first;
    final keyboardTop = (2340 - 1000) / 2.625;
    final gap = keyboardTop - t.getBottomLeft(send).dy;
    expect(gap, inInclusiveRange(0, 24));
  });
}
