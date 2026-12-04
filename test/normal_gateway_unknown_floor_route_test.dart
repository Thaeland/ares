// NextGen adaptation of the unknown-history-floor route regression. A failed,
// empty, old, or still-pending opening page must converge on the same saved
// owner without duplicating the live materialized turn.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_wire_chat.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previous;
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() => HttpOverrides.global = previous);

  for (final mode in [
    'stored-held-initial',
    'local-initial-404',
    'known-empty-control',
    'known-context-unknown-floor',
  ]) {
    testWidgets(
      'NextGen canonical hydration does not duplicate materialized reply: $mode',
      (tester) async {
        final peer = (await tester.runAsync(() => _UnknownPeer.start(mode)))!;
        final gateway = NextGenGateway(peer.connection);
        final chats = <NgChatController>[];
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          for (final owner in chats) {
            owner.dispose();
          }
          gateway.dispose();
          await tester.runAsync(peer.close);
          await tester.pump(const Duration(seconds: 35));
        });
        final localDraft = mode == 'local-initial-404';
        final chat = NgChatController(
          gateway,
          sessionId: localDraft ? null : 'stored-chat',
          title: 'Early chat',
          workingDirectory: localDraft ? '/fixture-project' : null,
        );
        chats.add(chat);
        var openingDone = false;
        unawaited(chat.open().whenComplete(() => openingDone = true));
        await NgD4ChatHarness(gateway: gateway, chat: chat).remount(tester);
        if (localDraft) {
          await _until(tester, () => openingDone);
          expect(peer.historyReads, 0);
        } else {
          await _until(tester, () => peer.historyReads == 1);
        }

        await tester.enterText(find.byKey(ngD4Composer), 'Early prompt');
        await tester.pump();
        await tester.tap(ngD4SendButton());
        await _until(tester, () => peer.prompts.length == 1);
        peer.event('message.delta', {
          'text': 'Early answer',
        }, turnId: 'owned-turn');
        peer.event('message.complete', {
          'text': 'Early answer',
        }, turnId: 'owned-turn');
        await pumpNgD4(tester);

        peer.releaseOpening();
        await _until(tester, () => openingDone);
        if (localDraft) {
          // NextGen does not query a synthetic local id. Its first genuine
          // canonical read is against the stored owner minted by create; keep
          // the original unavailable-first-read contract on that boundary.
          await tester.runAsync(() => chat.reloadTranscript());
          expect(peer.historyReads, 1);
        }
        await tester.runAsync(() => chat.reloadTranscript());
        await pumpNgD4(tester);

        expect(_rows(chat), [
          (role: 'user', content: 'Early prompt'),
          (role: 'assistant', content: 'Early answer'),
        ]);
        expect(find.text('Older known context'), findsNothing);
        expect(find.text('Early prompt'), findsOneWidget);
        expect(find.text('Early answer'), findsOneWidget);
        expect(peer.prompts, hasLength(1));
        expect(peer.prompts.single, containsPair('session_id', 'runtime'));
        expect(peer.prompts.single, containsPair('text', 'Early prompt'));
        expect(chat.storedId, 'stored-chat');
        expect(peer.creates, localDraft ? 1 : 0);
        expect(peer.resumes, localDraft ? 0 : greaterThanOrEqualTo(1));
        final creates = peer.requests.where(
          (request) => request.method == 'session.create',
        );
        if (localDraft) {
          expect(creates, hasLength(1));
          expect(creates.single.params, containsPair('source', 'desktop'));
          expect(
            creates.single.params,
            containsPair('cwd', '/fixture-project'),
          );
          expect(creates.single.params, containsPair('cwd_explicit', true));
        } else {
          expect(creates, isEmpty);
          expect(
            peer.requests
                .where((request) => request.method == 'session.resume')
                .every(
                  (request) => request.params['session_id'] == 'stored-chat',
                ),
            isTrue,
          );
        }

        await tester.pumpWidget(const SizedBox.shrink());
        chat.dispose();
        chats.remove(chat);
        await pumpNgD4(tester);
        expect(peer.prompts, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }
}

List<({String role, String content})> _rows(NgChatController chat) => [
  for (final item in chat.items)
    switch (item) {
      NgUserItem() => (role: 'user', content: item.text),
      NgAssistantItem() => (role: 'assistant', content: item.text),
      _ => (role: 'other', content: item.runtimeType.toString()),
    },
];

Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 120 && !done(); i++) {
    await pumpNgD4(tester, frames: 1);
  }
  await tester.pump();
  expect(done(), isTrue);
}

class _UnknownPeer {
  _UnknownPeer(this.server, this.mode);

  final HttpServer server;
  final String mode;
  final sockets = <WebSocket>[];
  final prompts = <Map<String, dynamic>>[];
  final requests = <_UnknownRequest>[];
  final Completer<void> _opening = Completer<void>();
  int historyReads = 0;
  int resumes = 0;
  int creates = 0;
  bool _closed = false;

  static const canonical = [
    {'id': 1, 'role': 'user', 'content': 'Early prompt'},
    {'id': 2, 'role': 'assistant', 'content': 'Early answer'},
  ];

  static Future<_UnknownPeer> start(String mode) async {
    final peer = _UnknownPeer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      mode,
    );
    peer.server.listen(peer._handle);
    return peer;
  }

  SavedConnection get connection => SavedConnection(
    id: 'unknown-floor-$mode',
    label: 'Fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture-key',
    dashboardPortOverride: server.port,
    dashboardProxied: true,
  );

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/api/auth/ws-ticket') {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"ticket":"fixture"}');
      await request.response.close();
      return;
    }
    if (request.uri.path.endsWith('/messages')) {
      historyReads++;
      if (historyReads == 1) {
        if (mode == 'stored-held-initial') await _opening.future;
        if (mode == 'local-initial-404') {
          request.response.statusCode = HttpStatus.notFound;
          request.response.write('not found');
          await request.response.close();
          return;
        }
        if (mode == 'known-context-unknown-floor') {
          await _writeRows(request, const [
            {
              'id': 'legacy',
              'role': 'assistant',
              'content': 'Older known context',
            },
          ]);
          return;
        }
        await _writeRows(request, const []);
        return;
      }
      await _writeRows(request, canonical);
      return;
    }
    if (request.uri.path != '/api/ws') {
      request.response.statusCode = HttpStatus.notFound;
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
      final method = frame['method']?.toString();
      if (method == null) return;
      final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
      requests.add((method: method, params: params));
      final response = <String, dynamic>{
        'jsonrpc': '2.0',
        'id': frame['id'],
        'result': switch (method) {
          'session.create' => () {
            creates++;
            return {
              'session_id': 'runtime',
              'stored_session_id': 'stored-chat',
              'running': false,
              'info': {'cwd': '/fixture-project'},
            };
          }(),
          'session.resume' => () {
            resumes++;
            return {
              'session_id': 'runtime',
              'stored_session_id': 'stored-chat',
              'running': false,
            };
          }(),
          'prompt.submit' => () {
            prompts.add(params);
            return {'status': 'accepted'};
          }(),
          'config.get' => {'config': <String, dynamic>{}},
          _ => {'ok': true},
        },
      };
      if (socket.readyState == WebSocket.open) {
        socket.add(jsonEncode(response));
      }
    });
  }

  Future<void> _writeRows(
    HttpRequest request,
    List<Map<String, dynamic>> rows,
  ) async {
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'data': rows}));
    await request.response.close();
  }

  void releaseOpening() {
    if (!_opening.isCompleted) _opening.complete();
  }

  void event(String type, Map<String, dynamic> payload, {String? turnId}) {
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
  }

  Future<void> close() async {
    releaseOpening();
    if (_closed) return;
    _closed = true;
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}

typedef _UnknownRequest = ({String method, Map<String, dynamic> params});
