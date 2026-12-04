import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'support/ng_migration_c_chat.dart';
import 'package:hermes_android/core/utils/chat_display_items.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d1_wire.dart' show BindingServer, widgetUntil;
import 'support/unreconciled_policy.dart';

// Independent CORE SPEC schedules; real stock-shaped HTTP/WS + production
// Send/Refresh/export/NgChatView, no injected owner event or private callback.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? old;
  final exports = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    old = HttpOverrides.current;
    HttpOverrides.global = null;
    exports.clear();
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        if (call.method == 'share') {
          exports.add((call.arguments as Map)['text'] as String);
        }
        return 'success';
      },
    );
  });
  tearDown(() {
    HttpOverrides.global = old;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      null,
    );
  });
  for (final width in [400.0, 1000.0]) {
    for (final check in ['canonical-controls', 'known-status']) {
      testWidgets(
        'CORE78 $check failed partial then successful identical-body receipt at $width',
        (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 2600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final wire = (await tester.runAsync(BindingServer.start))!;
          wire.creates = 1;
          wire.rows.add({
            'id': 1,
            'role': 'assistant',
            'content': 'Baseline context',
          });
          final view = NgMigrationCChat(
            connection: wire.connection,
            sessionId: 'stored',
            title: 'Independent receipts',
          );
          final owner = view.chat;
          try {
            view.gateway.start();
            unawaited(owner.open());
            await view.pump(tester);
            await widgetUntil(
              tester,
              () =>
                  owner.items.isNotEmpty &&
                  owner.runtimeId != null &&
                  find
                      .byWidgetPredicate(
                        (w) => w is IconButton && w.tooltip == 'Send',
                      )
                      .evaluate()
                      .isNotEmpty,
            );
            final state = tester.state(find.byType(NgChatView));
            final scroll = tester
                .widget<ListView>(find.byType(ListView).first)
                .controller!;
            final composer = tester
                .widget<TextField>(find.byType(TextField))
                .controller!;
            await tester.enterText(
              find.byType(TextField),
              'First local prompt',
            );
            await tester.pump();
            await tester.tap(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Send',
              ),
            );
            await widgetUntil(tester, () => wire.prompts.length == 1);
            wire.event('message.start', {}, turnId: 'wire-1');
            wire.event('message.delta', {
              'text': 'Repeated received body',
            }, turnId: 'wire-1');
            wire.running = false;
            wire.event('turn.error', {
              'message': 'Deterministic first-turn failure',
            }, turnId: 'wire-1');
            await widgetUntil(
              tester,
              () => !owner.running && owner.error != null,
            );
            expect(owner.error, contains('Deterministic first-turn failure'));
            await tester.pumpAndSettle();
            await tester.pump(
              const Duration(seconds: 8),
            ); // expire only existing snackbar, not a race barrier
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byType(TextField),
              'Second local prompt',
            );
            await tester.pump();
            await tester.tap(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Send',
              ),
            );
            await widgetUntil(tester, () => wire.prompts.length == 2);
            wire.finish('Repeated received body');
            await widgetUntil(tester, () => !owner.running);
            await widgetUntil(
              tester,
              () => owner.items.whereType<NgUserItem>().isNotEmpty,
            );
            await tester.pump(const Duration(seconds: 1));
            scroll.jumpTo(0);
            await tester.pump();
            expect(tester.state(find.byType(NgChatView)), same(state));
            expect(
              tester.widget<ListView>(find.byType(ListView).first).controller,
              same(scroll),
            );
            expect(
              tester.widget<TextField>(find.byType(TextField)).controller,
              same(composer),
            );
            expect(
              owner.items.whereType<NgAssistantItem>().where(
                (r) => r.text == 'Repeated received body',
              ),
              hasLength(2),
            );
            expect(
              inChatSource(
                find.text('Repeated received body'),
                ChatDisplaySource.received,
              ),
              findsNWidgets(2),
            );
            expect(
              inChatSource(
                find.text('Repeated received body'),
                ChatDisplaySource.canonical,
              ),
              findsOneWidget,
            );
            expect(wire.prompts.map((p) => p['text']), [
              'First local prompt',
              'Second local prompt',
            ]);
            await tester.tap(
              find.byKey(const ValueKey('ng-chat-actions-menu')).hitTestable(),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Export / share').hitTestable());
            await tester.pumpAndSettle();
            expect(exports, hasLength(1));
            final output = exports.single;
            expect(
              output,
              contains('Received output — match to saved history unconfirmed'),
            );
            expect(output.split('Repeated received body'), hasLength(4));
            final renderedText = tester
                .widgetList<Text>(find.byType(Text))
                .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
                .join('\n');
            debugPrint(
              'CORE78 observation width=$width check=$check running=${owner.running} error=${owner.error} items=${owner.items} rendered=$renderedText export=$output',
            );
            if (check == 'known-status') {
              // Received text remains, but its known failure must remain attached
              // to that retained scope; an expired toast/latest success is not it.
              expect(
                renderedText,
                contains(
                  RegExp(r'failed|failure|interrupted', caseSensitive: false),
                ),
                reason:
                    'R must retain known failed status after the next successful turn; match-unconfirmed is persistence provenance, not lifecycle outcome',
              );
            }
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.runAsync(() async {
              view.dispose();
              await wire.close();
            });
            await tester.pump(const Duration(seconds: 16));
          }
        },
        timeout: const Timeout(Duration(seconds: 45)),
      );
    }
  }
}
