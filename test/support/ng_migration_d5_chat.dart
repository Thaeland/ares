import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/gateway_fleet.dart';
import 'package:hermes_android/core/screens/fleet_screen.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_voice_composer_adapter.dart';
import 'ng_migration_d5_rpc.dart';
import 'ng_migration_d5_root.dart' show mockNgD5PrivatePaths;
import 'ng_migration_d5_pump.dart';

const ngD5Composer = ValueKey('ng-composer-field');
SavedConnection ngD5Connection(String id, {bool rpc = true}) => SavedConnection(
  id: id,
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  dashboardPortOverride: 8642,
  apiKey: 'fixture-key',
  desktopGatewayUrl: rpc ? 'http://fixture.invalid:8642' : null,
);

/// Production controller and view; only HTTP/RPC responses are controlled.
class NgD5ChatFixture {
  NgD5ChatFixture(this.gateway, this.chat);
  final NextGenGateway gateway;
  final NgChatController chat;
  bool _disposed = false;
  void disposeChat() {
    if (!_disposed) {
      _disposed = true;
      chat.dispose();
    }
  }

  static Future<NgD5ChatFixture> mount(
    WidgetTester tester, {
    String id = 'ng-d5-chat',
    String? sessionId = 'stored',
    Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? rpc,
    http.Client? rest,
    AttachmentDraftService? attachments,
    String? initialText,
    String? cwd,
  }) async {
    mockNgD5PrivatePaths(tester);
    final connection = ngD5Connection(id, rpc: rest == null);
    final dashboard = DashboardClient.fromConnection(
      connection,
      httpClient: MockClient(
        (_) async => http.Response('{"messages":[],"data":[]}', 200),
      ),
    );
    final NextGenGateway gateway = rest != null
        ? NgD5RestGateway(connection, client: rest, dashboard: dashboard)
        : NgD5RpcGateway(
            connection,
            dashboard: dashboard,
            respond: (method, params) async {
              if (rpc != null) return rpc(method, params);
              return ngD5RpcReply(method, params);
            },
          );
    final chat = NgChatController(
      gateway,
      sessionId: sessionId,
      attachmentService: attachments,
      initialText: initialText,
      workingDirectory: cwd,
    );
    if (sessionId != null && rest == null) chat.runtimeId = 'runtime';
    final fixture = NgD5ChatFixture(gateway, chat);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.disposeChat();
      gateway.dispose();
      await pumpNgD5(tester);
    });
    await mountNgD5Widget(
      tester,
      gateway,
      NgChatView(chat: chat, voiceComposerAdapter: FakeVoiceComposerAdapter()),
    );
    return fixture;
  }
}

Map<String, dynamic> ngD5RpcReply(String method, Map<String, dynamic> params) =>
    switch (method) {
      'session.create' || 'session.resume' => {
        'session_id': 'runtime',
        'stored_session_id': 'stored',
        'running': false,
      },
      'file.attach' => {
        'attached': true,
        'ref_text': '@file:/gateway/${params['name']}',
      },
      'image.attach_bytes' => {'attached': true, 'path': '/gateway/image.png'},
      'config.get' => {'config': <String, dynamic>{}},
      _ => {'ok': true},
    };
Future<void> mountNgD5Widget(
  WidgetTester tester,
  NextGenGateway gateway,
  Widget child, {
  Locale? locale,
  Brightness brightness = Brightness.light,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final manager = ConnectionManager(prefs);
  final fleet = GatewayFleet(manager);
  addTearDown(fleet.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(brightness, NextGenLook.instance),
      builder: (_, child) => NgLocalizationScope(
        child: NgScope(
          connManager: manager,
          gateway: gateway,
          connections: [gateway.connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: FleetScope(fleet: fleet, child: child!),
        ),
      ),
      home: Scaffold(body: child),
    ),
  );
  await pumpNgD5(tester);
}

String ngD5Draft(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(ngD5Composer)).controller!.text;
