import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/gateway_turn_coordinator.dart';
import 'package:hermes_android/core/services/gateway_turn_journal.dart';
import 'package:hermes_android/core/services/gateway_turn_recovery.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_c_chat.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/ng_migration_d5_root.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

const _mobileId = '11111111-1111-4111-8111-111111111111';
const _clientId = '33333333-3333-4333-8333-333333333333';
const _digest =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  for (final stopBeforeAck in [false, true]) {
    // Keep the coordinator's unique durable journal/reconcile contract. It is
    // shared core, not a deleted UI implementation. The separate actual-UI
    // probes below prevent these service passes being claimed as shell parity.
    test(
      '${stopBeforeAck ? "M3" : "H1"} v2 coordinator preserves one submit, '
      'deferred Stop, running reconcile and durable terminal journal',
      () async {
        final wire = await _WireGateway.start();
        final journal = GatewayTurnJournal(store: _MemoryJournal());
        var uuid = 0;
        final coordinator = GatewayTurnCoordinator(
          connectionId: 'audit207-wire',
          endpointDigest: _digest,
          localSessionId: 'local-wire',
          journal: journal,
          clock: DateTime.now,
          freshSocketFactory: () async => WsClient(wire.baseUrl),
          uuidFactory: () => uuid++ == 0 ? _mobileId : _clientId,
        );
        addTearDown(() async {
          if (!wire.submitAck.isCompleted) wire.submitAck.complete();
          await coordinator.close();
          await wire.close();
        });
        final terminal = Completer<GatewayTurnRecoveryState>();
        await coordinator.recoverPending(
          onState: (state) {
            if (state.isTerminal && !terminal.isCompleted) {
              terminal.complete(state);
            }
          },
        );
        final submit = coordinator.submit(
          text: 'One wire prompt',
          onState: (state) {
            if (state.isTerminal && !terminal.isCompleted) {
              terminal.complete(state);
            }
          },
        );
        await wire.submitSeen.future.timeout(const Duration(seconds: 5));
        if (!stopBeforeAck) {
          wire.submitAck.complete();
          await submit;
        }
        final stop = coordinator.interrupt(_clientId);
        if (stopBeforeAck) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(
            wire.requests.where((r) => r['method'] == 'turn.interrupt'),
            isEmpty,
          );
          expect(
            (await journal.loadSnapshot()).entries.single.isTerminal,
            isFalse,
          );
          wire.submitAck.complete();
        }
        final stopState = await stop.timeout(const Duration(seconds: 5));
        await submit;
        expect(stopState.isTerminal, isFalse);
        expect(stopState.isFailClosed, isFalse);
        expect(stopState.status?.wireValue, 'running');
        expect(
          (await journal.loadSnapshot()).entries.single.isTerminal,
          isFalse,
        );
        wire.emit('message.delta', 2, {'text': ' during wind-down'});
        await coordinator.waitForIdle();
        wire.emit('message.complete', 3, {
          'text': 'Authoritative stopped text',
          'status': 'interrupted',
        });
        expect(
          (await terminal.future.timeout(
            const Duration(seconds: 5),
          )).isTerminal,
          isTrue,
        );
        await coordinator.waitForIdle();
        expect(
          (await journal.loadSnapshot()).entries.single.status?.wireValue,
          'interrupted',
        );
        expect(
          wire.requests.where((r) => r['method'] == 'prompt.submit'),
          hasLength(1),
        );
        expect(
          wire.requests.where((r) => r['method'] == 'prompt.interrupt'),
          isEmpty,
        );
        expect(
          wire.requests.singleWhere(
            (r) => r['method'] == 'turn.interrupt',
          )['params'],
          {'session_id': 'runtime-wire', 'turn_id': 'turn-wire'},
        );
      },
    );

    testWidgets('${stopBeforeAck ? "M3" : "H1"} actual NextGen negotiates '
        'advertised v2 recovery and routes Stop through the owning turn', (
      tester,
    ) async {
      mockChatImageRecovery();
      mockNgD5PrivatePaths(tester);
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      final wire = (await tester.runAsync(_WireGateway.start))!;
      final connection = SavedConnection(
        id: 'audit207-ng',
        label: 'Wire',
        host: '127.0.0.1',
        port: wire.server.port,
        dashboardPortOverride: wire.server.port,
        apiKey: 'fixture-key',
        deploymentToken: 'fixture-deployment-token',
        signInMethod: 'none',
        dashboardProxied: true,
        desktopGatewayUrl: wire.baseUrl,
      );
      // This wire tests recovery negotiation, not single-login enrollment.
      // A deployment-token account is a supported real WS bootstrap; an
      // un-enrolled singleLogin fixture has no persisted authenticated session.
      final gateway = NextGenGateway(connection);
      final fixture = NgMigrationCChat.withGateway(gateway);
      addTearDown(() async {
        if (!wire.submitAck.isCompleted) wire.submitAck.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
        await tester.runAsync(wire.close);
        await pumpNgD5(tester);
      });
      final phases = <String>[];
      gateway.addListener(
        () => phases.add('${gateway.state.phase}:${gateway.state.reason}'),
      );
      Object? connectError;
      await tester.runAsync(() async {
        try {
          gateway.start();
          await gateway.connected();
        } catch (error) {
          connectError = error;
        }
      });
      expect(
        connectError,
        isNull,
        reason:
            'the real recovery wire must connect; reads=${wire.reads}, sockets=${wire.sockets.length}, phases=$phases',
      );
      await fixture.pump(tester);
      await tester.enterText(
        find.byKey(const Key('ng-composer-field')),
        'One wire prompt',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      for (
        var i = 0;
        i < 100 &&
            !wire.requests.any(
              (r) =>
                  r['method'] == 'session.open' ||
                  r['method'] == 'session.create',
            );
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(
        wire.requests.any(
          (r) =>
              r['method'] == 'session.open' || r['method'] == 'session.create',
        ),
        isTrue,
        reason:
            'an actual session request must cross the real WS before the negotiation assertion',
      );
      await pumpNgD5(tester);
      expect(
        wire.requests.where((r) => r['method'] == 'session.open'),
        hasLength(1),
        reason:
            'the ready frame advertises recovery v2; do not use an unsupported creation route',
      );
      expect(
        wire.requests.where((r) => r['method'] == 'prompt.submit'),
        hasLength(1),
      );
      if (!stopBeforeAck) {
        wire.submitAck.complete();
        await pumpNgD5(tester);
      }
      await tester.tap(find.byTooltip('Stop'));
      await pumpNgD5(tester);
      if (stopBeforeAck) {
        expect(
          wire.requests.where((r) => r['method'] == 'turn.interrupt'),
          isEmpty,
        );
        expect(fixture.chat.running, isTrue);
        wire.submitAck.complete();
        await pumpNgD5(tester);
      }
      expect(
        wire.requests.where((r) => r['method'] == 'prompt.interrupt'),
        isEmpty,
      );
      expect(
        wire.requests.singleWhere(
          (r) => r['method'] == 'turn.interrupt',
        )['params'],
        {'session_id': 'runtime-wire', 'turn_id': 'turn-wire'},
      );
      expect(
        fixture.chat.running,
        isTrue,
        reason: 'running reconcile is not a terminal',
      );
      wire.emit('message.delta', 2, {'text': ' during wind-down'});
      await pumpNgD5(tester);
      expect(fixture.chat.running, isTrue);
      wire.emit('message.complete', 3, {
        'text': 'Authoritative stopped text',
        'status': 'interrupted',
      });
      await pumpNgD5(tester);
      expect(fixture.chat.running, isFalse);
      expect(find.byTooltip('Send').hitTestable(), findsOneWidget);
      expect(
        wire.requests.where((r) => r['method'] == 'prompt.submit'),
        hasLength(1),
      );
    });
  }
}

class _MemoryJournal implements GatewayTurnJournalStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String text) async => value = text;
  @override
  Future<void> delete() async => value = null;
  @override
  Future<String?> readLegacy() async => null;
  @override
  Future<void> deleteLegacy() async {}
}

class _WireGateway {
  _WireGateway(this.server);
  final HttpServer server;
  final requests = <Map<String, dynamic>>[];
  final reads = <String>[];
  final submitAck = Completer<void>();
  final submitSeen = Completer<void>();
  final interruptSeen = Completer<void>();
  final sockets = <WebSocket>[];
  late StreamSubscription<HttpRequest> subscription;
  String get baseUrl => 'http://127.0.0.1:${server.port}';

  static Future<_WireGateway> start() async {
    final fixture = _WireGateway(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fixture.subscription = fixture.server.listen((request) async {
      fixture.reads.add(
        '${request.method} ${request.uri} upgrade=${WebSocketTransformer.isUpgradeRequest(request)}',
      );
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        await request.drain<void>();
        if (request.uri.path == '/') {
          request.response.headers.contentType = ContentType.html;
          request.response.write(
            'window.__HERMES_SESSION_TOKEN__="fixture-session";',
          );
        } else {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'ticket': 'fixture-ticket',
              'sessions': <Object>[],
              'messages': <Object>[],
            }),
          );
        }
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      fixture.sockets.add(socket);
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': 'gateway.ready',
            'payload': {
              'protocol': {'name': 'hermes-jsonrpc', 'major': 2},
              'capabilities': {'turn_recovery': _capability},
            },
          },
        }),
      );
      socket.listen((raw) async {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        if (frame['method'] == 'client.capabilities') return;
        fixture.requests.add(frame);
        final params = frame['params'] as Map<String, dynamic>;
        final Map<String, dynamic> result;
        switch (frame['method']) {
          case 'session.open':
            result = {
              'runtime_session_id': 'runtime-wire',
              'stored_session_id': 'stored-wire',
              'mobile_session_id': params['mobile_session_id'],
              'binding_version': 1,
              'turn_recovery': true,
              'automatic_resubmit': false,
              'capabilities': {'turn_recovery': _capability},
            };
          case 'prompt.submit':
            fixture.submitSeen.complete();
            await fixture.submitAck.future;
            result = {
              'accepted': true,
              'automatic_resubmit': false,
              'client_turn_id': params['client_turn_id'],
              'turn_id': 'turn-wire',
              'status': 'accepted',
              'last_seq': 0,
              'created': true,
            };
          case 'turn.interrupt':
            fixture.interruptSeen.complete();
            result = {
              'automatic_resubmit': false,
              'client_turn_id': _clientId,
              'turn_id': 'turn-wire',
              'status': 'running',
              'last_seq': 0,
            };
          case 'turn.reconcile':
            result = {
              'automatic_resubmit': false,
              'mode': 'events',
              'turn_id': 'turn-wire',
              'status': 'running',
              'earliest_seq': 1,
              'last_seq': 1,
              'next_after_seq': 1,
              'has_more': false,
              'events': [
                {
                  'turn_id': 'turn-wire',
                  'seq': 1,
                  'message_id': 'message-wire',
                  'type': 'message.delta',
                  'payload': {'text': 'Still winding down'},
                },
              ],
            };
          default:
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': frame['id'],
                'error': {
                  'code': -32601,
                  'message': 'Unknown method: ${frame['method']}',
                },
              }),
            );
            return;
        }
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      });
    });
    return fixture;
  }

  void emit(String type, int seq, Map<String, dynamic> payload) {
    sockets.single.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': type,
          'session_id': 'runtime-wire',
          'turn_id': 'turn-wire',
          'seq': seq,
          'message_id': 'message-wire',
          'payload': payload,
        },
      }),
    );
  }

  Future<void> close() async {
    for (final socket in sockets) {
      await socket.close();
    }
    await subscription.cancel();
    await server.close(force: true);
  }
}

const _capability = {
  'version': 2,
  'shadow_only': false,
  'methods': ['session.open', 'turn.reconcile', 'turn.interrupt'],
  'prompt_submit_version': 2,
  'applies_to': [
    'session.open',
    'prompt.submit@2',
    'turn.reconcile',
    'turn.interrupt',
  ],
  'automatic_resubmit': false,
  'execution_route': 'single_process_in_process',
  'event_retention_seconds': 86400,
  'turn_retention_seconds': 604800,
  'max_event_bytes': 65536,
  'max_turn_bytes': 4194304,
  'terminal_event_reserve_bytes': 1024,
  'max_prompt_bytes': 65536,
  'mobile_session_id_format': 'canonical_lowercase_uuid',
  'client_turn_id_format': 'canonical_lowercase_uuid',
  'reconcile_max_events': 256,
  'reconcile_max_page_bytes': 524288,
};
