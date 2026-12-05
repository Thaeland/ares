import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_wire_chat.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previous;

  setUp(() {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() => HttpOverrides.global = previous);

  for (final verbose in [false, true]) {
    for (final localDraft in [false, true]) {
      for (final longTurn in [false, true]) {
        testWidgets(
          'NextGen persisted receipt prevents duplicates: verbose=$verbose localDraft=$localDraft longTurn=$longTurn',
          (tester) async {
            SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
            await tester.binding.setSurfaceSize(const Size(700, 2200));
            addTearDown(() => tester.binding.setSurfaceSize(null));
            final peer = (await tester.runAsync(_ReceiptPeer.start))!;
            final gateway = NextGenGateway(peer.connection);
            final chats = <NgChatController>[];
            var closed = false;
            Future<void> closeFixture() async {
              if (closed) return;
              closed = true;
              await tester.pumpWidget(const SizedBox.shrink());
              for (final owner in chats) {
                owner.dispose();
              }
              gateway.dispose();
              await tester.runAsync(peer.close);
              await tester.pump(const Duration(seconds: 35));
            }

            addTearDown(closeFixture);
            try {
              if (!localDraft) {
                peer.rows.addAll([
                  {'id': 1, 'role': 'user', 'content': 'Prior prompt'},
                  {
                    'id': 2,
                    'role': 'assistant',
                    'content': 'Prior answer',
                    'status': 'completed',
                  },
                ]);
              }
              final chat = NgChatController(
                gateway,
                sessionId: localDraft ? null : 'stored',
                title: 'Receipt regression',
                workingDirectory: localDraft ? '/fixture-project' : null,
              );
              chats.add(chat);
              if (!localDraft) await tester.runAsync(chat.open);
              await NgD4ChatHarness(
                gateway: gateway,
                chat: chat,
              ).remount(tester);

              await tester.enterText(
                find.byKey(ngD4Composer),
                'Current prompt',
              );
              await tester.pump();
              await tester.tap(ngD4SendButton());
              await _until(tester, () => peer.prompts.length == 1);
              expect(
                peer.prompts.single['text'],
                AndroidPromptContext.forModel('Current prompt'),
              );
              expect(peer.prompts.single['session_id'], 'runtime');
              expect(peer.creates, localDraft ? 1 : 0);
              expect(chat.storedId, 'stored');
              final createCalls = peer.requests.where(
                (request) => request.method == 'session.create',
              );
              if (localDraft) {
                expect(createCalls, hasLength(1));
                expect(
                  createCalls.single.params,
                  containsPair('source', 'desktop'),
                );
                expect(
                  createCalls.single.params,
                  containsPair('cwd', '/fixture-project'),
                );
                expect(
                  createCalls.single.params,
                  containsPair('cwd_explicit', true),
                );
              } else {
                expect(createCalls, isEmpty);
              }

              peer.event('message.start', {}, turnId: 'wire-1');
              peer.event('reasoning.delta', {
                'text': 'Checking the code',
              }, turnId: 'wire-1');
              peer.event('tool.start', {
                'tool_id': 'terminal-1',
                'name': 'terminal',
              }, turnId: 'wire-1');
              peer.event('tool.complete', {
                'tool_id': 'terminal-1',
                'name': 'terminal',
                'result': 'Passed',
              }, turnId: 'wire-1');
              peer.event('message.delta', {
                'text': 'Final answer',
              }, turnId: 'wire-1');
              await pumpNgD4(tester);

              final firstId = localDraft ? 1 : 3;
              final extraTools = longTurn ? 64 : 0;
              final finalId = firstId + 3 + extraTools;
              final committed = <Map<String, dynamic>>[
                {
                  'id': firstId,
                  'role': 'user',
                  'content': peer.prompts.single['text'],
                },
                {
                  'id': firstId + 1,
                  'role': 'assistant',
                  'content': '',
                  'reasoning': 'Checking the code',
                  'tool_calls': [
                    {
                      'id': 'terminal-1',
                      'type': 'function',
                      'function': {'name': 'terminal', 'arguments': '{}'},
                    },
                  ],
                },
                {
                  'id': firstId + 2,
                  'role': 'tool',
                  'tool_call_id': 'terminal-1',
                  'content': 'Passed',
                },
                for (var i = 0; i < extraTools; i++)
                  {
                    'id': firstId + 3 + i,
                    'role': 'tool',
                    'tool_call_id': 'extra-$i',
                    'tool_name': 'terminal',
                    'content': 'Additional saved result $i',
                  },
                {
                  'id': finalId,
                  'role': 'assistant',
                  'content': 'Final answer',
                  'status': 'completed',
                },
              ];
              if (longTurn) peer.rows.addAll(committed);
              final readsBeforeTerminal = peer.historyReads;
              peer.event('message.complete', {
                'text': 'Final answer',
                'status': 'completed',
                'persisted_turn': {
                  'row_ids': [for (final row in committed) row['id']],
                  'user_row_id': firstId,
                  'user_row_ids': [firstId],
                  'final_assistant_row_id': finalId,
                  'complete': true,
                },
              }, turnId: 'wire-1');
              // Real tui_gateway/prompt_turn.py commits rows to SQLite before
              // emitting persisted_turn in message.complete; settling ahead of
              // lagging persistence (longTurn=false) requires the explicit
              // correlated turn.end lifecycle terminal (restored from pre-migration).
              peer.event('turn.end', {'status': 'completed'}, turnId: 'wire-1');
              await _until(tester, () => !chat.running);

              if (longTurn) {
                await _until(
                  tester,
                  () =>
                      peer.historyReads > readsBeforeTerminal &&
                      peer.offsets.contains(60),
                );
              } else {
                // The first post-terminal read is deliberately allowed to lag.
                // A later authoritative reload must retire the live projection.
                peer.rows.addAll(committed);
              }
              await tester.runAsync(() => chat.reloadTranscript());
              await tester.runAsync(() => _loadAll(chat));
              await pumpNgD4(tester);

              _expectCanonical(
                chat,
                localDraft: localDraft,
                longTurn: longTurn,
              );
              expect(peer.prompts, hasLength(1));
              expect(
                peer.requests.where(
                  (request) => request.method == 'prompt.submit',
                ),
                hasLength(1),
              );
              expect(
                peer.requests
                    .singleWhere((request) => request.method == 'prompt.submit')
                    .params['submission_id'],
                isA<String>(),
              );

              // Repeating the production history boundary is idempotent.
              final beforeRepeat = List<String>.of(_flatten(chat));
              await tester.runAsync(() => chat.reloadTranscript());
              await tester.runAsync(() => _loadAll(chat));
              expect(_flatten(chat), beforeRepeat);
              expect(peer.prompts, hasLength(1));

              // A genuine controller/view reopen reads only saved rows and never
              // submits the receipt-correlated prompt again.
              await tester.pumpWidget(const SizedBox.shrink());
              chat.dispose();
              chats.remove(chat);
              final reopened = NgChatController(
                gateway,
                sessionId: 'stored',
                title: 'Receipt regression',
              );
              chats.add(reopened);
              await tester.runAsync(reopened.open);
              await tester.runAsync(() => _loadAll(reopened));
              await NgD4ChatHarness(
                gateway: gateway,
                chat: reopened,
              ).remount(tester);
              _expectCanonical(
                reopened,
                localDraft: localDraft,
                longTurn: longTurn,
              );
              expect(peer.prompts, hasLength(1));
            } finally {
              await closeFixture();
            }
          },
        );
      }
    }
  }
}

void _expectCanonical(
  NgChatController chat, {
  required bool localDraft,
  required bool longTurn,
}) {
  final users = chat.items.whereType<NgUserItem>().map((item) => item.text);
  final assistants = chat.items.whereType<NgAssistantItem>().toList();
  expect(users, [if (!localDraft) 'Prior prompt', 'Current prompt']);
  expect(
    assistants
        .expand((item) => item.text.split('\n\n'))
        .where((s) => s.isNotEmpty),
    [if (!localDraft) 'Prior answer', 'Final answer'],
  );
  expect(
    assistants
        .map((item) => item.reasoning)
        .where((reasoning) => reasoning.isNotEmpty),
    ['Checking the code'],
  );
  final tools = assistants.expand((item) => item.tools).toList();
  expect(tools.where((tool) => tool.id == 'terminal-1'), hasLength(1));
  expect(tools.singleWhere((tool) => tool.id == 'terminal-1').output, 'Passed');
  expect(
    _flatten(chat).where((value) => value == 'Current prompt'),
    hasLength(1),
  );
  expect(
    _flatten(chat).where((value) => value == 'Final answer'),
    hasLength(1),
  );
  if (longTurn) {
    expect(chat.items.whereType<NgAssistantItem>(), isNotEmpty);
  }
}

Future<void> _loadAll(NgChatController chat) async {
  for (var i = 0; i < 8 && chat.hasOlder; i++) {
    await chat.loadOlder();
  }
}

List<String> _flatten(NgChatController chat) => [
  for (final item in chat.items)
    switch (item) {
      NgUserItem() => item.text,
      NgAssistantItem() => item.text,
      _ => item.runtimeType.toString(),
    },
];

Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 160 && !done(); i++) {
    await pumpNgD4(tester, frames: 1);
  }
  await tester.pump();
  expect(done(), isTrue);
}

typedef _WireRequest = ({String method, Map<String, dynamic> params});

class _ReceiptPeer {
  _ReceiptPeer(this.server);

  final HttpServer server;
  final sockets = <WebSocket>[];
  final rows = <Map<String, dynamic>>[];
  final prompts = <Map<String, dynamic>>[];
  final requests = <_WireRequest>[];
  final offsets = <int>[];
  int historyReads = 0;
  int creates = 0;
  int _sequence = 0;
  bool _closed = false;

  static Future<_ReceiptPeer> start() async {
    final peer = _ReceiptPeer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    peer.server.listen(peer._handle);
    return peer;
  }

  SavedConnection get connection => SavedConnection(
    id: 'ng-d4-persisted-wire',
    label: 'Fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture-key',
    dashboardPortOverride: server.port,
    dashboardProxied: true,
  );

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/api/auth/ws-ticket') {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"ticket":"fixture"}');
      await request.response.close();
      return;
    }
    if (request.uri.path.endsWith('/messages')) {
      historyReads++;
      final offset = int.parse(request.uri.queryParameters['offset'] ?? '0');
      final limit = int.parse(request.uri.queryParameters['limit'] ?? '60');
      offsets.add(offset);
      final end = (rows.length - offset).clamp(0, rows.length);
      final start = (end - limit).clamp(0, end);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'data': rows.sublist(start, end)}));
      await request.response.close();
      return;
    }
    if (request.uri.path != '/api/ws') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}},
      }),
    );
    socket.listen((raw) {
      if (_closed) return;
      final frame = jsonDecode(raw as String) as Map;
      final method = frame['method']?.toString();
      if (method == null) return;
      final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
      requests.add((method: method, params: params));
      final response = <String, dynamic>{'jsonrpc': '2.0', 'id': frame['id']};
      response['result'] = switch (method) {
        'session.create' => () {
          creates++;
          return {
            'session_id': 'runtime',
            'stored_session_id': 'stored',
            'running': false,
            'messages': const [],
          };
        }(),
        'session.resume' => {
          'session_id': 'runtime',
          'stored_session_id': 'stored',
          'running': false,
        },
        'prompt.submit' => () {
          prompts.add(params);
          return {'status': 'streaming'};
        }(),
        'config.get' => {'config': <String, dynamic>{}},
        _ => {'ok': true},
      };
      if (socket.readyState == WebSocket.open) {
        socket.add(jsonEncode(response));
      }
    });
  }

  void event(String type, Map<String, dynamic> payload, {String? turnId}) {
    _sequence++;
    sockets.last.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': type,
          'session_id': 'runtime',
          'turn_id': ?turnId,
          'seq': _sequence,
          'payload': payload,
        },
      }),
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
