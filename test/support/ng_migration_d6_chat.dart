import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_voice_composer_adapter.dart';
import 'fake_voice_recorder.dart';
import 'ng_rpc_fixture_socket.dart';

typedef D6GatewayCall =
    Future<Map<String, dynamic>> Function(
      String method,
      Map<String, dynamic> params,
    );

/// A controllable transport boundary around the production NextGen gateway.
/// The controller, transcript, composer, request cards and draft writer remain
/// the real implementations; tests only substitute the remote peer.
class D6Gateway extends NextGenGateway {
  D6Gateway(
    super.connection, {
    super.dashboard,
    this.forceConnected = true,
    this.onCall,
  });

  final bool forceConnected;
  final D6GatewayCall? onCall;
  final List<(String, Map<String, dynamic>)> calls = [];
  late final WsClient _fixtureSocket = NgRpcFixtureSocket(call);

  @override
  WsClient? get socket => _fixtureSocket;

  @override
  NgConnectionState get state => forceConnected
      ? const NgConnectionState(NgConnectionPhase.connected)
      : super.state;

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async =>
      forceConnected ? _fixtureSocket : super.connected(timeout: timeout);

  @override
  void dispose() {
    _fixtureSocket.close();
    super.dispose();
  }

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final copy = Map<String, dynamic>.from(params);
    calls.add((method, copy));
    return await onCall?.call(method, copy) ?? <String, dynamic>{'ok': true};
  }

  void event(
    String type,
    Map<String, dynamic> data, {
    required String sessionId,
    String? turnId,
    int? seq,
    Map<String, dynamic> envelope = const {},
  }) {
    debugEmit(
      StreamEvent(
        type: type,
        data: data,
        sessionId: sessionId,
        turnId: turnId,
        seq: seq,
        envelope: envelope,
      ),
    );
  }

  void request({
    required String id,
    required String method,
    required String sessionId,
    required Map<String, dynamic> params,
    required bool Function(Map<String, dynamic> result) respond,
  }) {
    debugRequest(
      GatewayServerRequest.forTesting(
        id: id,
        method: method,
        params: {...params, 'session_id': sessionId},
        respond: respond,
      ),
    );
  }
}

class D6ChatFixture {
  D6ChatFixture._(this.gateway, this.chat, this.manager);

  final NextGenGateway gateway;
  final NgChatController chat;
  final ConnectionManager manager;
  bool _disposed = false;

  static Future<D6ChatFixture> mount(
    WidgetTester tester, {
    required NextGenGateway gateway,
    String? sessionId = 'stored-chat',
    String? runtimeId = 'runtime-stored-chat',
    String title = 'Owner chat',
    List<Map<String, dynamic>> history = const [],
    String? initialText,
    Key? viewKey,
    AttachmentDraftService? attachmentService,
    AndroidSharePayload? initialSharedPayload,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final manager = ConnectionManager(prefs);
    final chat = NgChatController(
      gateway,
      sessionId: sessionId,
      title: title,
      initialText: initialText,
      attachmentService: attachmentService,
    )..runtimeId = runtimeId;
    if (history.isNotEmpty) {
      chat.debugApplyHistory(history);
    }
    final fixture = D6ChatFixture._(gateway, chat, manager);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
      await tester.pump();
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(child: child!),
        home: NgScope(
          connManager: manager,
          gateway: gateway,
          connections: [gateway.connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: NgChatView(
            key: viewKey ?? ObjectKey(chat),
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
            initialSharedPayload: initialSharedPayload,
          ),
        ),
      ),
    );
    await pumpD6(tester);
    return fixture;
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

Future<void> pumpD6(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}
