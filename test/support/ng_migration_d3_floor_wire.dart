// Real loopback HTTP/WebSocket fixture for NextGen receipt boundaries.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';

const ngD3Canonical = [
  {'id': 1, 'role': 'user', 'content': 'First prompt'},
  {'id': 2, 'role': 'assistant', 'content': 'First answer'},
];

Future<void> ngD3Until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 250; i++) {
    await tester.pump();
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Fixture condition not reached');
}

class NgD3FloorGateway {
  NgD3FloorGateway(this.mode);
  final String mode;
  bool get existing => mode.startsWith('resume-');
  bool get provesEmpty => mode == 'create';
  late HttpServer server;
  WebSocket? socket;
  final sockets = <WebSocket>[];
  final requests = <Map<String, dynamic>>[];
  final messages = <Map<String, dynamic>>[];
  final initialHistory = Completer<void>();
  Future<void> Function()? onSubmit;
  bool created = false;
  bool persisted = false;
  bool _closed = false;
  SavedConnection get connection => SavedConnection(
    id: 'unknown-floor-wire-$mode',
    label: 'Wire fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture',
    dashboardPortOverride: server.port,
    dashboardProxied: true,
  );
  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/api/auth/ws-ticket') {
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"ticket":"fixture-ticket"}');
        await request.response.close();
      } else if (request.uri.path.endsWith('/messages')) {
        final first = messages.isEmpty;
        final captured = persisted;
        messages.add({
          'path': request.uri.toString(),
          'created': created,
          'persisted': captured,
        });
        if (first && mode == 'resume-held-history') await initialHistory.future;
        if (_closed) return;
        request.response.headers.contentType = ContentType.json;
        if (!persisted && !provesEmpty && (created || existing)) {
          request.response.statusCode = 503;
          request.response.write('{"error":"history unavailable"}');
        } else if (!created && !existing) {
          request.response.statusCode = 404;
          request.response.write('{"error":"not found"}');
        } else {
          request.response.write(
            jsonEncode({'data': captured ? ngD3Canonical : []}),
          );
        }
        await request.response.close();
      } else if (request.uri.path == '/api/ws') {
        final ws = await WebSocketTransformer.upgrade(request);
        socket = ws;
        sockets.add(ws);
        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'event',
            'params': {
              'type': 'gateway.ready',
              'payload': {'server_requests': true},
            },
          }),
        );
        ws.listen((raw) async {
          final frame = Map<String, dynamic>.from(
            jsonDecode(raw as String) as Map,
          );
          if (frame['method'] == null) return;
          requests.add(frame);
          final method = frame['method'];
          if (method == 'session.create') created = true;
          if (method == 'prompt.submit') await onSubmit?.call();
          ws.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              if (method == 'session.resume' && !created && !existing)
                'error': {'code': 4007, 'message': 'session not found'}
              else
                'result': method == 'session.create'
                    ? {
                        'session_id': 'runtime-first',
                        'stored_session_id': 'stored-first',
                        if (mode != 'create-missing-fields') ...{
                          'message_count': mode == 'create-malformed-count'
                              ? '0'
                              : mode == 'create-nonempty-history'
                              ? 2
                              : 0,
                          'messages': mode == 'create-malformed-messages'
                              ? <String, dynamic>{}
                              : mode == 'create-nonempty-history'
                              ? ngD3Canonical
                              : [],
                        },
                      }
                    : method == 'session.resume'
                    ? {
                        'session_id': 'runtime-first',
                        'running': false,
                        'status': 'completed',
                      }
                    : method == 'projects.list'
                    ? {'projects': []}
                    : method == 'config.get' && frame['params']['key'] == 'full'
                    ? {'config': <String, dynamic>{}}
                    : {'ok': true},
            }),
          );
        });
      } else {
        request.response.statusCode = 404;
        await request.response.close();
      }
    });
  }

  void event(String type, Map<String, dynamic> payload) => socket!.add(
    jsonEncode({
      'jsonrpc': '2.0',
      'method': 'event',
      'params': {
        'type': type,
        'turn_id': 'owned-first',
        'session_id': 'runtime-first',
        'payload': payload,
      },
    }),
  );
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!initialHistory.isCompleted) initialHistory.complete();
    for (final ws in sockets) {
      await ws.close();
    }
    await server.close(force: true);
  }
}
