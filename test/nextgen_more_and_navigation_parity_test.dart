import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/l10n/l10n.dart';
import 'package:hermes_android/core/screens/cron_screen.dart';
import 'package:hermes_android/core/services/chat_space_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/widgets/projects_pane.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/projects_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

SavedConnection _conn() => SavedConnection(
  id: 'ng-more-1',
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'CronScreen delegates cron run tap to onOpenSession instead of Classic ChatScreen',
    (tester) async {
      final mockHttp = MockClient((req) async {
        if (req.url.path == '/api/cron/jobs') {
          return http.Response(
            jsonEncode([
              {
                'id': 'job-1',
                'name': 'Daily Summary',
                'prompt': 'Summarize logs',
                'schedule': '0 9 * * *',
                'state': 'active',
                'enabled': true,
              },
            ]),
            200,
          );
        }
        if (req.url.path == '/api/cron/jobs/job-1/runs') {
          return http.Response(
            jsonEncode({
              'runs': [
                {
                  'id': 'cron_job-1_1700000000',
                  'title': 'Daily Summary Run',
                  'model': 'hermes-agent',
                  'source': 'cron',
                  'message_count': 2,
                  'started_at': 1700000000,
                  'last_active': 1700000050,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      Session? opened;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: preferredSupportedLocales(),
          theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
          home: CronScreen(
            connection: _conn(),
            testDashboardHttpClient: mockHttp,
            onOpenSession: (s) => opened = s,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Expand runs for job-1
      await tester.tap(find.text('Daily Summary'));
      await tester.pumpAndSettle();

      expect(find.text('Daily Summary Run'), findsOneWidget);
      await tester.tap(find.text('Daily Summary Run'));
      await tester.pumpAndSettle();

      expect(opened?.id, 'cron_job-1_1700000000');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NgMorePage exposes provider usage screens and Open the Hermes Dashboard link',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final dashboard = DashboardClient.fromConnection(
        _conn(),
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      final gw = NextGenGateway(_conn(), dashboard: dashboard);
      addTearDown(gw.dispose);

      String? launchedUrl;
      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gw,
          child: NgMorePage(
            onOpenSession: (_) {},
            onOpenDashboard: (url) async => launchedUrl = url,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('OpenRouter'),
        300,
        scrollable: list,
      );
      expect(find.text('OpenRouter'), findsOneWidget);
      expect(find.text('OpenAI'), findsOneWidget);
      expect(find.text('Claude (Anthropic)'), findsOneWidget);
      expect(find.text('DeepSeek'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('ng-more-open-dashboard')),
        300,
        scrollable: list,
      );
      await tester.tap(find.byKey(const Key('ng-more-open-dashboard')));
      await tester.pumpAndSettle();

      expect(launchedUrl, isNotNull);
      expect(launchedUrl, contains('192.168.1.20:9119'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NgProjectsPage wires ChatSpaceStore into ProjectsPane for legacy Spaces migration',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final dashboard = DashboardClient.fromConnection(
        _conn(),
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      final gw = NextGenGateway(_conn(), dashboard: dashboard);

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gw,
          child: NgProjectsPage(
            onOpenSession: (_) {},
            onNewProjectChat: (_) {},
          ),
        ),
      );
      await tester.pump();

      final pane = tester.widget<ProjectsPane>(find.byType(ProjectsPane));
      expect(pane.spaceStore, isA<ChatSpaceStore>());
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      if (!gw.isDisposed) gw.dispose();
      await tester.pump(const Duration(seconds: 21));
    },
  );
}
