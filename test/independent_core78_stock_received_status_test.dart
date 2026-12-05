import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d2_wire_transport.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

// CORE78: stock HTTP/WS, real NextGen Send and native transcript share.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    mockChatImageRecovery();
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
  });
  for (final width in [400.0, 1000.0]) {
    for (final check in ['canonical-controls', 'known-status']) {
      testWidgets(
        'CORE78-STOCK $check failed partial then successful identical-body receipt at $width',
        (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 2600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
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
          final wire = (await tester.runAsync(_FailureServer.start))!;
          wire.creates = 1;
          wire.rows.add({
            'id': 1,
            'role': 'assistant',
            'content': 'Baseline context',
          });
          final h = WireChat(tester, wire);
          Future<void> closeFixture() async {
            await h.close();
            await tester.runAsync(wire.close);
          }

          addTearDown(closeFixture);
          try {
          await h.mount();
          final state = tester.state(find.byType(NgChatView));
          final scroll = tester
              .widget<ListView>(find.byType(ListView).first)
              .controller!;
          final composer = tester.widget<TextField>(wireComposer()).controller!;
          await h.send('First local prompt', 1);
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
          await widgetUntil(tester, () => !h.chat.running);
          expect(h.chat.lastTurnFailed, isTrue);
          final failedReceipt = h.chat.items.whereType<NgAssistantItem>().last;
          expect(failedReceipt.text, 'Repeated received body');
          await tester.pump(const Duration(seconds: 8));
          await h.send('Second local prompt', 2);
          wire.finish('Repeated received body');
          await widgetUntil(tester, () => !h.chat.running);
          await wirePump(tester);
          expect(h.chat.lastTurnFailed, isFalse);
          expect(h.chat.items, contains(same(failedReceipt)));
          final repeatedAssistants = h.chat.items
              .whereType<NgAssistantItem>()
              .where((i) => i.text == 'Repeated received body')
              .toList();
          // Core settled history refresh publishes the canonical row alongside
          // both uncorrelated received copies without text-equality adoption.
          expect(
            repeatedAssistants.where((i) => i.receivedUnconfirmed),
            hasLength(2),
          );
          expect(
            repeatedAssistants.where((i) => !i.receivedUnconfirmed),
            hasLength(1),
          );
          expect(tester.state(find.byType(NgChatView)), same(state));
          expect(
            tester.widget<ListView>(find.byType(ListView).first).controller,
            same(scroll),
          );
          expect(
            tester.widget<TextField>(wireComposer()).controller,
            same(composer),
          );
          expect(wire.prompts.map((p) => p['text']), [
            AndroidPromptContext.forModel('First local prompt'),
            AndroidPromptContext.forModel('Second local prompt'),
          ]);
          expect(
            wire.prompts.every((p) => p['session_id'] == 'runtime'),
            isTrue,
          );
          if (check == 'known-status') {
            final rendered = tester
                .widgetList<Text>(find.byType(Text))
                .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
                .join('\n');
            expect(
              rendered,
              contains(
                RegExp(r'failed|failure|interrupted', caseSensitive: false),
              ),
              reason:
                  'known failure belongs to the retained first receipt, not an expired toast or latest-turn status',
            );
          } else {
            // Storage confirms an identical body, not either received identity.
            // A physical resync may not erase those two uncorrelated receipts.
            h.chat.resync();
            await widgetUntil(tester, () => wire.resumes > 1);
            await wirePump(tester);
            expect(
              wireTexts(h.chat).where((t) => t == 'Repeated received body'),
              hasLength(3),
            );
            expect(find.text('Repeated received body'), findsNWidgets(3));
            expect(
              wireTexts(h.chat),
              containsAll(['First local prompt', 'Second local prompt']),
            );
            await tester.tap(
              find.byKey(
                ValueKey(
                  width < 480 ? 'chat-tools-menu' : 'ng-chat-actions-menu',
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Export / share').hitTestable());
            await wirePump(tester);
            expect(exports, hasLength(1));
            expect(
              exports.single,
              contains('Received output — match to saved history unconfirmed'),
            );
            expect(
              exports.single.split('Repeated received body'),
              hasLength(4),
            );
          }
          expect(wire.prompts, hasLength(2));
          expect(tester.takeException(), isNull);
          } finally {
            await closeFixture();
          }
        },
      );
    }
  }
}

// Stock ID-less terminal hint: known failure comes from a subsequent real
// session.resume response, not terminal self-correlation or an owner seam.
class _FailureServer extends BindingServer {
  _FailureServer(super.server);
  bool failed = false;
  static Future<_FailureServer> start() async {
    final s = _FailureServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    s.server.listen(s.handle);
    return s;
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
