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

SavedConnection ngMigrationD4RestConnection({
  String id = 'ng-d4-draft',
  String host = 'draft.fixture',
  int port = 8642,
  String apiKey = 'fixture-key',
}) => SavedConnection(
  id: id,
  label: 'Draft fixture',
  host: host,
  port: port,
  apiKey: apiKey,
  singleLogin: false,
);

/// A production NextGen controller/view over the real REST chat boundary.
/// Only the external HTTP server and platform voice adapters are substituted.
class NgMigrationD4DraftChat {
  NgMigrationD4DraftChat._(this.connection, this.gateway, this.chat);

  final SavedConnection connection;
  final NextGenGateway gateway;
  final NgChatController chat;
  bool _disposed = false;

  static Future<NgMigrationD4DraftChat> create({
    required http.Client client,
    SavedConnection? connection,
    String? sessionId = 'draft-session',
    String title = 'Draft chat',
    String? initialText,
    bool open = true,
  }) async {
    final owner = connection ?? ngMigrationD4RestConnection();
    final gateway = NextGenGateway(owner, restHttpClient: client);
    final chat = NgChatController(
      gateway,
      sessionId: sessionId,
      title: title,
      initialText: initialText,
    );
    final result = NgMigrationD4DraftChat._(owner, gateway, chat);
    if (open && sessionId != null) {
      await chat.open();
    }
    return result;
  }

  Future<void> mount(WidgetTester tester) async {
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
            key: ObjectKey(chat),
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          ),
        ),
      ),
    );
    await pumpNgMigrationD4(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNgMigrationD4(tester);
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    chat.dispose();
    gateway.dispose();
  }
}

Future<void> pumpNgMigrationD4(WidgetTester tester, {int frames = 10}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}
