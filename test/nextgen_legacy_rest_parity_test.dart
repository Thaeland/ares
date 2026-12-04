import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/l10n/l10n.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/settings/settings_browser.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/connect_screen.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/nextgen/ui/settings_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

SavedConnection _restConn({String id = 'rest-1'}) => SavedConnection(
  id: id,
  label: 'Legacy API Server',
  host: '192.168.1.50',
  port: 8642,
  apiKey: 'sk-legacy-123',
  singleLogin: false,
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
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'NextGenGateway connects REST/API-only server via /health with Bearer apiKey instead of dashboard ws-ticket',
    () async {
      final seen = <http.Request>[];
      final mockHttp = MockClient((req) async {
        seen.add(req);
        if ((req.url.path == '/health' || req.url.path == '/api/sessions') &&
            req.url.port == 8642 &&
            req.headers['Authorization'] == 'Bearer sk-legacy-123') {
          return http.Response('{"status":"ok","data":[]}', 200);
        }
        return http.Response('unexpected ${req.url}', 404);
      });

      final gw = NextGenGateway(_restConn(), restHttpClient: mockHttp);
      addTearDown(gw.dispose);

      expect(gw.isRestOnly, isTrue);
      gw.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(gw.state.phase, NgConnectionPhase.connected);
      expect(seen.any((r) => r.url.path.contains('ws-ticket')), isFalse);
      expect(seen.any((r) => r.url.path == '/health' && r.url.port == 8642), isTrue);
    },
  );

  testWidgets(
    'NgSessionsModel lists sessions from REST API server using Bearer apiKey',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final mockHttp = MockClient((req) async {
        if (req.headers['Authorization'] != 'Bearer sk-legacy-123') {
          return http.Response('unauthorized', 401);
        }
        if (req.url.path == '/api/sessions') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'rest-sess-1',
                  'title': 'Legacy REST Chat',
                  'model': 'hermes-agent',
                  'source': 'mobile',
                  'message_count': 2,
                  'started_at': 1700000000,
                  'last_active': 1700000050,
                },
              ],
              'has_more': false,
            }),
            200,
          );
        }
        return http.Response('{"status":"ok"}', 200);
      });

      final gw = NextGenGateway(_restConn(), restHttpClient: mockHttp);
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

      expect(find.text('Legacy REST Chat'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'NgChatController loads history and streams SSE replies on REST/API-only server',
    () async {
      final sseBody = [
        'data: ${jsonEncode({'choices': [{'delta': {'content': 'Hello '}}]})}',
        '',
        'data: ${jsonEncode({'choices': [{'delta': {'content': 'from REST!'}}]})}',
        '',
        'data: [DONE]',
        '',
      ].join('\n');

      final mockHttp = MockClient.streaming((req, _) async {
        if (req.headers['Authorization'] != 'Bearer sk-legacy-123') {
          return http.StreamedResponse(
            Stream.value(utf8.encode('unauthorized')),
            401,
          );
        }
        if (req.url.path == '/api/sessions/rest-sess-1/messages') {
          final body = jsonEncode({
            'data': [
              {'role': 'user', 'content': 'Prior question'},
              {'role': 'assistant', 'content': 'Prior answer'},
            ],
          });
          return http.StreamedResponse(Stream.value(utf8.encode(body)), 200);
        }
        if (req.url.path == '/v1/chat/completions') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(sseBody)),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
      });

      final gw = NextGenGateway(_restConn(), restHttpClient: mockHttp);
      var turnFinished = false;
      final chat = NgChatController(
        gw,
        sessionId: 'rest-sess-1',
        onTurnFinished: () => turnFinished = true,
      );
      addTearDown(() {
        chat.dispose();
        gw.dispose();
      });

      await chat.open();
      expect(chat.items.whereType<NgUserItem>().first.text, 'Prior question');
      expect(chat.items.whereType<NgAssistantItem>().first.text, 'Prior answer');

      final sent = await chat.send('New REST prompt');
      expect(sent, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(turnFinished, isTrue);
      expect(chat.running, isFalse);
      expect(chat.items.whereType<NgAssistantItem>().last.text, 'Hello from REST!');
    },
  );

  testWidgets(
    'NgConnectScreen offers API Server (REST) entry and NgSettingsPage offers legacy edit controls',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: preferredSupportedLocales(),
          theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
          builder: (_, inner) => NgLocalizationScope(child: inner!),
          home: NgConnectScreen(
            connManager: manager,
            firstRun: true,
            onConnected: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ng-connect-rest-api')), findsOneWidget);

      final gw = NextGenGateway(
        _restConn(),
        restHttpClient: MockClient((_) async => http.Response('{"status":"ok"}', 200)),
      );
      addTearDown(gw.dispose);

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gw,
          child: const NgSettingsPage(
            initialCategory: SettingsCategory.connections,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ng-settings-edit-connection')), findsOneWidget);
      expect(find.byKey(const Key('ng-settings-update-api-key')), findsOneWidget);
      expect(
        find.byKey(const Key('ng-settings-dashboard-auth')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
