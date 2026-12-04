import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/received_scope_outcome.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/normal_gateway_application_session.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/stock_owner_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'one owner per gateway; stored aliases share synchronous reservation',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      expect(f.gateway.stockOwner(), same(f.adapter));
      expect(NgStockOwnerAdapter(f.gateway), same(f.adapter));
      final a = await f.adapter.chatFor(
        'a',
        storedSessionId: 'stored',
        title: 'A',
      );
      final b = await f.adapter.chatFor(
        'b',
        storedSessionId: 'stored',
        title: 'B',
      );
      expect(a, same(b));
      final reservation = a.reserve();
      expect(reservation, isNotNull);
      expect(b.reserve(), isNull);
      a.cancelPreparation(reservation!);
    },
  );

  test(
    'pending-store ACK precedes wire; written is true before RPC ACK',
    () async {
      final pending = _GatedPending();
      final f = await _Fixture.open(pending: pending);
      addTearDown(f.close);
      final chat = await f.adapter.chatFor('local', title: 'New');
      final sending = _send(chat);
      await pending.entered.future;
      expect(f.prompts, 0);
      expect(chat.snapshot.wireEmitted, isFalse);
      pending.release.complete();
      await _until(() => f.prompts == 1);
      expect(chat.snapshot.wireEmitted, isTrue);
      expect(chat.snapshot.rowFloor, 0);
      expect(f.historyReads, 0); // actual explicit empty create, not a fake GET
      expect(
        (await pending.load(f.adapter.session.scope)).single.phase,
        'emitted',
      );
      f.ackPrompt();
      f.finish('Received over loopback');
      await sending;
      await _until(() => !chat.snapshot.hasActiveTurn);
      expect(
        chat.snapshot.displayRows.toString(),
        contains('Received over loopback'),
      );
      expect(await pending.load(f.adapter.session.scope), isEmpty);
    },
  );

  test('lost ACK after write retains uncertain WAL, never resubmits', () async {
    final f = await _Fixture.open();
    addTearDown(f.close);
    final chat = await f.adapter.chatFor('local', title: 'New');
    final sending = _send(chat);
    await _until(() => f.prompts == 1);
    await f.ws!.close();
    await sending;
    expect(chat.snapshot.wireEmitted, isTrue);
    expect(chat.reserve(), isNull);
    expect(
      await f.adapter.session.pendingStore.load(f.adapter.session.scope),
      isNotEmpty,
    );
    expect(f.prompts, 1);
  });

  test('create without explicit empty proof reads real baseline', () async {
    final f = await _Fixture.open();
    addTearDown(f.close);
    f.emptyProof = false;
    f.rows = [
      {'id': 17, 'role': 'user', 'content': 'Existing'},
    ];
    final chat = await f.adapter.chatFor('local', title: 'New');
    final sending = _send(chat);
    await _until(() => f.prompts == 1);
    expect(f.historyReads, 1);
    expect(chat.snapshot.rowFloor, 17);
    f.ackPrompt();
    f.finish('Body');
    await sending;
  });

  test(
    'known durable alias resumes only; unavailable history is unknown',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      f.historyUnavailable = true;
      final chat = await f.adapter.chatFor(
        'alias',
        storedSessionId: 'stored',
        title: 'Old',
      );
      final sending = _send(chat);
      await _until(() => f.prompts == 1);
      expect(f.creates, 0);
      expect(f.resumes, greaterThanOrEqualTo(1));
      expect(chat.snapshot.rowFloor, isNull);
      expect(f.gateway.storedIdFor('runtime'), 'stored');
      f.ackPrompt();
      f.finish('Live body');
      await sending;
    },
  );

  test(
    'fenced physical history cannot erase received output when lagging',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      final chat = await f.adapter.chatFor('local', title: 'New');
      final sending = _send(chat);
      await _until(() => f.prompts == 1);
      f.ackPrompt();
      f.finish('Retain this receipt');
      await sending;
      await _until(() => !chat.snapshot.hasActiveTurn);
      expect(await f.adapter.refreshHistory(chat), isTrue);
      expect(
        chat.snapshot.displayRows.toString(),
        contains('Retain this receipt'),
      );
      final stale = chat.beginHistoryRead('stored');
      await f.adapter.refreshHistory(chat);
      expect(
        chat.observeHistory([
          {'id': 999, 'role': 'assistant', 'content': 'Stale'},
        ], read: stale),
        isFalse,
      );
    },
  );

  test(
    'local-device ticket uses subprotocol, never query credentials',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      await f.gateway.connected();
      expect(f.ticketRequests, 1);
      expect(f.upgradeQuery, isNot(contains('token=')));
      expect(f.upgradeQuery, isNot(contains('ticket=')));
      expect(
        f.upgradeProtocols,
        contains('hermes-gateway-ticket.loopback-ticket'),
      );
    },
  );

  test('mutation during WAL wait fences prompt and closes adapter', () async {
    final pending = _GatedPending();
    final f = await _Fixture.open(pending: pending);
    addTearDown(f.close);
    final chat = await f.adapter.chatFor('local', title: 'New');
    final sending = _send(chat);
    await pending.entered.future;
    final lease = ConnectionMutationBarrier.begin([f.gateway.connection.id]);
    lease.release();
    pending.release.complete();
    await sending;
    expect(f.prompts, 0);
    expect(f.adapter.session.isClosed, isTrue);
    await expectLater(
      f.adapter.chatFor('other', title: 'Other'),
      throwsStateError,
    );
  });

  test(
    'profile scopes isolate stores and gateway disposal closes core',
    () async {
      final a = await _Fixture.open(profile: 'a');
      final sibling = NextGenGateway(
        a.gateway.connection.copyWith(gatewayProfile: 'b'),
      );
      final b = sibling.stockOwner();
      addTearDown(a.close);
      addTearDown(sibling.dispose);
      expect(a.adapter.session.scope, isNot(b.session.scope));
      final chat = await a.adapter.chatFor(
        'same',
        storedSessionId: 'stored',
        title: 'A',
      );
      final other = await b.chatFor(
        'same',
        storedSessionId: 'stored',
        title: 'B',
      );
      expect(chat.reserve(), isNotNull);
      expect(other.reserve(), isNotNull);
      a.gateway.dispose();
      expect(a.adapter.session.isClosed, isTrue);
      expect(b.session.isClosed, isFalse);
    },
  );

  test('ready restores existing WAL before alias admission', () async {
    final pending = _RestoreGate();
    final f = await _Fixture.open(pending: pending, awaitReady: false);
    addTearDown(f.close);
    final scope = f.adapter.session.scope;
    await pending.put(
      NormalGatewayPendingMarker(
        scope: scope,
        localSessionId: 'original',
        storedSessionId: 'stored',
        turnId: 'restored-turn',
        rowFloor: 0,
        phase: 'emitted',
        createdAt: 1,
        updatedAt: 1,
      ),
    );
    final early = f.adapter.session.chatFor(
      'alias',
      storedSessionId: 'stored',
      title: 'Early',
    );
    expect(early.reserve(), isNull);
    var attached = false;
    final opening = f.adapter
        .chatFor('alias', storedSessionId: 'stored', title: 'Alias')
        .then((chat) {
          attached = true;
          return chat;
        });
    await pumpEventQueue();
    expect(attached, isFalse);
    pending.release.complete();
    final chat = await opening;
    expect(chat.snapshot.turnId, 'restored-turn');
    expect(chat.reserve(), isNull);
    expect(f.prompts, 0);
  });

  test(
    'one raw ingress preserves each delta exactly once and rejects old turn replay',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      final chat = await f.adapter.chatFor('local', title: 'New');
      var sending = _send(chat);
      await _until(() => f.prompts == 1);
      f.event('message.delta', {'text': 'single'}, turn: 'wire-1');
      await _until(
        () => chat.snapshot.displayRows.toString().contains('single'),
      );
      expect(chat.snapshot.displayRows.last['content'], 'single');
      f.ackPrompt();
      f.finish('single');
      await sending;
      await _until(() => !chat.snapshot.hasActiveTurn);
      sending = _send(chat);
      await _until(() => f.prompts == 2);
      f.event('message.delta', {'text': 'old replay'}, turn: 'wire-1');
      f.event('message.delta', {'text': 'second'}, turn: 'wire-2');
      await _until(() => chat.snapshot.displayRows.last['content'] == 'second');
      f.ackPrompt();
      f.finish('second');
      await sending;
    },
  );

  test(
    'exact persisted_turn retires received presentation only after full history coverage',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      final chat = await f.adapter.chatFor('local', title: 'New');
      final sending = _send(chat);
      await _until(() => f.prompts == 1);
      f.ackPrompt();
      f.event('message.delta', {'text': 'Scoped'}, turn: 'wire-1');
      f.event('message.complete', {
        'text': 'Scoped',
        'status': 'completed',
        'persisted_turn': {
          'complete': true,
          'row_ids': [31, 32],
          'user_row_id': 31,
          'final_assistant_row_id': 32,
        },
      }, turn: 'wire-1');
      f.event('turn.end', {}, turn: 'wire-1');
      await sending;
      await _until(() => !chat.snapshot.hasActiveTurn);
      f.rows = [
        {
          'id': 32,
          'role': 'assistant',
          'content': 'Scoped',
          'status': 'completed',
        },
      ];
      await f.adapter.refreshHistory(chat);
      expect(chat.snapshot.displayRows.toString(), contains('Scoped'));
      f.rows = [
        {'id': 31, 'role': 'user', 'content': 'A transport test'},
        {
          'id': 32,
          'role': 'assistant',
          'content': 'Scoped',
          'status': 'completed',
        },
      ];
      await f.adapter.refreshHistory(chat);
      expect(chat.snapshot.displayRows, isEmpty);
      expect(chat.snapshot.historyRows, f.rows);
    },
  );

  test(
    'uncertain create is not repeated or promoted to empty history',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      f.malformedCreate = true;
      final chat = await f.adapter.chatFor('local', title: 'New');
      await expectLater(_send(chat), throwsStateError);
      expect(chat.snapshot.rowFloor, isNull);
      await expectLater(_send(chat), throwsStateError);
      expect(f.creates, 1);
      expect(f.prompts, 0);
    },
  );

  test(
    'physical latest reads reject an out-of-order stale HTTP response',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      final chat = await f.adapter.chatFor(
        'local',
        storedSessionId: 'stored',
        title: 'Old',
      );
      f.rows = [
        {'id': 1, 'role': 'user', 'content': 'Stale'},
      ];
      f.historyGate = Completer<void>();
      final stale = f.adapter.refreshHistory(chat);
      await _until(() => f.heldHistory);
      f.rows = [
        {'id': 2, 'role': 'user', 'content': 'Fresh'},
      ];
      expect(await f.adapter.refreshHistory(chat), isTrue);
      f.historyGate!.complete();
      expect(await stale, isFalse);
      expect(chat.snapshot.historyRows.single['id'], 2);
    },
  );

  test(
    'lifecycle pauses recovery; foreground resumes stored identity without replaying prompt',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      final chat = await f.adapter.chatFor('local', title: 'New');
      final sending = _send(chat);
      await _until(() => f.prompts == 1);
      f.adapter.setLifecycle(background: true, backgroundWorkEnabled: false);
      f.gateway.stop();
      await sending;
      await pumpEventQueue();
      expect(chat.snapshot.phase, NormalGatewayTurnPhase.reconciling);
      expect(f.resumes, 0);
      f.resumeRunning = false;
      f.adapter.setLifecycle(background: false);
      await _until(() => f.resumes > 0 && !chat.snapshot.hasActiveTurn);
      expect(f.creates, 1);
      expect(f.prompts, 1);
      expect(f.ticketRequests, 2);
      expect(chat.snapshot.storedSessionId, 'stored');
    },
  );

  test('canonical creation keeps gui and explicit cwd provenance', () async {
    final f = await _Fixture.open();
    addTearDown(f.close);
    f.canonical = true;
    final chat = await f.adapter.chatFor(
      'local',
      title: 'Canonical',
      workingDirectory: '/project',
    );
    final sending = _send(chat);
    await _until(() => f.prompts == 1);
    final create = f.calls.firstWhere(
      (frame) => frame['method'] == 'session.create',
    );
    expect(create['params']['source'], 'gui');
    expect(create['params']['cwd_explicit'], isTrue);
    expect(create['params']['cwd'], '/project');
    f.ackPrompt();
    f.finish('Canonical transport body');
    await sending;
    await _until(() => !chat.snapshot.hasActiveTurn);
    expect(
      chat.snapshot.displayRows.toString(),
      contains('Canonical transport body'),
    );
  });

  test(
    'later failed receipt cannot relabel an earlier received completion',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.close);
      final chat = await f.adapter.chatFor('local', title: 'New');
      var sending = _send(chat);
      await _until(() => f.prompts == 1);
      f.ackPrompt();
      f.finish('First successful scope');
      await sending;
      await _until(() => !chat.snapshot.hasActiveTurn);
      final first = chat.snapshot.receivedOutcomes.single;
      expect(first.outcome, ReceivedLifecycleOutcome.completed);
      sending = _send(chat);
      await _until(() => f.prompts == 2);
      f.ackPrompt();
      f.event('message.delta', {'text': 'Second failed scope'}, turn: 'wire-2');
      f.event('turn.error', {
        'message': 'Explicit fixture failure',
      }, turn: 'wire-2');
      await sending;
      await _until(() => !chat.snapshot.hasActiveTurn);
      expect(chat.snapshot.receivedOutcomes.first.id, first.id);
      expect(
        chat.snapshot.receivedOutcomes.first.outcome,
        ReceivedLifecycleOutcome.completed,
      );
      expect(
        chat.snapshot.receivedOutcomes.last.outcome,
        ReceivedLifecycleOutcome.failed,
      );
      await f.adapter.refreshHistory(chat);
      expect(
        chat.snapshot.receivedOutcomes.first.outcome,
        ReceivedLifecycleOutcome.completed,
      );
      expect(
        chat.snapshot.displayRows.toString(),
        contains('First successful scope'),
      );
    },
  );

  test(
    'REST-only connection is refused without opening a shared SSE owner',
    () {
      final gateway = NextGenGateway(
        SavedConnection(
          id: 'rest',
          label: 'REST',
          host: '127.0.0.1',
          port: 8642,
          apiKey: 'test',
        ),
      );
      addTearDown(gateway.dispose);
      expect(() => gateway.stockOwner(), throwsStateError);
    },
  );
}

Future<void> _send(NormalGatewayChatOwner chat) => chat.submitPrepared(
  reservation: chat.reserve()!,
  text: 'A transport test',
  localContent: 'A transport test',
);

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for real transport');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _RestoreGate extends NormalGatewayPendingStore {
  final release = Completer<void>();
  @override
  Future<List<NormalGatewayPendingMarker>> load(String scope) async {
    await release.future;
    return super.load(scope);
  }
}

class _GatedPending extends NormalGatewayPendingStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> put(NormalGatewayPendingMarker marker) async {
    if (marker.phase == 'write_ahead') {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    }
    await super.put(marker);
  }
}

// Deliberately a protocol fixture, not an offline agent/provider: the test
// verifies only real HTTP/WS transport, ownership and persistence boundaries.
class _Fixture {
  _Fixture(this.server);
  final HttpServer server;
  late NextGenGateway gateway;
  late NgStockOwnerAdapter adapter;
  WebSocket? ws;
  final sockets = <WebSocket>[];
  int creates = 0,
      resumes = 0,
      prompts = 0,
      historyReads = 0,
      ticketRequests = 0;
  bool closed = false;
  bool canonical = false, resumeRunning = true, heldHistory = false;
  Completer<void>? historyGate;
  final calls = <Map<String, dynamic>>[];
  bool emptyProof = true, historyUnavailable = false, malformedCreate = false;
  String? upgradeProtocols;
  String? upgradeQuery;
  Object? promptId;
  List<Map<String, dynamic>> rows = [];
  static Future<_Fixture> open({
    NormalGatewayPendingStore? pending,
    String? profile,
    bool awaitReady = true,
  }) async {
    final f = _Fixture(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    f.server.listen(f.handle);
    final connection = SavedConnection(
      id: 'adapter-${f.server.port}',
      label: 'Loopback',
      host: '127.0.0.1',
      port: f.server.port,
      apiKey: 'fixture-secret',
      desktopGatewayUrl: 'http://127.0.0.1:${f.server.port}',
      singleLogin: true,
      dashboardPortOverride: f.server.port,
      signInMethod: 'local_device',
      deploymentToken: 'fixture-secret',
      gatewayProfile: profile,
    );
    f.gateway = NextGenGateway(connection);
    f.adapter = f.gateway.stockOwner(pendingStore: pending);
    if (awaitReady) await f.adapter.ready;
    return f;
  }

  Future<void> handle(HttpRequest request) async {
    if (request.uri.path.endsWith('/auth/ws-ticket')) {
      ticketRequests++;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'ticket': 'loopback-ticket'}));
      await request.response.close();
    } else if (WebSocketTransformer.isUpgradeRequest(request)) {
      upgradeQuery = request.uri.query;
      upgradeProtocols = request.headers.value('sec-websocket-protocol');
      ws = await WebSocketTransformer.upgrade(request);
      sockets.add(ws!);
      ws!.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': 'gateway.ready',
            'payload': {
              'replay_epoch': 'fixture-epoch',
              if (canonical) 'session_authority': true,
            },
          },
        }),
      );
      ws!.listen((raw) {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        calls.add(frame);
        final method = frame['method'];
        if (method == 'session.create') {
          creates++;
          reply(frame['id'], {
            'session_id': 'runtime',
            if (!malformedCreate) 'stored_session_id': 'stored',
            if (emptyProof) ...{'message_count': 0, 'messages': []},
          });
        } else if (method == 'session.resume') {
          resumes++;
          reply(frame['id'], {
            'session_id': 'runtime',
            'stored_session_id': 'stored',
            'running': resumeRunning,
            'open_requests': [],
          });
        } else if (method == 'prompt.submit') {
          prompts++;
          promptId = frame['id'];
        } else {
          reply(frame['id'], {});
        }
      });
    } else {
      final capturedRows = List<Map<String, dynamic>>.of(rows);
      if (request.uri.path.endsWith('/messages')) {
        historyReads++;
        if (historyGate != null && !heldHistory) {
          heldHistory = true;
          await historyGate!.future;
        }
      }
      request.response.statusCode = historyUnavailable ? 503 : 200;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'messages': capturedRows}));
      await request.response.close();
    }
  }

  void reply(Object? id, Map<String, dynamic> result) {
    if (!closed && ws?.readyState == WebSocket.open) {
      ws!.add(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));
    }
  }

  void event(
    String type,
    Map<String, dynamic> payload, {
    required String turn,
  }) {
    ws!.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': type,
          'session_id': 'runtime',
          'turn_id': turn,
          'payload': payload,
        },
      }),
    );
  }

  void ackPrompt() => reply(promptId, {'accepted': true});
  void finish(String text) {
    for (final entry in [
      ('message.start', <String, dynamic>{}),
      ('message.delta', <String, dynamic>{'text': text}),
      ('message.complete', <String, dynamic>{'text': text}),
      ('turn.end', <String, dynamic>{}),
    ]) {
      ws!.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': entry.$1,
            'session_id': 'runtime',
            'turn_id': 'wire-$prompts',
            'payload': entry.$2,
          },
        }),
      );
    }
  }

  Future<void> close() async {
    closed = true;
    if (!gateway.isDisposed) gateway.dispose();
    await adapter.close();
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
