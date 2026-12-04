// Regression (review of 8d733edd, PROBE-8): on narrow Classic (390x844) the
// chat is a route pushed over the shell. Palette navigation commands (Chats,
// Scheduled / Crons, Projects, Activity) and the tab shortcuts must pop back
// to the shell and then switch, not only switch the hidden tab underneath.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/projects_page.dart';
import 'package:hermes_android/nextgen/ui/scheduled_page.dart';
import 'package:hermes_android/nextgen/ui/insights_page.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'package:hermes_android/core/services/hermes_sign_in.dart';
import 'package:hermes_android/core/widgets/command_palette.dart';
import 'package:hermes_android/core/widgets/desktop_shortcuts.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Client _transport() => MockClient(
  (request) async => http.Response(
    jsonEncode(
      request.url.path.endsWith('/messages')
          ? {'data': <Object>[]}
          : {
              'sessions': [
                {
                  'id': 's-alpha',
                  'title': 'Alpha Investigation',
                  'model': 'gpt-test',
                  'source': 'desktop',
                  'message_count': 2,
                  'started_at': 1700000000,
                },
              ],
              'has_more': false,
            },
    ),
    200,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    HermesDeepLinkService.shared.resetForTesting();
    HermesSignInVault.resetForTesting(MemorySignInSecretStore());
    PackageInfo.setMockInitialValues(
      appName: 'Ares',
      packageName: 'com.hermesagent.hermes_android',
      version: '5.0.0-test',
      buildNumber: '5000',
      buildSignature: '',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (_) async => <Object>[],
        );
  });

  tearDown(() {
    HermesDeepLinkService.shared.resetForTesting();
    HermesSignInVault.resetForTesting();
  });

  Future<void> pumpWorkspaceWithOpenChat(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // Open the chat route the same way a cold deep link does.
    HermesDeepLinkService.shared.handleRawLink('hermes://session/s-alpha');
    final manager = ConnectionManager(await SharedPreferences.getInstance());
    await manager.saveConnection(
      'Narrow REST',
      'offline.test',
      8642,
      'fixture-key',
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NextGenHome(
          connManager: manager,
          testGatewayFactory: (c) =>
              NextGenGateway(c, restHttpClient: _transport()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NgChatView), findsOneWidget);
  }

  const destinations = {
    'Projects': NgProjectsPage,
    'Scheduled': NgScheduledPage,
    'Activity': null,
    'Search sessions': null,
  };

  for (final entry in destinations.entries) {
    final label = entry.key;
    testWidgets('narrow Classic: palette "$label" from an open chat pops back '
        'to the shell and shows it (PROBE-8)', (tester) async {
      await pumpWorkspaceWithOpenChat(tester);
      fireDesktopShortcut(DesktopShortcut.commandPalette);
      await tester.pumpAndSettle();
      expect(find.byType(CommandPalette), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(CommandPalette),
          matching: find.text(label == 'Projects' ? 'More & projects' : label),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CommandPalette), findsNothing);
      expect(
        find.byType(NgChatView),
        findsNothing,
        reason: 'the chat route must not keep covering the shell',
      );
      if (label == 'Projects') {
        await tester.tap(find.text('Projects'));
        await tester.pumpAndSettle();
      }
      if (entry.value != null) {
        expect(find.byType(entry.value!), findsOneWidget);
      }
    }, timeout: const Timeout(Duration(seconds: 45)));
  }

  testWidgets('narrow Classic: the Go to tab 3 shortcut from an open chat '
      'pops back to the shell and shows Projects', (tester) async {
    await pumpWorkspaceWithOpenChat(tester);
    fireDesktopShortcut(DesktopShortcut.tab3);
    await tester.pumpAndSettle();
    expect(find.byType(NgChatView), findsNothing);
    expect(find.byType(NgInsightsPage), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 45)));
}
