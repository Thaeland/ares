import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/live_transcript_wire_peer.dart';
import 'support/ng_migration_d2_wire_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = null;
  });

  liveTranscriptTestWidgets(
    'legacy cloud tool receipt converges exactly once through refresh and reconnect',
    (tester) async {
      final server = (await tester.runAsync(LiveTranscriptPeer.start))!
        ..legacyPayloadTurnIdentity = true
        ..rows.add({
          'id': 1,
          'role': 'assistant',
          'content': 'Prior saved answer',
          'status': 'completed',
        });
      liveTranscriptFinalizers.add(() async {
        await tester.runAsync(server.close);
      });
      final live = LiveTranscriptChat(tester, server);
      await live.mount();
      await live.send('python demo', 1);

      const args = {'command': "python3 -c 'print(2**10)'"};
      const result = {
        'output': '1024',
        'exit_code': 0,
        'error': null,
        'approval':
            'Command required approval (script execution via -e/-c flag) and was approved by the user.',
      };
      final resultText = jsonEncode(result);
      final finalText = 'Tool result: $resultText';
      server.event('tool.start', {
        'tool_id': 'call_terminal_python',
        'name': 'terminal',
        'context': "python3 -c 'print(2**10)'",
        'args': args,
      });
      server.event('tool.complete', {
        'tool_id': 'call_terminal_python',
        'name': 'terminal',
        'args': args,
        'result': result,
        'summary': '1024',
      });
      server.event('message.delta', {
        'text': '\n\n$finalText',
        'segment': 0,
        'offset': 0,
      });
      server.rows.addAll([
        {'id': 2, 'role': 'user', 'content': server.prompts.single['text']},
        {
          'id': 3,
          'role': 'assistant',
          'content': '',
          'tool_calls': [
            {
              'id': 'call_terminal_python',
              'type': 'function',
              'function': {'name': 'terminal', 'arguments': jsonEncode(args)},
            },
          ],
          'finish_reason': 'tool_calls',
        },
        {
          'id': 4,
          'role': 'tool',
          'tool_call_id': 'call_terminal_python',
          'content': resultText,
        },
        {
          'id': 5,
          'role': 'assistant',
          'content': finalText,
          'finish_reason': 'stop',
        },
      ]);
      // Stock tui_gateway commits SQLite before message.complete; running flips
      // false immediately afterward and this frame has no envelope turn_id.
      server.running = false;
      server.event('message.complete', {
        'text': finalText,
        'status': 'complete',
        'usage': const {},
        'persisted_turn': {
          'row_ids': [2, 3, 4, 5],
          'user_row_id': 2,
          'user_row_ids': [2],
          'final_assistant_row_id': 5,
          'complete': true,
        },
      });

      await widgetUntil(tester, () => !live.chat.running);
      await tester.runAsync(() => _settled(live.chat));
      await tester.pump();
      _expectSingleConvergedTurn(live.chat, finalText);

      final beforeRefresh = _transcriptShape(live.chat);
      await tester.runAsync(live.chat.reloadTranscript);
      await tester.pump();
      live.chat.resync();
      await tester.runAsync(() => _settled(live.chat));
      await tester.pump();
      _expectSingleConvergedTurn(live.chat, finalText);
      expect(_transcriptShape(live.chat), beforeRefresh);

      final readsBeforeReconnect = server.historyReads;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.runAsync(() => server.sockets.last.close());
      await widgetUntil(
        tester,
        () =>
            server.sockets.length > 1 &&
            server.historyReads > readsBeforeReconnect,
      );
      await tester.runAsync(() => _settled(live.chat));
      await tester.pump();
      _expectSingleConvergedTurn(live.chat, finalText);
      expect(_transcriptShape(live.chat), beforeRefresh);
      expect(server.prompts, hasLength(1));
    },
  );
}

Future<void> _settled(NgChatController chat) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (DateTime.now().isBefore(deadline)) {
    if (chat.items.every((item) => item is! NgAssistantItem || !item.open) &&
        chat.items.whereType<NgAssistantItem>().any(
          (item) => item.tools.isNotEmpty,
        )) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Timed out waiting for the settled tool transcript');
}

void _expectSingleConvergedTurn(NgChatController chat, String finalText) {
  expect(
    chat.items.whereType<NgUserItem>().where(
      (item) => item.text == 'python demo',
    ),
    hasLength(1),
  );
  expect(
    chat.items.whereType<NgAssistantItem>().where(
      (item) => item.text == finalText,
    ),
    hasLength(1),
  );
  expect(
    chat.items
        .whereType<NgAssistantItem>()
        .expand((item) => item.tools)
        .where((tool) => tool.id == 'call_terminal_python'),
    hasLength(1),
  );
  expect(
    chat.items.whereType<NgAssistantItem>().where(
      (item) => item.receivedUnconfirmed,
    ),
    isEmpty,
  );
  expect(chat.error, isNull);
  expect(chat.lastTurnFailed, isFalse);
  expect(chat.lastTurnInterrupted, isFalse);
  expect(
    find.textContaining('outcome could not be confirmed', findRichText: true),
    findsNothing,
  );
}

List<String> _transcriptShape(NgChatController chat) => [
  for (final item in chat.items)
    switch (item) {
      NgUserItem() => 'user:${item.text}',
      NgAssistantItem() =>
        'assistant:${item.text}:${item.tools.map((tool) => '${tool.id}:${tool.output}').join(',')}',
      _ => item.runtimeType.toString(),
    },
];
