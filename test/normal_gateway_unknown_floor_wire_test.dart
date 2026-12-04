// UNRECONCILED POLICY (second adaptation layer; original case IDs retained).
// Raw: p2a-unreconciled-_flkt2h9/raw/base.tar::test/normal_gateway_unknown_floor_wire_test.dart
// Base 4a53e32 blob b008a01bdd2faf51f20a120326fde3828d32340a; SHA256 af075a452b8e1bcf612b7a1aed63c6ca92c2f00d2ca8a49740a20359dd040f5d.
// See docs/unreconciled-output/ORACLE_MIGRATION.md; unchanged safety remains binding.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'support/ng_migration_d5_root.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('real NextGen local create and bind does not duplicate the first '
      'canonical turn', (tester) async {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    mockChatImageRecovery();
    mockNgD5PrivatePaths(tester);
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    final wire = _Gateway();
    await tester.runAsync(wire.start);
    final gateway = NextGenGateway(wire.connection);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      if (!gateway.isDisposed) gateway.dispose();
      await tester.runAsync(wire.close);
      await tester.pump(const Duration(seconds: 21));
    });
    await tester.binding.setSurfaceSize(const Size(1000, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      gateway.start();
      await gateway.connected();
    });
    await mountNgD5Root(tester, gateway);
    final owner = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
    expect(owner.startIn('/fixture-project'), isTrue);
    // NextGen has no invented local server id to hydrate: its baseline is
    // unknown until create binds the actual stored id. Never read a fake id.
    expect(wire.messages, isEmpty);
    await tester.enterText(
      find.byKey(const Key('ng-composer-field')),
      'First prompt',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await until(
      tester,
      () => wire.requests.any((r) => r['method'] == 'prompt.submit'),
    );
    expect(owner.storedId, 'stored-first');
    expect(owner.runtimeId, 'runtime-first');
    expect(owner.items.whereType<NgUserItem>().single.pending, isFalse);
    wire.event('message.delta', {'text': 'First answer'});
    await until(
      tester,
      () => owner.items.whereType<NgAssistantItem>().any(
        (r) => r.text == 'First answer',
      ),
    );
    expect(find.text('First prompt'), findsOneWidget);
    expect(find.text('First answer'), findsOneWidget);
    wire.persisted = true;
    wire.event('message.complete', {'text': 'First answer'});
    await until(tester, () => !owner.running);
    // The actual root catches canonical history up on foreground resume.
    // Exercise that production consumer, not a nonexistent Classic menu.
    resumeNgD5Root(tester);
    await until(tester, () => wire.messages.any((r) => r['persisted'] == true));
    await pumpNgD5(tester);
    expect(owner.items.whereType<NgUserItem>().single.rowId, 1);
    expect(owner.items.whereType<NgUserItem>().single.text, 'First prompt');
    expect(
      owner.items.whereType<NgAssistantItem>().single.text,
      'First answer',
    );
    expect(find.text('First prompt'), findsOneWidget);
    expect(find.text('First answer'), findsOneWidget);
    expect(
      wire.requests.where((r) => r['method'] == 'session.create'),
      hasLength(1),
    );
    expect(
      wire.requests.where((r) => r['method'] == 'prompt.submit'),
      hasLength(1),
    );
    final create = wire.requests.singleWhere(
      (r) => r['method'] == 'session.create',
    );
    expect((create['params'] as Map)['cwd'], '/fixture-project');
    expect((create['params'] as Map)['cwd_explicit'], isTrue);
    final submit = wire.requests.singleWhere(
      (r) => r['method'] == 'prompt.submit',
    );
    expect((submit['params'] as Map)['session_id'], 'runtime-first');
    expect((submit['params'] as Map)['text'], 'First prompt');
  });
}

Future<void> until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 250; i++) {
    await tester.pump();
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Fixture condition not reached');
}

class _Gateway {
  late HttpServer server;
  WebSocket? socket;
  final sockets = <WebSocket>[];
  final requests = <Map<String, dynamic>>[];
  final messages = <Map<String, dynamic>>[];
  bool created = false;
  bool persisted = false;
  bool _closed = false;
  SavedConnection get connection => SavedConnection(
    id: 'independent-unknown-floor-wire',
    label: 'Wire fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture-key',
    dashboardPortOverride: server.port,
    dashboardProxied: true,
    desktopGatewayUrl: 'http://127.0.0.1:${server.port}',
    deploymentToken: 'fixture-deployment-token',
  );
  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/api/auth/ws-ticket') {
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"ticket":"fixture-ticket"}');
        await request.response.close();
      } else if (request.uri.path.endsWith('/messages')) {
        messages.add({
          'path': request.uri.toString(),
          'created': created,
          'persisted': persisted,
        });
        request.response.headers.contentType = ContentType.json;
        if (!created) {
          request.response.statusCode = 404;
          request.response.write('{"error":"not found"}');
        } else {
          request.response.write(
            jsonEncode({
              'messages': persisted
                  ? [
                      {'id': 1, 'role': 'user', 'content': 'First prompt'},
                      {'id': 2, 'role': 'assistant', 'content': 'First answer'},
                    ]
                  : [],
            }),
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
        ws.listen((raw) {
          final frame = Map<String, dynamic>.from(
            jsonDecode(raw as String) as Map,
          );
          if (frame['method'] == null) return;
          requests.add(frame);
          final method = frame['method'];
          if (method == 'session.create') created = true;
          ws.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              if (method == 'session.resume' && !created)
                'error': {'code': 4007, 'message': 'session not found'}
              else
                'result': method == 'session.create'
                    ? {
                        'session_id': 'runtime-first',
                        'stored_session_id': 'stored-first',
                      }
                    : method == 'session.resume'
                    ? {
                        'session_id': 'runtime-first',
                        'running': false,
                        'status': 'completed',
                      }
                    : method == 'projects.list'
                    ? {'projects': []}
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
        'session_id': 'runtime-first',
        'payload': payload,
      },
    }),
  );
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final ws in sockets) {
      await ws.close();
    }
    await server.close(force: true);
  }
}
