// Notification-private extension of LiveTranscriptPeer's protocol mechanics.
// The public peer cannot consume JSON-RPC client responses (casts null method).
// Keep its ticket subprotocol/no-query and strictAuthorityFrame protections;
// add only explicit notification RPCs, raw requests and physical response logs.
import 'dart:convert';
import 'dart:io';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'strict_authority_gateway.dart';

class NotificationWirePeer {
  NotificationWirePeer._(this.server);
  final HttpServer server;
  final sockets = <WebSocket>[];
  final frames = <Map<String, dynamic>>[];
  final refusals = <Map<String, dynamic>>[];
  final tickets = <String>{};
  final responses = <(String, Object?)>[];
  final prompts = <Map<String, dynamic>>[];
  final requests = <String, Map<String, dynamic>>{};
  final rows = <Map<String, dynamic>>[];
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? rpc;
  List<Map<String, dynamic>> Function()? readRows;
  bool Function()? failHistory;
  final runningByRuntime = <String, bool>{};
  bool running = false;
  bool autoStart = true;
  bool _closed = false;
  int historyReads = 0;
  int creates = 1;
  String runtime = 'runtime';
  String stored = 'notif-session';
  String get turn => 'wire-turn-${prompts.length}';

  SavedConnection get connection => SavedConnection(
    id: 'notif-fixture',
    label: 'Transcript peer',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture',
    dashboardPortOverride: server.port,
    desktopGatewayUrl: 'http://127.0.0.1:${server.port}',
    singleLogin: true,
    signInMethod: 'none',
    dashboardProxied: true,
  );

  static Future<NotificationWirePeer> start() async {
    final peer = NotificationWirePeer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    peer.server.listen(peer._http);
    return peer;
  }

  Future<void> _http(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    if (request.uri.path == '/api/auth/ws-ticket') {
      final ticket = 'transcript-${tickets.length}-${sockets.length}';
      tickets.add('hermes-gateway-ticket.$ticket');
      response.write(jsonEncode({'ticket': ticket}));
    } else if (request.uri.path == '/api/ws' &&
        !request.uri.hasQuery &&
        (request.headers.value('sec-websocket-protocol') ?? '')
            .split(',')
            .any((p) => tickets.remove(p.trim()))) {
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
            'payload': {
              'session_authority': true,
              'replay_epoch': 'transcript',
            },
          },
        }),
      );
      socket.listen(
        (raw) =>
            _rpc(socket, jsonDecode(raw as String) as Map<String, dynamic>),
      );
      return;
    } else if (request.uri.path.endsWith('/messages')) {
      historyReads++;
      response.statusCode = failHistory?.call() == true ? 500 : 200;
      final data = readRows?.call() ?? rows;
      response.write(jsonEncode({'messages': data, 'data': data}));
    } else {
      response.statusCode = 404;
      response.write('{}');
    }
    await response.close();
  }

  Future<void> _rpc(WebSocket socket, Map<String, dynamic> frame) async {
    if (_closed) return;
    frames.add(frame);
    final refusal = strictAuthorityFrame(frame);
    if (refusal != null) {
      refusals.add(frame);
      socket.add(refusal);
      return;
    }
    if (frame['method'] == null) {
      final id = frame['id'];
      if (id is! String ||
          !requests.containsKey(id) ||
          frame['result'] is! Map ||
          frame.containsKey('error')) {
        throw StateError('Unexpected notification response $frame');
      }
      responses.add((id, frame['result']));
      requests.remove(id);
      return;
    }
    final method = frame['method'] as String;
    final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
    if (method == 'prompt.submit') {
      prompts.add(params);
      runningByRuntime[params['session_id'] as String] = true;
      running = true;
      if (autoStart) event('message.start', {});
    }
    try {
      final result = rpc != null
          ? await rpc!(method, params)
          : switch (method) {
              'gateway.ping' => {'pong': true},
              'client.capabilities' => {'client_activity': false},
              'config.get' when params.length == 1 && params['key'] == 'full' =>
                <String, dynamic>{},
              'session.resume' => {
                'session_id': runtime,
                'stored_session_id': stored,
                'running': running,
                'status': running ? 'running' : 'idle',
                'open_requests': requests.values.toList(),
              },
              'prompt.submit' => {
                'submission_id': params['submission_id'],
                'session_id': params['session_id'],
                'status': 'queued',
              },
              'session.list' => {'sessions': []},
              'model.list' => {'models': []},
              'model.get' => {'model': 'fixture-model'},
              'session.interrupt' => {'status': 'interrupting'},
              _ => throw StateError('Unexpected notification RPC $method'),
            };
      _reply(socket, frame, 'result', result);
    } catch (error) {
      _reply(socket, frame, 'error', {
        'code': -32000,
        'message': error.toString(),
      });
    }
  }

  void _reply(WebSocket socket, Map frame, String kind, Object value) {
    if (!_closed && socket.readyState == WebSocket.open) {
      socket.add(
        jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], kind: value}),
      );
    }
  }

  void event(
    String type,
    Map<String, dynamic> payload, {
    String? turnId,
    String? sessionId,
    bool global = false,
  }) {
    if (type == 'turn.end' || type == 'turn.error') {
      running = false;
      runningByRuntime[sessionId ?? runtime] = false;
    }
    sockets.last.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': type,
          'session_id': sessionId ?? runtime,
          if (!global || turnId != null) 'turn_id': turnId ?? turn,
          'payload': payload,
        },
      }),
    );
  }

  void complete(
    String text, {
    required String sessionId,
    String turnId = 'turn-1',
  }) {
    event(
      'message.complete',
      {'text': text, 'status': 'completed'},
      sessionId: sessionId,
      turnId: turnId,
    );
    event(
      'turn.end',
      {'status': 'completed'},
      sessionId: sessionId,
      turnId: turnId,
    );
  }

  void withdraw(String id) {
    requests.remove(id);
    event('request.cancel', {
      'request_id': id,
      'reason': 'resolved',
    }, global: true);
  }

  void request(String id, String method, Map<String, dynamic> params) {
    requests[id] = {'id': id, 'method': method, 'params': params};
    sockets.last.add(jsonEncode({'jsonrpc': '2.0', ...requests[id]!}));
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
