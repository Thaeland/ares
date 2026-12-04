import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/chat_timeline.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_a_chat.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

void main() {
  setUp(mockChatImageRecovery);
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': true}));

  testWidgets(
    'NextGen SSE message times survive updates and empty history refresh',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = await _start(tester, 'message-times');
      final chat = _chat(tester);
      final sent = chat.items.whereType<NgUserItem>().single.time;
      expect(sent, isNotNull);
      client.emit(
        _token('A') + _tool('timestamp-tool', 'completed') + _token('B'),
      );
      await pumpNgD5(tester);
      final received = chat.items.whereType<NgAssistantItem>().single;
      final at = received.time;
      expect(find.byKey(const Key('ng-user-time')), findsOneWidget);
      expect(
        find.byKey(const Key('ng-reply-time')),
        findsNothing,
        reason: 'a partial assistant must not show a final footer',
      );
      // Keep the observation timestamp, not the terminal callback's clock.
      expect(
        at,
        isNotNull,
        reason: 'receipt time exists when content first arrives',
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(seconds: 30));
        client.emit(': keepalive\n\n');
        await tester.pump();
        expect(chat.running, isTrue);
      }
      client.emit('${_token('C')}data: [DONE]\n\n');
      await pumpNgD5(tester);
      final completed = chat.items.whereType<NgAssistantItem>().single;
      expect(completed.time, at);
      expect(completed.open, isFalse);
      expect(find.byKey(const Key('ng-user-time')), findsOneWidget);
      expect(find.byKey(const Key('ng-reply-time')), findsOneWidget);
      expect(chat.items.whereType<NgUserItem>().single.time, sent);
      await chat
          .reloadTranscript(); // the fixture's canonical history is deliberately empty
      expect(chat.items.whereType<NgAssistantItem>().single.time, at);
      await _finish(tester, client);
    },
  );

  testWidgets('NextGen SSE retained presentation obeys 1024-run bound', (
    tester,
  ) async {
    final client = await _start(tester, 'run-bound');
    final frames = StringBuffer();
    for (var i = 0; i < 520; i++) {
      frames.write(_token('x'));
      frames.write(_tool('q-$i', 'completed'));
    }
    client.emit(frames.toString());
    await pumpNgD5(tester);
    final reply = _chat(tester).items.whereType<NgAssistantItem>().single;
    // 1024 alternating prose/tool runs retain the newest 512 tools. Assert
    // the actual producer ids, not merely a small count of collapsed widgets.
    expect(_chat(tester).items.whereType<NgUserItem>(), hasLength(1));
    expect(reply.tools, hasLength(512));
    expect(reply.tools.first.id, 'q-8');
    expect(reply.tools.last.id, 'q-519');
    final retained = reply.tools.last;
    client.emit(_tool('q-0', 'completed') + _tool('q-519', 'completed'));
    await pumpNgD5(tester);
    expect(reply.tools, hasLength(512));
    expect(reply.tools.last, same(retained));
    expect(reply.tools.any((t) => t.id == 'q-0'), isFalse);
    await _finish(tester, client);
  });

  testWidgets(
    'NextGen SSE text budget applies before render without full fallback',
    (tester) async {
      final client = await _start(tester, 'text-bound');
      client.emit(
        _token('OLD_PREFIX${' ' * 600000}') +
            _tool('separator', 'running') +
            _token('${' ' * 600000}LATEST_SUFFIX'),
      );
      // This is explicitly a pre-render budget contract: inspect the actual
      // controller after SSE delivery before asking Markdown to lay out an
      // unbounded hostile payload. A broken cap must fail, not freeze the runner.
      await tester.idle();
      final reply = _chat(tester).items.whereType<NgAssistantItem>().single;
      expect(reply.text.length, ChatTimeline.maxTextCodeUnits);
      expect(reply.text, isNot(contains('OLD_PREFIX')));
      expect(reply.text, endsWith('LATEST_SUFFIX'));
      client.emit(_token('tail'));
      await pumpNgD5(tester);
      expect(reply.text.length, ChatTimeline.maxTextCodeUnits);
      expect(reply.text, endsWith('tail'));
      await _finish(tester, client);
    },
  );

  testWidgets(
    'NextGen SSE retains adjacent tool identities and terminal updates',
    (tester) async {
      final client = await _start(tester, 'groups');
      client.emit(
        _token('A') +
            _tool('t1', 'running') +
            _tool('t2', 'running') +
            _token('B') +
            _tool('t3', 'running') +
            _token('C'),
      );
      await pumpNgD5(tester);
      final reply = _chat(tester).items.whereType<NgAssistantItem>().single;
      expect(reply.text, 'ABC');
      // Content order cannot be flattened into one prose block after all tools.
      // These are the three actual text runs around the two adjacent tool groups.
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('A')).dy,
        lessThan(tester.getTopLeft(find.text('B')).dy),
      );
      expect(
        tester.getTopLeft(find.text('B')).dy,
        lessThan(tester.getTopLeft(find.text('C')).dy),
      );
      expect(reply.tools.map((t) => t.id), ['t1', 't2', 't3']);
      final before = reply.tools.toList();
      final key = reply.key;
      client.emit(_tool('t1', 'completed'));
      await pumpNgD5(tester);
      expect(reply.key, key);
      expect(reply.tools, orderedEquals(before));
      expect(reply.tools.first.running, isFalse);
      expect(reply.tools.skip(1).every((t) => t.running), isTrue);
      await _finish(tester, client);
    },
  );
}

String _token(String text) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': text},
        },
      ],
    })}\n\n';
String _tool(String id, String status) =>
    'event: hermes.tool.progress\ndata: ${jsonEncode({'tool': 'terminal', 'toolCallId': id, 'status': status})}\n\n';

NgChatController _chat(WidgetTester tester) =>
    tester.widget<NgChatView>(find.byType(NgChatView)).chat;

Future<_SseClient> _start(WidgetTester tester, String id) async {
  final client = _SseClient();
  await NgMigrationAChat.mount(
    tester,
    connection: SavedConnection(
      id: 'sse-$id',
      label: 'Fixture',
      host: 'fixture.invalid',
      port: 8642,
      apiKey: 'fixture-key',
    ),
    client: client,
    sessionId: id,
  );
  await tester.enterText(
    find.byKey(const Key('ng-composer-field')),
    'Long tool turn',
  );
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await pumpNgD5(tester);
  expect(client.started.isCompleted, isTrue);
  return client;
}

Future<void> _finish(WidgetTester tester, _SseClient client) async {
  await tester.pumpWidget(const SizedBox.shrink());
  client.stream
    ..add(utf8.encode('data: [DONE]\n\n'))
    ..close();
  await pumpNgD5(tester);
  expect(client.requests, 1);
}

class _SseClient extends http.BaseClient {
  final started = Completer<void>();
  final stream = StreamController<List<int>>();
  int requests = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'POST') {
      requests++;
      started.complete();
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"data":[]}')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  void emit(String frames) => stream.add(utf8.encode(frames));
}
