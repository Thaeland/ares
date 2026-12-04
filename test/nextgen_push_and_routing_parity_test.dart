import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/l10n/l10n.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/projects_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

SavedConnection _conn({String id = 'ng-route-1'}) => SavedConnection(
  id: id,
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
    builder: (_, inner) => NgLocalizationScope(
      child: NgScope(
        connManager: manager,
        gateway: gateway,
        connections: [gateway.connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: inner!,
      ),
    ),
    home: child,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      NextGenPreferences.reopenKey: false,
    });
    FlutterSecureStorage.setMockInitialValues({});
    HermesDeepLinkService.shared.takePendingLink();
    nextGenOngoingActivities.value = const [];
    nextGenPushHint.value = null;
  });

  testWidgets(
    'NgMainPage pops pushed sub-routes when Share or Quick Chat arrives',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final dashboard = DashboardClient.fromConnection(
        _conn(),
        httpClient: MockClient(
          (_) async => http.Response(jsonEncode({'sessions': []}), 200),
        ),
      );
      final gw = NextGenGateway(_conn(), dashboard: dashboard);
      final shareIntents = AndroidShareIntentService();
      final launchIntents = AndroidLaunchIntentService();

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gw,
          child: NgMainPage(
            coldStart: false,
            shareIntents: shareIntents,
            launchIntents: launchIntents,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Push a secondary route on top of NgMainPage (simulating Settings/More open)
      final nav = Navigator.of(tester.element(find.byType(NgMainPage)));
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('SubRouteOpen')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('SubRouteOpen'), findsOneWidget);

      // Deliver a Share payload -> must pop back to chat root and prefill
      shareIntents.pendingShare.value = const AndroidSharePayload(
        text: 'Shared snippet from another app',
      );
      await tester.pumpAndSettle();

      expect(find.text('SubRouteOpen'), findsNothing);
      expect(find.text('Shared snippet from another app'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      if (!gw.isDisposed) gw.dispose();
      await tester.pump(const Duration(seconds: 21));
    },
  );

  testWidgets(
    'NgMainPage routes /projects deep link to NgProjectsPage and preserves unknown /open prefill',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      final dashboard = DashboardClient.fromConnection(
        _conn(),
        httpClient: MockClient(
          (_) async => http.Response(jsonEncode({'sessions': []}), 200),
        ),
      );
      final gw = NextGenGateway(_conn(), dashboard: dashboard);

      await tester.pumpWidget(
        _wrapNg(
          manager: manager,
          gateway: gw,
          child: const NgMainPage(coldStart: false),
        ),
      );
      await tester.pumpAndSettle();

      // Deep link to /projects -> opens NgProjectsPage directly
      HermesDeepLinkService.shared.handleRawLink('hermes://open/projects');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(NgProjectsPage), findsOneWidget);

      // Unknown /open path with prefill -> pops sub-route and prefills composer
      HermesDeepLinkService.shared.handleRawLink(
        'hermes://open/custom-view?prefill=Draft+from+link',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(NgProjectsPage), findsNothing);
      expect(find.text('Draft from link'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      if (!gw.isDisposed) gw.dispose();
      await tester.pump(const Duration(seconds: 21));
    },
  );

  testWidgets(
    'NextGenHome publishes running chats into nextGenOngoingActivities for ongoing notifications',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      await manager.saveConnection(
        'Hermes Home',
        '192.168.1.20',
        8642,
        '',
        desktopGatewayUrl: 'http://192.168.1.20:9119',
        dashboardProxied: true,
      );
      late NextGenGateway gw;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: preferredSupportedLocales(),
          theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
          builder: (_, inner) => NgLocalizationScope(child: inner!),
          home: NextGenHome(
            connManager: manager,
            testGatewayFactory: (c) {
              gw = NextGenGateway(
                c,
                dashboard: DashboardClient.fromConnection(
                  c,
                  httpClient: MockClient(
                    (_) async => http.Response(jsonEncode({'sessions': []}), 200),
                  ),
                ),
              );
              return gw;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final chat = NgChatController(
        gw,
        sessionId: 'active-turn-1',
        title: 'Build Release',
      );
      chat.running = true;
      chat.status = 'Running tests';
      gw.noteChatActivityChanged();
      await tester.pump();

      expect(nextGenOngoingActivities.value, hasLength(1));
      expect(nextGenOngoingActivities.value.first.storedSessionId, 'active-turn-1');
      expect(nextGenOngoingActivities.value.first.title, 'Build Release');

      chat.running = false;
      gw.noteChatActivityChanged();
      await tester.pump();
      expect(nextGenOngoingActivities.value, isEmpty);

      chat.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      if (!gw.isDisposed) gw.dispose();
      await tester.pump(const Duration(seconds: 21));
    },
  );
}
