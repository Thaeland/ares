import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:hermes_android/core/services/connection_manager.dart';

/// Real HTTP/WebSocket boundary. Fixtures provide server replies, never a
/// replacement send/controller path. Upgraded sockets are explicitly closed.
class NgD5Wire {
  NgD5Wire._(this.server);
  final HttpServer server;
  final sockets = <WebSocket>[];
  final _closing = <WebSocket>{};
  final frames = <Map<String, dynamic>>[];
  final reads = <Uri>[];
  final List<Map<String, dynamic>> sessions = [];
  final List<Map<String, dynamic>> history = [];
  FutureOr<Map<String, dynamic>?> Function(String, Map<String, dynamic>)?
  respond;
  bool running = false;

  SavedConnection get connection => SavedConnection(
    id: 'ng-d5-wire',
    label: 'Wire fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture-key',
    singleLogin: true,
    dashboardProxied: true,
    signInMethod: 'none',
    gatewayProfile: 'work',
    desktopGatewayUrl: 'http://127.0.0.1:${server.port}',
  );

  static Future<NgD5Wire> start() async {
    final fixture = NgD5Wire._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fixture.server.listen(fixture._handle);
    return fixture;
  }

  Future<void> _handle(HttpRequest request) async {
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': 'gateway.ready',
            'payload': {'replay_epoch': 'd5-stock'},
          },
        }),
      );
      socket.listen((raw) async {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        if (frame['id'] == null) return;
        frames.add(frame);
        final method = frame['method'] as String;
        final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
        final custom = respond;
        final result = custom == null
            ? _default(method, params)
            : await custom(method, params);
        if (result == null ||
            socket.closeCode != null ||
            _closing.contains(socket)) {
          return;
        }
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], ...result}),
        );
      });
      return;
    }
    reads.add(request.uri);
    await request.drain<void>();
    final path = request.uri.path;
    if (path == '/') {
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        'window.__HERMES_SESSION_TOKEN__="fixture-session";',
      );
      await request.response.close();
      return;
    }
    final Object body;
    if (path.endsWith('/api/auth/ws-ticket')) {
      body = {'ticket': 'fixture-ticket'};
    } else if (path.endsWith('/messages')) {
      body = {'messages': history, 'data': history, 'has_more': false};
    } else if (path.endsWith('/api/sessions')) {
      body = {
        'sessions': sessions,
        'data': sessions,
        'has_more': false,
        'total': sessions.length,
      };
    } else if (path.contains('/model/info')) {
      body = {'model': 'fixture-model', 'provider': 'fixture'};
    } else {
      body = <String, dynamic>{};
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  Map<String, dynamic> _default(String method, Map<String, dynamic> params) => {
    'result': switch (method) {
      'session.resume' || 'session.create' => {
        'session_id': 'runtime-d5',
        'stored_session_id': 'stored-d5',
        'running': running,
        'info': {'model': 'fixture-model'},
      },
      'prompt.submit' => {'status': 'started'},
      'session.history' => {'messages': history},
      _ => <String, dynamic>{},
    },
  };

  void emit(
    String type, {
    Map<String, dynamic> data = const {},
    String sessionId = 'runtime-d5',
    String? turnId,
  }) {
    for (final socket in sockets.where(
      (s) => s.closeCode == null && !_closing.contains(s),
    )) {
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': type,
            'session_id': sessionId,
            'turn_id': ?turnId,
            'payload': data,
          },
        }),
      );
    }
  }

  Future<void> drop() async {
    for (final socket in sockets.toList()) {
      _closing.add(socket);
      await socket.close(WebSocketStatus.goingAway, 'fixture drop');
    }
  }

  Future<void> close() async {
    await drop();
    await server.close(force: true);
  }
}
