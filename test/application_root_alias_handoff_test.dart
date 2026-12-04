import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/core/services/background_work_prefs.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/connection_keepalive_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/notification_prefs.dart';
import 'package:hermes_android/core/services/turn_notification_service.dart';
import 'package:hermes_android/main.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_wire_chat.dart';
import 'support/recording_turn_notification_sink.dart';
import 'support/strict_authority_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previous;
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'verbose_mode': true,
      BackgroundWorkPrefsStore.storageKey: true,
    });
    backgroundWorkEnabled.value = true;
    notificationPrefs.value = NotificationPrefs.defaults;
    nextGenOpenRequest.value = null;
    nextGenOngoingActivities.value = const [];
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() {
    HttpOverrides.global = previous;
    nextGenOpenRequest.value = null;
    nextGenOngoingActivities.value = const [];
    TurnNotificationService.debugShared = null;
  });

  testWidgets(
    'HermesApp root is NextGen-only and quick chat owns the real view',
    (tester) async {
      final f = (await tester.runAsync(_RootFixture.start))!;
      try {
        await f.mount(tester);
        expect(find.byType(HermesApp), findsOneWidget);
        expect(find.byType(NextGenHome), findsOneWidget);
        expect(find.byType(NgMainPage), findsOneWidget);
        expect(find.byType(NgChatView), findsOneWidget);
        expect(f.currentChat.storedId, isNull);
        expect(f.currentChat.runtimeId, isNull);
        expect(f.server.calls('prompt.submit'), isEmpty);
      } finally {
        await f.dispose(tester);
      }
    },
  );

  for (final aliasFirst in [false, true]) {
    testWidgets(
      'root notification aliases refocus the retained canonical NextGen State; '
      'local alias first=$aliasFirst',
      (tester) async {
        final f = (await tester.runAsync(
          () => _RootFixture.start(holdCreate: true),
        ))!;
        try {
          await f.mount(tester);
          final source = f.currentChat;
          final sourceDraftKey = source.draftKey;
          await _send(tester, 'One source prompt');
          await drainD6Wire(tester, until: () => f.createEntered.isCompleted);

          if (aliasFirst) {
            routeNotificationToNextGen(
              f.connection.id,
              sourceDraftKey,
              profile: f.connection.gatewayProfile,
              hasProfile: true,
            );
            await pumpD6Wire(tester);
          }
          f.openCanonical();
          await pumpD6Wire(
            tester,
            attempts: 240,
            until: () => f.currentChat.storedId == 'stored',
          );
          final canonical = f.currentChat;
          final canonicalState = tester.state(find.byType(NgChatView));
          final mountedBefore = find
              .byType(NgChatView, skipOffstage: false)
              .evaluate()
              .length;
          expect(canonical, isNot(same(source)));

          f.releaseCreate();
          await _boundedRealIo(
            tester,
            attempts: 240,
            until: () => f.server.calls('prompt.submit').isNotEmpty,
          );
          expect(
            f.server.calls('prompt.submit'),
            isNotEmpty,
            reason:
                'releasing the successful create must submit the retained '
                'source admission exactly once',
          );
          expect(source.storedId, 'stored');
          expect(source.runtimeId, 'runtime');
          expect(f.server.calls('session.create'), hasLength(1));
          expect(f.server.calls('prompt.submit'), hasLength(1));
          expect(
            f.server.calls('prompt.submit').single['text'],
            'One source prompt',
          );

          for (final alias in ['stored', sourceDraftKey]) {
            routeNotificationToNextGen(
              f.connection.id,
              alias,
              profile: f.connection.gatewayProfile,
              hasProfile: true,
            );
            await pumpD6Wire(tester);
            expect(
              tester.state(find.byType(NgChatView)),
              same(canonicalState),
              reason:
                  'both converged aliases must refocus the retained canonical '
                  'route, alias=$alias',
            );
          }

          final navigator = Navigator.of(canonicalState.context);
          navigator.push<void>(
            MaterialPageRoute(
              builder: (_) => const Scaffold(body: Text('Alias cover')),
            ),
          );
          await tester.pumpAndSettle();
          f.openCanonical();
          await pumpD6Wire(tester);
          expect(find.text('Alias cover'), findsNothing);
          expect(tester.state(find.byType(NgChatView)), same(canonicalState));
          expect(
            find.byType(NgChatView, skipOffstage: false),
            findsNWidgets(mountedBefore),
          );
          expect(f.server.calls('prompt.submit'), hasLength(1));
        } finally {
          await f.dispose(tester);
        }
      },
    );
  }

  for (final verifyFocus in [false, true]) {
    for (final canonicalActive in [false, true]) {
      for (final failure in [false, true]) {
        testWidgets('real NextGen root late alias focus=$verifyFocus '
            'active=$canonicalActive failure=$failure preserves one turn', (
          tester,
        ) async {
          final f = (await tester.runAsync(
            () => _RootFixture.start(holdCreate: true),
          ))!;
          try {
            await f.mount(tester);
            final source = f.currentChat;
            await _send(tester, 'Original root prompt');
            await drainD6Wire(tester, until: () => f.createEntered.isCompleted);
            f.openCanonical();
            await pumpD6Wire(
              tester,
              attempts: 240,
              until: () => f.currentChat.storedId == 'stored',
            );
            final canonical = f.currentChat;
            final canonicalState = tester.state(find.byType(NgChatView));
            if (canonicalActive) {
              await _send(tester, 'Canonical winning prompt');
              await tester.enterText(ngD6Composer(), 'Canonical next draft');
            }

            await _background(tester);
            f.releaseCreate();
            await _boundedRealIo(
              tester,
              attempts: 240,
              until: () => f.server.calls('prompt.submit').isNotEmpty,
            );
            expect(
              f.server.calls('prompt.submit'),
              isNotEmpty,
              reason:
                  'late local→stored convergence must preserve one winning '
                  'admission',
            );
            await pumpD6Wire(tester);
            expect(
              f.server.calls('prompt.submit'),
              hasLength(1),
              reason:
                  'late local→stored convergence must retire the losing '
                  'pre-wire admission, never submit both route owners',
            );
            expect(
              f.server.calls('prompt.submit').single['text'],
              canonicalActive
                  ? 'Canonical winning prompt'
                  : 'Original root prompt',
            );
            expect(nextGenOngoingActivities.value, hasLength(1));
            expect(
              nextGenOngoingActivities.value.single.storedSessionId,
              'stored',
            );
            expect(nextGenTurnActive.value, isTrue);
            expect(f.nativeRunning, isTrue);
            expect(f.keepalive.where((call) => call == 'start'), hasLength(1));

            if (verifyFocus) {
              _resume(tester);
              await pumpD6Wire(tester);
              final nav = Navigator.of(canonicalState.context);
              nav.push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      const Scaffold(body: Text('Cover authority probe')),
                ),
              );
              await tester.pumpAndSettle();
              final before = find
                  .byType(NgChatView, skipOffstage: false)
                  .evaluate()
                  .length;
              f.openCanonical();
              await pumpD6Wire(tester);
              // Notification navigation has a finite pop animation.
              await tester.pump(const Duration(milliseconds: 400));
              await tester.pump();
              expect(find.text('Cover authority probe'), findsNothing);
              expect(
                tester.state(find.byType(NgChatView)),
                same(canonicalState),
              );
              expect(
                find.byType(NgChatView, skipOffstage: false),
                findsNWidgets(before),
              );
              await _background(tester);
            }

            if (failure) {
              f.emit('turn.error', {
                'message': 'Fixture terminal failure',
              }, seq: 1);
            } else {
              f.emit('message.complete', {
                'text': 'Root final answer',
                'status': 'complete',
              }, seq: 1);
            }
            await _boundedRealIo(
              tester,
              attempts: 240,
              until: () => f.replies.isNotEmpty,
            );
            expect(nextGenTurnActive.value, isFalse);
            expect(nextGenOngoingActivities.value, isEmpty);
            expect(f.nativeRunning, isFalse);
            expect(f.keepalive.where((call) => call == 'stop'), isNotEmpty);
            expect(f.replies, hasLength(1));
            expect(
              f.replies.single.kind,
              failure
                  ? HermesNotificationKind.turnError
                  : HermesNotificationKind.turnDone,
            );
            final payload =
                jsonDecode(f.replies.single.payload) as Map<String, dynamic>;
            expect(payload['sessionId'], 'stored');
            expect(payload['connectionId'], f.connection.id);
            expect(payload['turnId'], 'nextgen-reply');
            expect(payload['profile'], f.connection.gatewayProfile);
            expect(payload['profileScoped'], isTrue);
            expect(payload['approvalAccount'], isNotNull);
            expect(payload['approvalMutation'], isNotNull);
            expect(source.storedId, 'stored');
            expect(canonical.storedId, 'stored');
            if (canonicalActive) {
              expect(
                await ComposerDraftStore.read(
                  connectionId: f.connection.id,
                  profile: f.connection.gatewayProfile,
                  sessionId: 'stored',
                ),
                'Canonical next draft',
              );
            }
            final exerciseRetainedOwner =
                verifyFocus && canonicalActive && !failure;
            if (exerciseRetainedOwner) {
              final accepted = await tester.runAsync(
                () => source.send('Explicit retry from retained old owner'),
              );
              expect(accepted, isTrue);
              await pumpD6Wire(
                tester,
                until: () => f.server.calls('prompt.submit').length == 2,
              );
              expect(
                f.server.calls('prompt.submit').last['text'],
                'Explicit retry from retained old owner',
              );
              f.emit('message.complete', {
                'text': 'Retained owner answer',
                'status': 'complete',
              }, seq: 2);
              await pumpD6Wire(tester, until: () => !source.running);
              expect(
                await ComposerDraftStore.read(
                  connectionId: f.connection.id,
                  profile: f.connection.gatewayProfile,
                  sessionId: 'stored',
                ),
                'Canonical next draft',
              );
            }
            expect(
              f.server.calls('prompt.submit'),
              hasLength(exerciseRetainedOwner ? 2 : 1),
            );
            expect(tester.takeException(), isNull);
          } finally {
            await f.dispose(tester);
          }
        });
      }
    }
  }
}

class _MemoryCredentials implements CredentialStore {
  final values = <String, String>{};
  @override
  String? readCached(String key) => values[key];
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _RootFixture {
  _RootFixture._(
    this.server,
    this.connection,
    this.manager,
    this.launch,
    this.sink,
    this.notifications,
    this.holdCreate,
    this.createGate,
  );
  final StrictAuthorityGateway server;
  final SavedConnection connection;
  final ConnectionManager manager;
  final AndroidLaunchIntentService launch;
  final RecordingTurnNotificationSink sink;
  // Keepalive posts are intentionally ongoing, not terminal reply receipts.
  List<TurnNotification> get replies =>
      sink.shown.where((notification) => !notification.ongoing).toList();
  final TurnNotificationService notifications;
  final bool holdCreate;
  final Completer<void> createGate;
  final createEntered = Completer<void>();
  late NextGenGateway gateway;
  bool _released = false;
  bool _disposed = false;
  final keepalive = <String>[];
  bool nativeRunning = false;

  NgChatController get currentChat =>
      (find.byType(NgChatView).evaluate().single.widget as NgChatView).chat;

  static Future<_RootFixture> start({bool holdCreate = false}) async {
    final gate = Completer<void>();
    late _RootFixture fixture;
    late StrictAuthorityGateway server;
    server = await StrictAuthorityGateway.start(
      handler: (method, params) async {
        if (method == 'session.create') {
          if (!fixture.createEntered.isCompleted) {
            fixture.createEntered.complete();
          }
          if (fixture.holdCreate) await gate.future;
          return server.snapshot('runtime')..['stored_session_id'] = 'stored';
        }
        if (method == 'session.resume') {
          return server.snapshot('runtime')..['stored_session_id'] = 'stored';
        }
        if (method == 'prompt.submit') {
          return {
            'status': 'started',
            'execution_generation': 1,
            'admission_id': 'adm-root-${server.calls('prompt.submit').length}',
            'ref': {'profile_id': '/home/hermes', 'session_id': 'stored'},
            'sequence': server.calls('prompt.submit').length,
          };
        }
        return null;
      },
      http: (request) async {
        if (request.uri.path.endsWith('/messages')) {
          return (200, {'data': <Object>[]});
        }
        if (request.uri.path == '/api/sessions') {
          return (
            200,
            {
              'sessions': [
                if (fixture._released)
                  {
                    'id': 'stored',
                    'title': 'Verified canonical',
                    'model': 'gpt-test',
                    'source': 'desktop',
                    'message_count': 0,
                    'started_at': 1,
                  },
              ],
              'total': fixture._released ? 1 : 0,
            },
          );
        }
        if (request.uri.path == '/api/model/info') {
          return (200, {'model': 'gpt-test', 'provider': 'openai'});
        }
        return null;
      },
    );
    final connection = server.connection(
      id: 'root-wire',
      profile: 'root-profile',
    );
    final prefs = await SharedPreferences.getInstance();
    final manager = ConnectionManager(
      prefs,
      credentialStore: _MemoryCredentials(),
    );
    await manager.importConnections([connection], replaceExisting: true);
    final launch = AndroidLaunchIntentService();
    launch.pendingQuickChat.value = true;
    final sink = RecordingTurnNotificationSink()..permissionResult = true;
    final notifications = TurnNotificationService(sink: sink);
    await notifications.ensureInitialized();
    TurnNotificationService.debugShared = notifications;
    fixture = _RootFixture._(
      server,
      connection,
      manager,
      launch,
      sink,
      notifications,
      holdCreate,
      gate,
    );
    fixture.gateway = NextGenGateway(connection)..start();
    await fixture.gateway.connected();
    return fixture;
  }

  Future<void> mount(WidgetTester tester) async {
    _resume(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      ConnectionKeepAliveService.channel,
      (call) async {
        keepalive.add(call.method);
        if (call.method == 'start') nativeRunning = true;
        if (call.method == 'stop') nativeRunning = false;
        return true;
      },
    );
    await tester.pumpWidget(
      HermesApp(
        connManager: manager,
        notifications: notifications,
        launchIntents: launch,
        testNextGenGatewayFactory: (_) => gateway,
      ),
    );
    await pumpD6Wire(
      tester,
      attempts: 300,
      until: () => find.byType(NgChatView).evaluate().isNotEmpty,
    );
    await tester.runAsync(gateway.connected);
    await pumpD6Wire(tester);
  }

  void releaseCreate() {
    _released = true;
    if (!createGate.isCompleted) createGate.complete();
  }

  void openCanonical() {
    routeNotificationToNextGen(
      connection.id,
      'stored',
      profile: connection.gatewayProfile,
      hasProfile: true,
    );
  }

  void emit(String type, Map<String, dynamic> payload, {required int seq}) {
    server.emit(
      type,
      sessionId: 'runtime',
      payload: payload,
      envelope: {
        'replay_epoch': 'strict-epoch',
        'seq': seq,
        'execution_generation': 1,
      },
    );
  }

  Future<void> dispose(WidgetTester tester) async {
    if (_disposed) return;
    _disposed = true;
    releaseCreate();
    _resume(tester);
    await tester.runAsync(() async {
      gateway.stop();
      await server.close();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    launch.dispose();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      ConnectionKeepAliveService.channel,
      null,
    );
    TurnNotificationService.debugShared = null;
    await tester.pump();
  }
}

Future<void> _send(WidgetTester tester, String text) async {
  Finder sendButton() => find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == 'Send',
  );
  for (var i = 0; i < 300; i++) {
    if (ngD6Composer().evaluate().length == 1 &&
        sendButton().evaluate().length == 1 &&
        tester.widget<IconButton>(sendButton()).onPressed != null) {
      break;
    }
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(
    ngD6Composer(),
    findsOneWidget,
    reason: 'the routed NextGen owner must expose one composer',
  );
  expect(
    sendButton(),
    findsOneWidget,
    reason: 'the routed NextGen owner must expose one send admission',
  );
  await tester.enterText(ngD6Composer(), text);
  await tester.pump();
  final button = tester.widget<IconButton>(sendButton());
  expect(button.onPressed, isNotNull);
  button.onPressed!();
  await tester.pump();
}

Future<void> _background(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

void _resume(WidgetTester tester) {
  if (tester.binding.lifecycleState == AppLifecycleState.paused) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  }
  if (tester.binding.lifecycleState == AppLifecycleState.hidden) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  }
  if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
}

Future<void> _boundedRealIo(
  WidgetTester tester, {
  required bool Function() until,
  int attempts = 240,
}) async {
  for (var i = 0; i < attempts && !until(); i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  // A receipt may arrive after the preceding frame; flush root listeners.
  await tester.pump(const Duration(milliseconds: 20));
  await tester.pump();
}
