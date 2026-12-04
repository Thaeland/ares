import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_voice_composer_adapter.dart';
import 'fake_voice_recorder.dart';

typedef NgD4Call =
    Future<Map<String, dynamic>> Function(
      String method,
      Map<String, dynamic> params,
    );

/// A controlled external JSON-RPC peer for controller/view tests. It replaces
/// only the remote socket, never a NextGen controller, projection, or widget.
class NgD4ScriptedGateway extends NextGenGateway {
  factory NgD4ScriptedGateway(
    SavedConnection connection, {
    required NgD4Call onCall,
    DashboardClient? dashboard,
  }) => NgD4ScriptedGateway._(
    connection,
    WsClient(connection.desktopGatewayUrl!),
    onCall: onCall,
    dashboard: dashboard,
  );

  NgD4ScriptedGateway._(
    super.connection,
    this._socket, {
    required this.onCall,
    super.dashboard,
  });

  final NgD4Call onCall;
  final WsClient _socket;
  final List<({String method, Map<String, dynamic> params})> calls = [];

  @override
  void start() {}

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  WsClient? get socket => _socket;

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => _socket;

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final copy = Map<String, dynamic>.from(params);
    calls.add((method: method, params: copy));
    return onCall(method, copy);
  }

  Iterable<Map<String, dynamic>> paramsFor(String method) => calls
      .where((entry) => entry.method == method)
      .map((entry) => entry.params);

  void event(
    String type,
    Map<String, dynamic> data, {
    String sessionId = 'runtime',
    String? turnId,
    int? seq,
  }) {
    debugEmit(
      StreamEvent(
        type: type,
        data: data,
        sessionId: sessionId,
        turnId: turnId,
        seq: seq,
      ),
    );
  }

  @override
  void dispose() {
    _socket.close();
    super.dispose();
  }
}

class NgD4ChatHarness {
  NgD4ChatHarness({required this.gateway, required this.chat});

  final NextGenGateway gateway;
  final NgChatController chat;
  bool _disposed = false;

  static Future<NgD4ChatHarness> mount(
    WidgetTester tester, {
    required NextGenGateway gateway,
    String? sessionId,
    String title = 'Wire fixture',
    String? initialText,
    bool open = true,
  }) async {
    final chat = NgChatController(
      gateway,
      sessionId: sessionId,
      title: title,
      initialText: initialText,
    );
    final harness = NgD4ChatHarness(gateway: gateway, chat: chat);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      harness.dispose();
      await tester.pump();
    });
    if (open) await chat.open();
    await harness.remount(tester);
    return harness;
  }

  Future<void> remount(WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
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
          child: NgChatView(
            key: ObjectKey(chat),
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          ),
        ),
      ),
    );
    await pumpNgD4(tester);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    chat.dispose();
    gateway.dispose();
  }
}

const ngD4Composer = ValueKey('ng-composer-field');

Future<void> pumpNgD4(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

Finder ngD4SendButton() => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == 'Send',
);
Finder ngD4StopButton() => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == 'Stop',
);
