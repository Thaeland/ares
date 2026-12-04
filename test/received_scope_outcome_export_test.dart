import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/core/utils/chat_display_items.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/ng_migration_d3_app.dart';
import 'support/ng_migration_d3_binding_wire.dart';
import 'support/ng_migration_d3_floor_wire.dart';
import 'support/unreconciled_policy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final width in [400.0, 1000.0]) {
    testWidgets(
      'RECEIVED-OUTCOME real NextGen export preserves exact failed/completed scope association at $width',
      (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': true});
        final verbose = verboseModeEnabled.value;
        verboseModeEnabled.value = true;
        addTearDown(() => verboseModeEnabled.value = verbose);
        final previous = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previous);
        final exports = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        const share = MethodChannel('dev.fluttercommunity.plus/share');
        messenger.setMockMethodCallHandler(share, (call) async {
          if (call.method == 'share') {
            exports.add((call.arguments as Map)['text'] as String);
          }
          return 'success';
        });
        addTearDown(() => messenger.setMockMethodCallHandler(share, null));
        tester.view.physicalSize = Size(width, 2600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final wire = (await tester.runAsync(_FailureServer.start))!;
        wire.creates = 1;
        wire.rows.add({
          'id': 1,
          'role': 'assistant',
          'content': 'Baseline context',
        });
        final connection = wire.connection.copyWith(
          singleLogin: true,
          signInMethod: 'none',
          desktopGatewayUrl: wire.connection.baseUrl,
        );
        final gateway = NextGenGateway(connection)..start();
        final chat = NgChatController(gateway, sessionId: 'stored');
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
        unawaited(chat.open());
        await tester.pumpWidget(
          ngD3App(
            preferences: await SharedPreferences.getInstance(),
            gateway: gateway,
            child: NgChatView(
              chat: chat,
              voiceComposerAdapter: FakeVoiceComposerAdapter(),
              voiceRecorder: FakeRecorder(),
            ),
          ),
        );
        await ngD3Until(tester, () => chat.runtimeId != null);
        final state = tester.state(find.byType(NgChatView));
        final scroll = tester
            .widget<ListView>(find.byType(ListView).first)
            .controller!;
        final composer = tester
            .widget<TextField>(find.byKey(const ValueKey('ng-composer-field')))
            .controller!;
        await tester.enterText(
          find.byKey(const ValueKey('ng-composer-field')),
          'First local prompt',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await ngD3Until(tester, () => wire.prompts.length == 1);
        wire.event('message.start', {}, turnId: 'wire-1');
        wire.event('message.delta', {
          'text': 'Repeated received body',
        }, turnId: 'wire-1');
        wire.running = false;
        wire.failed = true;
        wire.event('message.complete', {
          'text': 'Repeated received body',
          'status': 'error',
          'error': 'Deterministic first-turn failure',
          'partial': true,
        });
        await ngD3Until(tester, () => !chat.running);
        expect(chat.error, contains('Deterministic first-turn failure'));
        expect(
          wire.resumes,
          greaterThan(1),
          reason:
              'Stock ID-less completion requires real resume authority, not guessed terminal correlation.',
        );
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('ng-composer-field')),
          'Second local prompt',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await ngD3Until(tester, () => wire.prompts.length == 2);
        wire.finish('Repeated received body');
        await ngD3Until(tester, () => !chat.running);
        await tester.runAsync(chat.reloadTranscript);
        await tester.pumpAndSettle();
        scroll.jumpTo(0);
        await tester.pump();
        expect(tester.state(find.byType(NgChatView)), same(state));
        expect(
          tester.widget<ListView>(find.byType(ListView).first).controller,
          same(scroll),
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('ng-composer-field')),
              )
              .controller,
          same(composer),
        );
        expect(
          inChatSource(
            find.text('Repeated received body', findRichText: true),
            ChatDisplaySource.received,
          ),
          findsNWidgets(2),
        );
        expect(
          inChatSource(
            find.text('Repeated received body', findRichText: true),
            ChatDisplaySource.canonical,
          ),
          findsOneWidget,
        );
        expect(wire.prompts.map((p) => p['text']), [
          'First local prompt${AndroidPromptContext.suffix}',
          'Second local prompt${AndroidPromptContext.suffix}',
        ]);
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Export / share'));
        await tester.pumpAndSettle();
        expect(exports, hasLength(1));
        final output = exports.single;
        final received = output
            .split('## Received output — match to saved history unconfirmed')
            .last;
        expect(received.split('Turn failed'), hasLength(2));
        expect(received.split('Turn completed'), hasLength(2));
        expect(
          received.indexOf('Turn failed'),
          lessThan(received.indexOf('First local prompt')),
        );
        expect(
          received.indexOf('Turn completed'),
          greaterThan(received.indexOf('First local prompt')),
        );
        expect(
          received.indexOf('Turn completed'),
          lessThan(received.indexOf('Second local prompt')),
        );
        expect(
          inChatSource(
            find.text('Turn failed · Local prompt context'),
            ChatDisplaySource.received,
          ),
          findsOneWidget,
        );
        expect(
          inChatSource(
            find.text('Turn completed · Local prompt context'),
            ChatDisplaySource.received,
          ),
          findsOneWidget,
        );
        expect(
          output,
          contains('Received output — match to saved history unconfirmed'),
        );
        expect(output.split('Repeated received body'), hasLength(4));
        expect(
          output,
          contains(RegExp('failed|failure|interrupted', caseSensitive: false)),
          reason:
              'A later successful turn must not erase known failed status from the earlier received scope.',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        dispose();
        await tester.runAsync(wire.close);
        await tester.pump(const Duration(seconds: 21));
      },
    );
  }
}

class _FailureServer extends NgD3BindingServer {
  _FailureServer(super.server);
  bool failed = false;
  static Future<_FailureServer> start() async {
    final s = _FailureServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    s.server.listen(s.handle);
    return s;
  }

  bool _closing = false;

  @override
  Future<void> close() async {
    _closing = true;
    await super.close();
  }

  @override
  Future<void> handle(HttpRequest request) async {
    if (request.uri.path != '/api/ws') return super.handle(request);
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
      if (_closing) return;
      final frame = jsonDecode(raw as String) as Map;
      if (frame['method'] == null) return;
      final result = <String, dynamic>{'ok': true};
      if (frame['method'] == 'session.resume') {
        resumes++;
        result.addAll({
          'session_id': 'runtime',
          'stored_session_id': 'stored',
          'running': running,
          'status': failed
              ? 'error'
              : running
              ? 'running'
              : 'idle',
          if (failed)
            'inflight': {
              'status': 'error',
              'error': 'Deterministic first-turn failure',
            },
        });
      } else if (frame['method'] == 'prompt.submit') {
        prompts.add(Map<String, dynamic>.from(frame['params'] as Map));
        running = true;
        failed = false;
      }
      if (socket.readyState == WebSocket.open) {
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      }
    });
  }
}
