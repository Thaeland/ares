// Private keyboard fixture: real HTTP history and authenticated physical WS.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';

import 'strict_authority_gateway.dart';

final _fixtures = <KeyboardWire>[];

Future<void> keyboardExpectError(
  WidgetTester tester,
  String message,
  double keyboardTop,
) async {
  final error = find.textContaining(message);
  expect(
    error,
    findsOneWidget,
    reason:
        'visible text=${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}; errors=${tester.widgetList<NgChatView>(find.byType(NgChatView)).map((v) => v.chat.error).toList()}',
  );
  final rect = tester.getRect(error);
  expect(rect.top, greaterThanOrEqualTo(0));
  expect(rect.bottom, lessThanOrEqualTo(keyboardTop + 0.5));
  expect(error.hitTestable(), findsOneWidget);
  // Full error text stays in the semantics tree, including when visually capped.
  expect(tester.widget<Text>(error).data, contains(message));
  final semantics = tester.ensureSemantics();
  try {
    await tester.pump();
    expect(tester.getSemantics(error).label, contains(message));
  } finally {
    semantics.dispose();
  }
}

void keyboardTestWidgets(String name, WidgetTesterCallback body) {
  testWidgets(name, (tester) async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      final unexpected = <String>[];
      for (final f in _fixtures.reversed) {
        f.gateway.dispose();
        await tester.runAsync(f.close);
        unexpected.addAll(f.unexpected);
      }
      _fixtures.clear();
      await tester.pump();
      HttpOverrides.global = overrides;
      expect(unexpected, isEmpty, reason: 'no unrecognized wire requests');
    }
  });
}

Future<void> keyboardUntil(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 150 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(
    ready(),
    isTrue,
    reason:
        'bounded real-wire prerequisite did not settle; requests=${_fixtures.map((f) => f.requests).toList()}; text=${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
  );
}

class KeyboardWire {
  KeyboardWire._(this.server, this.profile, this.refuseResume);
  final HttpServer server;
  final String profile;
  final bool refuseResume;
  final sockets = <WebSocket>[];
  final tickets = <String>{};
  final frames = <Map<String, dynamic>>[];
  final prompts = <Map<String, dynamic>>[];
  final histories = <String>[];
  final resumes = <String>[];
  final unexpected = <String>[];
  final requests = <String>[];
  int _ticket = 0;
  bool _closed = false;
  bool offline = false;
  late final connection = SavedConnection(
    id: 'keyboard-wire',
    label: 'Keyboard peer',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'keyboard-secret',
    gatewayProfile: profile,
    dashboardPortOverride: server.port,
    desktopGatewayUrl: 'http://127.0.0.1:${server.port}',
    singleLogin: true,
    signInMethod: 'none',
    dashboardProxied: true,
  );
  late final gateway = NextGenGateway(connection);

  static Future<KeyboardWire> start(
    WidgetTester tester,
    String profile, {
    bool refuseResume = false,
  }) async {
    final f = await tester.runAsync(() async {
      final f = KeyboardWire._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        profile,
        refuseResume,
      );
      f.server.listen(f._http);
      _fixtures.add(f);
      await f.gateway.connected();
      return f;
    });
    return f!;
  }

  Future<void> _http(HttpRequest request) async {
    requests.add('${request.method} ${request.uri}');
    final response = request.response;
    response.headers.contentType = ContentType.json;
    final path = request.uri.path;
    if (path != '/api/ws' &&
        path != '/api/auth/ws-ticket' &&
        (request.method != 'GET' ||
            request.uri.queryParameters['profile'] != profile)) {
      unexpected.add(
        'wrong HTTP method/profile ${request.method} ${request.uri}',
      );
      response.statusCode = 400;
      response.write(jsonEncode({'error': 'wrong keyboard profile'}));
      await response.close();
      return;
    }
    Object body;
    if (path == '/api/ws') {
      final offered = (request.headers.value('sec-websocket-protocol') ?? '')
          .split(',')
          .map((s) => s.trim());
      if (request.uri.hasQuery || !offered.any(tickets.remove)) {
        unexpected.add('unauthenticated websocket ${request.uri}');
        response.statusCode = 403;
        await response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (_) => 'hermes-gateway-v1',
      );
      sockets.add(socket);
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': 'gateway.ready',
            'payload': {'session_authority': true, 'replay_epoch': 'keyboard'},
          },
        }),
      );
      socket.listen(
        (raw) => _rpc(
          socket,
          Map<String, dynamic>.from(jsonDecode(raw as String) as Map),
        ),
      );
      return;
    }
    if (path == '/api/auth/ws-ticket' && request.method == 'POST') {
      if (offline) {
        response.statusCode = 503;
        response.write(jsonEncode({'error': 'Keyboard transport offline'}));
        await response.close();
        return;
      }
      final ticket = 'keyboard-${_ticket++}';
      tickets.add('hermes-gateway-ticket.$ticket');
      body = {'ticket': ticket};
    } else if (path == '/api/audio/voice-live/status') {
      body = {'available': false};
    } else if (path == '/api/plugins/kanban/board') {
      body = {'tasks': <Object>[], 'columns': <Object>[]};
    } else if (path == '/api/plugins/kanban/boards') {
      body = {'boards': <Object>[]};
    } else if (path == '/api/config') {
      body = {
        'config': {'model': 'keyboard-model', 'provider': 'keyboard-provider'},
      };
    } else if (path == '/api/sessions') {
      body = {
        'sessions': [
          if ((request.uri.queryParameters['offset'] ?? '0') == '0')
            for (final id in ['alpha', 'beta'])
              {
                'id': id,
                'title': 'Chat $id',
                'source': 'desktop',
                'started_at': 1700000000,
                'message_count': 1,
              },
        ],
        'total': 2,
      };
    } else if (RegExp(
      r'^/api/sessions/(alpha|beta)/messages$',
    ).hasMatch(path)) {
      final id = request.uri.pathSegments[2];
      histories.add(id);
      body = {
        'messages': [
          {
            'id': 1,
            'role': 'user',
            'content': 'History $profile $id',
            'timestamp': 1700000000,
          },
        ],
      };
    } else if (RegExp(r'^/api/sessions/(alpha|beta)$').hasMatch(path)) {
      body = {'id': request.uri.pathSegments.last, 'archived': false};
    } else {
      unexpected.add('${request.method} ${request.uri}');
      response.statusCode = 404;
      body = {'error': 'unknown keyboard HTTP route'};
    }
    response.write(jsonEncode(body));
    await response.close();
  }

  void _rpc(WebSocket socket, Map<String, dynamic> frame) {
    frames.add(frame);
    final method = frame['method'] as String;
    final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
    final refusal = strictAuthorityRefusal(method, params);
    Object? error = refusal;
    Object? result;
    if (refusal != null) {
      unexpected.add('invalid $method: $refusal');
    } else {
      switch (method) {
        case 'gateway.ping':
          result = {'pong': true};
        case 'client.capabilities':
          result = {'client_activity': false};
        case 'prompt.submit':
          final id = params['session_id'];
          if (id != 'runtime-alpha' && id != 'runtime-beta') {
            unexpected.add('noncanonical physical prompt target $id');
            error = {'code': -32602, 'message': 'unknown runtime target'};
          } else {
            prompts.add(params);
            result = {
              'submission_id': params['submission_id'],
              'session_id': id,
              'status': 'queued',
            };
          }
        case 'wake.status':
          result = {'available': false, 'enabled': false, 'listening': false};
        case 'session.control.read':
          result = {'control': null};
        case 'subagent.list':
          result = {'subagents': <Object>[]};
        case 'session.context_breakdown':
          error = {
            'code': -32601,
            'message': 'context breakdown not installed on keyboard peer',
          };
        case 'config.get':
          result = <String, dynamic>{};
        case 'session.resume':
          final id = params['session_id'];
          if (id != 'alpha' && id != 'beta') {
            unexpected.add('noncanonical stored target $id');
            error = {'code': -32602, 'message': 'unknown stored target'};
          } else {
            resumes.add(id as String);
            if (refuseResume) {
              error = {
                'code': -32000,
                'message': 'Keyboard attachment refused',
              };
            } else {
              result = {
                'session_id': 'runtime-$id',
                'stored_session_id': id,
                'running': false,
                'status': 'idle',
              };
            }
          }
        default:
          unexpected.add('unexpected RPC $method');
          error = {'code': -32601, 'message': 'unknown keyboard RPC $method'};
      }
    }
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': frame['id'],
        if (error != null) 'error': error else 'result': result,
      }),
    );
  }

  Future<NgChatController> attached(
    WidgetTester tester, {
    String id = 'alpha',
  }) async {
    NgChatController chat() => tester
        .widget<NgChatView>(
          find.byWidgetPredicate(
            (w) => w is NgChatView && w.chat.storedId == id,
            skipOffstage: false,
          ),
        )
        .chat;
    await keyboardUntil(
      tester,
      () =>
          resumes.contains(id) &&
          histories.contains(id) &&
          (refuseResume
              ? chat().error != null
              : chat().runtimeId == 'runtime-$id' && chat().error == null),
    );
    expect(sockets, isNotEmpty);
    expect(unexpected, isEmpty);
    expect(
      chat().error,
      refuseResume ? contains('Keyboard attachment refused') : isNull,
    );
    if (!refuseResume) expect(chat().runtimeId, 'runtime-$id');
    return chat();
  }

  void usage(String id) {
    sockets.last.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': 'session.usage',
          'session_id': 'runtime-$id',
          'payload': {
            'usage': {'context_used': 94000, 'context_max': 100000},
          },
        },
      }),
    );
  }

  Future<void> disconnect(WidgetTester tester) async {
    offline = true;
    await tester.runAsync(
      () => sockets.last.close(
        WebSocketStatus.goingAway,
        'keyboard controlled disconnect',
      ),
    );
    await keyboardUntil(tester, () => !gateway.state.isConnected);
  }

  void expectDisconnected(WidgetTester tester, double keyboardTop) {
    expect(gateway.state.isConnected, isFalse);
    final retry = find.widgetWithText(TextButton, 'Retry');
    expect(retry.hitTestable(), findsOneWidget);
    final row = find.ancestor(of: retry, matching: find.byType(Row)).first;
    final label = find.descendant(of: row, matching: find.byType(Text)).first;
    expect(tester.widget<Text>(label).data, isNotEmpty);
    final rect = tester.getRect(row);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(keyboardTop + 0.5));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
