import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/l10n/l10n.dart';
import 'package:hermes_android/core/models/session.dart';
import 'package:hermes_android/core/services/chat_density_preference.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/server_profile_switcher.dart';
import 'package:hermes_android/core/settings/settings_browser.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/nextgen/ui/settings_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestGateway extends NextGenGateway {
  _TestGateway(super.connection, http.Client httpClient)
    : super(
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: httpClient,
        ),
      );

  @override
  void start() {}
}

SavedConnection _conn({String id = 'ng-1', String? profile}) => SavedConnection(
  id: id,
  label: 'Test Gateway',
  host: '127.0.0.1',
  port: 9119,
  apiKey: '',
  singleLogin: true,
  dashboardProxied: true,
  signInMethod: 'none',
  desktopGatewayUrl: 'http://127.0.0.1:9119',
  gatewayProfile: profile,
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
    chatDensitySelection.value = ChatDensity.comfortable;
  });

  testWidgets(
    'NextGen Chat settings exposes Chat Density, Verbose Mode, and Session Sources',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final gateway = _TestGateway(
        _conn(),
        MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gateway,
          child: const NgSettingsPage(initialCategory: SettingsCategory.chat),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('settings-control-classic.chat.density')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-control-classic.chat.verbose')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-control-classic.session.sources')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NgChatView applies ChatDensity compact vs comfortable spacing live',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final gateway = _TestGateway(
        _conn(),
        MockClient((_) async => http.Response('{}', 200)),
      );
      final chat = NgChatController(gateway);
      chat.items.addAll([
        NgUserItem('u1', 'Hello compact test'),
        NgAssistantItem('a1', open: false)..text = 'Reply body',
      ]);
      addTearDown(() {
        chat.dispose();
        gateway.dispose();
      });

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gateway,
          child: NgChatView(chat: chat),
        ),
      );
      await tester.pump();

      final bubbleFinder = find.byKey(const ValueKey('ng-user-bubble-u1'));
      expect(bubbleFinder, findsOneWidget);
      final comfortablePadding =
          tester.widget<Container>(bubbleFinder).padding! as EdgeInsets;

      await ChatDensityStore(prefs).save(ChatDensity.compact);
      await tester.pump();

      final compactPadding =
          tester.widget<Container>(bubbleFinder).padding! as EdgeInsets;
      expect(compactPadding.vertical, lessThan(comfortablePadding.vertical));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NgChatView applies Verbose Mode live by expanding thinking/tools and showing token metadata',
    (tester) async {
      SharedPreferences.setMockInitialValues({'verbose_mode': false});
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final gateway = _TestGateway(
        _conn(),
        MockClient((_) async => http.Response('{}', 200)),
      );
      final chat = NgChatController(gateway);
      final assistant = NgAssistantItem('a1', open: false)
        ..text = 'Done.'
        ..reasoning = 'Detailed internal reasoning step'
        ..inputTokens = 123
        ..outputTokens = 45;
      assistant.tools.add(
        NgTool(
          id: 't1',
          name: 'read_file',
          detail: 'lib/main.dart',
          summary: 'Read 100 lines',
        ),
      );
      chat.items.add(assistant);
      addTearDown(() {
        chat.dispose();
        gateway.dispose();
      });

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gateway,
          child: NgChatView(chat: chat),
        ),
      );
      await tester.pump();

      // Default (verbose=false): thinking and tools stay collapsed.
      expect(find.text('Detailed internal reasoning step'), findsNothing);
      expect(find.text('read_file'), findsNothing);

      // Enable verbose_mode through the live settings toggle.
      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gateway,
          child: const NgSettingsPage(initialCategory: SettingsCategory.chat),
        ),
      );
      await tester.pumpAndSettle();
      final verboseSwitch = find.descendant(
        of: find.byKey(const ValueKey('settings-control-classic.chat.verbose')),
        matching: find.byType(SwitchListTile),
      );
      await tester.ensureVisible(verboseSwitch);
      await tester.tap(verboseSwitch);
      await tester.pumpAndSettle();
      expect(prefs.getBool('verbose_mode'), isTrue);

      // Return to chat: thinking & tool details are expanded automatically.
      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gateway,
          child: NgChatView(chat: chat),
        ),
      );
      await tester.pump();

      expect(find.text('Detailed internal reasoning step'), findsOneWidget);
      expect(find.textContaining('read_file'), findsWidgets);
      expect(find.byKey(const ValueKey('ng-verbose-meta-a1')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NgSessionsSidebar filters out sources excluded via Session Sources setting',
    (tester) async {
      final conn = _conn(id: 'conn-src', profile: 'work');
      final scopeKey = connectionProfileScopeKey(conn.id, conn.gatewayProfile);
      SharedPreferences.setMockInitialValues({
        'excluded_session_sources_$scopeKey': ['telegram'],
      });
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final sessionsJson = jsonEncode({
        'sessions': [
          {
            'id': 's-mobile',
            'title': 'Mobile chat',
            'model': 'gpt-5',
            'source': 'mobile',
            'message_count': 2,
            'started_at': 1700000000,
            'last_active': 1700000100,
          },
          {
            'id': 's-tg',
            'title': 'Telegram chat',
            'model': 'gpt-5',
            'source': 'telegram',
            'message_count': 2,
            'started_at': 1700000000,
            'last_active': 1700000200,
          },
        ],
        'has_more': false,
      });
      final gateway = _TestGateway(
        conn,
        MockClient((req) async {
          if (req.url.path.endsWith('/api/sessions')) {
            return http.Response(sessionsJson, 200);
          }
          return http.Response('{}', 200);
        }),
      );
      addTearDown(gateway.dispose);

      late NgSessionsModel model;
      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gateway,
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

      expect(find.text('Mobile chat'), findsOneWidget);
      expect(find.text('Telegram chat'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
