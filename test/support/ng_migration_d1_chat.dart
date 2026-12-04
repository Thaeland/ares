// Production NextGen harness, derived from the existing NG composer probes.
import 'dart:async';
import 'dart:convert';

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
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hermes_android/core/services/attachment_draft_service.dart';

SavedConnection _connection() => SavedConnection(
  id: 'ng-slash-exec',
  label: 'Home',
  host: '10.0.0.5',
  port: 9119,
  apiKey: '',
  desktopGatewayUrl: 'http://10.0.0.5:9119',
  singleLogin: true,
  signInMethod: 'none',
  dashboardProxied: true,
  gatewayProfile: 'work',
);

Map<String, dynamic> _wireCatalog() => {
  'pairs': [
    ['/help', 'Show help'],
    ['/title', 'Set the chat title (usage: /title <name>)'],
    ['/background', 'Run a prompt in the background'],
    ['/undo', 'Take back the last turn'],
    ['/status', 'Show session status'],
    ['/browser', 'Connect a browser'],
    ['/model', 'Switch model'],
    ['/new', 'Start a new chat'],
    ['/stop', 'Stop the running turn'],
  ],
  'canon': {'/bg': '/background', '/reset': '/new'},
  'skills': {
    'review': {'description': 'Review a diff'},
  },
  'plugin_commands': {'deploy': 'Deploy the current build'},
};

class NgD1Call {
  const NgD1Call(this.method, this.params);
  final String method;
  final Map<String, dynamic> params;
}

typedef NgD1Handler =
    FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> params);

class NgD1Gateway extends NextGenGateway {
  NgD1Gateway(DashboardClient dashboard)
    : super(_connection(), dashboard: dashboard);

  final calls = <NgD1Call>[];
  final handlers = <String, NgD1Handler>{};

  /// The live socket; replacing it is a reconnect.
  WsClient current = WsClient('http://10.0.0.5:9119');

  /// Holds `commands.catalog` until completed (a slow catalogue).
  Completer<void>? catalogGate;

  @override
  WsClient? get socket => current;

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => current;

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add(NgD1Call(method, Map<String, dynamic>.of(params)));
    final handler = handlers[method];
    if (handler != null) return await handler(params);
    switch (method) {
      case 'commands.catalog':
        final gate = catalogGate;
        if (gate != null) await gate.future;
        return _wireCatalog();
      case 'session.create':
        return {
          'session_id': 'rt-new',
          'stored_session_id': 'stored-new',
          'info': const <String, dynamic>{},
        };
      case 'prompt.submit':
        return {'status': 'started'};
    }
    return const {};
  }

  List<NgD1Call> of(String method) =>
      calls.where((c) => c.method == method).toList();
}

class NgD1Chat {
  NgD1Chat(this.gateway, this.chat, this.historyReads);
  final NgD1Gateway gateway;
  final NgChatController chat;
  final List<Uri> historyReads;
  int newChats = 0;
}

Widget ngD1App(NgD1Chat h, ConnectionManager m) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
  home: NgScope(
    connManager: m,
    gateway: h.gateway,
    connections: [h.gateway.connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: Scaffold(
      body: NgChatView(
        chat: h.chat,
        onOpenSidebar: () {},
        onNewChat: () => h.newChats++,
      ),
    ),
  ),
);

Future<NgD1Chat> mountNgD1Chat(
  WidgetTester tester, {
  String? storedId,
  String? runtimeId,
  bool running = false,
  double textScale = 1.0,
  AttachmentDraftService? attachmentService,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final historyReads = <Uri>[];
  final httpClient = MockClient((request) async {
    if (request.url.path.contains('/messages')) {
      historyReads.add(request.url);
    }
    return http.Response(
      jsonEncode({'messages': const <Object>[]}),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  final gateway = NgD1Gateway(
    DashboardClient(host: '10.0.0.5', proxied: true, httpClient: httpClient),
  );
  final chat =
      NgChatController(
          gateway,
          sessionId: storedId,
          attachmentService: attachmentService,
        )
        ..runtimeId = runtimeId
        ..running = running;
  final h = NgD1Chat(gateway, chat, historyReads);
  addTearDown(() {
    chat.dispose();
    gateway.dispose();
  });
  if (textScale != 1.0) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  await tester.pumpWidget(ngD1App(h, ConnectionManager(prefs)));
  await tester.pump(const Duration(milliseconds: 300));
  return h;
}
