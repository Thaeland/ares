import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/connection.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/notification_approval_authority.dart';
import 'package:hermes_android/core/services/turn_notification_service.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/notification_approval_queue.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SavedConnection connection;
  late NextGenGateway gateway;
  late Object owner;
  late bool live;
  late Future<bool> Function() refresh;
  final sent = <String>[];

  NotificationApprovalAuthority authority() {
    final capturedOwner = owner;
    final origin = NotificationApprovalAuthority.origin(connection);
    return NotificationApprovalAuthority.capture(
      connection: connection,
      accountBinding: origin['approvalAccount'],
      originMutation: origin['approvalMutation'],
      owner: owner,
      ownerIsCurrent: () => live && identical(owner, capturedOwner),
      refresh: () => refresh(),
    )!;
  }

  PendingNotificationApproval queue(String id, {String session = 'stored'}) {
    expect(
      routeNotificationAnswerToNextGen(
        connectionId: connection.id,
        profile: connection.gatewayProfile,
        hasProfile: true,
        sessionId: session,
        requestId: id,
        choice: 'once',
        authority: authority(),
      ),
      isTrue,
    );
    return pendingNotificationApprovals.value.firstWhere(
      (a) => a.requestId == id,
    );
  }

  void deliver(String id, {String session = 'stored', bool accepted = true}) {
    gateway.openRequests[id] = NgServerRequest(
      GatewayServerRequest.forTesting(
        id: id,
        method: 'approval',
        params: {'session_id': session},
        respond: (result) {
          if (accepted) sent.add('$id:${result['choice']}');
          return accepted;
        },
      ),
    );
  }

  Future<bool> answer(PendingNotificationApproval item) =>
      answerQueuedNotificationApproval(
        gateway,
        item,
        ownerIsCurrent: () => live,
      );

  setUp(() {
    connection = SavedConnection(
      id: 'queue-test',
      label: 'Queue',
      host: '127.0.0.1',
      port: 9119,
      apiKey: 'fixture',
      dashboardPortOverride: 9119,
      dashboardProxied: true,
      gatewayProfile: 'origin',
    );
    owner = Object();
    live = true;
    refresh = () async => true;
    sent.clear();
    pendingNotificationApprovals.value = const [];
    gateway = NextGenGateway(connection);
  });
  tearDown(() {
    live = false;
    prunePendingNotificationApprovals();
    pendingNotificationApprovals.value = const [];
    gateway.dispose();
  });

  test(
    'multiple actions survive redelivery and acknowledge only their own request',
    () async {
      final a = queue('a');
      final b = queue('b', session: 'sibling');
      queue('a');
      expect(pendingNotificationApprovals.value, [a, b]);
      expect(await answer(a), isFalse);
      expect(pendingNotificationApprovals.value, [a, b]);
      deliver('b', session: 'sibling');
      expect(await answer(b), isTrue);
      expect(pendingNotificationApprovals.value, [a]);
      deliver('a');
      expect(await answer(a), isTrue);
      expect(sent, ['b:once', 'a:once']);
      expect(pendingNotificationApprovals.value, isEmpty);
      // Repeated native delivery after successful dispatch cannot answer twice.
      routeNotificationAnswerToNextGen(
        connectionId: connection.id,
        profile: connection.gatewayProfile,
        hasProfile: true,
        sessionId: 'stored',
        requestId: 'a',
        choice: 'once',
        authority: authority(),
      );
      expect(pendingNotificationApprovals.value, isEmpty);
    },
  );

  test(
    'failed socket dispatch retains the exact action for later redelivery',
    () async {
      final a = queue('a');
      deliver('a', accepted: false);
      expect(await answer(a), isFalse);
      expect(pendingNotificationApprovals.value.single, same(a));
      deliver('a');
      expect(await answer(a), isTrue);
      expect(sent, ['a:once']);
    },
  );

  test(
    'request id reuse in another session never retargets the queued action',
    () async {
      final a = queue('a');
      deliver('a', session: 'other');
      expect(await answer(a), isFalse);
      expect(sent, isEmpty);
      expect(pendingNotificationApprovals.value.single, same(a));
    },
  );

  test(
    'concurrent consumers claim once and preserve both pending actions',
    () async {
      final a = queue('a');
      final b = queue('b');
      deliver('a');
      deliver('b');
      final gate = Completer<bool>();
      refresh = () => gate.future;
      final first = answer(a);
      expect(await answer(a), isFalse);
      final second = answer(b);
      expect(pendingNotificationApprovals.value, [a, b]);
      gate.complete(true);
      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(sent, ['a:once', 'b:once']);
    },
  );

  test(
    'stale owner while credential refresh waits cannot dispatch or consume',
    () async {
      final a = queue('a');
      deliver('a');
      final gate = Completer<bool>();
      refresh = () => gate.future;
      final flight = answer(a);
      live = false;
      gate.complete(true);
      expect(await flight, isFalse);
      expect(sent, isEmpty);
      expect(pendingNotificationApprovals.value, isEmpty);
    },
  );

  test(
    'replacement request during refresh cannot receive the earlier action',
    () async {
      final a = queue('a');
      deliver('a');
      final gate = Completer<bool>();
      refresh = () => gate.future;
      final flight = answer(a);
      deliver('a');
      gate.complete(true);
      expect(await flight, isFalse);
      expect(sent, isEmpty);
      expect(pendingNotificationApprovals.value.single, same(a));
    },
  );

  test('mutation withdraws only its own captured actions', () async {
    final a = queue('a');
    deliver('a');
    final gate = Completer<bool>();
    refresh = () => gate.future;
    final flight = answer(a);
    final mutation = ConnectionMutationBarrier.begin([connection.id]);
    try {
      prunePendingNotificationApprovals();
      gate.complete(true);
      expect(await flight, isFalse);
      expect(sent, isEmpty);
      expect(pendingNotificationApprovals.value, isEmpty);
    } finally {
      mutation.release();
    }
  });

  test('authoritative withdrawal removes matching queued handoff', () async {
    final a = queue('a');
    final b = queue('b', session: 'sibling');
    deliver('a');
    gateway.resolveRequest('a');
    expect(pendingNotificationApprovals.value, [b]);
    expect(await answer(a), isFalse);
    expect(sent, isEmpty);
  });

  test(
    'new owner with reused ids survives the old refresh and is answered once',
    () async {
      final old = queue('a');
      deliver('a');
      final gate = Completer<bool>();
      refresh = () => gate.future;
      final oldFlight = answer(old);
      owner = Object();
      refresh = () async => true;
      final fresh = queue('a');
      expect(fresh, isNot(same(old)));
      deliver('a');
      expect(await answer(fresh), isTrue);
      gate.complete(true);
      expect(await oldFlight, isFalse);
      expect(sent, ['a:once']);
      expect(pendingNotificationApprovals.value, isEmpty);
    },
  );

  test(
    'explicit profile cannot override the profile captured by authority',
    () {
      expect(
        routeNotificationAnswerToNextGen(
          connectionId: connection.id,
          profile: 'other',
          hasProfile: true,
          sessionId: 'stored',
          requestId: 'a',
          choice: 'once',
          authority: authority(),
        ),
        isFalse,
      );
      expect(pendingNotificationApprovals.value, isEmpty);
    },
  );

  test(
    'same-id non-approval request is not an approval button target',
    () async {
      final a = queue('a');
      gateway.openRequests['a'] = NgServerRequest(
        GatewayServerRequest.forTesting(
          id: 'a',
          method: 'clarify',
          params: {'session_id': 'stored'},
          respond: (_) {
            sent.add('wrong-kind');
            return true;
          },
        ),
      );
      expect(await answer(a), isFalse);
      expect(sent, isEmpty);
      expect(pendingNotificationApprovals.value.single, same(a));
    },
  );

  test(
    'withdrawal during refresh fences the flight and preserves sibling action',
    () async {
      final a = queue('a');
      final b = queue('b', session: 'sibling');
      deliver('a');
      final gate = Completer<bool>();
      refresh = () => gate.future;
      final flight = answer(a);
      gateway.resolveRequest('a');
      gate.complete(true);
      expect(await flight, isFalse);
      expect(sent, isEmpty);
      expect(pendingNotificationApprovals.value, [b]);
    },
  );

  testWidgets('queue expiry removes missing requests without sending', (
    tester,
  ) async {
    void consumer() {}
    pendingNotificationApprovals.addListener(consumer);
    addTearDown(() => pendingNotificationApprovals.removeListener(consumer));
    queue('a');
    queue('b');
    await tester.pump(const Duration(seconds: 31));
    expect(pendingNotificationApprovals.value, isEmpty);
    expect(sent, isEmpty);
  });
}
