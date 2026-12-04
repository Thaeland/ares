// Fresh alias admission must not turn a local 404 into an empty-history proof.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/core/widgets/transcript_reader.dart';
import 'package:hermes_android/core/utils/chat_display_items.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/ng_migration_d3_app.dart';
import 'support/ng_migration_d3_floor_wire.dart';
import 'support/unreconciled_policy.dart';

void main() {
  testWidgets(
    'fresh local NextGen chat waits for canonical baseline after initial 404 and settles one stock turn',
    (tester) async {
      SharedPreferences.setMockInitialValues({'verbose_mode': true});
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final wire = (await tester.runAsync(_FreshServer.start))!;
      final gateway = NextGenGateway(wire.connection)..start();
      final chat = NgChatController(gateway, sessionId: 'mob-new-chat');
      var disposed = false;
      void dispose() {
        if (disposed) return;
        disposed = true;
        chat.dispose();
        gateway.dispose();
      }

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        dispose();
        await tester.runAsync(wire.close);
        await tester.pump(const Duration(seconds: 21));
      });
      final prefs = await SharedPreferences.getInstance();
      unawaited(chat.open());
      await tester.pumpWidget(
        ngD3App(
          preferences: prefs,
          gateway: gateway,
          child: NgChatView(
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          ),
        ),
      );
      await ngD3Until(tester, () => chat.runtimeId != null);
      expect(wire.paths, ['/api/sessions/mob-new-chat/messages']);
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'First prompt',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await ngD3Until(
        tester,
        () =>
            wire.prompts.isNotEmpty ||
            wire.paths.contains('/api/sessions/stored-new-chat/messages'),
      );
      expect(wire.paths, [
        '/api/sessions/mob-new-chat/messages',
        '/api/sessions/stored-new-chat/messages',
      ]);
      expect(
        wire.prompts,
        isEmpty,
        reason:
            'Canonical baseline must precede wire: 404 is not empty history.',
      );
      expect(prefs.getString(NormalGatewayPendingStore.preferenceKey), isNull);
      wire.baseline.complete();
      await ngD3Until(tester, () => wire.prompts.length == 1);
      final receipts =
          jsonDecode(prefs.getString(NormalGatewayPendingStore.preferenceKey)!)
              as List;
      expect(receipts.single['row_floor'], 0);
      expect(receipts.single['phase'], 'write_ahead');
      wire.event('message.start', {});
      wire.event('message.delta', {'text': 'Final answer'});
      wire.rows.addAll([
        {'id': 1, 'role': 'user', 'content': 'First prompt'},
        {'id': 2, 'role': 'assistant', 'content': 'Final answer'},
      ]);
      wire.event('message.complete', {
        'text': 'Final answer',
        'status': 'complete',
      });
      await ngD3Until(tester, () => !chat.running);
      await tester.runAsync(chat.reloadTranscript);
      await tester.pump();
      expect(chat.storedId, 'stored-new-chat');
      final positionKey = readingPositionKey(
        'nextgen',
        wire.connection.id,
        gateway.profile,
        'stored-new-chat',
      );
      expect(
        tester
            .widget<TranscriptReader>(find.byType(TranscriptReader))
            .storageKey,
        positionKey,
      );
      for (final source in [
        ChatDisplaySource.canonical,
        ChatDisplaySource.received,
      ]) {
        expect(
          inChatSource(find.text('Final answer', findRichText: true), source),
          findsOneWidget,
        );
        expect(
          inChatSource(find.text('First prompt', findRichText: true), source),
          findsOneWidget,
        );
      }
      expect(find.byTooltip('Stop'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'Next prompt',
      );
      await tester.pump();
      expect(
        tester.widget<IconButton>(find.byTooltip('Send')).onPressed,
        isNotNull,
      );
      tester.view.physicalSize = const Size(600, 440);
      await tester.pumpAndSettle();
      final list = find.descendant(
        of: find.byType(TranscriptReader),
        matching: find.byType(ListView),
      );
      await tester.drag(list, const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(prefs.getDouble(positionKey), greaterThan(0));
      expect(
        prefs.containsKey(
          readingPositionKey(
            'nextgen',
            wire.connection.id,
            gateway.profile,
            'mob-new-chat',
          ),
        ),
        isFalse,
      );
      final pending = prefs.getString(NormalGatewayPendingStore.preferenceKey);
      expect(pending == null ? [] : jsonDecode(pending), isEmpty);
      expect(wire.prompts, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      dispose();
      await tester.runAsync(wire.close);
      await tester.pump(const Duration(seconds: 21));
    },
  );
}

class _FreshServer {
  _FreshServer(this.server);
  final HttpServer server;
  final sockets = <WebSocket>[];
  final paths = <String>[];
  final prompts = <Map<String, dynamic>>[];
  final baseline = Completer<void>();
  final rows = <Map<String, dynamic>>[];
  bool closed = false;
  SavedConnection get connection => SavedConnection(
    id: 'new-stock-probe',
    label: 'Fixture',
    host: '127.0.0.1',
    port: server.port,
    dashboardPortOverride: server.port,
    apiKey: 'fixture',
    singleLogin: true,
    signInMethod: 'none',
    desktopGatewayUrl: 'http://127.0.0.1:${server.port}',
    dashboardProxied: true,
  );
  static Future<_FreshServer> start() async {
    final s = _FreshServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    s.server.listen(s.handle);
    return s;
  }

  Future<void> handle(HttpRequest request) async {
    if (request.uri.path == '/api/ws') {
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
        final frame = jsonDecode(raw as String) as Map;
        final method = frame['method'];
        if (method == null) return;
        final result = <String, dynamic>{};
        if (method == 'session.resume') {
          result.addAll({
            'session_id': 'runtime',
            'stored_session_id': 'stored-new-chat',
            'running': false,
            'status': 'completed',
          });
        }
        if (method == 'prompt.submit') {
          prompts.add(Map<String, dynamic>.from(frame['params'] as Map));
        }
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      });
      return;
    }
    request.response.headers.contentType = ContentType.json;
    if (request.uri.path.endsWith('/messages')) {
      paths.add(request.uri.path);
      if (request.uri.path.contains('/mob-new-chat/')) {
        request.response.statusCode = 404;
        request.response.write('{"error":"session not found"}');
      } else {
        if (!baseline.isCompleted) await baseline.future;
        request.response.write(jsonEncode({'data': rows}));
      }
    } else if (request.uri.path == '/api/auth/ws-ticket') {
      request.response.write('{"ticket":"fixture"}');
    } else {
      request.response.write('{}');
    }
    await request.response.close();
  }

  void event(String type, Map<String, dynamic> payload) {
    for (final socket in sockets) {
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {'type': type, 'session_id': 'runtime', 'payload': payload},
        }),
      );
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    if (!baseline.isCompleted) baseline.complete();
    for (final s in sockets) {
      await s.close();
    }
    await server.close(force: true);
  }
}
