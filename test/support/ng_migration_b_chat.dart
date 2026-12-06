import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mounts the production transcript/controller, with no copied shell or bubble.
/// History is injected only for rendering tests; transport tests supply a real
/// gateway/client and explicitly exercise its load/submit boundary instead.
class NgMigrationBChat {
  NgMigrationBChat._(
    this.prefs,
    this.gateway,
    this.chat,
    this.widgetIntentSender,
  );

  final SharedPreferences prefs;
  final NextGenGateway gateway;
  final NgChatController chat;
  final Future<void> Function(String prompt)? widgetIntentSender;

  static Future<NgMigrationBChat> create({
    NextGenGateway? gateway,
    String connectionId = 'migration-b',
    String sessionId = 'stored',
    List<Map<String, dynamic>> history = const [],
    Future<void> Function(String prompt)? widgetIntentSender,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final owner =
        gateway ??
        NextGenGateway(
          SavedConnection(
            id: connectionId,
            label: connectionId,
            host: '127.0.0.1',
            port: 9,
            apiKey: 'fixture-key',
            desktopGatewayUrl: 'http://127.0.0.1:9',
            singleLogin: true,
            signInMethod: 'none',
          ),
        );
    final chat = NgChatController(owner, sessionId: sessionId)
      ..runtimeId = 'rt-$sessionId';
    final fixture = NgMigrationBChat._(prefs, owner, chat, widgetIntentSender);
    addTearDown(() {
      chat.dispose();
      owner.dispose();
    });
    chat.debugApplyHistory(history);
    return fixture;
  }

  Widget app({
    Locale locale = const Locale('en'),
    bool use24 = false,
    double? width,
  }) => MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: nextGenTheme(Brightness.light, NextGenLook.instance),
    home: NgScope(
      connManager: ConnectionManager(prefs),
      gateway: gateway,
      connections: [gateway.connection],
      switchTo: (_) async {},
      addGateway: () async {},
      signOut: (_) async {},
      reload: () async {},
      signInAgain: () async {},
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: use24),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: NgChatView(
                  key: ObjectKey(chat),
                  chat: chat,
                  widgetIntentSender: widgetIntentSender,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> pump(WidgetTester tester, {double? width}) async {
    await tester.pumpWidget(app(width: width));
    await tester.pump(const Duration(milliseconds: 300));
  }
}
