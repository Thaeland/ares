// NextGen wire fixture for final migration shard 6.  This mounts the real
// gateway, controller and chat view; the only substitution is a loopback
// authority server at the production REST/WebSocket boundaries.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/read_aloud.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_voice_composer_adapter.dart';
import 'strict_authority_server.dart';

typedef D6HttpHandler = Future<(int, Object?)?> Function(HttpRequest request);

class NgMigrationD6WireChat {
  NgMigrationD6WireChat._(
    this.server,
    this.connection,
    this.gateway,
    this.chat,
    this.preferences,
    this.manager,
  );

  final StrictAuthorityGateway server;
  final SavedConnection connection;
  final NextGenGateway gateway;
  final NgChatController chat;
  final SharedPreferences preferences;
  final ConnectionManager manager;
  bool _disposed = false;

  static Future<NgMigrationD6WireChat> start({
    String? sessionId = 'stored',
    String title = 'Wire fixture',
    String? profile,
    List<Map<String, dynamic>> history = const [],
    StrictHandler? handler,
    D6HttpHandler? http,
    bool open = true,
  }) async {
    final server = await StrictAuthorityGateway.start(
      handler: handler,
      http: (request) async {
        final supplied = await http?.call(request);
        if (supplied != null) return supplied;
        if (request.uri.path.endsWith('/messages')) {
          return (200, {'data': history});
        }
        if (request.uri.path == '/api/sessions') {
          return (
            200,
            {
              'data': [
                if (sessionId != null)
                  {
                    'id': sessionId,
                    'title': title,
                    'model': 'gpt-test',
                    'source': 'desktop',
                    'message_count': history.length,
                    'started_at': 1,
                  },
              ],
              'has_more': false,
            },
          );
        }
        if (request.uri.path == '/api/model/info') {
          return (200, {'model': 'gpt-test', 'provider': 'openai'});
        }
        return null;
      },
    );
    final connection = server.connection(id: 'ng-d6-wire', profile: profile);
    final gateway = NextGenGateway(connection)..start();
    await gateway.connected();
    final chat = NgChatController(gateway, sessionId: sessionId, title: title);
    if (open) await chat.open();
    final preferences = await SharedPreferences.getInstance();
    final fixture = NgMigrationD6WireChat._(
      server,
      connection,
      gateway,
      chat,
      preferences,
      ConnectionManager(preferences),
    );
    return fixture;
  }

  Widget app({
    double textScale = 1,
    Future<void> Function(String subject, String text)? shareTranscript,
    VoidCallback? onNewChat,
  }) => ngD6WireApp(
    preferences: preferences,
    gateway: gateway,
    chat: chat,
    textScale: textScale,
    shareTranscript: shareTranscript,
    onNewChat: onNewChat,
  );

  Future<void> mount(
    WidgetTester tester, {
    double textScale = 1,
    Future<void> Function(String subject, String text)? shareTranscript,
  }) async {
    await tester.pumpWidget(
      app(textScale: textScale, shareTranscript: shareTranscript),
    );
    await pumpD6Wire(tester);
  }

  Future<void> dispose([WidgetTester? tester]) async {
    if (_disposed) return;
    _disposed = true;
    if (tester == null) {
      chat.dispose();
      gateway.dispose();
      await server.close();
      return;
    }
    await tester.runAsync(() async {
      chat.dispose();
      gateway.dispose();
      await server.close();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }
}

Widget ngD6WireApp({
  required SharedPreferences preferences,
  required NextGenGateway gateway,
  required NgChatController chat,
  double textScale = 1,
  Future<void> Function(String subject, String text)? shareTranscript,
  VoidCallback? onNewChat,
  NgReadAloud Function()? readAloudFactory,
}) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: NgLocalizationScope(child: child!),
  ),
  home: NgScope(
    connManager: ConnectionManager(preferences),
    gateway: gateway,
    connections: [gateway.connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: Scaffold(
      body: NgChatView(
        key: ObjectKey(chat),
        chat: chat,
        onNewChat: onNewChat,
        readAloudFactory: readAloudFactory,
        shareTranscript: shareTranscript,
        voiceComposerAdapter: FakeVoiceComposerAdapter(),
      ),
    ),
  ),
);

Future<void> pumpD6Wire(
  WidgetTester tester, {
  bool Function()? until,
  int attempts = 120,
}) async {
  for (var i = 0; i < attempts; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    if (until?.call() ?? i >= 7) {
      // I/O can satisfy the controller predicate after the preceding frame.
      // Flush its coalesced notifier and rebuild before reading widget output.
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump();
      return;
    }
  }
  fail('NextGen wire fixture condition did not arrive');
}

Future<void> drainD6Wire(
  WidgetTester tester, {
  bool Function()? until,
  int attempts = 240,
}) async {
  for (var i = 0; i < attempts; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (until?.call() ?? i >= 12) return;
  }
  fail('NextGen wire fixture condition did not arrive');
}

Finder ngD6Composer() => find.byKey(const ValueKey('ng-composer-field'));

List<String> ngD6AssistantText(NgChatController chat) => [
  for (final item in chat.items.whereType<NgAssistantItem>()) item.text,
];

String d6Json(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);
