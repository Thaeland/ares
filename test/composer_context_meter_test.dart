import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/composer/context_status.dart';
import 'package:hermes_android/core/screens/chat_screen.dart';
import 'package:hermes_android/core/services/composer_session_rpc.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/theme/hermes_theme.dart';
import 'package:hermes_android/core/widgets/composer_context_status.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/pump_chat_updates.dart';

const _classicComposerKey = Key('chat-message-composer');

class _ClassicRpc implements ComposerSessionRpc {
  _ClassicRpc({required this.handler});

  final Future<Map<String, dynamic>> Function(
    String method,
    Map<String, dynamic> params,
  )
  handler;
  bool live = true;
  final calls = <(String, String?)>[];

  @override
  bool hasLiveSession(String mobileSessionId) => live;

  @override
  Future<Map<String, dynamic>> requestSessionRpc(
    String method,
    Map<String, dynamic> params,
  ) {
    calls.add((method, params['session_id']?.toString()));
    return handler(method, params);
  }

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params,
  ) {
    calls.add((method, params['session_id']?.toString()));
    return handler(method, params);
  }
}

class _NgGateway extends NextGenGateway {
  _NgGateway(super.connection, DashboardClient dashboard)
    : super(dashboard: dashboard);

  WsClient current = WsClient('http://10.0.0.5:9119');
  final calls = <(String, String?)>[];
  FutureOr<Map<String, dynamic>> Function(
    String method,
    Map<String, dynamic> params,
  )?
  onCall;

  @override
  WsClient? get socket => current;

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => current;

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, params['session_id']?.toString()));
    final handler = onCall;
    if (handler != null) return await handler(method, params);
    return const {};
  }
}

Map<String, dynamic> _breakdownPayload(
  int percent, {
  String label = 'System prompt',
  int tokens = 2000,
}) => {
  'categories': [
    {'id': 'system', 'label': label, 'tokens': tokens},
  ],
  'context_max': 100000,
  'context_used': percent * 1000,
  'context_percent': percent,
};

SavedConnection _classicConnection(String id, {String? profile}) =>
    SavedConnection(
      id: id,
      label: id,
      host: 'meter.fixture',
      port: 8642,
      apiKey: 'fixture',
      gatewayProfile: profile,
    );

Session _classicSession(String id) => Session(
  id: id,
  title: 'Chat $id',
  model: 'fixture',
  source: 'api_server',
  messageCount: 1,
  isActive: true,
  preview: '',
  startedAt: 1,
);

ApiClient _emptyApiClient() => ApiClient(
  baseUrl: 'http://meter.fixture',
  apiKey: 'fixture',
  httpClient: MockClient(
    (_) async => http.Response(jsonEncode({'data': const <Object>[]}), 200),
  ),
);

DashboardClient _emptyDashboard() => DashboardClient(
  host: '10.0.0.5',
  proxied: true,
  httpClient: MockClient(
    (_) async => http.Response(
      jsonEncode({'messages': const <Object>[]}),
      200,
      headers: {'content-type': 'application/json'},
    ),
  ),
);

Widget _classicApp(Widget home) => MaterialApp(
  locale: const Locale('en'),
  theme: hermesTheme(Brightness.light),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

Widget _ngApp(
  _NgGateway gateway,
  ConnectionManager connManager,
  Widget child,
) => MaterialApp(
  locale: const Locale('en'),
  theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: NgScope(
    connManager: connManager,
    gateway: gateway,
    connections: [gateway.connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: Scaffold(body: child),
  ),
);

Future<void> _drainNg(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockChatImageRecovery();
  });

  testWidgets('context meter warns at 65% and opens its breakdown', (
    tester,
  ) async {
    const reading = UsageReading(
      contextUsed: 65000,
      contextMax: 100000,
      contextPercent: 65,
    );
    const breakdown = ContextReading(
      categories: [
        ContextCategory(id: 'system', label: 'System prompt', tokens: 2000),
      ],
      contextUsed: 65000,
      contextMax: 100000,
      contextPercent: 65,
      usable: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ComposerContextStatus(
            layout: StatusBarLayout.defaults(),
            usage: reading,
            breakdown: breakdown,
            compact: true,
            showMenu: false,
            maxHeight: 200,
            onLayout: (_) {},
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey('composer-context-meter')),
      findsOneWidget,
    );
    expect(find.text('65%'), findsOneWidget);
    expect(find.text('System prompt'), findsNothing);
    final progress = tester.widget<ContextUsageBar>(
      find.byType(ContextUsageBar),
    );
    expect(progress.value, 0.65);
    expect(
      progress.color,
      HermesTokens.of(tester.element(find.byType(ContextUsageBar))).warning,
    );

    await tester.tap(find.byKey(const ValueKey('composer-context-meter')));
    await tester.pump();
    expect(find.text('System prompt 2000'), findsOneWidget);
  });

  testWidgets('context meter stays visible when usage is not reported', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ComposerContextStatus(
            layout: StatusBarLayout.defaults(),
            usage: const UsageReading(),
            showMenu: false,
            maxHeight: 200,
            onLayout: (_) {},
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey('composer-context-meter')),
      findsOneWidget,
    );
    expect(find.text('Context'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
  });

  testWidgets(
    'narrow meter at 2.0x text scale fits without overflow and exposes expanded semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: ThemeData.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(240, 400),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: SizedBox(
                  width: 220,
                  child: ComposerContextStatus(
                    layout: StatusBarLayout.defaults(),
                    usage: const UsageReading(
                      contextUsed: 100000,
                      contextMax: 100000,
                      contextPercent: 100,
                      estimated: true,
                    ),
                    breakdown: const ContextReading(
                      categories: [
                        ContextCategory(
                          id: 'system',
                          label: 'System prompt',
                          tokens: 4000,
                        ),
                      ],
                      contextUsed: 100000,
                      contextMax: 100000,
                      contextPercent: 100,
                      estimated: true,
                      usable: true,
                    ),
                    compact: true,
                    showMenu: false,
                    maxHeight: 200,
                    onLayout: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.text('~100%'), findsOneWidget);
        final progress = tester.widget<ContextUsageBar>(
          find.byType(ContextUsageBar),
        );
        expect(
          progress.color,
          HermesTokens.of(tester.element(find.byType(ContextUsageBar))).danger,
        );

        final toggle = find.byKey(
          const ValueKey('composer-context-breakdown-toggle'),
        );
        expect(
          tester.getSemantics(toggle).flagsCollection.isExpanded,
          Tristate.isFalse,
        );
        await tester.tap(toggle);
        await tester.pump();
        expect(
          tester.getSemantics(toggle).flagsCollection.isExpanded,
          Tristate.isTrue,
        );
        expect(find.text('System prompt 4000'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    },
  );

  test(
    'NgUsage parses context_percent and ignores billing-only or negative values',
    () {
      final reported = NgUsage.parse({
        'input_tokens': 50000,
        'output_tokens': 8000,
        'context_percent': 67,
      })!;
      expect(reported.contextPercent, 67);
      expect(reported.contextUsed, isNull);
      expect(reported.contextMax, isNull);

      final billingOnly = NgUsage.parse({
        'input_tokens': 120000,
        'output_tokens': 30000,
        'context_used': -1,
        'context_max': 0,
        'context_percent': -5,
      })!;
      expect(billingOnly.contextUsed, isNull);
      expect(billingOnly.contextMax, isNull);
      expect(billingOnly.contextPercent, isNull);
    },
  );

  testWidgets(
    'Classic loads context breakdown even when model/status row starts folded',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.reset);

      final rpc = _ClassicRpc(
        handler: (method, _) async => method == 'session.context_breakdown'
            ? _breakdownPayload(70)
            : const {},
      );
      await tester.pumpWidget(
        _classicApp(
          ChatScreen(
            connection: _classicConnection('classic-folded'),
            session: _classicSession('folded-1'),
            testApiClient: _emptyApiClient(),
            testVoiceComposerAdapter: FakeVoiceComposerAdapter(),
            testComposerRpc: rpc,
          ),
        ),
      );
      await pumpChatUpdates(tester);

      // Model/status row is folded, yet the always-on meter is visible and
      // loaded its breakdown from initState.
      expect(find.byKey(const ValueKey('composer-status-menu')), findsNothing);
      expect(
        find.byKey(const ValueKey('composer-context-meter')),
        findsOneWidget,
      );
      expect(find.text('70%'), findsOneWidget);
      expect(
        rpc.calls.where((c) => c.$1 == 'session.context_breakdown'),
        isNotEmpty,
      );
    },
  );

  testWidgets(
    'Classic discards stale breakdown responses across session/profile switches and resets expansion',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final sessionAGate = Completer<Map<String, dynamic>>();
      final rpcA = _ClassicRpc(
        handler: (method, params) {
          if (method == 'session.context_breakdown') {
            return sessionAGate.future;
          }
          return Future.value(const {});
        },
      );
      final rpcB = _ClassicRpc(
        handler: (method, params) async => method == 'session.context_breakdown'
            ? _breakdownPayload(22, label: 'Session B prompt', tokens: 900)
            : const {},
      );

      final key = GlobalKey();
      await tester.pumpWidget(
        _classicApp(
          ChatScreen(
            key: key,
            connection: _classicConnection('c1', profile: 'alpha'),
            session: _classicSession('sess-a'),
            testApiClient: _emptyApiClient(),
            testVoiceComposerAdapter: FakeVoiceComposerAdapter(),
            testComposerRpc: rpcA,
          ),
        ),
      );
      await pumpChatUpdates(tester);
      // Expand breakdown on session A while its read is still in flight.
      await tester.tap(find.byKey(const ValueKey('composer-context-meter')));
      await tester.pump();

      // Switch to session B / profile beta on the same State instance.
      await tester.pumpWidget(
        _classicApp(
          ChatScreen(
            key: key,
            connection: _classicConnection('c1', profile: 'beta'),
            session: _classicSession('sess-b'),
            testApiClient: _emptyApiClient(),
            testVoiceComposerAdapter: FakeVoiceComposerAdapter(),
            testComposerRpc: rpcB,
          ),
        ),
      );
      await pumpChatUpdates(tester);

      // Late response from session A must not overwrite session B.
      sessionAGate.complete(
        _breakdownPayload(88, label: 'Stale A prompt', tokens: 9999),
      );
      await pumpChatUpdates(tester);

      expect(find.text('22%'), findsOneWidget);
      expect(find.text('88%'), findsNothing);
      expect(find.text('Stale A prompt 9999'), findsNothing);
      // Expanded state from session A did not leak onto session B.
      expect(find.text('Session B prompt 900'), findsNothing);
    },
  );

  testWidgets(
    'Classic queues turn-end refresh while a mid-turn poll is in flight',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var breakdownCalls = 0;
      final pollGate = Completer<Map<String, dynamic>>();
      final turnGate = Completer<void>();
      final rpc = _ClassicRpc(
        handler: (method, _) {
          if (method != 'session.context_breakdown') {
            return Future.value(const {});
          }
          breakdownCalls++;
          if (breakdownCalls == 1) {
            return Future.value(_breakdownPayload(15));
          }
          if (breakdownCalls == 2) {
            return pollGate.future;
          }
          return Future.value(_breakdownPayload(74));
        },
      );

      await tester.pumpWidget(
        _classicApp(
          ChatScreen(
            connection: _classicConnection('classic-inflight'),
            session: _classicSession('inflight-1'),
            testApiClient: _emptyApiClient(),
            testVoiceComposerAdapter: FakeVoiceComposerAdapter(),
            testComposerRpc: rpc,
            testRemotePromptSubmit:
                ({
                  required sessionId,
                  required text,
                  required onEvent,
                  required onSent,
                  onSubmitted,
                  clientTurnId,
                  attachments = const [],
                  confirmTruncate = false,
                  truncateBeforeRowId,
                  truncateBeforeUserOrdinal,
                  confirmEmptyTruncate = false,
                  workingDirectory,
                  model,
                  provider,
                  reasoningEffort,
                }) async {
                  onSent();
                  onEvent(StreamEvent(type: 'message.start', data: {}));
                  await turnGate.future;
                  onEvent(
                    StreamEvent(
                      type: 'message.complete',
                      data: {'text': 'done'},
                    ),
                  );
                },
          ),
        ),
      );
      await pumpChatUpdates(tester);
      expect(find.text('15%'), findsOneWidget);
      expect(breakdownCalls, 1);

      await tester.enterText(find.byKey(_classicComposerKey), 'run long turn');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump(const Duration(milliseconds: 50));

      // Trigger the 5s mid-turn poll and hold its response in flight.
      await tester.pump(const Duration(seconds: 5));
      expect(breakdownCalls, 2);

      // End the turn while poll #2 is still in flight.
      turnGate.complete();
      await pumpChatUpdates(tester);
      expect(breakdownCalls, 2);

      // Completing poll #2 triggers the queued final turn-end refresh (#3).
      pollGate.complete(_breakdownPayload(40));
      await pumpChatUpdates(tester);
      expect(breakdownCalls, 3);
      expect(find.text('74%'), findsOneWidget);
    },
  );

  testWidgets(
    'Classic stops calling session.context_breakdown on unsupported -32601 hosts and preserves reading on transient errors',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Part 1: -32601 unsupported host stops polling and skips turn-end reads.
      var unsupportedCalls = 0;
      final turnGate = Completer<void>();
      final unsupportedRpc = _ClassicRpc(
        handler: (method, _) async {
          if (method == 'session.context_breakdown') {
            unsupportedCalls++;
            throw JsonRpcError(method, 'Method not found', code: -32601);
          }
          return const {};
        },
      );

      await tester.pumpWidget(
        _classicApp(
          ChatScreen(
            connection: _classicConnection('classic-unsupported'),
            session: _classicSession('unsup-1'),
            testApiClient: _emptyApiClient(),
            testVoiceComposerAdapter: FakeVoiceComposerAdapter(),
            testComposerRpc: unsupportedRpc,
            testRemotePromptSubmit:
                ({
                  required sessionId,
                  required text,
                  required onEvent,
                  required onSent,
                  onSubmitted,
                  clientTurnId,
                  attachments = const [],
                  confirmTruncate = false,
                  truncateBeforeRowId,
                  truncateBeforeUserOrdinal,
                  confirmEmptyTruncate = false,
                  workingDirectory,
                  model,
                  provider,
                  reasoningEffort,
                }) async {
                  onSent();
                  onEvent(StreamEvent(type: 'message.start', data: {}));
                  await turnGate.future;
                  onEvent(
                    StreamEvent(type: 'message.complete', data: {'text': 'ok'}),
                  );
                },
          ),
        ),
      );
      await pumpChatUpdates(tester);
      expect(unsupportedCalls, 1);
      expect(find.text('—'), findsOneWidget);

      await tester.enterText(find.byKey(_classicComposerKey), 'hello');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump(const Duration(seconds: 12));
      turnGate.complete();
      await pumpChatUpdates(tester);
      // No polling and no post-turn retries against an unsupported host.
      expect(unsupportedCalls, 1);

      // Part 2: Transient error preserves last known 68% reading.
      var transientCalls = 0;
      final transientTurnGate = Completer<void>();
      final transientRpc = _ClassicRpc(
        handler: (method, _) async {
          if (method != 'session.context_breakdown') return const {};
          transientCalls++;
          if (transientCalls == 1) return _breakdownPayload(68);
          throw StateError('temporary network hiccup');
        },
      );
      await tester.pumpWidget(
        _classicApp(
          ChatScreen(
            key: const ValueKey('transient-chat'),
            connection: _classicConnection('classic-transient'),
            session: _classicSession('trans-1'),
            testApiClient: _emptyApiClient(),
            testVoiceComposerAdapter: FakeVoiceComposerAdapter(),
            testComposerRpc: transientRpc,
            testRemotePromptSubmit:
                ({
                  required sessionId,
                  required text,
                  required onEvent,
                  required onSent,
                  onSubmitted,
                  clientTurnId,
                  attachments = const [],
                  confirmTruncate = false,
                  truncateBeforeRowId,
                  truncateBeforeUserOrdinal,
                  confirmEmptyTruncate = false,
                  workingDirectory,
                  model,
                  provider,
                  reasoningEffort,
                }) async {
                  onSent();
                  onEvent(StreamEvent(type: 'message.start', data: {}));
                  await transientTurnGate.future;
                  onEvent(
                    StreamEvent(type: 'message.complete', data: {'text': 'ok'}),
                  );
                },
          ),
        ),
      );
      await pumpChatUpdates(tester);
      expect(find.text('68%'), findsOneWidget);

      await tester.enterText(find.byKey(_classicComposerKey), 'again');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      // Advance 25s: poll should back off after 3 consecutive errors.
      await tester.pump(const Duration(seconds: 25));
      expect(find.text('68%'), findsOneWidget);
      expect(transientCalls, 4); // 1 initial + 3 failed polls, then paused.
      transientTurnGate.complete();
      await pumpChatUpdates(tester);
      expect(find.text('68%'), findsOneWidget);
    },
  );

  testWidgets(
    'NextGen live session.usage updates meter over stale breakdown and ignores billing-only usage',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final prefs = await SharedPreferences.getInstance();
      final connManager = ConnectionManager(prefs);
      final conn = SavedConnection(
        id: 'ng-live-usage',
        label: 'Home',
        host: '10.0.0.5',
        port: 9119,
        apiKey: '',
        desktopGatewayUrl: 'http://10.0.0.5:9119',
        singleLogin: true,
        signInMethod: 'none',
        dashboardProxied: true,
        gatewayProfile: 'work',
      );
      final gateway = _NgGateway(conn, _emptyDashboard());
      var postTurn = false;
      gateway.onCall = (method, _) async {
        if (method == 'session.context_breakdown') {
          return _breakdownPayload(postTurn ? 20 : 18);
        }
        return const {};
      };
      final chat = NgChatController(gateway, sessionId: 'stored-1')
        ..runtimeId = 'rt-1';
      addTearDown(() {
        chat.dispose();
        gateway.dispose();
      });

      await tester.pumpWidget(
        _ngApp(gateway, connManager, NgChatView(chat: chat)),
      );
      await _drainNg(tester);
      expect(find.text('18%'), findsOneWidget);

      // Billing-only usage event (no context window) must not disturb 18%.
      gateway.debugEmit(
        StreamEvent(
          type: 'session.usage',
          sessionId: 'rt-1',
          data: {
            'usage': {'input_tokens': 95000, 'output_tokens': 12000},
          },
        ),
      );
      await _drainNg(tester);
      expect(find.text('18%'), findsOneWidget);

      // Live mid-turn session.usage with reported context window immediately
      // updates the meter to 72% amber even though pre-turn breakdown was 18%.
      gateway.debugEmit(
        StreamEvent(type: 'message.start', sessionId: 'rt-1', data: {}),
      );
      gateway.debugEmit(
        StreamEvent(
          type: 'session.usage',
          sessionId: 'rt-1',
          data: {
            'usage': {'context_used': 72000, 'context_max': 100000},
          },
        ),
      );
      await _drainNg(tester);
      expect(find.text('72%'), findsOneWidget);
      final progress = tester.widget<ContextUsageBar>(
        find.byType(ContextUsageBar),
      );
      expect(
        progress.color,
        HermesTokens.of(tester.element(find.byType(ContextUsageBar))).warning,
      );

      // Turn finishes (e.g. after compression): fresh breakdown 20% supersedes
      // older 72% session.usage.
      postTurn = true;
      gateway.debugEmit(
        StreamEvent(
          type: 'message.complete',
          sessionId: 'rt-1',
          data: {'text': 'done'},
        ),
      );
      await _drainNg(tester);
      expect(find.text('20%'), findsOneWidget);
    },
  );

  testWidgets(
    'NextGen discards stale breakdown on chat swap, queues turn-end refresh while in-flight, and suppresses -32601 until reconnect',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final prefs = await SharedPreferences.getInstance();
      final connManager = ConnectionManager(prefs);
      final conn = SavedConnection(
        id: 'ng-lifecycle',
        label: 'Home',
        host: '10.0.0.5',
        port: 9119,
        apiKey: '',
        desktopGatewayUrl: 'http://10.0.0.5:9119',
        singleLogin: true,
        signInMethod: 'none',
        dashboardProxied: true,
        gatewayProfile: 'work',
      );
      final gateway = _NgGateway(conn, _emptyDashboard());
      final chatAGate = Completer<Map<String, dynamic>>();
      final pollGate = Completer<Map<String, dynamic>>();
      var chatBCalls = 0;
      var failUnsupported = false;

      gateway.onCall = (method, params) async {
        if (method != 'session.context_breakdown') return const {};
        if (failUnsupported) {
          throw JsonRpcError(method, 'Method not found', code: -32601);
        }
        final sid = params['session_id']?.toString();
        if (sid == 'rt-a') return chatAGate.future;
        chatBCalls++;
        if (chatBCalls == 1) {
          return _breakdownPayload(25, label: 'Chat B prompt', tokens: 500);
        }
        if (chatBCalls == 2) return pollGate.future;
        return _breakdownPayload(66, label: 'Chat B final', tokens: 6600);
      };

      final chatA = NgChatController(gateway, sessionId: 'stored-a')
        ..runtimeId = 'rt-a';
      final chatB = NgChatController(gateway, sessionId: 'stored-b')
        ..runtimeId = 'rt-b';
      addTearDown(() {
        chatA.dispose();
        chatB.dispose();
        gateway.dispose();
      });

      final viewKey = GlobalKey();
      await tester.pumpWidget(
        _ngApp(gateway, connManager, NgChatView(key: viewKey, chat: chatA)),
      );
      await _drainNg(tester);

      // Expand on chat A, then swap widget.chat to chat B via didUpdateWidget.
      await tester.tap(find.byKey(const ValueKey('composer-context-meter')));
      await tester.pump();
      await tester.pumpWidget(
        _ngApp(gateway, connManager, NgChatView(key: viewKey, chat: chatB)),
      );
      await _drainNg(tester);

      // Late chat A response must not overwrite chat B.
      chatAGate.complete(_breakdownPayload(91, label: 'Stale A', tokens: 9100));
      await _drainNg(tester);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('91%'), findsNothing);
      expect(find.text('Chat B prompt 500'), findsNothing);

      // Start a turn on chat B, let 5s poll go in flight, end turn mid-flight.
      gateway.debugEmit(
        StreamEvent(type: 'message.start', sessionId: 'rt-b', data: {}),
      );
      await _drainNg(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(chatBCalls, 2);

      gateway.debugEmit(
        StreamEvent(
          type: 'message.complete',
          sessionId: 'rt-b',
          data: {'text': 'done'},
        ),
      );
      await _drainNg(tester);
      expect(chatBCalls, 2);

      pollGate.complete(_breakdownPayload(45));
      await _drainNg(tester);
      expect(chatBCalls, 3);
      expect(find.text('66%'), findsOneWidget);

      // Switch handler to -32601 unsupported: one probe marks socket unsupported.
      failUnsupported = true;
      final callsBeforeUnsupported = gateway.calls
          .where((c) => c.$1 == 'session.context_breakdown')
          .length;
      gateway.debugEmit(
        StreamEvent(type: 'message.start', sessionId: 'rt-b', data: {}),
      );
      await _drainNg(tester);
      gateway.debugEmit(
        StreamEvent(
          type: 'message.complete',
          sessionId: 'rt-b',
          data: {'text': 'done 2'},
        ),
      );
      await _drainNg(tester);
      expect(
        gateway.calls.where((c) => c.$1 == 'session.context_breakdown').length,
        callsBeforeUnsupported + 1,
      );

      // Another turn on the same socket makes ZERO breakdown RPCs.
      gateway.debugEmit(
        StreamEvent(type: 'message.start', sessionId: 'rt-b', data: {}),
      );
      await tester.pump(const Duration(seconds: 6));
      gateway.debugEmit(
        StreamEvent(
          type: 'message.complete',
          sessionId: 'rt-b',
          data: {'text': 'done 3'},
        ),
      );
      await _drainNg(tester);
      expect(
        gateway.calls.where((c) => c.$1 == 'session.context_breakdown').length,
        callsBeforeUnsupported + 1,
      );

      // Reconnecting with a fresh socket re-enables probing once.
      failUnsupported = false;
      gateway.current = WsClient('http://10.0.0.5:9119');
      gateway.debugEmit(
        StreamEvent(type: 'message.start', sessionId: 'rt-b', data: {}),
      );
      await _drainNg(tester);
      gateway.debugEmit(
        StreamEvent(
          type: 'message.complete',
          sessionId: 'rt-b',
          data: {'text': 'done 4'},
        ),
      );
      await _drainNg(tester);
      expect(
        gateway.calls.where((c) => c.$1 == 'session.context_breakdown').length,
        callsBeforeUnsupported + 2,
      );
      expect(find.text('66%'), findsOneWidget);
    },
  );

  testWidgets('meter uses green, amber and red context bands', (tester) async {
    for (final percent in [20, 65, 95]) {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: ThemeData.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ComposerContextStatus(
              layout: StatusBarLayout.defaults(),
              usage: UsageReading(contextPercent: percent),
              showMenu: false,
              maxHeight: 200,
              onLayout: (_) {},
            ),
          ),
        ),
      );
      final progress = tester.widget<ContextUsageBar>(
        find.byType(ContextUsageBar),
      );
      final tokens = HermesTokens.of(
        tester.element(find.byType(ContextUsageBar)),
      );
      final color = percent >= 90
          ? tokens.danger
          : percent >= 65
          ? tokens.warning
          : tokens.success;
      expect(progress.color, color, reason: '$percent% context band');
    }
  });

  testWidgets(
    'late unsupported result from old socket cannot disable replacement',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final connection = SavedConnection(
        id: 'socket-race',
        label: 'Fixture',
        host: '10.0.0.5',
        port: 9119,
        apiKey: '',
        desktopGatewayUrl: 'http://10.0.0.5:9119',
        singleLogin: true,
        signInMethod: 'none',
        dashboardProxied: true,
      );
      final gateway = _NgGateway(connection, _emptyDashboard());
      final held = Completer<Map<String, dynamic>>();
      var reads = 0;
      gateway.onCall = (method, _) async {
        if (method != 'session.context_breakdown') return const {};
        reads++;
        if (reads == 1) return held.future;
        return _breakdownPayload(31);
      };
      final chat = NgChatController(gateway, sessionId: 'stored-race')
        ..runtimeId = 'rt-race';
      addTearDown(() {
        chat.dispose();
        gateway.dispose();
      });
      await tester.pumpWidget(_ngApp(gateway, manager, NgChatView(chat: chat)));
      await _drainNg(tester);
      expect(reads, 1);
      gateway.current = WsClient('http://10.0.0.5:9119');
      gateway.debugEmit(
        StreamEvent(type: 'message.start', sessionId: 'rt-race', data: {}),
      );
      gateway.debugEmit(
        StreamEvent(
          type: 'message.complete',
          sessionId: 'rt-race',
          data: {'text': 'done'},
        ),
      );
      await _drainNg(tester);
      held.completeError(
        JsonRpcError(
          'session.context_breakdown',
          'Method not found',
          code: -32601,
        ),
      );
      await _drainNg(tester);
      expect(isContextBreakdownUnsupported(gateway.current), isFalse);
      expect(reads, 2);
      expect(find.text('31%'), findsOneWidget);
    },
  );
}
