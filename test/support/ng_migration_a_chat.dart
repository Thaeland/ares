import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_voice_composer_adapter.dart';
import 'fake_voice_recorder.dart';

/// Real NextGen REST boundary: no replacement shell or intercepted send path.
class NgMigrationAChat {
  NgMigrationAChat(this.gateway, this.chat);
  final NextGenGateway gateway;
  final NgChatController chat;
  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    chat.dispose();
    gateway.dispose();
  }

  static Future<NgMigrationAChat> mount(
    WidgetTester tester, {
    required SavedConnection connection,
    required http.Client client,
    required String sessionId,
  }) async {
    final gateway = NextGenGateway(connection, restHttpClient: client);
    final chat = NgChatController(gateway, sessionId: sessionId);
    final fixture = NgMigrationAChat(gateway, chat);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
      await tester.pump(const Duration(seconds: 21));
    });
    await chat.open();
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(child: child!),
        home: NgScope(
          connManager: ConnectionManager(prefs),
          gateway: gateway,
          connections: [connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: NgChatView(
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          ),
        ),
      ),
    );
    await pumpNgMigrationA(tester);
    return fixture;
  }
}

Future<void> pumpNgMigrationA(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}
