// `wake.detected` owner routing in the NextGen-only shell, and the one-shot request that
// carries a wake word to the chat that must answer it (Desktop
// app/contrib/wiring.tsx and store/composer.ts at b7ee21c14e). A phrase of
// profile B is answered in a fresh chat on B's saved connection; a fresh
// session is a new chat. The chat that merely heard the phrase never opens a
// microphone or starts a turn.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hermes_android/core/services/auto_speak_replies.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/wake_voice_request.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/voice_live_harness.dart';

SavedConnection _connection(String id, String? profile, {String? host}) =>
    harnessNextGenConnection(id: id).copyWith(
      gatewayProfile: profile,
      host: host,
      desktopGatewayUrl: host == null ? null : 'http://$host:9119',
    );

class _WakeShellGateway extends NextGenGateway {
  _WakeShellGateway(super.connection)
    : super(
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: MockClient(
            (_) async => http.Response('{"sessions":[]}', 200),
          ),
        ),
      );

  final calls = <String>[];

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  void start() {}

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add(method);
    return const {};
  }
}

class _WakeSecrets implements CredentialStore {
  final _values = <String, String>{};

  @override
  String? readCached(String key) => _values[key];

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

Future<void> _shellFrames(WidgetTester tester, {int count = 20}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    autoSpeakRepliesEnabled.value = false;
    WakeVoiceRequest.clear();
    WakeVoiceRequest.clock = DateTime.now;
  });

  group('WakeVoiceRequest', () {
    test('is taken once, only by its owner', () {
      WakeVoiceRequest.request(
        connectionId: 'conn-beta',
        profile: 'beta',
        freshSession: false,
      );

      expect(
        WakeVoiceRequest.take(
          connectionId: 'conn-alpha',
          profile: 'alpha',
          isNewChat: true,
        ),
        isFalse,
      );
      expect(
        WakeVoiceRequest.take(
          connectionId: 'conn-beta',
          profile: 'alpha',
          isNewChat: true,
        ),
        isFalse,
      );
      expect(
        WakeVoiceRequest.take(
          connectionId: 'conn-beta',
          profile: 'beta',
          isNewChat: false,
        ),
        isTrue,
      );
      expect(
        WakeVoiceRequest.take(
          connectionId: 'conn-beta',
          profile: 'beta',
          isNewChat: false,
        ),
        isFalse,
      );
    });

    test('a fresh-session request waits for a chat with no session yet', () {
      WakeVoiceRequest.request(
        connectionId: 'conn',
        profile: null,
        freshSession: true,
      );

      expect(
        WakeVoiceRequest.take(
          connectionId: 'conn',
          profile: 'default',
          isNewChat: false,
        ),
        isFalse,
      );
      expect(
        WakeVoiceRequest.pendingFor(connectionId: 'conn', profile: ''),
        isNotNull,
      );
      expect(
        WakeVoiceRequest.take(
          connectionId: 'conn',
          profile: ' ',
          isNewChat: true,
        ),
        isTrue,
      );
    });

    test('expires: a switch that never lands opens no microphone later', () {
      var now = DateTime(2026, 11, 26, 12);
      WakeVoiceRequest.clock = () => now;
      WakeVoiceRequest.request(
        connectionId: 'conn',
        profile: 'beta',
        freshSession: false,
      );

      now = now.add(WakeVoiceRequest.lifetime + const Duration(seconds: 1));

      expect(
        WakeVoiceRequest.take(
          connectionId: 'conn',
          profile: 'beta',
          isNewChat: true,
        ),
        isFalse,
      );
    });

    test('the owner of a profile is a saved connection on the same gateway '
        'only', () {
      final alpha = _connection('conn-alpha', 'alpha');
      final beta = _connection('conn-beta', 'beta');
      final plain = _connection('conn-plain', null);
      final far = _connection('conn-far', 'beta', host: 'elsewhere.fixture');

      expect(
        wakeConnectionForProfile(
          [alpha, far, beta],
          from: alpha,
          profile: ' beta ',
        )?.id,
        'conn-beta',
      );
      expect(
        wakeConnectionForProfile([alpha, far], from: alpha, profile: 'beta'),
        isNull,
      );
      // An unpinned connection is the gateway's `default` profile.
      expect(
        wakeConnectionForProfile(
          [alpha, plain],
          from: alpha,
          profile: 'default',
        )?.id,
        'conn-plain',
      );
      expect(wakeProfileKey(null), 'default');
      expect(wakeProfileKey('  '), 'default');
      expect(wakeProfileKey(' sol '), 'sol');
    });
  });

  group('NextGen owner handoff', () {
    testWidgets(
      'real NextGenHome switches profile and creates the fresh wake owner',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final alpha = _connection(
          'conn-alpha-shell',
          'alpha',
          host: 'wake.fixture',
        );
        final beta = _connection(
          'conn-beta-shell',
          'beta',
          host: 'wake.fixture',
        );
        await prefs.setStringList('saved_connections', [
          jsonEncode(alpha.toMap()),
          jsonEncode(beta.toMap()),
        ]);
        final manager = ConnectionManager(
          prefs,
          credentialStore: _WakeSecrets(),
        );
        final gateways = <String, _WakeShellGateway>{};
        final wakes = <String, HarnessWake>{};

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: nextGenTheme(Brightness.light, NextGenLook.instance),
            builder: (_, child) => NgLocalizationScope(child: child!),
            home: NextGenHome(
              connManager: manager,
              testGatewayFactory: (connection) {
                final profile = wakeProfileKey(connection.gatewayProfile);
                final gateway = _WakeShellGateway(connection);
                final wake = HarnessWake(
                  connectionId: connection.id,
                  profile: connection.gatewayProfile,
                );
                gateway.debugWakeWord = wake.controller;
                gateways[profile] = gateway;
                wakes[profile] = wake;
                return gateway;
              },
            ),
          ),
        );
        await _shellFrames(tester);
        final newChat = find.byKey(const Key('ng-brand-new-chat'));
        if (newChat.evaluate().isNotEmpty) {
          await tester.tap(newChat);
          await _shellFrames(tester);
        }
        expect(find.byType(NgChatView), findsOneWidget);
        expect(
          NgScope.of(tester.element(find.byType(NgChatView))).gateway.profile,
          'alpha',
        );

        wakes['alpha']!.detect(profile: 'beta');
        await _shellFrames(tester);

        final betaView = tester.widget<NgChatView>(find.byType(NgChatView));
        expect(betaView.chat.gateway.profile, 'beta');
        expect(betaView.chat.isNew, isTrue);
        expect(
          WakeVoiceRequest.pendingFor(
            connectionId: betaView.chat.gateway.connection.id,
            profile: 'beta',
          ),
          isNull,
        );
        expect(gateways['alpha']!.calls, isNot(contains('prompt.submit')));

        // Exercise the real NgMainPage.onNewChat callback too: once this
        // owner represents an existing chat, a same-profile default/fresh
        // wake must replace it with a distinct new controller that consumes
        // the one-shot request.
        final existing = betaView.chat
          ..storedId = 'beta-stored'
          ..runtimeId = 'beta-runtime';
        wakes['beta']!.detect(profile: 'beta');
        await _shellFrames(tester);
        final fresh = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
        expect(fresh, isNot(same(existing)));
        expect(fresh.isNew, isTrue);
        expect(
          WakeVoiceRequest.pendingFor(
            connectionId: fresh.gateway.connection.id,
            profile: 'beta',
          ),
          isNull,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    testWidgets("profile B's wake never starts voice or a turn in profile "
        "A's chat: the shell switches and B's fresh view answers it", (
      tester,
    ) async {
      final alpha = _connection('conn-alpha', 'alpha');
      final beta = _connection('conn-beta', 'beta');
      final wake = HarnessWake(connectionId: alpha.id, profile: 'alpha');
      addTearDown(wake.dispose);
      final alphaFixture = NextGenLiveFixture(
        gateway: HarnessGateway(alpha),
        wake: wake.controller,
        connections: [alpha, beta],
      );
      await tester.pumpWidget(await alphaFixture.app());
      await settleLive(tester);

      wake.detect(profile: 'beta');
      await settleLive(tester);

      expect(alphaFixture.conversation.starts, 0);
      expect(alphaFixture.gateway.submits, isEmpty);
      expect(alphaFixture.newChats, 0);
      expect(alphaFixture.switchedTo, [beta.id]);
      expect(
        find.byKey(const ValueKey('voice-live-inline-controls')),
        findsNothing,
      );

      // The production owner performs this handoff in NgMainPage. Recreate
      // its post-switch B view and prove only that fresh owner takes the
      // one-shot request and starts a microphone session.
      final wakeB = HarnessWake(connectionId: beta.id, profile: 'beta');
      addTearDown(wakeB.dispose);
      final betaFixture = NextGenLiveFixture(
        gateway: HarnessGateway(beta),
        wake: wakeB.controller,
        connections: [alpha, beta],
      );
      await tester.pumpWidget(
        await betaFixture.app(showing: betaFixture.freshChat),
      );
      await settleLive(tester);

      expect(betaFixture.conversation.starts, 1);
      expect(betaFixture.conversation.active, isTrue);
      expect(alphaFixture.conversation.starts, 0);
      expect(alphaFixture.gateway.submits, isEmpty);
      await unmountLive(tester);
    });

    testWidgets('with no saved connection for that profile nothing starts '
        'and the person is told which profile it was', (tester) async {
      final alpha = _connection('conn-alpha', 'alpha');
      final elsewhere = _connection(
        'conn-far',
        'beta',
        host: 'elsewhere.fixture',
      );
      final wake = HarnessWake(connectionId: alpha.id, profile: 'alpha');
      addTearDown(wake.dispose);
      final fixture = NextGenLiveFixture(
        gateway: HarnessGateway(alpha),
        wake: wake.controller,
        connections: [alpha, elsewhere],
      );
      await tester.pumpWidget(await fixture.app());
      await settleLive(tester);
      wake.calls.clear();

      wake.detect(profile: 'beta');
      await settleLive(tester);

      expect(fixture.conversation.starts, 0);
      expect(fixture.gateway.submits, isEmpty);
      expect(fixture.switchedTo, isEmpty);
      expect(find.textContaining('"beta"'), findsOneWidget);
      expect(wake.calls, contains('wake.resume'));
      await unmountLive(tester);
    });

    testWidgets('same profile, fresh session wanted: a new chat opens (as '
        '/new) and only it starts voice', (tester) async {
      final alpha = _connection('conn-alpha', 'alpha');
      final wake = HarnessWake(connectionId: alpha.id, profile: 'alpha');
      addTearDown(wake.dispose);
      final fixture = NextGenLiveFixture(
        gateway: HarnessGateway(alpha),
        wake: wake.controller,
      );
      await tester.pumpWidget(await fixture.app());
      await settleLive(tester);

      wake.detect(profile: 'alpha');
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await settleLive(tester);

      expect(fixture.newChats, 1);
      expect(fixture.conversation.starts, 0);
      expect(fixture.gateway.submits, isEmpty);

      await tester.pumpWidget(await fixture.app(showing: fixture.freshChat));
      await settleLive(tester);
      expect(fixture.conversations, hasLength(2));
      expect(fixture.conversations.first.starts, 0);
      expect(fixture.conversations.last.starts, 1);
      expect(fixture.conversations.last.active, isTrue);
      await unmountLive(tester);
    });

    testWidgets('start_new_session false answers in the open chat', (
      tester,
    ) async {
      final alpha = _connection('conn-alpha', 'alpha');
      final wake = HarnessWake(connectionId: alpha.id, profile: 'alpha');
      addTearDown(wake.dispose);
      final fixture = NextGenLiveFixture(
        gateway: HarnessGateway(alpha),
        wake: wake.controller,
      );
      await tester.pumpWidget(await fixture.app());
      await settleLive(tester);

      wake.detect(profile: 'alpha', startNewSession: false);
      await settleLive(tester);

      expect(fixture.newChats, 0);
      expect(fixture.conversation.starts, 1);
      expect(fixture.conversation.active, isTrue);
      expect(fixture.gateway.submits, isEmpty);
      await unmountLive(tester);
    });
  });
}
