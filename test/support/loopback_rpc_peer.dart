// Protocol fixture only: exercises actual NextGen HTTP + WsClient writes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';

class LoopbackRpcPeer {
  LoopbackRpcPeer({
    required this.answer,
    required this.ready,
    required this.onEvent,
  });
  final Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)
  answer;
  final Map<String, dynamic> ready;
  final void Function(StreamEvent) onEvent;
  HttpServer? _server;
  final _sockets = <WebSocket>[];
  NextGenGateway? gateway;
  Future<void>? _opening;
  Future<void> start(SavedConnection origin) => _opening ??= _start(origin);
  Future<void> _start(SavedConnection origin) async {
    final server = _server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    server.listen((request) async {
      if (request.uri.path == '/api/auth/ws-ticket') {
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"ticket":"fixture"}');
        await request.response.close();
        return;
      }
      if (request.uri.path != '/api/ws') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(
            request.uri.path.endsWith('/messages')
                ? {'data': <Object>[]}
                : {'model': 'gpt-5-mini', 'provider': 'openai'},
          ),
        );
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      _sockets.add(socket);
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {'type': 'gateway.ready', 'payload': ready},
        }),
      );
      socket.listen((raw) async {
        final frame = jsonDecode(raw as String) as Map;
        final method = frame['method'];
        if (method is! String) return;
        final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
        try {
          final result = method == 'gateway.ping'
              ? <String, dynamic>{'pong': true}
              : await answer(method, params);
          if (socket.readyState == WebSocket.open) {
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': frame['id'],
                'result': result,
              }),
            );
          }
        } on JsonRpcError catch (e) {
          if (socket.readyState == WebSocket.open) {
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': frame['id'],
                'error': {'code': e.code, 'message': e.message, 'data': e.data},
              }),
            );
          }
        } catch (_) {
          await socket.close(); // a lost transport ACK, not an invented reply
        }
      });
    });
    final actual = gateway = NextGenGateway(
      SavedConnection(
        id: origin.id,
        label: origin.label,
        host: '127.0.0.1',
        port: server.port,
        apiKey: 'fixture',
        dashboardProxied: true,
        dashboardPortOverride: server.port,
        gatewayProfile: origin.gatewayProfile,
      ),
    );
    actual.events.listen(onEvent);
    actual.start();
    await actual.connected();
  }

  void emit(StreamEvent event) {
    if (_sockets.isEmpty) return;
    _sockets.last.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          ...event.envelope,
          'type': event.type,
          'session_id': event.sessionId,
          'payload': event.data,
        },
      }),
    );
  }

  bool _closed = false;
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    gateway?.dispose();
    for (final socket in _sockets) {
      await socket.close();
    }
    await _server?.close(force: true);
  }
}
