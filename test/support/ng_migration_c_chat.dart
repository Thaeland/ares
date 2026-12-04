// Shard C mounts production NextGen controllers/views, never a Classic adapter.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/remote_files_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_voice_composer_adapter.dart';

// Read-only transcript fixture: only transport/files are substituted. Rendering,
// request ownership, history projection and tap actions remain production code.
class NgMigrationCTranscriptGateway extends NextGenGateway {
  NgMigrationCTranscriptGateway(this.files)
    : super(
        SavedConnection(
          id: 'ng-c-transcript',
          label: 'Transcript fixture',
          host: 'fixture.invalid',
          port: 9119,
          apiKey: 'fixture-key',
          desktopGatewayUrl: 'http://fixture.invalid:9119',
          singleLogin: true,
          signInMethod: 'none',
        ),
      );

  final RemoteFilesClient files;

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async => {};

  @override
  RemoteFilesClient createFilesClient({
    String? sessionId,
    int? maxDownloadBytes,
  }) => files;
}

class NgMigrationCChat {
  NgMigrationCChat({
    required SavedConnection connection,
    String? sessionId,
    String title = 'Fixture',
    http.Client? restClient,
  }) : gateway = NextGenGateway(connection, restHttpClient: restClient) {
    chat = NgChatController(gateway, sessionId: sessionId, title: title);
  }

  NgMigrationCChat.withGateway(
    this.gateway, {
    String? sessionId,
    String title = 'Fixture',
  }) {
    chat = NgChatController(gateway, sessionId: sessionId, title: title);
  }

  final NextGenGateway gateway;
  late final NgChatController chat;

  Future<void> pump(WidgetTester tester, {Locale? locale}) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: NgScope(
          gateway: gateway,
          connManager: ConnectionManager(prefs),
          connections: [gateway.connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: NgChatView(
            key: ObjectKey(chat),
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  void dispose() {
    chat.dispose();
    gateway.dispose();
  }
}
