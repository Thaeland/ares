import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/local_voice_recorder.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_voice_composer_adapter.dart';
import 'fake_voice_recorder.dart';
import 'ng_migration_d2_chat.dart';
import 'ng_rpc_fixture_socket.dart';

/// Controlled HTTP and JSON-RPC boundaries. All chat state, draft ownership,
/// projection, send/upload sequencing and UI actions are production NextGen.
class NgD2ChatGateway extends NextGenGateway {
  NgD2ChatGateway({
    required SavedConnection connection,
    http.Client? historyClient,
    this.mutations,
  }) : super(
         connection,
         dashboard: DashboardClient.fromConnection(
           connection,
           httpClient:
               historyClient ??
               MockClient(
                 (_) async => http.Response('{"messages":[],"data":[]}', 200),
               ),
         ),
       );

  final ApiClient? mutations;
  late final WsClient transport = NgRpcFixtureSocket(call);
  final calls = <({String method, Map<String, dynamic> params})>[];
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? rpc;

  @override
  ApiClient get sessionApi => mutations ?? super.sessionApi;
  @override
  WsClient? get socket => transport;
  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => transport;
  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method: method, params: Map.of(params)));
    if (rpc != null) return rpc!(method, params);
    return switch (method) {
      'session.resume' => {
        'session_id': 'rt-${params['session_id']}',
        'running': false,
      },
      'session.create' => {'session_id': 'rt-new', 'stored_session_id': 'new'},
      'prompt.submit' => {'status': 'started'},
      _ => <String, dynamic>{},
    };
  }

  void event(
    String type,
    String runtime, [
    Map<String, dynamic> data = const {},
    String? turn,
  ]) => debugEmit(
    StreamEvent(type: type, sessionId: runtime, data: data, turnId: turn),
  );
}

SavedConnection ngD2ChatConnection(String id) => SavedConnection(
  id: id,
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'fixture-key',
  desktopGatewayUrl: 'http://fixture.invalid:9119',
  singleLogin: true,
  signInMethod: 'none',
  dashboardProxied: true,
);

Future<void> pumpD2Chat(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

/// Text input marks the composer dirty; dispatch only after the real button
/// rebuilds. A missing/disabled button remains a failure after a bounded wait.
Future<void> tapD2ChatSend(WidgetTester tester) async {
  final send = find.byWidgetPredicate(
    (widget) =>
        widget is IconButton &&
        widget.tooltip == 'Send' &&
        widget.onPressed != null,
  );
  await tester.pump();
  for (var i = 0; i < 20 && send.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(send, findsOneWidget, reason: 'the real Send button must enable');
  await tester.tap(send);
}

/// Keep the real dialog-exit lifecycle failure RED without letting a disposed
/// controller corrupt Flutter's element tree and the next test's build scope.
/// Check the still-mounted controller before each exit-animation frame. On
/// failure, unmount the intact tree and rethrow the original disposal exception.
Future<void> pumpD2RenameDismissal(WidgetTester tester) async {
  void listener() {}
  for (var i = 0; i < 8; i++) {
    await tester.idle();
    final fields = tester.widgetList<EditableText>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(EditableText),
      ),
    );
    for (final field in fields) {
      try {
        field.controller.addListener(listener);
        field.controller.removeListener(listener);
      } catch (error, stack) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
        Error.throwWithStackTrace(error, stack);
      }
    }
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> mountD2Chat(
  WidgetTester tester,
  NgChatController chat, {
  FakeVoiceComposerAdapter? voice,
  VoiceRecorder? recorder,
  double scale = 1,
}) async {
  await tester.pumpWidget(
    await ngMigrationD2App(
      chat.gateway,
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: NgChatView(
            key: ObjectKey(chat),
            chat: chat,
            voiceComposerAdapter: voice ?? FakeVoiceComposerAdapter(),
            voiceRecorder: recorder ?? FakeRecorder(),
          ),
        ),
      ),
    ),
  );
  await pumpD2Chat(tester);
}

class NgD2HistoryClient extends http.BaseClient {
  List<Map<String, dynamic>> rows = [];
  bool fail = false;
  int historyReads = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final messages = request.url.path.endsWith('/messages');
    if (messages) historyReads++;
    return http.StreamedResponse(
      Stream.value(
        utf8.encode(
          jsonEncode({
            'messages': messages ? rows : [],
            'data': messages ? rows : [],
          }),
        ),
      ),
      messages && fail ? 500 : 200,
      headers: {'content-type': 'application/json'},
    );
  }
}

/// Fixture receipt namespace matches the retained application's credential and
/// profile scope. No owner/controller is substituted to manufacture hydration.
String ngD2ReceiptScope(SavedConnection connection) {
  assert(connection.clientCertificate == null);
  assert(
    connection.deploymentToken == null && connection.customHeaders.isEmpty,
  );
  final credentialDigest = sha256
      .convert(
        utf8.encode(
          '${connection.apiKey}\u0000${connection.dashboardPassword ?? ''}',
        ),
      )
      .toString();
  return sha256
      .convert(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'id': connection.id,
            'host': connection.host,
            'port': connection.port,
            'https': connection.useHttps,
            'gateway_prefix': connection.gatewayPrefix,
            'profile': connection.gatewayProfile,
            'desktop_gateway_url': connection.desktopGatewayUrl,
            'dashboard_username': connection.dashboardUsername,
            'dashboard_prefix': connection.dashboardPrefix,
            'dashboard_port': connection.dashboardPort,
            'dashboard_proxied': connection.dashboardProxied,
            'credential_digest': credentialDigest,
          }),
        ),
      )
      .toString();
}
