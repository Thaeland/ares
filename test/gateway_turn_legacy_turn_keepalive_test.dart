// Reviewer finding (stock gateway): the keep-alive must follow the turns a
// stock gateway actually runs. Stock gateways (and every stored chat) submit
// through the legacy `_sendDesktopGatewayMessage` transport and never enter
// the recovery-v2 coordinator, so the app-wide active-turn signal must
// include legacy sends — otherwise backgrounding mid-reply starts no
// foreground service on exactly the gateway the app ships against.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'support/ng_migration_d5_wire.dart';
import 'support/ng_migration_d5_root.dart';
import 'support/ng_migration_d5_pump.dart';
import 'package:hermes_android/core/services/connection_keepalive_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_sign_in.dart';
import 'package:hermes_android/core/services/gateway_turn_application_controller.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy turn slots drive the app-wide active-turn signal', () async {
    final controller = GatewayTurnApplicationController(
      sessionFactory: (_) => throw StateError('no recovery session expected'),
    );
    var notifications = 0;
    controller.addTurnActivityListener(() => notifications++);

    expect(controller.hasActiveTurn, isFalse);
    final token = controller.beginLegacyTurn();
    expect(controller.hasActiveTurn, isTrue);
    expect(notifications, greaterThan(0));

    // Two screens may send at once; one settling must not clear the other.
    final second = controller.beginLegacyTurn();
    controller.endLegacyTurn(token);
    expect(controller.hasActiveTurn, isTrue);
    controller.endLegacyTurn(second);
    expect(controller.hasActiveTurn, isFalse);

    // Double-end and foreign tokens must not flip the signal or spam
    // listeners into a spurious start.
    controller.endLegacyTurn(second);
    controller.endLegacyTurn(Object());
    expect(controller.hasActiveTurn, isFalse);

    // Close-interaction contract (reviewer gap): the true→false flip
    // must reach listeners at close (a backgrounded keep-alive gets its
    // stop through the notify path), begin-after-close is inert, and
    // end-after-close never throws.
    final live = controller.beginLegacyTurn();
    expect(controller.hasActiveTurn, isTrue);
    var sawFalseAfterClose = false;
    controller.addTurnActivityListener(
      () =>
          sawFalseAfterClose = sawFalseAfterClose || !controller.hasActiveTurn,
    );
    await controller.close();
    expect(sawFalseAfterClose, isTrue);
    expect(controller.hasActiveTurn, isFalse);
    final inert = controller.beginLegacyTurn();
    expect(controller.hasActiveTurn, isFalse);
    controller.endLegacyTurn(inert);
    controller.endLegacyTurn(live);
    expect(controller.hasActiveTurn, isFalse);
  });

  for (final disconnect in [false, true]) {
    testWidgets(
      disconnect
          ? 'NextGen stock socket loss stays unresolved while backgrounded'
          : 'NextGen stock background turn starts service; terminal stops it',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          NextGenPreferences.reopenKey: false,
        });
        FlutterSecureStorage.setMockInitialValues({});
        nextGenOngoingActivities.value = const [];
        final previous = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previous);
        mockNgD5PrivatePaths(tester);
        final wire = (await tester.runAsync(NgD5Wire.start))!;
        final connection = wire.connection;
        final manager = ConnectionManager(
          await SharedPreferences.getInstance(),
        );
        final saved = await manager.saveSingleLoginConnection(
          url: GatewayUrl.tryParse(connection.desktopGatewayUrl!)!,
          label: connection.label,
          signInMethod: 'none',
          profile: 'work',
        );
        final gateway = NextGenGateway(saved);
        addTearDown(() {
          if (!gateway.isDisposed) gateway.dispose();
        });
        Object? connectError;
        await tester.runAsync(() async {
          try {
            gateway.start();
            await gateway.connected();
          } catch (error) {
            connectError = error;
          }
        });
        expect(connectError, isNull, reason: 'actual socket must connect');
        final nativeCalls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          ConnectionKeepAliveService.channel,
          (call) async {
            nativeCalls.add(call.method);
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            ConnectionKeepAliveService.channel,
            null,
          ),
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          if (!gateway.isDisposed) gateway.dispose();
          await tester.runAsync(wire.close);
          await pumpNgD5(tester);
        });
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: NextGenHome(
              connManager: manager,
              testGatewayFactory: (_) => gateway,
            ),
          ),
        );
        for (var i = 0; i < 50 && !gateway.state.isConnected; i++) {
          await pumpNgD5(tester);
        }
        expect(
          gateway.state.isConnected,
          isTrue,
          reason:
              '${gateway.state.label}: ${gateway.state.reason}; requests=${wire.reads}',
        );
        for (
          var i = 0;
          i < 50 && find.text('New chat').evaluate().isEmpty;
          i++
        ) {
          await pumpNgD5(tester);
        }
        expect(
          find.text('New chat'),
          findsWidgets,
          reason: 'the actual root must finish loading its saved account',
        );
        await tester.tap(find.text('New chat').first);
        await pumpNgD5(tester);
        await tester.enterText(
          find.byKey(const Key('ng-composer-field')),
          disconnect ? 'Doomed stock turn' : 'Long stock turn',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        for (
          var i = 0;
          i < 30 && !wire.frames.any((f) => f['method'] == 'prompt.submit');
          i++
        ) {
          await pumpNgD5(tester);
        }
        final submits = wire.frames
            .where((f) => f['method'] == 'prompt.submit')
            .toList();
        expect(submits, hasLength(1));
        wire.running =
            true; // reconnect must report the still-running server turn
        final params = submits.single['params'] as Map;
        expect(params['session_id'], 'runtime-d5');
        expect(params['profile'], 'work');
        expect(
          params['text'],
          disconnect ? 'Doomed stock turn' : 'Long stock turn',
        );
        expect(nextGenOngoingActivities.value, hasLength(1));
        final keepAlive = ConnectionKeepAliveService();
        void update() => keepAlive.onTurnActivityChanged(
          nextGenOngoingActivities.value.isNotEmpty,
        );
        nextGenOngoingActivities.addListener(update);
        addTearDown(() => nextGenOngoingActivities.removeListener(update));
        keepAlive.onAppLifecycleState(
          AppLifecycleState.paused,
          hasActiveTurn: nextGenOngoingActivities.value.isNotEmpty,
        );
        await tester.pump();
        expect(nativeCalls, contains('start'));
        expect(keepAlive.isActive, isTrue);
        if (disconnect) {
          await tester.runAsync(wire.drop);
          await pumpNgD5(tester);
          expect(
            nextGenOngoingActivities.value,
            hasLength(1),
            reason: 'a dropped socket is not authoritative turn completion',
          );
          expect(nativeCalls, isNot(contains('stop')));
          expect(keepAlive.isActive, isTrue);
        } else {
          wire.emit(
            'message.complete',
            data: {'text': 'Stock final', 'status': 'complete'},
          );
          await pumpNgD5(tester);
          expect(nextGenOngoingActivities.value, isEmpty);
          expect(nativeCalls, containsAllInOrder(['start', 'stop']));
          expect(keepAlive.isActive, isFalse);
        }
        expect(
          wire.frames.where((f) => f['method'] == 'prompt.submit'),
          hasLength(1),
          reason: 'neither terminal nor socket loss replays a prompt',
        );
      },
    );
  }
}
