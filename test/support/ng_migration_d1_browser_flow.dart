// Navigation and input only; every destination is production NextGen.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/session.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'fake_voice_composer_adapter.dart';
import 'ng_migration_d1_browser.dart';

Future<void> ngD1Frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
}

Future<NgChatController> ngD1OpenChat(
  WidgetTester tester,
  NgD1Browser browser,
  Session session,
) async {
  final chat = NgChatController(
    browser.gateway,
    sessionId: session.id,
    title: session.title,
  );
  chat.model = session.model;
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  unawaited(
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => browser.scope(
          NgChatView(
            chat: chat,
            sessions: browser.model,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
          ),
        ),
      ),
    ),
  );
  unawaited(chat.open());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    chat.dispose();
  });
  await ngD1Frames(tester);
  return chat;
}

Future<void> ngD1ChatArchive(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('ng-chat-actions-menu')));
  await ngD1Frames(tester);
  await tester.tap(find.text('Archive chat'));
  await ngD1Frames(tester);
}

Future<void> ngD1RowAction(
  WidgetTester tester,
  String title,
  String action,
) async {
  await tester.longPress(find.text(title));
  await ngD1Frames(tester);
  await tester.tap(find.text(action));
  await ngD1Frames(tester);
}

Future<void> ngD1Pop(WidgetTester tester) async {
  final nav = tester.state<NavigatorState>(find.byType(Navigator).last);
  if (nav.canPop()) nav.pop();
  await ngD1Frames(tester);
}
