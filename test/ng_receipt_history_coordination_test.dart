import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/received_scope_outcome.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/normal_gateway_application_session.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previousHttp;

  setUp(() {
    previousHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    HttpOverrides.global = previousHttp;
  });

  test(
    'core settlement does not start a competing offset-0 read when a subscriber already began a fenced read',
    () async {
      var coreHistoryReads = 0;
      final session = NormalGatewayApplicationSession(
        connection: SavedConnection(
          id: 'core-fence-sync',
          label: 'Fixture',
          host: '127.0.0.1',
          port: 8642,
          apiKey: '',
        ),
        scope: 'core-fence-sync',
        pendingStore: NormalGatewayPendingStore(),
        submit:
            ({
              required sessionId,
              required text,
              required onEvent,
              required onSent,
            }) async {
              onSent();
            },
        resume: ({required localSessionId, required storedSessionId}) async =>
            const ResumedGatewaySession(
              runtimeSessionId: 'runtime',
              running: true,
            ),
        history: (_) async {
          coreHistoryReads++;
          return const [];
        },
      );
      addTearDown(session.close);
      await session.ready;

      final chat = session.chatFor(
        'local',
        storedSessionId: 'stored',
        title: 'Sync fence',
      );
      chat.observeHistory(const []);

      final subscriberRead = Completer<NormalGatewayHistoryRead>();
      final releaseMultiPage = Completer<void>();
      final subscriberDone = Completer<bool>();
      final token = chat.subscribe((snapshot) {
        if (!snapshot.hasActiveTurn &&
            snapshot.terminal != null &&
            !subscriberRead.isCompleted) {
          final read = chat.beginHistoryRead('stored');
          subscriberRead.complete(read);
          unawaited(
            releaseMultiPage.future.then((_) {
              final accepted = chat.observeHistory(
                const [
                  {
                    'id': 2,
                    'role': 'assistant',
                    'content': 'Confirmed',
                    'status': 'completed',
                  },
                ],
                read: read,
                confirmedRows: const [
                  {'id': 1, 'role': 'user', 'content': 'Prompt'},
                  {
                    'id': 2,
                    'role': 'assistant',
                    'content': 'Confirmed',
                    'status': 'completed',
                  },
                ],
              );
              subscriberDone.complete(accepted);
            }),
          );
        }
      });
      addTearDown(() => chat.unsubscribe(token));

      final reservation = chat.reserve()!;
      await chat.submitPrepared(
        reservation: reservation,
        text: 'Prompt',
        localContent: 'Prompt',
      );
      session.receiveEvent(
        'local',
        StreamEvent(type: 'message.start', data: const {}, turnId: 'wire-1'),
      );
      session.receiveEvent(
        'local',
        StreamEvent(
          type: 'message.complete',
          data: const {
            'text': 'Confirmed',
            'status': 'completed',
            'persisted_turn': {
              'row_ids': [1, 2],
              'user_row_id': 1,
              'user_row_ids': [1],
              'final_assistant_row_id': 2,
              'complete': true,
            },
          },
          turnId: 'wire-1',
        ),
      );
      session.receiveEvent(
        'local',
        StreamEvent(
          type: 'turn.end',
          data: const {'status': 'completed'},
          turnId: 'wire-1',
        ),
      );

      final read = await subscriberRead.future;
      await pumpEventQueue();
      expect(
        coreHistoryReads,
        0,
        reason:
            'core _refreshSettledHistory must not race or invalidate a subscriber read started during _notify',
      );
      expect(read.isCurrent, isTrue);

      releaseMultiPage.complete();
      expect(await subscriberDone.future, isTrue);
      expect(chat.snapshot.displayRows, isEmpty);
      expect(chat.snapshot.historyRows.map((r) => r['id']), [2]);
    },
  );

  test(
    'adapter settled refresh uses a single offset-0 flight and fences superseded reads before offset-60',
    () async {
      final server = await _CoordinationPeer.start();
      final gateway = NextGenGateway(server.connection);
      final adapter = gateway.stockOwner();
      addTearDown(() async {
        gateway.dispose();
        await adapter.close();
        await server.close();
      });

      final chat = await adapter.chatFor(
        'local',
        storedSessionId: 'stored',
        title: 'Single flight',
      );
      await adapter.attach(chat);
      await adapter.refreshHistory(chat);
      server.offsets.clear();

      final reservation = chat.reserve()!;
      final sending = chat.submitPrepared(
        reservation: reservation,
        text: 'Long prompt',
        localContent: 'Long prompt',
      );
      await _until(() => chat.snapshot.wireEmitted);

      final committed = _longTurnRows(firstId: 1, tools: 65, answer: 'Long ok');
      server.rows
        ..clear()
        ..addAll(committed);
      server.holdNextOffset = 0;

      server.event('message.start', {}, turnId: 'wire-1');
      server.event('message.complete', {
        'text': 'Long ok',
        'status': 'completed',
        'persisted_turn': {
          'row_ids': [for (final row in committed) row['id']],
          'user_row_id': 1,
          'user_row_ids': [1],
          'final_assistant_row_id': committed.last['id'],
          'complete': true,
        },
      }, turnId: 'wire-1');
      server.event('turn.end', {'status': 'completed'}, turnId: 'wire-1');
      await sending;

      await _until(() => server.held != null);
      await pumpEventQueue();
      expect(
        server.offsets,
        [0],
        reason:
            'settled history coordination must issue exactly one offset-0 read, not a duplicate core+adapter pair',
      );
      final stale = server.held!;

      // A newer physical observation supersedes the held settled read with a
      // partial veto on the final row.
      server.rows[server.rows.length - 1] = {
        ...committed.last,
        'partial': true,
      };
      expect(await adapter.refreshHistory(chat), isTrue);
      final offsetsBeforeRelease = List<int>.of(server.offsets);
      // Newer refresh read offset 0 + bounded offset 60 context while holding
      // the settled read; releasing the superseded settled read must not issue
      // another offset-60 fetch or overwrite the newer partial veto.
      expect(offsetsBeforeRelease, [0, 0, ngHistoryPage]);

      // Releasing the superseded offset-0 read must abort before fetching
      // offset-60 and must not overwrite the newer partial veto.
      stale.release.complete(false);
      await stale.finished.future;
      await pumpEventQueue();
      expect(server.offsets, offsetsBeforeRelease);
      expect(chat.snapshot.historyRows.last['partial'], isTrue);
      expect(chat.snapshot.displayRows, isNotEmpty);
    },
  );

  test(
    'failed automatic context bounds hasOlder to false until manual reload retries once',
    () async {
      final server = await _CoordinationPeer.start();
      final gateway = NextGenGateway(server.connection);
      final chat = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        chat.dispose();
        gateway.dispose();
        await server.close();
      });

      await chat.open();
      server.offsets.clear();
      expect(await chat.send('Long bounded prompt'), isTrue);

      final committed = _longTurnRows(
        firstId: 1,
        tools: 65,
        answer: 'Bounded answer',
      );
      server.rows
        ..clear()
        ..addAll(committed);
      server.failOffsetGtZero = true;

      server.event('message.start', {}, turnId: 'wire-1');
      server.event('message.complete', {
        'text': 'Bounded answer',
        'status': 'completed',
        'persisted_turn': {
          'row_ids': [for (final row in committed) row['id']],
          'user_row_id': 1,
          'user_row_ids': [1],
          'final_assistant_row_id': committed.last['id'],
          'complete': true,
        },
      }, turnId: 'wire-1');
      server.event('turn.end', {'status': 'completed'}, turnId: 'wire-1');

      await _until(
        () => !chat.running && server.offsets.contains(ngHistoryPage),
      );
      await pumpEventQueue();

      expect(chat.hasOlder, isFalse);
      expect(server.offsets.where((o) => o > 0), [ngHistoryPage]);
      expect(
        chat.items
            .whereType<NgAssistantItem>()
            .where((item) => item.receivedUnconfirmed)
            .map((item) => item.text),
        ['Bounded answer'],
      );

      server.failOffsetGtZero = false;
      await chat.reloadTranscript();
      expect(server.offsets.where((o) => o > 0), [
        ngHistoryPage,
        ngHistoryPage,
      ]);
      expect(chat.hasOlder, isFalse);
      expect(
        chat.items
            .whereType<NgAssistantItem>()
            .where((item) => item.receivedUnconfirmed),
        isEmpty,
      );
      expect(
        chat.items
            .whereType<NgAssistantItem>()
            .where((item) => !item.receivedUnconfirmed && item.text.isNotEmpty)
            .map((item) => item.text),
        ['Bounded answer'],
      );
    },
  );

  test(
    'presenter keeps immutable failed outcome and closed state on earlier received item across identical-body follow-up',
    () async {
      final server = await _CoordinationPeer.start();
      final gateway = NextGenGateway(server.connection);
      final chat = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        chat.dispose();
        gateway.dispose();
        await server.close();
      });

      await chat.open();
      expect(await chat.send('First prompt'), isTrue);
      server.event('message.start', {}, turnId: 'wire-1');
      server.event('message.delta', {'text': 'Same body'}, turnId: 'wire-1');
      server.event('turn.error', {'message': 'Turn 1 boom'}, turnId: 'wire-1');
      await _until(() => !chat.running);

      final failedItem = chat.items.whereType<NgAssistantItem>().single;
      expect(failedItem.text, 'Same body');
      expect(failedItem.open, isFalse);
      expect(failedItem.receivedUnconfirmed, isTrue);
      expect(failedItem.receivedOutcome, ReceivedLifecycleOutcome.failed);

      // Starting a second live turn must neither replace failedItem nor reopen it.
      expect(await chat.send('Second prompt'), isTrue);
      server.event('message.start', {}, turnId: 'wire-2');
      server.event('message.delta', {'text': 'Same body'}, turnId: 'wire-2');
      await _until(
        () =>
            chat.items
                .whereType<NgAssistantItem>()
                .where((item) => item.text == 'Same body')
                .length ==
            2,
      );

      expect(chat.items, contains(same(failedItem)));
      expect(failedItem.open, isFalse);
      expect(failedItem.receivedOutcome, ReceivedLifecycleOutcome.failed);
      final activeItem = chat.items.whereType<NgAssistantItem>().last;
      expect(activeItem.open, isTrue);
      expect(activeItem.receivedOutcome, isNull);

      // Settling turn 2 successfully with canonical persistence (no persisted_turn)
      // leaves failedItem's identity and failed outcome intact alongside the
      // second received item and the independent canonical copy.
      server.rows.addAll([
        {'id': 1, 'role': 'user', 'content': 'Second prompt'},
        {'id': 2, 'role': 'assistant', 'content': 'Same body'},
      ]);
      server.event('message.complete', {'text': 'Same body'}, turnId: 'wire-2');
      server.event('turn.end', {'status': 'completed'}, turnId: 'wire-2');
      await _until(
        () =>
            !chat.running &&
            chat.items
                    .whereType<NgAssistantItem>()
                    .where((item) => item.text == 'Same body')
                    .length ==
                3,
      );

      expect(chat.items, contains(same(failedItem)));
      expect(failedItem.open, isFalse);
      expect(failedItem.receivedUnconfirmed, isTrue);
      expect(failedItem.receivedOutcome, ReceivedLifecycleOutcome.failed);
      expect(chat.items, contains(same(activeItem)));
      expect(activeItem.open, isFalse);
      expect(activeItem.receivedUnconfirmed, isTrue);
      expect(activeItem.receivedOutcome, ReceivedLifecycleOutcome.completed);
      final canonical = chat.items
          .whereType<NgAssistantItem>()
          .where((item) => !item.receivedUnconfirmed)
          .single;
      expect(canonical.text, 'Same body');
      expect(canonical.receivedOutcome, isNull);
    },
  );
}

List<Map<String, dynamic>> _longTurnRows({
  required int firstId,
  required int tools,
  required String answer,
}) => [
  {'id': firstId, 'role': 'user', 'content': 'Long prompt'},
  for (var i = 0; i < tools; i++)
    {
      'id': firstId + 1 + i,
      'role': 'tool',
      'tool_call_id': 'tool-$i',
      'tool_name': 'terminal',
      'content': 'Tool output $i',
    },
  {
    'id': firstId + tools + 1,
    'role': 'assistant',
    'content': answer,
    'status': 'completed',
  },
];

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Condition did not arrive');
}

class _Held {
  final release = Completer<bool>();
  final finished = Completer<void>();
}

class _CoordinationPeer {
  _CoordinationPeer(this.server);

  final HttpServer server;
  final sockets = <WebSocket>[];
  final rows = <Map<String, dynamic>>[];
  final offsets = <int>[];
  int? holdNextOffset;
  _Held? held;
  bool failOffsetGtZero = false;
  bool _closed = false;

  static Future<_CoordinationPeer> start() async {
    final peer = _CoordinationPeer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    peer.server.listen(peer._handle);
    return peer;
  }

  SavedConnection get connection => SavedConnection(
    id: 'coord-${server.port}',
    label: 'Fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture',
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
      final offset = int.parse(request.uri.queryParameters['offset'] ?? '0');
      final limit = int.parse(
        request.uri.queryParameters['limit'] ?? '$ngHistoryPage',
      );
      offsets.add(offset);
      final end = (rows.length - offset).clamp(0, rows.length);
      final start = (end - limit).clamp(0, end);
      final captured = rows
          .sublist(start, end)
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      var fail = offset > 0 && failOffsetGtZero;
      _Held? holding;
      if (holdNextOffset == offset) {
        holdNextOffset = null;
        holding = held = _Held();
        fail = await holding.release.future;
      }
      request.response.headers.contentType = ContentType.json;
      request.response.statusCode = fail ? 503 : 200;
      request.response.write(
        jsonEncode(fail ? {'error': 'unavailable'} : {'data': captured}),
      );
      await request.response.close();
      holding?.finished.complete();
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
      final result = switch (method) {
        'session.resume' => {
          'session_id': 'runtime',
          'stored_session_id': 'stored',
          'running': false,
        },
        'config.get' => {'config': <String, dynamic>{}},
        _ => {'ok': true},
      };
      if (socket.readyState == WebSocket.open) {
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      }
    });
  }

  void event(String type, Map<String, dynamic> payload, {String? turnId}) {
    sockets.last.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': type,
          'session_id': 'runtime',
          'turn_id': ?turnId,
          'payload': payload,
        },
      }),
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final h = held;
    if (h != null && !h.release.isCompleted) h.release.complete(true);
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
