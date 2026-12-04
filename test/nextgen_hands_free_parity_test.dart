import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/l10n/l10n.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hands_free_preference.dart';
import 'package:hermes_android/core/services/hands_free_voice_platform.dart';
import 'package:hermes_android/core/settings/settings_browser.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/settings_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/settings_fixture.dart';

class _FakeHandsFreePlatform implements HandsFreeVoicePlatform {
  final _events = StreamController<VoicePlatformEvent>.broadcast();
  int startCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;
  int _seq = 0;

  @override
  Stream<VoicePlatformEvent> get events => _events.stream;

  @override
  Future<VoiceCapabilities> capabilities() async => const VoiceCapabilities(
    androidApi: 34,
    recordPermissionGranted: true,
    sttAvailable: true,
    onDeviceSttAvailable: true,
    wakeAssetsPresent: true,
    wakeSupportedAbi: true,
  );

  @override
  Future<bool> requestRecordPermission() async => true;

  @override
  Future<void> armWake({
    required String ownerId,
    required int generation,
    required String armId,
  }) async {
    startCalls++;
    _events.add(
      VoicePlatformEvent(
        ownerId: ownerId,
        generation: generation,
        seq: ++_seq,
        operationId: armId,
        type: VoicePlatformEventType.wakeArmed,
      ),
    );
  }

  @override
  Future<void> recognizeOnce({
    required String ownerId,
    required int generation,
    required String requestId,
    required VoiceRecognitionPurpose purpose,
    required String? localeId,
    required int listenForMs,
    required int pauseForMs,
    required int? noSpeechTimeoutMs,
  }) async {
    startCalls++;
    _events.add(
      VoicePlatformEvent(
        ownerId: ownerId,
        generation: generation,
        seq: ++_seq,
        operationId: requestId,
        type: VoicePlatformEventType.recognitionReady,
        purpose: purpose,
      ),
    );
  }

  @override
  Future<void> finishRecognition({
    required String ownerId,
    required int generation,
    required String requestId,
  }) async {
    stopCalls++;
  }

  @override
  Future<void> cancelRecognition({
    required String ownerId,
    required int generation,
    required String requestId,
  }) async {
    cancelCalls++;
  }

  @override
  Future<void> stop({
    required String ownerId,
    required int generation,
    required String reason,
  }) async {
    cancelCalls++;
    _events.add(
      VoicePlatformEvent(
        ownerId: ownerId,
        generation: generation,
        seq: ++_seq,
        operationId: 'stop-$_seq',
        type: VoicePlatformEventType.stopped,
        reason: reason,
      ),
    );
  }

  void dispose() {
    unawaited(_events.close());
  }
}

class _TestGateway extends NextGenGateway {
  _TestGateway(super.connection)
    : super(
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
      );

  @override
  void start() {}
}

SavedConnection _conn() => SavedConnection(
  id: 'ng-hf',
  label: 'Test Gateway',
  host: '127.0.0.1',
  port: 9119,
  apiKey: '',
  singleLogin: true,
  dashboardProxied: true,
  signInMethod: 'none',
  desktopGatewayUrl: 'http://127.0.0.1:9119',
);

Widget _wrapNg({
  required ConnectionManager manager,
  required NextGenGateway gateway,
  required Widget child,
}) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: preferredSupportedLocales(),
    theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
    builder: (_, inner) => NgLocalizationScope(child: inner!),
    home: NgScope(
      connManager: manager,
      gateway: gateway,
      connections: [gateway.connection],
      switchTo: (_) async {},
      addGateway: () async {},
      signOut: (_) async {},
      reload: () async {},
      signInAgain: () async {},
      child: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SettingsFixture.platforms();
    handsFreeEnabled.value = true;
  });

  testWidgets(
    'NextGen Voice settings exposes hands-free toggle and persists preference',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final gateway = _TestGateway(_conn());
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gateway,
          child: const NgSettingsPage(initialCategory: SettingsCategory.voice),
        ),
      );
      await tester.pumpAndSettle();

      final control = find.byKey(
        const ValueKey('settings-control-classic.voice.handsfree'),
      );
      expect(control, findsOneWidget);

      final toggle = find.descendant(
        of: control,
        matching: find.byType(SwitchListTile),
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(handsFreeEnabled.value, isFalse);
      expect(prefs.getBool(HandsFreePreferenceStore.storageKey), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NgChatView wires hands-free voice controls and revokes consent when disabled',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final gateway = _TestGateway(_conn());
      final chat = NgChatController(gateway);
      final platform = _FakeHandsFreePlatform();
      addTearDown(() {
        platform.dispose();
        chat.dispose();
        if (!gateway.isDisposed) gateway.dispose();
      });

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gateway,
          child: NgChatView(chat: chat, handsFreePlatform: platform),
        ),
      );
      await tester.pump();

      final btn = find.byKey(const Key('hands-free-composer-button'));
      expect(btn, findsOneWidget);

      await tester.tap(btn);
      await tester.pumpAndSettle();

      // Disclosure dialog confirms user consent before capture starts.
      expect(platform.startCalls, 0);
      await tester.tap(find.byKey(const Key('hands-free-confirm-start')));
      await tester.pumpAndSettle();

      expect(platform.startCalls, 1);
      expect(find.byKey(const Key('hands-free-state')), findsOneWidget);
      expect(find.byKey(const Key('hands-free-stop')), findsOneWidget);

      // Disabling in Settings revokes active hands-free and hides the button.
      await HandsFreePreferenceStore.setEnabled(false);
      await tester.pumpAndSettle();

      expect(platform.cancelCalls, greaterThanOrEqualTo(1));
      expect(find.byKey(const Key('hands-free-composer-button')), findsNothing);
      expect(find.byKey(const Key('hands-free-stop')), findsNothing);

      // Re-enabling restores the button without auto-starting capture.
      await HandsFreePreferenceStore.setEnabled(true);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('hands-free-composer-button')), findsOneWidget);
      expect(platform.startCalls, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      gateway.dispose();
      await tester.pump(const Duration(seconds: 21));
    },
  );
}
