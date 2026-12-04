import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/mobile_push_service.dart';
import 'package:hermes_android/core/services/turn_notification_service.dart';
import 'package:hermes_android/main.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Credentials implements CredentialStore {
  final values = <String, String>{};
  @override
  Future<void> delete(String key) async => values.remove(key);
  @override
  Future<String?> read(String key) async => values[key];
  @override
  String? readCached(String key) => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _InertGateway extends NextGenGateway {
  _InertGateway(super.connection);
  @override
  void start() {}
}

class _Push extends MobilePushService {
  _Push() : super(supported: false);
  final queue = <MobilePushRoute>[];
  ConnectionManager? initializedWith;
  bool current = true;
  Completer<bool>? routeCheckGate;
  int takes = 0;
  int checks = 0;
  int rootListeners = 0;

  @override
  void addListener(VoidCallback listener) {
    rootListeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    rootListeners--;
    super.removeListener(listener);
  }

  @override
  Future<void> initialize(ConnectionManager manager) async {
    initializedWith = manager;
    notifyListeners();
  }

  @override
  bool get hasPendingTap => queue.isNotEmpty;

  void ping() => notifyListeners();

  void tap(SavedConnection connection, String session, String event) {
    queue.add(MobilePushRoute(connection, session, event, const {}));
    notifyListeners();
  }

  @override
  Future<MobilePushRoute?> takePendingNotificationRoute() async {
    takes++;
    return queue.isEmpty ? null : queue.removeAt(0);
  }

  @override
  Future<bool> isRouteCurrent(MobilePushRoute route) async {
    checks++;
    final gate = routeCheckGate;
    if (gate != null) {
      routeCheckGate = null;
      return gate.future;
    }
    return current;
  }
}

Future<ConnectionManager> _manager() async {
  final manager = await ConnectionManager.create(
    await SharedPreferences.getInstance(),
    credentialStore: _Credentials(),
  );
  for (final profile in ['alpha', 'beta']) {
    await manager.saveConnection(
      profile,
      'fixture.invalid',
      8642,
      'fixture-key',
      gatewayProfile: profile,
    );
  }
  return manager;
}

Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    pendingNotificationApprovals.value = const [];
    nextGenOpenRequest.value = null;
    nextGenNotificationAnswer.value = null;
  });

  tearDown(() {
    nextGenOpenRequest.value = null;
    nextGenNotificationAnswer.value = null;
  });

  testWidgets(
    'cold and warm push taps serialize exact saved-profile navigation in NextGen',
    (tester) async {
      final manager = await _manager();
      final alpha = manager.getConnections().singleWhere(
        (c) => c.gatewayProfile == 'alpha',
      );
      final beta = manager.getConnections().singleWhere(
        (c) => c.gatewayProfile == 'beta',
      );
      await NextGenPreferences.setCurrentConnectionId(manager.prefs, alpha.id);
      final push = _Push()..tap(beta, 'first', 'event-1');
      addTearDown(push.dispose);
      final openedConnections = <(String, String?)>[];
      await tester.pumpWidget(
        HermesApp(
          connManager: manager,
          mobilePush: push,
          testNextGenGatewayFactory: (c) {
            openedConnections.add((c.id, c.gatewayProfile));
            return _InertGateway(c);
          },
        ),
      );
      await _pump(tester);
      expect(identical(push.initializedWith, manager), isTrue);
      expect(NextGenPreferences.currentConnectionId(manager.prefs), beta.id);
      expect(
        NextGenPreferences.lastSession(manager.prefs, beta.id, profile: 'beta'),
        'first',
      );
      final coldTakes = push.takes;
      push.tap(beta, 'second', 'event-2');
      await _pump(tester);
      expect(
        NextGenPreferences.lastSession(manager.prefs, beta.id, profile: 'beta'),
        'second',
      );
      expect(openedConnections, contains((beta.id, 'beta')));
      expect(push.takes, coldTakes + 1);
      expect(push.checks, greaterThanOrEqualTo(2));
      expect(pendingNotificationApprovals.value, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester);
      expect(push.rootListeners, 0);
      push.tap(beta, 'third', 'event-3');
      await _pump(tester);
      expect(
        NextGenPreferences.lastSession(manager.prefs, beta.id, profile: 'beta'),
        'second',
      );
    },
  );

  for (final boundary in ['revocation', 'disposal', 'configuration']) {
    testWidgets(
      '$boundary during held push route check cannot open an authorised chat',
      (tester) async {
        final manager = await _manager();
        final alpha = manager.getConnections().singleWhere(
          (c) => c.gatewayProfile == 'alpha',
        );
        final beta = manager.getConnections().singleWhere(
          (c) => c.gatewayProfile == 'beta',
        );
        await NextGenPreferences.setCurrentConnectionId(
          manager.prefs,
          alpha.id,
        );
        final gate = Completer<bool>();
        final push = _Push()
          ..routeCheckGate = gate
          ..tap(beta, 'exact', 'event-1');
        addTearDown(push.dispose);
        await tester.pumpWidget(
          HermesApp(
            connManager: manager,
            mobilePush: push,
            testNextGenGatewayFactory: _InertGateway.new,
          ),
        );
        await _pump(tester);
        expect(push.checks, 1);
        if (boundary == 'configuration') {
          await manager.updateConnection(
            beta.id,
            beta.label,
            beta.host,
            beta.port,
            'changed-key',
            gatewayProfile: 'other-profile',
          );
        }
        if (boundary == 'disposal') {
          await tester.pumpWidget(const SizedBox.shrink());
        }
        gate.complete(boundary != 'revocation');
        await _pump(tester);
        expect(
          NextGenPreferences.currentConnectionId(manager.prefs),
          alpha.id,
          reason: '$boundary must prevent switching to beta',
        );
        expect(
          NextGenPreferences.lastSession(
            manager.prefs,
            beta.id,
            profile: 'beta',
          ),
          isNull,
        );
        expect(pendingNotificationApprovals.value, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        await _pump(tester);
        expect(push.rootListeners, 0);
      },
    );
  }
}
