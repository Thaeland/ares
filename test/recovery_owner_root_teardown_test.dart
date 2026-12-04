import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/mobile_push_service.dart';
import 'package:hermes_android/core/services/notification_approval_authority.dart';
import 'package:hermes_android/core/services/notification_prefs.dart';
import 'package:hermes_android/core/services/turn_notification_service.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/main.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RootPaths extends PathProviderPlatform {
  _RootPaths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => root.path;
  @override
  Future<String?> getApplicationSupportPath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final oldPaths = PathProviderPlatform.instance;
    final root = Directory.systemTemp.createTempSync('ng-d4-authority-');
    PathProviderPlatform.instance = _RootPaths(root);
    addTearDown(() {
      PathProviderPlatform.instance = oldPaths;
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    notificationPrefs.value = NotificationPrefs.defaults;
    pendingNotificationApprovals.value = const [];
    nextGenNotificationAnswer.value = null;
    nextGenOpenRequest.value = null;
    nextGenOngoingActivities.value = const [];
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    nextGenNotificationAnswer.value = null;
    nextGenOpenRequest.value = null;
    nextGenOngoingActivities.value = const [];
  });

  for (final replaceRoot in [false, true]) {
    testWidgets(
      'ROOT-ED8-1 NextGen same-value owner replacement completes cleanup; newer root=$replaceRoot',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final credentials = _Credentials();
        final manager = await ConnectionManager.create(
          prefs,
          credentialStore: credentials,
        );
        await manager.saveConnection(
          'Queued B',
          'fixture.invalid',
          8642,
          'fixture-key',
          dashboardPort: 9119,
          dashboardProxied: true,
          gatewayProfile: 'root-profile',
        );
        final original = manager.getConnections().single;
        final launch = AndroidLaunchIntentService()
          ..pendingQuickChat.value = true;
        final push = MobilePushService(supported: false);
        final notifications = TurnNotificationService(sink: _Sink());
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await _drain(tester);
          push.dispose();
          launch.dispose();
        });
        final gateways = <_RootGateway>[];
        NextGenGateway factory(SavedConnection connection) {
          final gateway = _RootGateway(connection);
          gateways.add(gateway);
          return gateway;
        }

        await tester.pumpWidget(
          HermesApp(
            connManager: manager,
            notifications: notifications,
            mobilePush: push,
            launchIntents: launch,
            testNextGenGatewayFactory: factory,
          ),
        );
        await _until(
          tester,
          () => find.byType(NgChatView).evaluate().isNotEmpty,
        );
        final root = tester.state<HermesAppState>(find.byType(HermesApp));
        final oldView = tester.widget<NgChatView>(find.byType(NgChatView));
        final oldChat = oldView.chat;
        final oldGateway = oldChat.gateway as _RootGateway;
        oldChat.runtimeId = 'runtime-old';
        oldGateway.event('message.start', const {}, sessionId: 'runtime-old');
        await _drain(tester);
        expect(nextGenOngoingActivities.value, isNotEmpty);

        final field = find.byKey(const ValueKey('ng-composer-field'));
        final composer = tester.widget<TextField>(field).controller!;
        final scroll = tester
            .widget<ListView>(
              find
                  .descendant(
                    of: find.byType(NgChatView),
                    matching: find.byType(ListView),
                  )
                  .first,
            )
            .controller!;
        await tester.enterText(field, 'Retained draft survives owner cleanup');
        await tester.pump(const Duration(milliseconds: 500));
        final draftKey = oldChat.draftKey;
        final oldHandler = notificationResponseHandler;
        final oldOrigin = NotificationApprovalAuthority.origin(original);
        final oldEpoch = ConnectionMutationBarrier.capture(original.id);

        oldGateway.requestApproval(
          id: 'approval-reused',
          sessionId: 'runtime-old',
        );
        await _until(
          tester,
          () => oldChat.request?.request.id == 'approval-reused',
        );
        expect(oldGateway.openRequests.keys, ['approval-reused']);
        expect(find.text('Deny'), findsOneWidget);
        final staleDeny = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'Deny'),
        );

        final mutation = manager.updateApiKey(original.id, original.apiKey);
        expect(ConnectionMutationBarrier.isPending(original.id), isTrue);
        expect(oldChat.draftOwnerCurrent, isFalse);
        expect(
          NotificationApprovalAuthority.matchesOrigin(
            original,
            oldOrigin['approvalAccount'],
            oldOrigin['approvalMutation'],
          ),
          isFalse,
        );
        staleDeny.onPressed!();
        await mutation;
        final current = manager.getConnections().single;
        expect(current.apiKey, original.apiKey);
        expect(ConnectionMutationBarrier.isPending(current.id), isFalse);
        expect(
          ConnectionMutationBarrier.isCurrent(current.id, oldEpoch),
          isFalse,
        );
        await _until(tester, () => gateways.length >= 2);
        await _drain(tester);
        final newGateway = gateways.last;
        expect(newGateway, isNot(same(oldGateway)));
        expect(oldGateway.isDisposed, isTrue);
        expect(oldChat.draftOwnerCurrent, isFalse);
        expect(nextGenOngoingActivities.value, isEmpty);

        NotificationResponse response(Map<String, String> origin) =>
            NotificationResponse(
              actionId: 'reject',
              payload: jsonEncode({
                'connectionId': current.id,
                'sessionId': 'stored',
                'requestId': 'approval-reused',
                ...origin,
              }),
              notificationResponseType:
                  NotificationResponseType.selectedNotificationAction,
            );

        notificationResponseHandler!(response(oldOrigin));
        await _drain(tester);
        expect(nextGenNotificationAnswer.value, isNull);
        expect(newGateway.answers, isEmpty);

        newGateway.requestApproval(id: 'approval-reused', sessionId: 'stored');
        notificationResponseHandler!(
          response(NotificationApprovalAuthority.origin(current)),
        );
        await _until(tester, () => newGateway.answers.isNotEmpty);
        expect(newGateway.answers, [
          {'choice': 'deny'},
        ]);
        expect(newGateway.answerSessions, ['stored']);
        expect(nextGenNotificationAnswer.value, isNull);

        if (replaceRoot) {
          await tester.pumpWidget(
            HermesApp(
              key: UniqueKey(),
              connManager: manager,
              notifications: notifications,
              mobilePush: push,
              launchIntents: launch,
              testNextGenGatewayFactory: factory,
            ),
          );
          await _drain(tester);
          expect(
            tester.state<HermesAppState>(find.byType(HermesApp)).mounted,
            isTrue,
          );
          expect(notificationResponseHandler, isNotNull);
          expect(notificationResponseHandler, isNot(same(oldHandler)));
        } else {
          await tester.pumpWidget(const SizedBox.shrink());
          await _drain(tester);
          expect(notificationResponseHandler, isNull);
        }

        expect(root.mounted, isFalse);
        expect(() => composer.addListener(() {}), throwsFlutterError);
        expect(() => scroll.addListener(() {}), throwsFlutterError);
        expect(
          await ComposerDraftStore.read(
            connectionId: current.id,
            profile: current.gatewayProfile,
            sessionId: draftKey,
          ),
          'Retained draft survives owner cleanup',
        );
        expect(credentials.reads, greaterThan(0));
        expect(tester.takeException(), isNull);

        // The request and callback were real and mounted before mutation.
        // Same-value credential mutation revokes that authority at begin(),
        // so the stale callback must not answer through the retired socket.
        expect(oldGateway.answers, isEmpty);

        await tester.pumpWidget(const SizedBox.shrink());
        await _drain(tester);
        expect(notificationResponseHandler, isNull);
        expect(nextGenNotificationAnswer.value, isNull);
        expect(nextGenOngoingActivities.value, isEmpty);
      },
    );
  }
}

Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  await tester.pump();
  expect(done(), isTrue);
}

Future<void> _drain(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  await tester.pump(const Duration(milliseconds: 350));
}

class _Credentials implements CredentialStore {
  final values = <String, String>{};
  int reads = 0;

  @override
  Future<void> delete(String key) async => values.remove(key);
  @override
  Future<String?> read(String key) async {
    reads++;
    return values[key];
  }

  @override
  String? readCached(String key) => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _Sink implements TurnNotificationSink {
  @override
  Future<void> initialize() async {}
  @override
  Future<bool?> checkPermission() async => true;
  @override
  Future<bool?> requestPermission() async => true;
  @override
  Future<NotificationResponse?> takeInitialLaunchResponse() async => null;
  @override
  Future<void> show(TurnNotification notification) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> cancelAll() async {}
}

class _RootGateway extends NextGenGateway {
  factory _RootGateway(SavedConnection connection) => _RootGateway._(
    connection,
    dashboard: DashboardClient.fromConnection(
      connection,
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/messages')) {
          return http.Response('{"data":[]}', 200);
        }
        return http.Response(
          '{"sessions":[],"total":0,"has_more":false}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    ),
  );

  _RootGateway._(super.connection, {super.dashboard});

  final answers = <Map<String, dynamic>>[];
  final answerSessions = <String>[];

  @override
  void start() {}

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async => switch (method) {
    'session.resume' => {
      'session_id': 'runtime-stored',
      'stored_session_id': params['session_id'],
      'running': false,
    },
    _ => {'ok': true},
  };

  void event(
    String type,
    Map<String, dynamic> data, {
    required String sessionId,
  }) {
    debugEmit(StreamEvent(type: type, data: data, sessionId: sessionId));
  }

  void requestApproval({required String id, required String sessionId}) {
    debugRequest(
      GatewayServerRequest.forTesting(
        id: id,
        method: 'approval',
        params: {
          'session_id': sessionId,
          'command': 'echo fixture',
          'choices': const ['once', 'deny'],
        },
        respond: (answer) {
          answers.add(Map<String, dynamic>.from(answer));
          answerSessions.add(sessionId);
          return true;
        },
      ),
    );
  }
}
