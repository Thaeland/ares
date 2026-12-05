// Private keyboard fixture: real HTTP history and authenticated physical WS.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';

import 'strict_authority_gateway.dart';

final _fixtures = <ErrorDetailsWire>[];

void errorDetailsTestWidgets(String name, WidgetTesterCallback body) {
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

Future<void> detailsUntil(WidgetTester tester, bool Function() ready) async {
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

class ErrorDetailsWire {
  ErrorDetailsWire._(this.server, this.profile, this.refuseResume);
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
  Completer<void>? holdModel;
  bool modelEntered = false;
  bool confirmModel = false;
  bool deferModel = false;
  Completer<void>? holdInventory;
  int revision = 1;
  int _ticket = 0;
  bool _closed = false;
  bool offline = false;
  late final connection = SavedConnection(
    id: 'error-details-$profile',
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

  static Future<ErrorDetailsWire> start(
    WidgetTester tester,
    String profile, {
    bool refuseResume = false,
  }) async {
    final f = await tester.runAsync(() async {
      final f = ErrorDetailsWire._(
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
        path != '/openapi.json' &&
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
    } else if (path == '/openapi.json') {
      body = {'paths': <String, dynamic>{}};
    } else if (path == '/api/model/options') {
      await holdInventory?.future;
      body = {
        'providers': [
          {
            'slug': 'test-provider',
            'name': 'Test provider',
            'models': ['test-model'],
          },
        ],
      };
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

  Future<void> _rpc(WebSocket socket, Map<String, dynamic> frame) async {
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
        case 'session.history':
          result = {
            'messages': [
              {'role': 'user', 'text': 'History $profile alpha', 'row_id': 1},
            ],
          };
        case 'session.control.read':
          result = {'control': null};
        case 'subagent.list':
          result = {'subagents': <Object>[]};
        case 'session.context_breakdown':
          error = {
            'code': -32601,
            'message': 'context breakdown not installed on keyboard peer',
          };
        case 'config.set':
          if (params['session_id'] != 'runtime-alpha' ||
              !['model', 'reasoning'].contains(params['key'])) {
            unexpected.add('wrong model switch owner $params');
          }
          modelEntered = true;
          await holdModel?.future;
          result = {'status': 'ok', 'model': 'test-model'};
        case 'config.get':
          result = <String, dynamic>{};
        case 'session.mutate':
          final payload = params['payload'] as Map?;
          final model =
              params['operation'] == 'model' &&
              payload?['model'] == 'test-model' &&
              payload?['provider'] == 'test-provider';
          final rewind =
              params['operation'] == 'rewind' &&
              payload?['target_message_id'] == 1;
          final reasoning =
              params['operation'] == 'reasoning' && payload?['effort'] == 'low';
          if (params['session_id'] != 'runtime-alpha' ||
              params['expected_revision'] != revision ||
              params['expected_generation'] != 1 ||
              !(model || rewind || reasoning)) {
            unexpected.add('invalid recovery mutation $params');
            error = {'code': -32602, 'message': 'invalid recovery mutation'};
          } else {
            if (model) {
              modelEntered = true;
              await holdModel?.future;
            }
            result = {
              'session_id': 'runtime-alpha',
              'revision': model && confirmModel && payload?['confirm'] == null
                  ? revision
                  : ++revision,
              'execution_generation': 1,
              'status': model && confirmModel && payload?['confirm'] == null
                  ? 'confirmation_required'
                  : (deferModel ? 'deferred' : 'ok'),
              if (model && confirmModel && payload?['confirm'] == null) ...{
                'confirm': 'real-peer-confirmation',
                'confirm_message': 'Confirm peer model change',
              },
              if (model) 'model': 'test-model',
            };
          }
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
                'revision': 1,
                'execution_generation': 1,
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

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (holdModel != null && !holdModel!.isCompleted) holdModel!.complete();
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
