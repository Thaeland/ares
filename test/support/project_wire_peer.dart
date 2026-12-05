// Project allocation peer: same real ticket/subprotocol mechanics as
// LiveTranscriptPeer, with project-specific held RPC/error controls.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:http/http.dart' as http;

import 'markdown_file_fixture.dart';
import 'strict_authority_gateway.dart';

class ProjectWirePeer {
  ProjectWirePeer._(this.server, this.original, this.markdown, this.authority);
  final HttpServer server;
  final SavedConnection original;
  final MarkdownDashboardFixture? markdown;
  final bool authority;
  final sockets = <WebSocket>[];
  final requests = <String>[];
  final frames = <Map<String, dynamic>>[];
  final refusals = <Map<String, dynamic>>[];
  final tickets = <String>{};
  int mintedTickets = 0;
  int rejectedAuth = 0;
  bool closed = false;
  final acknowledgedCreates = <Map<String, dynamic>>[];
  Completer<void>? listGate;
  Completer<void>? treeGate;
  Completer<void>? detailGate;
  Completer<void>? createGate;
  Completer<void>? connectionGate;
  Object? createError;
  String? actualCwd;
  final created = Completer<void>();
  bool folderless = false;
  bool empty = false;
  bool includeFolderless = false;
  bool unsupported = false;
  int count = 2;

  SavedConnection get connection => original.copyWith(
    host: '127.0.0.1',
    port: server.port,
    dashboardPortOverride: server.port,
    useHttps: false,
    desktopGatewayUrl: 'http://127.0.0.1:${server.port}/hermes',
    dashboardProxied: true,
  );

  static Future<ProjectWirePeer> start(
    SavedConnection connection, {
    MarkdownDashboardFixture? markdown,
    bool authority = true,
  }) async {
    final peer = ProjectWirePeer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      connection,
      markdown,
      authority,
    );
    peer.server.listen(peer._http);
    return peer;
  }

  int reads(String method) => frames.where((f) => f['method'] == method).length;
  List<({String method, Map<String, dynamic> params})> get wireCalls => [
    for (final frame in frames)
      (
        method: frame['method'] as String,
        params: Map<String, dynamic>.from(frame['params'] as Map),
      ),
  ];

  Future<void> _http(HttpRequest request) async {
    requests.add('${request.method} ${request.uri}');
    final response = request.response;
    response.headers.contentType = ContentType.json;
    if (request.uri.path == '/hermes/api/auth/ws-ticket' &&
        request.method == 'POST') {
      final ticket = 'project-${mintedTickets++}';
      tickets.add('hermes-gateway-ticket.$ticket');
      response.write(jsonEncode({'ticket': ticket}));
    } else if (request.uri.path == '/hermes/api/ws') {
      final protocols = (request.headers.value('sec-websocket-protocol') ?? '')
          .split(',')
          .map((p) => p.trim());
      if (request.uri.hasQuery || !protocols.any(tickets.remove)) {
        rejectedAuth++;
        response.statusCode = HttpStatus.unauthorized;
      } else {
        final socket = await WebSocketTransformer.upgrade(
          request,
          protocolSelector: (_) => 'hermes-gateway-v1',
        );
        sockets.add(socket);
        await connectionGate?.future;
        if (closed) return;
        socket.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'event',
            'params': {
              'type': 'gateway.ready',
              'payload': {
                'session_authority': authority,
                'replay_epoch': 'projects',
              },
            },
          }),
        );
        socket.listen(
          (raw) =>
              _rpc(socket, jsonDecode(raw as String) as Map<String, dynamic>),
        );
        return;
      }
    } else if (request.method == 'GET' && markdown != null) {
      final result = await markdown!.respond(
        http.Request(
          'GET',
          Uri.parse('http://127.0.0.1:${server.port}${request.uri}'),
        ),
      );
      response.statusCode = result.statusCode;
      if (request.uri.path.endsWith('/messages')) {
        final body = jsonDecode(result.body) as Map<String, dynamic>;
        final rows = (body['messages'] as List).indexed
            .map(
              (entry) => {
                ...Map<String, dynamic>.from(entry.$2 as Map),
                'id': entry.$1 + 1,
                'session_id': MarkdownDashboardFixture.session,
                if ((entry.$2 as Map)['role'] == 'assistant')
                  'finish_reason': 'stop',
              },
            )
            .toList();
        response.write(jsonEncode({...body, 'messages': rows, 'data': rows}));
      } else {
        response.add(result.bodyBytes);
      }
    } else if (request.method == 'GET' &&
        request.uri.path.endsWith('/messages')) {
      response.write(jsonEncode({'messages': [], 'data': []}));
    } else if (request.method == 'GET' &&
        request.uri.path == '/hermes/api/sessions') {
      response.write(jsonEncode({'sessions': []}));
    } else if (request.method == 'GET' &&
        request.uri.path == '/hermes/api/config') {
      response.write(jsonEncode({'model': 'test-model'}));
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }

  Future<void> _rpc(WebSocket socket, Map<String, dynamic> frame) async {
    frames.add(frame); // Never decode/strip prompt guidance in raw captures.
    final legacyCreate = !authority && frame['method'] == 'session.create';
    final rawParams = frame['params'] as Map;
    final legacyValid =
        rawParams.keys.every(
          const {'source', 'cwd', 'cwd_explicit', 'profile'}.contains,
        ) &&
        rawParams['source'] == 'desktop' &&
        (!rawParams.containsKey('cwd') || rawParams['cwd'] is String) &&
        (!rawParams.containsKey('cwd_explicit') ||
            rawParams['cwd_explicit'] is bool);
    final refusal = legacyCreate
        ? (legacyValid
              ? null
              : jsonEncode({
                  'jsonrpc': '2.0',
                  'id': frame['id'],
                  'error': {
                    'code': -32602,
                    'message': 'invalid legacy create fields',
                  },
                }))
        : strictAuthorityFrame(frame);
    if (refusal != null) {
      refusals.add(frame);
      socket.add(refusal);
      return;
    }
    final method = frame['method'] as String;
    final params = Map<String, dynamic>.from(frame['params'] as Map);
    try {
      final result = await answer(method, params);
      if (!closed) {
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      }
    } on JsonRpcError catch (error) {
      if (!closed) {
        socket.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'error': {'code': error.code, 'message': error.message},
          }),
        );
      }
    }
  }

  Map<String, dynamic> get project => {
    'id': 'p1',
    'slug': 'project',
    'name': '${original.gatewayProfile} project',
    'primary_path': folderless
        ? null
        : '/srv/${original.gatewayProfile}/project',
    'folders': [],
  };

  Future<Map<String, dynamic>> answer(
    String method,
    Map<String, dynamic> params,
  ) async {
    switch (method) {
      case 'gateway.ping':
        return {'pong': true};
      case 'client.capabilities':
        return {'client_activity': false};
      case 'config.get':
        if (params['key'] != 'full') {
          throw JsonRpcError(
            method,
            'Only read-only full config is served',
            code: -32602,
          );
        }
        return {
          'config': {
            'voice': {'stop_phrases': <String>[]},
          },
        };
      case 'projects.list':
        await listGate?.future;
        if (unsupported) {
          throw JsonRpcError(method, 'Method not found', code: -32601);
        }
        return {
          'projects': [
            if (!empty) project,
            if (includeFolderless)
              {
                'id': 'p2',
                'slug': 'no-folder',
                'name': 'No folder',
                'folders': [],
              },
          ],
        };
      case 'projects.tree':
        final snapshot = count;
        await treeGate?.future;
        return {
          'projects': [
            {'id': 'p1', 'label': project['name'], 'sessionCount': snapshot},
          ],
        };
      case 'projects.project_sessions':
        await detailGate?.future;
        return {
          'project': {
            'id': 'p1',
            'label': project['name'],
            'sessionCount': count,
            'repos': [
              {
                'id': 'repo',
                'label': 'repo',
                'groups': [
                  {
                    'id': 'main',
                    'label': 'main',
                    'isMain': true,
                    'sessions': [
                      {
                        'id': 'stored-project-chat',
                        'title': 'Existing project conversation',
                        'source': 'cli',
                        'message_count': 2,
                        'started_at': 1750000000,
                      },
                    ],
                  },
                ],
              },
            ],
          },
        };
      case 'session.create':
        if (!created.isCompleted) created.complete();
        await createGate?.future;
        if (createError is TimeoutException) {
          // A physically accepted request with a lost ACK. Let the real client
          // timeout expire; never turn the timeout into a result/error receipt.
          await Completer<void>().future;
        }
        if (createError != null) throw createError!;
        final serial = acknowledgedCreates.length;
        final result = <String, dynamic>{
          'session_id': 'runtime-new-$serial',
          'stored_session_id': 'stored-new-$serial',
          'message_count': 0,
          'messages': <Map<String, dynamic>>[],
          'running': false,
          'status': 'idle',
          'info': {'cwd': actualCwd ?? params['cwd'] ?? '/home/fixture'},
        };
        acknowledgedCreates.add(result);
        return result;
      case 'session.resume':
        final stored = params['session_id'];
        final created = acknowledgedCreates
            .where((c) => c['stored_session_id'] == stored)
            .firstOrNull;
        if (stored != 'stored-project-chat' && created == null) {
          throw JsonRpcError(
            method,
            'unknown stored session $stored',
            code: -32602,
          );
        }
        return {
          'session_id': created?['session_id'] ?? 'runtime-existing',
          'stored_session_id': stored,
          'running': false,
          'status': 'idle',
          if (created != null) 'info': created['info'],
        };
      case 'prompt.submit':
        if (!acknowledgedCreates.any(
              (c) => c['session_id'] == params['session_id'],
            ) &&
            params['session_id'] != 'runtime-existing') {
          throw JsonRpcError(method, 'unknown runtime', code: -32602);
        }
        return {
          'submission_id': params['submission_id'],
          'session_id': params['session_id'],
          'status': 'queued',
        };
      default:
        throw JsonRpcError(
          method,
          'Unexpected project RPC $method',
          code: -32601,
        );
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    for (final gate in [
      listGate,
      treeGate,
      detailGate,
      createGate,
      connectionGate,
    ]) {
      if (gate != null && !gate.isCompleted) gate.complete();
    }
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
