// Lost-ACK queue safety through actual NextGen controller/view and protocol ingress.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/gateway_turn_contract.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/core/widgets/client_held_queue_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_c_chat.dart';
import 'support/ng_migration_d1_recovery.dart';

const _ids = [
  '123e4567-e89b-42d3-a456-426614174001',
  '123e4567-e89b-42d3-a456-426614174002',
  '123e4567-e89b-42d3-a456-426614174003',
];
final _connection = SavedConnection(
  id: 'held-queue-lost-ack-probe',
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'fixture',
  desktopGatewayUrl: 'http://fixture.invalid:9119',
  dashboardProxied: true,
);

enum _Verdict { accepted, unknown, none }

class _Socket extends Fake implements WsClient {}

class _Gateway extends NextGenGateway {
  _Gateway(this.verdict) : super(_connection) {
    readyFrame = ngD1RecoveryReady();
  }
  _Verdict verdict;
  final sent = <Map<String, dynamic>>[];
  final reconciles = <Map<String, dynamic>>[];
  final reconnects = StreamController<void>.broadcast();
  @override
  Stream<void> get reconnected => reconnects.stream;
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 30),
  }) async => _Socket();
  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (method == 'session.resume') {
      return {'session_id': 'runtime', 'running': false, 'open_requests': []};
    }
    if (method == 'prompt.submit') {
      sent.add(Map.of(params));
      if (sent.length == 2) {
        throw JsonRpcError(
          'prompt.submit',
          'socket closed',
          reason: 'connection_closed',
        );
      }
      return {
        'client_turn_id': params['client_turn_id'],
        'turn_id': 'turn-${sent.length - 1}',
        'status': 'accepted',
        'last_seq': 0,
        'created': true,
      };
    }
    if (method == 'turn.reconcile') {
      reconciles.add(Map.of(params));
      if (verdict == _Verdict.none) {
        throw JsonRpcError(
          method,
          'socket closed',
          reason: 'connection_closed',
        );
      }
      if (verdict == _Verdict.unknown) {
        throw JsonRpcError(method, 'turn_unknown', reason: 'turn_unknown');
      }
      expect(params['client_turn_id'], _ids[1]);
      return {
        'automatic_resubmit': false,
        'mode': 'snapshot',
        'earliest_seq': 1,
        'last_seq': 4,
        'next_after_seq': 4,
        'has_more': false,
        'snapshot': {
          'turn_id': 'turn-1',
          'client_turn_id': _ids[1],
          'status': 'completed',
          'last_seq': 4,
          'assistant': {
            'message_id': 'msg-1',
            'text': 'reply 1',
            'complete': true,
          },
          'attachment_manifest_digest':
              'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          'final_message_ref': 8,
        },
      };
    }
    return {};
  }

  void terminal() => debugEmit(
    StreamEvent(
      type: 'message.complete',
      sessionId: 'runtime',
      data: {'text': 'reply 0', 'client_turn_id': _ids[0], 'turn_id': 'turn-0'},
    ),
  );
  @override
  void dispose() {
    unawaited(reconnects.close());
    super.dispose();
  }
}

Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump();
  }
}

Future<NgMigrationCChat> _mount(WidgetTester tester, _Gateway gateway) async {
  expect(
    GatewayTurnRecoveryCapability.fromGatewayReadyFrame(
      gateway.readyFrame!,
    ).supported,
    isTrue,
    reason:
        'the companion advertisement is the real validated recovery contract',
  );
  final fixture = NgMigrationCChat.withGateway(
    gateway,
    sessionId: 'stored-chat',
  );
  fixture.chat.runtimeId = 'runtime';
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });
  await fixture.pump(tester);
  await _pump(tester);
  return fixture;
}

Future<NgMigrationCChat> _drop(WidgetTester tester, _Gateway gateway) async {
  final fixture = await _mount(tester, gateway);
  expect(
    await fixture.chat.send('Original task', submissionId: _ids[0]),
    isTrue,
  );
  fixture.chat.enqueue('later');
  await _pump(tester);
  expect(fixture.chat.queued.map((q) => q.text), ['later']);
  gateway.terminal();
  await _pump(tester);
  expect(gateway.sent.map((p) => p['text']), ['Original task', 'later']);
  gateway.reconnects.add(null);
  await _pump(tester);
  expect(
    gateway.reconciles,
    hasLength(1),
    reason:
        'a dropped acknowledgement requires exact-ID recovery, never a guessed resend',
  );
  return fixture;
}

Finder get _bar => find.byKey(const ValueKey('client-held-queue'));
Finder _in(String text) => find.descendant(of: _bar, matching: find.text(text));
Future<void> _emptyEnter(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('ng-composer-field')));
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _pump(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'recovery finds the lost-ACK turn: row is dropped and never resent',
    (tester) async {
      final gateway = _Gateway(_Verdict.accepted);
      await _drop(tester, gateway);
      expect(_bar, findsNothing);
      expect(find.textContaining('not sent'), findsNothing);
      expect(find.textContaining('reply 1'), findsOneWidget);
      await _emptyEnter(tester);
      expect(gateway.sent.map((p) => p['text']), ['Original task', 'later']);
      expect(
        await ComposerDraftStore.readHeldPromptEntries(
          connectionId: _connection.id,
          sessionId: 'stored-chat',
        ),
        isEmpty,
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'turn_unknown keeps the held row parked until explicit Resume',
    (tester) async {
      final gateway = _Gateway(_Verdict.unknown);
      await _drop(tester, gateway);
      expect(_in('later'), findsOneWidget);
      expect(tester.widget<ClientHeldQueueBar>(_bar).parked, isTrue);
      expect(find.textContaining('not sent'), findsOneWidget);
      expect(
        find.byTooltip('Checking whether this prompt was received'),
        findsNothing,
      );
      await tester.tap(find.text('Resume'));
      await _pump(tester);
      expect(gateway.sent.map((p) => p['text']), [
        'Original task',
        'later',
        'later',
      ]);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'no verdict: Resume, empty Enter and cancelled explicit resend never duplicate; later recovery settles it',
    (tester) async {
      final gateway = _Gateway(_Verdict.none);
      await _drop(tester, gateway);
      expect(_in('later'), findsOneWidget);
      expect(tester.widget<ClientHeldQueueBar>(_bar).parked, isTrue);
      expect(
        find.byTooltip('Checking whether this prompt was received'),
        findsOneWidget,
      );
      expect(find.textContaining('not sent'), findsNothing);
      final saved = await ComposerDraftStore.readHeldPromptEntries(
        connectionId: _connection.id,
        sessionId: 'stored-chat',
      );
      expect(saved.single.text, 'later');
      expect(saved.single.uncertainTurnId, _ids[1]);
      await tester.tap(find.text('Resume'));
      await _pump(tester);
      await _emptyEnter(tester);
      expect(gateway.sent, hasLength(2));
      await tester.tap(
        find.byTooltip('Checking whether this prompt was received'),
      );
      await _pump(tester);
      expect(find.textContaining('could run it twice'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _pump(tester);
      expect(gateway.sent, hasLength(2));
      gateway.verdict = _Verdict.accepted;
      gateway.reconnects.add(null);
      await _pump(tester);
      expect(_bar, findsNothing);
      await _emptyEnter(tester);
      expect(gateway.sent, hasLength(2));
      expect(
        await ComposerDraftStore.readHeldPromptEntries(
          connectionId: _connection.id,
          sessionId: 'stored-chat',
        ),
        isEmpty,
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'confirmed unresolved row resend is the only override and dispatches once after settlement',
    (tester) async {
      final gateway = _Gateway(_Verdict.none);
      await _drop(tester, gateway);
      await tester.tap(
        find.byTooltip('Checking whether this prompt was received'),
      );
      await _pump(tester);
      await tester.tap(find.byKey(const Key('client-held-resend-uncertain')));
      await _pump(tester);
      expect(
        find.byTooltip('Checking whether this prompt was received'),
        findsNothing,
      );
      expect(_in('later'), findsOneWidget);
      gateway.verdict = _Verdict.accepted;
      gateway.reconnects.add(null);
      await _pump(tester);
      expect(gateway.sent.map((p) => p['text']), [
        'Original task',
        'later',
        'later',
      ]);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'reopen recovers the uncertain row, retains the next parked row and sends neither',
    (tester) async {
      await ComposerDraftStore.saveHeldPrompts(
        connectionId: _connection.id,
        sessionId: 'stored-chat',
        texts: ['later', 'next'],
        uncertainTurnIds: [_ids[1], null],
      );
      final gateway = _Gateway(_Verdict.accepted);
      final fixture = await _mount(tester, gateway);
      await fixture.chat.open();
      await _pump(tester);
      expect(gateway.reconciles.length, greaterThanOrEqualTo(1));
      expect(_in('later'), findsNothing);
      expect(_in('next'), findsOneWidget);
      expect(gateway.sent, isEmpty);
      final stored = await ComposerDraftStore.readHeldPromptEntries(
        connectionId: _connection.id,
        sessionId: 'stored-chat',
      );
      expect(stored.map((e) => e.text), ['next']);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'reopened unresolved row stays blocked through Resume and empty Enter',
    (tester) async {
      await ComposerDraftStore.saveHeldPrompts(
        connectionId: _connection.id,
        sessionId: 'stored-chat',
        texts: ['later'],
        uncertainTurnIds: [_ids[1]],
      );
      final gateway = _Gateway(_Verdict.none);
      final fixture = await _mount(tester, gateway);
      await fixture.chat.open();
      await _pump(tester);
      expect(_in('later'), findsOneWidget);
      expect(
        find.byTooltip('Checking whether this prompt was received'),
        findsOneWidget,
      );
      await tester.tap(find.text('Resume'));
      await _pump(tester);
      await _emptyEnter(tester);
      expect(gateway.sent, isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
