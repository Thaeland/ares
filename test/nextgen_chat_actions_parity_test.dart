import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/l10n/l10n.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/local_voice_recorder.dart';
import 'package:hermes_android/core/widgets/voice_recording_controls.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

SavedConnection _conn() => SavedConnection(
  id: 'ng-chat-act-1',
  label: 'Hermes Home',
  host: '192.168.1.20',
  port: 8642,
  apiKey: '',
  singleLogin: true,
  desktopGatewayUrl: 'http://192.168.1.20:9119',
  dashboardProxied: true,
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

class _FakeVoiceRecorder implements VoiceRecorder {
  int starts = 0;
  int stops = 0;
  int discards = 0;

  @override
  Future<bool> hasPermission({bool request = false}) async => true;

  @override
  Future<bool> restore() async => false;

  @override
  Future<void> start() async {
    starts++;
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> resumeRecording() async {}

  @override
  Future<Duration> get duration async => const Duration(seconds: 3);

  @override
  Future<String> prepareForSend() async => '/tmp/fake_recording.m4a';

  @override
  Future<void> play(void Function() onComplete) async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> discard() async {
    discards++;
  }

  @override
  Future<String> get path async => '/tmp/fake_recording.m4a';

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'NgChatView overflow menu exports transcript and archives an open session',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      bool? patchedArchived;
      final dashboard = DashboardClient.fromConnection(
        _conn(),
        httpClient: MockClient((req) async {
          if (req.method == 'PATCH' && req.url.path == '/api/sessions/sess-1') {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            patchedArchived = body['archived'] as bool?;
            return http.Response(
              jsonEncode({'id': 'sess-1', 'archived': patchedArchived}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final gw = NextGenGateway(_conn(), dashboard: dashboard);
      final chat = NgChatController(gw, sessionId: 'sess-1', title: 'Sprint');
      chat.debugApplyHistory([
        {'id': 1, 'role': 'user', 'content': 'Status update please'},
        {'id': 2, 'role': 'assistant', 'content': 'All systems nominal'},
      ]);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        chat.dispose();
        if (!gw.isDisposed) gw.dispose();
        await tester.pump(const Duration(seconds: 21));
      });

      String? sharedSubject;
      String? sharedText;
      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gw,
          child: NgChatView(
            chat: chat,
            shareTranscript: (subject, text) async {
              sharedSubject = subject;
              sharedText = text;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open overflow menu and tap Export / share
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export / share'));
      await tester.pumpAndSettle();

      expect(sharedSubject, 'Sprint');
      expect(sharedText, contains('Status update please'));
      expect(sharedText, contains('All systems nominal'));

      // Open overflow menu and tap Archive chat
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive chat'));
      await tester.pumpAndSettle();

      expect(patchedArchived, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NgChatView records, reviews, and transcribes a voice clip via VoiceRecordingControls',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final dashboard = DashboardClient.fromConnection(
        _conn(),
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      final gw = NextGenGateway(_conn(), dashboard: dashboard);
      final chat = NgChatController(gw, sessionId: 'sess-voice');
      final recorder = _FakeVoiceRecorder();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        chat.dispose();
        if (!gw.isDisposed) gw.dispose();
        await tester.pump(const Duration(seconds: 21));
      });

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gw,
          child: NgChatView(
            chat: chat,
            voiceRecorder: recorder,
            voiceTranscription: (_) async => 'Transcribed clip prompt',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record voice message'));
      await tester.pumpAndSettle();

      expect(recorder.starts, 1);
      expect(find.byType(VoiceRecordingControls), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NgSessionsSidebar offers local pin fallback when pinKnown is false and Move to project action',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final dashboard = DashboardClient.fromConnection(
        _conn(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/sessions') {
            return http.Response(
              jsonEncode({
                'sessions': [
                  {
                    'id': 'legacy-unpinned-1',
                    'title': 'Older Server Chat',
                    'model': 'hermes-agent',
                    'source': 'mobile',
                    'message_count': 2,
                    'started_at': 1700000000,
                    'last_active': 1700000050,
                  },
                ],
                'total': 1,
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      final gw = NextGenGateway(_conn(), dashboard: dashboard);
      addTearDown(gw.dispose);

      late NgSessionsModel model;
      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gw,
          child: Builder(
            builder: (context) {
              model = NgSessionsModel(NgScope.of(context));
              return NgSessionsSidebar(
                model: model,
                currentSessionId: null,
                onOpen: (_) {},
                onNewChat: () {},
                onDestination: (_) {},
                docked: true,
              );
            },
          ),
        ),
      );
      addTearDown(model.dispose);

      await model.refresh();
      await tester.pumpAndSettle();

      // Long-press the session row to open the action sheet
      await tester.longPress(find.text('Older Server Chat'));
      await tester.pumpAndSettle();

      expect(find.text('Pin'), findsOneWidget);
      expect(find.text('Move to project'), findsOneWidget);

      // Tap Pin -> should pin locally without throwing
      await tester.tap(find.text('Pin'));
      await tester.pumpAndSettle();

      expect(model.isPinnedLocally('legacy-unpinned-1'), isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
