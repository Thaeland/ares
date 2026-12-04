// A hermes:// prefill for an existing chat never replaces the user's unsent
// draft (review of 8d733edd, "also" gap): it is appended after it, whether the
// chat is already open or only has a saved draft. Nothing is sent.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/ng_migration_d5_rpc.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'package:hermes_android/core/services/hermes_sign_in.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('appendComposerPrefill', () {
    test('an empty composer takes the prefill as is', () {
      expect(appendComposerPrefill('', 'From link'), 'From link');
      expect(appendComposerPrefill('  \n', 'From link'), 'From link');
    });
    test('a draft keeps its text and gets the prefill after it', () {
      expect(
        appendComposerPrefill('My draft', 'From link'),
        'My draft\n\nFrom link',
      );
      expect(
        appendComposerPrefill('My draft\n\n', 'From link'),
        'My draft\n\nFrom link',
      );
    });
    test('the same link opened twice does not repeat the prefill', () {
      expect(
        appendComposerPrefill('My draft\n\nFrom link', 'From link'),
        'My draft\n\nFrom link',
      );
    });
  });

  group('NextGen REST root', () {
    final posts = <String>[];

    setUp(() {
      posts.clear();
      SharedPreferences.setMockInitialValues({});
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

    Future<void> pumpShell(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      final connection = SavedConnection(
        id: 'nextgen-draft',
        label: 'Phone',
        host: 'offline.test',
        port: 8642,
        apiKey: 'fixture-key',
      );
      final client = MockClient((req) async {
        if (req.method == 'POST') posts.add(req.url.path);
        final rows = [
          {
            'id': 's-alpha',
            'title': 'Alpha Investigation',
            'source': 'desktop',
            'model': 'gpt-test',
            'message_count': 2,
            'started_at': 1700000000,
          },
        ];
        return http.Response(
          jsonEncode(
            req.url.path.endsWith('/messages')
                ? {'data': <Object>[]}
                : req.url.path.endsWith('/s-alpha')
                ? {'session': rows.single}
                : {'data': rows, 'has_more': false},
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final gateway = NgD5RestGateway(connection, client: client);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        gateway.dispose();
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 21));
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: nextGenTheme(Brightness.light, NextGenLook.instance),
          builder: (_, child) => NgLocalizationScope(
            child: NgScope(
              connManager: ConnectionManager(prefs),
              gateway: gateway,
              connections: [connection],
              switchTo: (_) async {},
              addGateway: () async {},
              signOut: (_) async {},
              reload: () async {},
              signInAgain: () async {},
              child: child!,
            ),
          ),
          home: const NgMainPage(coldStart: false),
        ),
      );
      await tester.pumpAndSettle();
    }

    String composerText(WidgetTester tester) => tester
        .widget<TextField>(find.byKey(const Key('ng-composer-field')))
        .controller!
        .text;

    testWidgets('a link for the open chat appends to its live draft in the '
        'same chat', (tester) async {
      HermesDeepLinkService.shared.handleRawLink('hermes://session/s-alpha');
      await pumpShell(tester);
      expect(find.byType(NgChatView), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('ng-composer-field')),
        'My unsent draft',
      );
      await tester.pump();

      HermesDeepLinkService.shared.handleRawLink(
        'hermes://session/s-alpha?prefill=From+the+link',
      );
      await tester.pumpAndSettle();

      expect(find.byType(NgChatView), findsOneWidget, reason: 'no 2nd copy');
      expect(composerText(tester), 'My unsent draft\n\nFrom the link');
      expect(posts, isEmpty, reason: 'a link never sends');
    });

    testWidgets('a link for a chat with a saved draft opens it with the '
        'prefill after the draft', (tester) async {
      HermesDeepLinkService.shared.handleRawLink('hermes://session/s-alpha');
      await pumpShell(tester);
      await tester.enterText(
        find.byKey(const Key('ng-composer-field')),
        'Saved draft',
      );
      await tester.pump();
      // Leave the chat; its draft is kept.
      await tester.tap(find.byTooltip('New chat').first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.isNew,
        isTrue,
        reason: 'the saved chat left the active root',
      );

      HermesDeepLinkService.shared.handleRawLink(
        'hermes://session/s-alpha?prefill=From+the+link',
      );
      await tester.pumpAndSettle();

      expect(find.byType(NgChatView), findsOneWidget);
      expect(composerText(tester), 'Saved draft\n\nFrom the link');
      expect(posts, isEmpty, reason: 'a link never sends');
    });
  });
}
