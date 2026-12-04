import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/notification_prefs.dart';
import 'package:hermes_android/core/services/notification_approval_authority.dart';
import 'package:hermes_android/core/services/turn_notification_service.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/notification_approval_fixture.dart';
import 'support/ng_migration_d6_chat.dart';
import 'support/recording_turn_notification_sink.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'verbose_mode': false,
      '${NextGenPreferences.lastSessionKeyPrefix}${_connection.id}':
          'notif-session',
    });
    nextGenNotificationAnswer.value = null;
    notificationPrefs.value = NotificationPrefs.defaults;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => '/tmp',
        );
  });
  tearDown(() {
    nextGenNotificationAnswer.value = null;
    TurnNotificationService.debugShared = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  testWidgets(
    'a NextGen turn settling in the background posts a notification',
    (tester) async {
      final h = await _NotificationHarness.mount(tester);
      await h.startTurn();
      await h.background();
      h.complete('Done');
      await h.pump();
      expect(h.sink.shown, hasLength(1));
      expect(h.sink.shown.single.body, contains('Done'));
      expect(h.sink.shown.single.title, contains('Roadmap'));
      await h.close();
    },
  );

  testWidgets('a NextGen turn settling in the foreground posts nothing', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    await h.startTurn();
    h.complete('Done');
    await h.pump();
    expect(h.sink.shown, isEmpty);
    await h.close();
  });

  testWidgets('returning preserves the posted completion without cancelAll', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    await h.startTurn();
    await h.background();
    h.complete('Done');
    await h.pump();
    await h.foreground();
    expect(h.sink.cancelAllCount, 0);
    expect(h.sink.shown, hasLength(1));
    await h.close();
  });

  testWidgets('a failed NextGen turn posts the failure notification', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    await h.startTurn();
    await h.background();
    h.gateway.event(
      'turn.error',
      const {'message': 'Remote failed'},
      sessionId: h.runtime,
      turnId: 'turn-1',
    );
    await h.pump();
    expect(h.sink.shown, hasLength(1));
    expect(h.sink.shown.single.channel.id, 'hermes_turn_notifications');
    expect(h.sink.shown.single.title, contains('failed'));
    expect(h.sink.shown.single.body, contains('Remote failed'));
    await h.close();
  });

  testWidgets('an interrupted NextGen turn never claims response ready', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    await h.startTurn();
    await h.background();
    h.gateway.event(
      'turn.end',
      const {'status': 'interrupted'},
      sessionId: h.runtime,
      turnId: 'turn-1',
    );
    await h.pump();
    expect(h.sink.shown, hasLength(1));
    expect(h.sink.shown.single.title, contains('failed'));
    expect(h.sink.shown.single.body, isNot(contains('Response ready')));
    await h.close();
  });

  testWidgets('background approval redacts command and retains actions', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    await h.background();
    h.request(
      id: 'req-1',
      method: 'approval',
      params: const {
        'command': 'fixture-tool PRIVATE-COMMAND-SENTINEL',
        'description': 'PRIVATE-DESCRIPTION-SENTINEL',
      },
    );
    await h.pump();
    expect(h.sink.shown, hasLength(1));
    final posted = h.sink.shown.single;
    expect(posted.channel.id, 'hermes_attention');
    expect(posted.actions.map((action) => action.id), ['approve', 'reject']);
    expect(posted.payload, contains('req-1'));
    expect(posted.body, 'Open the chat to review the requested action.');
    expect(
      '${posted.title} ${posted.body} ${posted.payload}',
      isNot(contains('PRIVATE-')),
    );
    await h.close();
  });

  for (final method in ['clarify', 'sudo', 'secret']) {
    testWidgets('$method request redacts private input in background', (
      tester,
    ) async {
      final h = await _NotificationHarness.mount(tester);
      await h.background();
      h.request(
        id: 'private-input-request',
        method: method,
        params: const {
          'question': 'PRIVATE-QUESTION-SENTINEL',
          'prompt': 'PRIVATE-PROMPT-SENTINEL',
          'env_var': 'PRIVATE-FIELD-SENTINEL',
        },
      );
      await h.pump();
      expect(h.sink.shown, hasLength(1));
      final posted = h.sink.shown.single;
      expect(posted.channel.id, 'hermes_attention');
      expect(posted.actions, isEmpty);
      expect(posted.payload, contains('notif-session'));
      expect(
        '${posted.title} ${posted.body} ${posted.payload}',
        isNot(contains('PRIVATE-')),
      );
      expect(h.responses, isEmpty);
      await h.close();
    });
  }

  testWidgets('a request withdrawn before notification is never posted', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    await h.background();
    h.request(id: 'stale', method: 'approval');
    h.gateway.forgetRequest('stale');
    await h.pump();
    expect(h.sink.shown, isEmpty);
    expect(h.responses, isEmpty);
    await h.close();
  });

  testWidgets(
    'an answered request never leaves a stale NextGen approval card',
    (tester) async {
      final h = await _NotificationHarness.mount(tester);
      h.request(id: 'answered-before-frame', method: 'approval');
      h.gateway.forgetRequest('answered-before-frame');
      await h.pump();
      expect(find.text('Allow this command?'), findsNothing);
      expect(h.responses, isEmpty);
      await h.close();
    },
  );

  testWidgets('a notification answer queued before mount is delivered once', (
    tester,
  ) async {
    expect(
      routeNotificationAnswerToNextGen(
        connectionId: _connection.id,
        sessionId: 'notif-session',
        requestId: 'cold-request',
        choice: 'once',
        authority: fixtureApprovalAuthority(_connection),
      ),
      isTrue,
    );
    final h = await _NotificationHarness.mount(tester);
    h.request(id: 'cold-request', method: 'approval');
    await h.pump();
    _expectResponses(h.responses, [
      ('cold-request', <String, dynamic>{'choice': 'once'}),
    ]);
    expect(h.gateway.openRequests, isEmpty);
    await h.close();
  });

  testWidgets('mounted NextGen answers an exact notification approval once', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    h.request(id: 'req-9', method: 'approval');
    await h.pump();
    final routed = routeNotificationAnswerToNextGen(
      connectionId: _connection.id,
      sessionId: 'notif-session',
      requestId: 'req-9',
      choice: 'once',
      authority: fixtureApprovalAuthority(_connection),
    );
    expect(routed, isTrue);
    await h.pump();
    _expectResponses(h.responses, [
      ('req-9', <String, dynamic>{'choice': 'once'}),
    ]);
    expect(nextGenNotificationAnswer.value, isNull);
    expect(h.gateway.openRequests, isEmpty);
    await h.close();
  });

  testWidgets('several queued notification approvals are all answered once', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    for (final (id, _) in [('req-a', 'once'), ('req-b', 'deny')]) {
      h.request(id: id, method: 'approval');
    }
    for (final (id, choice) in [('req-a', 'once'), ('req-b', 'deny')]) {
      routeNotificationAnswerToNextGen(
        connectionId: _connection.id,
        sessionId: 'notif-session',
        requestId: id,
        choice: choice,
        authority: fixtureApprovalAuthority(_connection),
      );
    }
    await h.pump();
    _expectResponses(h.responses, [
      ('req-a', <String, dynamic>{'choice': 'once'}),
      ('req-b', <String, dynamic>{'choice': 'deny'}),
    ]);
    expect(h.gateway.openRequests, isEmpty);
    await h.close();
  });

  testWidgets('a refused notification response remains pending for retry', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    var accept = false;
    var attempts = 0;
    bool respond(Object? _) {
      attempts++;
      return accept;
    }

    h.request(id: 'req-refused', method: 'approval', respond: respond);
    await h.pump();
    routeNotificationAnswerToNextGen(
      connectionId: _connection.id,
      sessionId: 'notif-session',
      requestId: 'req-refused',
      choice: 'once',
      authority: fixtureApprovalAuthority(_connection),
    );
    await h.pump();
    expect(h.gateway.openRequests.containsKey('req-refused'), isTrue);
    accept = true;
    h.request(id: 'req-refused', method: 'approval', respond: respond);
    await h.pump();
    expect(attempts, 2);
    expect(h.gateway.openRequests, isEmpty);
    await h.close();
  });

  for (final staleResult in [true, false]) {
    testWidgets(
      'held stale answer $staleResult cannot acknowledge reused authority',
      (tester) async {
        final h = await _NotificationHarness.mount(tester);
        final entered = Completer<void>();
        final release = Completer<bool>();
        final stale = _approvalAuthority(() async {
          entered.complete();
          return release.future;
        });
        h.request(id: 'reused', method: 'approval');
        routeNotificationAnswerToNextGen(
          connectionId: _connection.id,
          sessionId: 'notif-session',
          requestId: 'reused',
          choice: 'once',
          authority: stale,
        );
        await entered.future;

        ConnectionMutationBarrier.begin([_connection.id]).release();
        final fresh = _approvalAuthority(() async => true);
        h.request(id: 'reused', method: 'approval');
        routeNotificationAnswerToNextGen(
          connectionId: _connection.id,
          sessionId: 'notif-session',
          requestId: 'reused',
          choice: 'deny',
          authority: fresh,
        );
        release.complete(staleResult);
        await h.pump();
        // The fresh action may finish before the stale refresh completes.
        // Do not manufacture another request before checking its acknowledgement.
        _expectResponses(h.responses, [
          ('reused', <String, dynamic>{'choice': 'deny'}),
        ]);
        expect(h.gateway.openRequests, isEmpty);
        expect(pendingNotificationApprovals.value, isEmpty);
        // A subsequent transport redelivery cannot replay the settled action.
        h.request(id: 'reused', method: 'approval');
        await h.pump();
        _expectResponses(h.responses, [
          ('reused', <String, dynamic>{'choice': 'deny'}),
        ]);
        expect(pendingNotificationApprovals.value, isEmpty);
        await h.close();
      },
    );
  }

  testWidgets('a throw while answering keeps the approval pending', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    var shouldThrow = true;
    var attempts = 0;
    bool respond(Object? _) {
      attempts++;
      if (shouldThrow) throw StateError('synthetic response failure');
      return true;
    }

    h.request(id: 'throwing-request', method: 'approval', respond: respond);
    routeNotificationAnswerToNextGen(
      connectionId: _connection.id,
      sessionId: 'notif-session',
      requestId: 'throwing-request',
      choice: 'once',
      authority: fixtureApprovalAuthority(_connection),
    );
    await h.pump();
    final escaped = tester.takeException();
    shouldThrow = false;
    h.request(id: 'throwing-request', method: 'approval', respond: respond);
    await h.pump();
    expect(attempts, 2);
    expect(h.gateway.openRequests, isEmpty);
    expect(escaped, isNull);
    await h.close();
  });

  testWidgets('notification approval for another session is left untouched', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    h.request(id: 'req-12', method: 'approval');
    await h.pump();
    routeNotificationAnswerToNextGen(
      connectionId: _connection.id,
      sessionId: 'some-other-session',
      requestId: 'req-12',
      choice: 'once',
      authority: fixtureApprovalAuthority(_connection),
    );
    await h.pump();
    expect(h.responses, isEmpty);
    expect(h.gateway.openRequests.containsKey('req-12'), isTrue);
    await h.close();
  });

  testWidgets('same endpoint sibling profile cannot consume approval', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    h.request(id: 'req-13', method: 'approval');
    final sibling = SavedConnection(
      id: 'sibling-saved-profile',
      label: 'Sibling profile',
      host: _connection.host,
      port: _connection.port,
      apiKey: 'different-secret',
      desktopGatewayUrl: _connection.desktopGatewayUrl,
      gatewayProfile: 'other-profile',
      singleLogin: true,
      signInMethod: 'none',
    );
    routeNotificationAnswerToNextGen(
      connectionId: sibling.id,
      profile: sibling.gatewayProfile,
      hasProfile: true,
      sessionId: 'notif-session',
      requestId: 'req-13',
      choice: 'once',
      authority: fixtureApprovalAuthority(sibling),
    );
    await h.pump();
    expect(h.responses, isEmpty);
    expect(h.gateway.openRequests.containsKey('req-13'), isTrue);
    await h.close();
  });

  testWidgets(
    'disposed NextGen page removes request and settlement listeners',
    (tester) async {
      final h = await _NotificationHarness.mount(tester);
      final runtime = h.runtime;
      await h.close(disposeGateway: false);
      h.request(id: 'after-dispose', method: 'approval', sessionId: runtime);
      h.gateway.event('turn.end', const {
        'status': 'completed',
        'text': 'late',
      }, sessionId: runtime);
      await tester.pump();
      expect(h.sink.shown, isEmpty);
      expect(h.responses, isEmpty);
      h.gateway.dispose();
    },
  );

  testWidgets('cached NextGen settlement listeners remain session scoped', (
    tester,
  ) async {
    final h = await _NotificationHarness.mount(tester);
    h.chat.title = 'Alpha';
    await h.startTurn();
    final runtimeA = h.runtime;
    await h.openSession('session-b');
    h.chat.title = 'Beta';
    await h.startTurn();
    final runtimeB = h.runtime;
    await h.background();
    h.gateway.event(
      'message.complete',
      const {'text': 'Alpha done', 'status': 'completed'},
      sessionId: runtimeA,
      turnId: 'turn-1',
    );
    h.gateway.event(
      'message.complete',
      const {'text': 'Beta done', 'status': 'completed'},
      sessionId: runtimeB,
      turnId: 'turn-1',
    );
    await h.pump();
    expect(h.sink.shown, hasLength(2));
    expect(
      h.sink.shown.map((notice) => notice.title),
      containsAll(['Alpha', 'Beta']),
    );
    await h.close(disposeGateway: false);
    h.gateway.event(
      'message.complete',
      const {'text': 'late', 'status': 'completed'},
      sessionId: runtimeA,
      turnId: 'late-turn',
    );
    await tester.pump();
    expect(h.sink.shown, hasLength(2));
    h.gateway.dispose();
  });
}

NotificationApprovalAuthority _approvalAuthority(
  Future<bool> Function() refresh,
) {
  final origin = NotificationApprovalAuthority.origin(_connection);
  return NotificationApprovalAuthority.capture(
    connection: _connection,
    accountBinding: origin['approvalAccount'],
    originMutation: origin['approvalMutation'],
    owner: Object(),
    ownerIsCurrent: () => true,
    refresh: refresh,
  )!;
}

void _expectResponses(
  List<(String, Object?)> actual,
  List<(String, Map<String, dynamic>)> expected,
) {
  expect(actual, hasLength(expected.length));
  for (var index = 0; index < expected.length; index++) {
    expect(actual[index].$1, expected[index].$1);
    expect(actual[index].$2, expected[index].$2);
  }
}

final _connection = SavedConnection(
  id: 'notif-fixture',
  label: 'Notification fixture',
  host: 'notif.fixture',
  port: 8642,
  apiKey: 'fixture',
  desktopGatewayUrl: 'http://notif.fixture:8642',
  singleLogin: true,
  signInMethod: 'none',
);

class _NotificationHarness {
  _NotificationHarness(this.tester, this.gateway, this.sink, this.service);

  final WidgetTester tester;
  final D6Gateway gateway;
  final RecordingTurnNotificationSink sink;
  final TurnNotificationService service;
  final responses = <(String, Object?)>[];
  bool _closed = false;

  NgChatController get chat =>
      tester.widget<NgChatView>(find.byType(NgChatView)).chat;
  String get runtime => chat.runtimeId!;

  static Future<_NotificationHarness> mount(WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    final sink = RecordingTurnNotificationSink()..permissionResult = true;
    final service = TurnNotificationService(sink: sink);
    await service.ensureInitialized();
    TurnNotificationService.debugShared = service;
    final dashboard = DashboardClient(
      host: 'notif.fixture',
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/messages')) {
          return http.Response('{"data":[]}', 200);
        }
        return http.Response('{"data":[]}', 200);
      }),
    );
    final gateway = D6Gateway(
      _connection,
      dashboard: dashboard,
      forceConnected: true,
      onCall: (method, params) async {
        if (method == 'session.resume') {
          final stored = params['session_id'] as String;
          return {
            'session_id': 'runtime-$stored',
            'stored_session_id': stored,
            'running': false,
          };
        }
        if (method == 'prompt.submit') {
          return {'status': 'accepted', 'execution_generation': 1};
        }
        return <String, dynamic>{};
      },
    );
    final harness = _NotificationHarness(tester, gateway, sink, service);
    addTearDown(harness.close);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(child: child!),
        home: NgScope(
          connManager: ConnectionManager(prefs),
          gateway: gateway,
          connections: [_connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: const NgMainPage(coldStart: false),
        ),
      ),
    );
    for (var i = 0; i < 60 && find.byType(NgChatView).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await harness.pump();
    expect(find.byType(NgChatView), findsOneWidget);
    for (var i = 0; i < 60 && harness.chat.runtimeId == null; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(harness.chat.runtimeId, isNotNull);
    harness.chat.title = 'Roadmap';
    return harness;
  }

  Future<void> startTurn() async {
    final before = gateway.calls
        .where((call) => call.$1 == 'prompt.submit')
        .length;
    await tester.enterText(
      find.byKey(const ValueKey('ng-composer-field')),
      'Run once',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byTooltip('Send'));
    await pump();
    expect(
      gateway.calls.where((call) => call.$1 == 'prompt.submit'),
      hasLength(before + 1),
    );
    expect(chat.running, isTrue);
    gateway.event(
      'message.start',
      const {},
      sessionId: runtime,
      turnId: 'turn-1',
    );
    await pump();
  }

  void complete(String text) {
    gateway.event(
      'message.complete',
      {'text': text, 'status': 'completed'},
      sessionId: runtime,
      turnId: 'turn-1',
    );
  }

  void request({
    required String id,
    required String method,
    Map<String, dynamic> params = const {},
    String? sessionId,
    bool acceptResponse = true,
    bool Function(Object? value)? respond,
  }) {
    gateway.request(
      id: id,
      method: method,
      sessionId: sessionId ?? runtime,
      params: params,
      respond: (value) {
        responses.add((id, value));
        return respond?.call(value) ?? acceptResponse;
      },
    );
  }

  Future<void> openSession(String id) async {
    routeNotificationToNextGen(_connection.id, id);
    for (var i = 0; i < 60 && chat.storedId != id; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(chat.storedId, id);
    await pump();
  }

  Future<void> background() async {
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await pump();
  }

  Future<void> foreground() async {
    for (final state in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await pump();
  }

  Future<void> pump() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
  }

  Future<void> close({bool disposeGateway = true}) async {
    if (_closed) {
      return;
    }
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    if (disposeGateway) {
      gateway.dispose();
    }
    await tester.pump();
  }
}
