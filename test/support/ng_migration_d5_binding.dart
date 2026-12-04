import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:hermes_android/core/services/connection_manager.dart';

// Pure loopback fixture extracted from the old mixed Classic test file.
class NgD5BindingServer {
  final HttpServer server;
  void Function(WebSocket socket, Map frame)? observeClientFrame;
  final sockets = <WebSocket>[];
  final createEntered = Completer<void>();
  late void Function() releaseCreate;
  final prompts = <Map<String, dynamic>>[];
  final rows = <Map<String, dynamic>>[];
  int creates = 0;
  int resumes = 0;
  bool historyUnavailable = false;
  bool running = false;
  bool _closed = false;
  NgD5BindingServer(this.server);
  SavedConnection get connection => SavedConnection(
    id: 'quality-binding-wire',
    label: 'Fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture',
    dashboardPortOverride: server.port,
    dashboardProxied: true,
    desktopGatewayUrl: 'http://127.0.0.1:${server.port}',
    deploymentToken: 'fixture-deployment-token',
  );
  static Future<NgD5BindingServer> start() async {
    final owner = NgD5BindingServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    owner.server.listen(owner.handle);
    return owner;
  }

  Future<void> handle(HttpRequest request) async {
    if (request.uri.path == '/api/auth/ws-ticket') {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"ticket":"fixture"}');
      await request.response.close();
      return;
    }
    if (request.uri.path.endsWith('/messages')) {
      request.response.headers.contentType = ContentType.json;
      if (historyUnavailable) request.response.statusCode = 404;
      request.response.write(jsonEncode({'data': rows, 'messages': rows}));
      await request.response.close();
      return;
    }
    if (request.uri.path == '/api/sessions') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'sessions': [
            {
              'id': 'stored',
              'title': 'Canonical',
              'source': 'desktop',
              'model': 'fixture',
              'message_count': rows.length,
            },
          ],
          'has_more': false,
        }),
      );
      await request.response.close();
      return;
    }
    if (request.uri.path != '/api/ws') {
      request.response.statusCode = 404;
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}},
      }),
    );
    socket.listen((raw) {
      if (_closed) return;
      final frame = jsonDecode(raw as String) as Map;
      observeClientFrame?.call(socket, frame);
      final method = frame['method'];
      if (method == null) return;
      final result = <String, dynamic>{'jsonrpc': '2.0', 'id': frame['id']};
      if (method == 'config.get' && frame['params']['key'] == 'full') {
        result['result'] = {'config': <String, dynamic>{}};
      } else if (method == 'session.resume') {
        resumes++;
        if (creates == 0) {
          result['error'] = {'code': 4007, 'message': 'session not found'};
        } else {
          result['result'] = {
            'session_id': 'runtime',
            'stored_session_id': 'stored',
            'running': running,
            'status': running
                ? 'running'
                : rows.isEmpty
                ? 'idle'
                : 'completed',
          };
        }
      } else if (method == 'session.create') {
        creates++;
        result['result'] = {
          'session_id': 'runtime',
          'stored_session_id': 'stored',
          'message_count': 0,
          'messages': [],
        };
        final encoded = jsonEncode(result);
        releaseCreate = () => socket.add(encoded);
        createEntered.complete();
        return;
      } else {
        if (method == 'prompt.submit') {
          prompts.add(Map<String, dynamic>.from(frame['params'] as Map));
          running = true;
        }
        result['result'] = {'ok': true};
      }
      if (socket.readyState == WebSocket.open) socket.add(jsonEncode(result));
    });
  }

  void event(String type, Map<String, dynamic> payload, {String? turnId}) =>
      sockets.last.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': type,
            'session_id': 'runtime',
            'turn_id': ?turnId,
            'payload': payload,
          },
        }),
      );
  void finish(String answer) {
    running = false;
    rows.addAll([
      {'id': rows.length + 1, 'role': 'user', 'content': prompts.last['text']},
      {'id': rows.length + 2, 'role': 'assistant', 'content': answer},
    ]);
    final id = 'wire-${prompts.length}';
    event('message.start', {}, turnId: id);
    event('message.complete', {'text': answer}, turnId: id);
    event('turn.end', {}, turnId: id);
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
