import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/normal_gateway_application_session.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'remote busy vetoes aliases without local emission, WAL or terminal ownership',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.session.close);
      final alias = f.session.chatFor(
        'alias',
        storedSessionId: 'stored',
        title: 'Alias',
      );
      expect(f.chat.observeBinding(f.read(), _running()), isTrue);
      expect(alias.snapshot.hasActiveTurn, isTrue);
      expect(alias.snapshot.observedRemoteWork, isTrue);
      expect(alias.snapshot.wireEmitted, isFalse);
      expect(alias.snapshot.turnId, isNull);
      expect(alias.snapshot.terminal, isNull);
      expect(alias.reserve(), isNull);
      expect(await f.session.pendingStore.load('binding-test'), isEmpty);
    },
  );

  test(
    'older idle or wrong-identity observation cannot clear newer busy',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.session.close);
      final old = f.read();
      final fresh = f.read();
      expect(f.chat.observeBinding(fresh, _running()), isTrue);
      expect(f.chat.observeBinding(old, _idle()), isFalse);
      expect(
        f.chat.observeBinding(f.read(), _running(stored: 'other')),
        isFalse,
      );
      expect(f.chat.snapshot.hasActiveTurn, isTrue);
    },
  );

  test(
    'admission generation fences in-flight resume even after preparation cancellation',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.session.close);
      final read = f.read();
      final reservation = f.chat.reserve()!;
      expect(f.chat.observeBinding(read, _idle()), isFalse);
      expect(f.chat.snapshot.phase, NormalGatewayTurnPhase.preparing);
      f.chat.cancelPreparation(reservation);
      expect(f.chat.observeBinding(read, _running()), isFalse);
      expect(f.chat.snapshot.hasActiveTurn, isFalse);
    },
  );

  test(
    'owner, account close and captured socket epoch are observation fences',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.session.close);
      final other = f.session.chatFor(
        'other',
        storedSessionId: 'other',
        title: 'Other',
      );
      final token = f.read();
      expect(other.observeBinding(token, _running()), isFalse);
      f.socketCurrent = false;
      expect(f.chat.observeBinding(token, _running()), isFalse);
      f.socketCurrent = true;
      final closing = f.read();
      await f.session.close();
      expect(f.chat.observeBinding(closing, _running()), isFalse);
    },
  );

  test(
    'observed controls preserve exact server generation; ACK never settles',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.session.close);
      f.chat.observeBinding(f.read(), _running());
      expect(await f.chat.steer('guidance'), isTrue);
      expect(await f.chat.interrupt(), isTrue);
      expect(f.controls, [
        'steer:runtime:7:guidance',
        'interrupt:runtime:7:null',
      ]);
      expect(f.chat.snapshot.hasActiveTurn, isTrue);
      expect(f.chat.snapshot.wireEmitted, isFalse);
      f.socketCurrent = false;
      expect(await f.chat.interrupt(), isFalse);
      expect(f.controls, hasLength(2));
    },
  );

  test(
    'remote stream uses same reducer but rejects foreign runtime/generation and keeps unknown unknown',
    () async {
      final f = await _Fixture.open();
      addTearDown(f.session.close);
      f.chat.observeBinding(f.read(), _running());
      f.event('message.start');
      f.event('message.delta', text: 'Received remotely');
      f.event('message.delta', text: 'foreign', generation: 6);
      f.event('message.delta', text: 'foreign', runtime: 'other');
      expect(
        f.chat.snapshot.displayRows.toString(),
        contains('Received remotely'),
      );
      expect(
        f.chat.snapshot.displayRows.toString(),
        isNot(contains('foreign')),
      );
      f.event('message.complete', text: 'Received remotely');
      expect(f.chat.snapshot.hasActiveTurn, isTrue);
      expect(f.chat.observeBinding(f.read(), _idle()), isTrue);
      expect(f.chat.snapshot.hasActiveTurn, isFalse);
      expect(f.chat.snapshot.terminal, isNull);
      expect(f.chat.snapshot.receivedOutcomes.single.outcome.name, 'unknown');
      expect(await f.session.pendingStore.load('binding-test'), isEmpty);
    },
  );

  test('late observed-control ACK cannot confirm a replaced binding', () async {
    final f = await _Fixture.open();
    addTearDown(f.session.close);
    final ack = Completer<bool>();
    f.controlAck = ack;
    f.chat.observeBinding(f.read(), _running());
    final steering = f.chat.steer('old');
    f.chat.observeBinding(f.read(), _idle());
    final reservation = f.chat.reserve();
    expect(
      reservation,
      isNull,
      reason: 'the old control flight still fences admission',
    );
    ack.complete(true);
    expect(await steering, isFalse);
    expect(f.chat.reserve(), isNotNull);
  });
}

ResumedGatewaySession _running({String stored = 'stored'}) =>
    ResumedGatewaySession(
      runtimeSessionId: 'runtime',
      running: true,
      executionGeneration: 7,
      snapshot: {'stored_session_id': stored, 'turn_id': 'server-turn'},
    );
ResumedGatewaySession _idle() => const ResumedGatewaySession(
  runtimeSessionId: 'runtime',
  running: false,
  executionGeneration: 7,
);

class _Fixture {
  late NormalGatewayApplicationSession session;
  late NormalGatewayChatOwner chat;
  bool socketCurrent = true;
  Completer<bool>? controlAck;
  final controls = <String>[];
  static Future<_Fixture> open() async {
    final f = _Fixture();
    f.session = NormalGatewayApplicationSession(
      connection: SavedConnection(
        id: 'binding',
        label: 'Fixture',
        host: 'localhost',
        port: 1,
        apiKey: '',
      ),
      scope: 'binding-test',
      submit:
          ({
            required sessionId,
            required text,
            required onEvent,
            required onSent,
          }) async => throw StateError('not a submission test'),
      resume: ({required localSessionId, required storedSessionId}) async =>
          _idle(),
      history: (_) async => [],
      observedSteer:
          ({
            required runtimeSessionId,
            required executionGeneration,
            text,
          }) async {
            f.controls.add(
              'steer:$runtimeSessionId:$executionGeneration:$text',
            );
            return f.controlAck == null ? true : await f.controlAck!.future;
          },
      observedInterrupt:
          ({
            required runtimeSessionId,
            required executionGeneration,
            text,
          }) async {
            f.controls.add(
              'interrupt:$runtimeSessionId:$executionGeneration:$text',
            );
            return true;
          },
    );
    await f.session.ready;
    f.chat = f.session.chatFor(
      'local',
      storedSessionId: 'stored',
      title: 'Remote',
    );
    return f;
  }

  NormalGatewayBindingObservation read() => chat.beginBindingObservation(
    storedSessionId: 'stored',
    transportCurrent: () => socketCurrent,
  );
  void event(
    String type, {
    String text = '',
    int generation = 7,
    String runtime = 'runtime',
  }) => session.receiveEvent(
    'local',
    StreamEvent(
      type: type,
      sessionId: runtime,
      data: {'text': text},
      envelope: {'turn_id': 'server-turn', 'execution_generation': generation},
    ),
  );
}
