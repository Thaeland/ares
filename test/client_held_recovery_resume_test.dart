import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/client_held_queue_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d2_wire_transport.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockChatImageRecovery();
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
  });

  Future<(_RecoveryServer, WireChat)> runAndQueue(WidgetTester tester) async {
    final wire = (await tester.runAsync(_RecoveryServer.start))!;
    final h = WireChat(tester, wire);
    addTearDown(() async {
      wire.releaseInterrupt();
      await h.close();
      await tester.runAsync(wire.close);
    });
    await h.mount();
    await h.send('Original task', 1);
    // Actual NextGen controller admission; the queue bar owns Resume/row Send.
    h.chat.enqueue('later');
    await wirePump(tester);
    expect(h.chat.queued.map((q) => q.text), ['later']);
    expect(_queue(tester).count, 1);
    expect(_queue(tester).parked, isFalse);
    expect(wire.prompts.map((p) => p['text']), ['Original task']);
    return (wire, h);
  }

  testWidgets('a completed recovery-v2 turn drains the held prompt once', (
    tester,
  ) async {
    final (wire, h) = await runAndQueue(tester);
    wire.terminal(0, 'completed');
    await widgetUntil(tester, () => wire.prompts.length == 2);
    await wirePump(tester);
    expect(wire.prompts.map((p) => p['text']), ['Original task', 'later']);
    expect(h.chat.queued, isEmpty);
    wire.expectRecoveryAdmissions();
  });

  testWidgets('Resume during an in-flight Stop drains the held prompt', (
    tester,
  ) async {
    final (wire, h) = await runAndQueue(tester);
    wire.holdInterrupt = true;
    // The public controller Stop is the action invoked by NextGen's composer.
    unawaited(h.chat.stop());
    await widgetUntil(tester, () => wire.interrupts.isNotEmpty);
    await wirePump(tester);
    expect(_queue(tester).parked, isTrue);
    await tester.tap(find.text('Resume').hitTestable());
    await wirePump(tester);
    expect(_queue(tester).parked, isFalse);
    expect(
      wire.prompts,
      hasLength(1),
      reason: 'Resume cannot dispatch before terminal Stop',
    );
    wire.releaseInterrupt();
    wire.terminal(0, 'interrupted');
    await widgetUntil(tester, () => wire.prompts.length == 2);
    await wirePump(tester);
    expect(wire.prompts.map((p) => p['text']), ['Original task', 'later']);
    expect(h.chat.queued, isEmpty);
    wire.expectRecoveryInterrupt();
    wire.expectRecoveryAdmissions();
  });

  testWidgets('a row send during an in-flight Stop unparks and drains', (
    tester,
  ) async {
    final (wire, h) = await runAndQueue(tester);
    wire.holdInterrupt = true;
    unawaited(h.chat.stop());
    await widgetUntil(tester, () => wire.interrupts.isNotEmpty);
    await wirePump(tester);
    expect(_queue(tester).parked, isTrue);
    await tester.tap(find.byTooltip('Send queued prompt'));
    await wirePump(tester);
    expect(_queue(tester).parked, isFalse);
    expect(wire.prompts, hasLength(1));
    wire.releaseInterrupt();
    wire.terminal(0, 'interrupted');
    await widgetUntil(tester, () => wire.prompts.length == 2);
    await wirePump(tester);
    expect(wire.prompts.map((p) => p['text']), ['Original task', 'later']);
    expect(h.chat.queued, isEmpty);
    wire.expectRecoveryInterrupt();
    wire.expectRecoveryAdmissions();
  });

  testWidgets('a refused recovery-v2 drain keeps the held prompt parked', (
    tester,
  ) async {
    final (wire, h) = await runAndQueue(tester);
    wire.refuseDrain = true;
    final queuedKey = h.chat.queued.single.key;
    wire.terminal(0, 'completed');
    await widgetUntil(tester, () => wire.prompts.length == 2);
    await wirePump(tester);
    expect(wire.prompts.map((p) => p['text']), ['Original task', 'later']);
    expect(h.chat.queued.map((q) => q.text), ['later']);
    expect(h.chat.queued.single.key, queuedKey);
    expect(_queue(tester).parked, isTrue);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('client-held-queue')),
        matching: find.text('later'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('refused'), findsWidgets);
    await tester.pump(const Duration(minutes: 2));
    await wirePump(tester);
    expect(
      wire.prompts,
      hasLength(2),
      reason: 'a refused admission is never automatically retried',
    );
    wire.expectRecoveryAdmissions();
  });

  testWidgets(
    'NextGen negotiates recovery-v2 and consumes a terminal recovery snapshot without replaying the prompt',
    (tester) async {
      final (wire, h) = await runAndQueue(tester);
      wire.snapshotStatus = 'completed';
      // A physical reconnect/resync must recover accepted state through v2.
      // This is independent of the queue tests' live terminal receipts.
      h.chat.resync();
      await wirePump(tester);
      await widgetUntil(
        tester,
        () =>
            wire.frames
                .where(
                  (f) =>
                      f['method'] == 'session.resume' ||
                      f['method'] == 'turn.reconcile',
                )
                .length >
            1,
      );
      await wirePump(tester);
      expect(
        wire.frames.where((f) => f['method'] == 'turn.reconcile'),
        isNotEmpty,
        reason:
            'an advertised recovery-v2 owner must reconcile accepted turn identity',
      );
      await widgetUntil(tester, () => wire.prompts.length == 2);
      expect(wireTexts(h.chat), contains('reply 0'));
      expect(wire.prompts.map((p) => p['text']), ['Original task', 'later']);
      wire.expectRecoveryAdmissions();
    },
  );
}

ClientHeldQueueBar _queue(WidgetTester tester) =>
    tester.widget<ClientHeldQueueBar>(find.byType(ClientHeldQueueBar));

class _RecoveryServer extends BindingServer {
  _RecoveryServer(super.server) {
    creates = 1;
    readyPayload = {
      'protocol': {'name': 'hermes-jsonrpc', 'major': 2},
      'capabilities': {'turn_recovery': _capability},
    };
    rpc = _rpc;
  }
  bool refuseDrain = false;
  bool holdInterrupt = false;
  final interruptGate = Completer<void>();
  final interrupts = <Map<String, dynamic>>[];
  String snapshotStatus = 'running';
  static Future<_RecoveryServer> start() async {
    final s = _RecoveryServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    s.server.listen(s.handle);
    return s;
  }

  void releaseInterrupt() {
    if (!interruptGate.isCompleted) interruptGate.complete();
  }

  Future<Map<String, dynamic>?> _rpc(Map<String, dynamic> frame) async {
    final p = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
    switch (frame['method']) {
      case 'session.open':
        return {
          'result': {
            'runtime_session_id': 'runtime',
            'stored_session_id': 'stored',
            'mobile_session_id': p['mobile_session_id'],
            'binding_version': 1,
            'turn_recovery': true,
            'automatic_resubmit': false,
            'capabilities': {'turn_recovery': _capability},
          },
        };
      case 'prompt.submit':
        prompts.add(p);
        if (prompts.length > 1 && refuseDrain) {
          return {
            'error': {'code': 4002, 'message': 'refused'},
          };
        }
        running = true;
        final n = prompts.length - 1;
        return {
          'result': {
            'accepted': true,
            'automatic_resubmit': false,
            'client_turn_id': p['client_turn_id'],
            'turn_id': 'turn-$n',
            'status': 'accepted',
            'last_seq': 0,
            'created': true,
          },
        };
      case 'turn.interrupt':
      case 'session.interrupt':
        // Record both so the enabled ownership assertion reports the exact
        // wrong method instead of hanging on an unavailable test callback.
        interrupts.add(frame);
        if (holdInterrupt) await interruptGate.future;
        return {
          'result': {
            'automatic_resubmit': false,
            'client_turn_id': prompts.first['client_turn_id'],
            'turn_id': 'turn-0',
            'status': 'running',
            'last_seq': 0,
          },
        };
      case 'turn.reconcile':
        return {'result': _snapshot()};
    }
    return null;
  }

  Map<String, dynamic> _snapshot() => {
    'automatic_resubmit': false,
    'mode': 'snapshot',
    'earliest_seq': 1,
    'last_seq': 4,
    'next_after_seq': 4,
    'has_more': false,
    'snapshot': {
      'turn_id': 'turn-0',
      'client_turn_id': prompts.first['client_turn_id'],
      'status': snapshotStatus,
      'last_seq': 4,
      'assistant': {
        'message_id': 'msg-0',
        'text': 'reply 0',
        'complete': snapshotStatus != 'running',
      },
      'attachment_manifest_digest':
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      'final_message_ref': 7,
    },
  };
  void terminal(int n, String status) {
    running = false;
    snapshotStatus = status;
    event('message.complete', {
      'text': 'reply $n',
      'status': status,
      'client_turn_id': prompts[n]['client_turn_id'],
      'message_id': 'msg-$n',
    }, turnId: 'turn-$n');
  }

  void expectRecoveryAdmissions() {
    expect(frames.where((f) => f['method'] == 'session.open'), isNotEmpty);
    final ids = prompts.map((p) => p['client_turn_id']).toList();
    for (final id in ids) {
      expect(
        id,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
          ),
        ),
      );
    }
    expect(ids.toSet(), hasLength(ids.length));
    expect(prompts.every((p) => p['session_id'] == 'runtime'), isTrue);
  }

  void expectRecoveryInterrupt() {
    expect(
      interrupts,
      hasLength(1),
      reason: 'an in-flight Stop must not be duplicated by Resume/row Send',
    );
    expect(interrupts.single['method'], 'turn.interrupt');
    expect((interrupts.single['params'] as Map)['turn_id'], 'turn-0');
    expect(
      (interrupts.single['params'] as Map)['client_turn_id'],
      prompts.first['client_turn_id'],
    );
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
