import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_wire_chat.dart';
import 'support/strict_authority_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previous;
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() => HttpOverrides.global = previous);

  for (final width in [400.0, 1000.0]) {
    for (final shape in ['empty', 'lower', 'unidentified']) {
      for (final staleError in [false, true]) {
        testWidgets(
          'NextGen CORE78 failed live output survives physically superseded '
          'history $shape staleError=$staleError width=$width',
          (tester) async {
            await tester.binding.setSurfaceSize(Size(width, 2200));
            final rows = <Map<String, dynamic>>[
              {
                'id': 37,
                'role': 'assistant',
                'content': 'Loaded canonical base',
              },
            ];
            _Hold? hold;
            late StrictAuthorityGateway wire;
            wire = (await tester.runAsync(
              () => StrictAuthorityGateway.start(
                handler: (method, _) => method == 'prompt.submit'
                    ? {
                        'status': 'started',
                        'execution_generation': 1,
                        'admission_id': 'adm-core78',
                        'ref': {
                          'profile_id': '/home/hermes',
                          'session_id': 'stored',
                        },
                        'sequence': 1,
                      }
                    : null,
                http: (request) async {
                  if (request.uri.path.endsWith('/messages')) {
                    final active = hold;
                    final captured = [
                      for (final row in rows) Map<String, dynamic>.from(row),
                    ];
                    if (active != null && !active.entered.isCompleted) {
                      active.entered.complete();
                      await active.gate.future;
                      if (active.status != 200) {
                        active.delivered.complete();
                        return (
                          active.status,
                          {'detail': 'held stale failure'},
                        );
                      }
                      active.delivered.complete();
                    }
                    return (200, {'data': captured});
                  }
                  if (request.uri.path == '/api/model/info') {
                    return (200, {'model': 'gpt-test', 'provider': 'openai'});
                  }
                  return null;
                },
              ),
            ))!;
            late final NextGenGateway gateway;
            await tester.runAsync(() async {
              gateway = NextGenGateway(wire.connection())..start();
              await gateway.connected();
            });
            final chat = NgChatController(
              gateway,
              sessionId: 'stored',
              title: 'Physical freshness',
            );
            try {
              await tester.runAsync(chat.open);
              await tester.pumpWidget(
                ngD6WireApp(
                  preferences: await SharedPreferences.getInstance(),
                  gateway: gateway,
                  chat: chat,
                ),
              );
              await pumpD6Wire(tester);
              expect(find.text('Loaded canonical base'), findsOneWidget);
              final state = tester.state(find.byType(NgChatView));
              final scroll = tester
                  .widget<ListView>(find.byKey(const ValueKey('ng-transcript')))
                  .controller;

              await tester.enterText(ngD6Composer(), 'Failed receipt prompt');
              await tester.pump();
              await tester.tap(find.byTooltip('Send'));
              await pumpD6Wire(
                tester,
                until: () {
                  final users = chat.items.whereType<NgUserItem>();
                  return wire.calls('prompt.submit').length == 1 ||
                      chat.error != null ||
                      (users.isNotEmpty && users.last.failure != null);
                },
              );
              expect(
                wire.calls('prompt.submit'),
                hasLength(1),
                reason:
                    'send error=${chat.error}; user failure='
                    '${chat.items.whereType<NgUserItem>().lastOrNull?.failure}; '
                    'wire=${wire.frames.map((frame) => frame.method).toList()}',
              );
              wire.emit(
                'message.start',
                sessionId: 'stored',
                envelope: const {'replay_epoch': 'strict-epoch', 'seq': 1},
              );
              wire.emit(
                'message.delta',
                sessionId: 'stored',
                payload: {'text': 'Retained failed output'},
                envelope: const {'replay_epoch': 'strict-epoch', 'seq': 2},
              );
              wire.emit(
                'turn.error',
                sessionId: 'stored',
                payload: {'message': 'fixture failure'},
                envelope: const {'replay_epoch': 'strict-epoch', 'seq': 3},
              );
              await pumpD6Wire(tester, until: () => !chat.running);
              expect(chat.lastTurnFailed, isTrue);
              expect(find.text('Retained failed output'), findsOneWidget);
              final failedAssistant = chat.items
                  .whereType<NgAssistantItem>()
                  .last;

              hold = _Hold(staleError ? 503 : 200);
              rows.add({
                'id': 99,
                'role': 'assistant',
                'content': 'Never accepted stale canonical',
              });
              late final Future<void> stale;
              // Create the request in the real-async zone that awaits it below;
              // a fake-zone response continuation is not pumped by runAsync.
              await tester.runAsync(() {
                stale = chat.reloadTranscript().catchError((_) {});
                return Future<void>.value();
              });
              await drainD6Wire(
                tester,
                until: () => hold?.entered.isCompleted ?? false,
              );

              final latest = switch (shape) {
                'empty' => <Map<String, dynamic>>[],
                'lower' => [
                  {
                    'id': 1,
                    'role': 'assistant',
                    'content': 'New compressed canonical',
                  },
                ],
                _ => [
                  {'role': 'assistant', 'content': 'New anonymous canonical'},
                ],
              };
              rows
                ..clear()
                ..addAll(latest);
              await tester.runAsync(chat.reloadTranscript);
              hold.gate.complete();
              await tester.runAsync(() => stale);
              await pumpD6Wire(
                tester,
                until: () => hold!.delivered.isCompleted,
              );

              // Establish retained content before inspecting its rendered owner.
              expect(
                chat.items.whereType<NgAssistantItem>(),
                contains(same(failedAssistant)),
                reason:
                    'a fresh canonical snapshot must retain failed live output',
              );
              expect(tester.state(find.byType(NgChatView)), same(state));
              expect(
                tester
                    .widget<ListView>(
                      find.byKey(const ValueKey('ng-transcript')),
                    )
                    .controller,
                same(scroll),
              );
              expect(find.text('Never accepted stale canonical'), findsNothing);
              expect(
                chat.items.whereType<NgAssistantItem>(),
                contains(same(failedAssistant)),
                reason:
                    'CORE78: a late physical history response must not replace '
                    'the failed live receipt projection',
              );
              expect(find.text('Retained failed output'), findsOneWidget);
              if (shape == 'empty') {
                expect(
                  chat.items.whereType<NgAssistantItem>().map(
                    (item) => item.text,
                  ),
                  isNot(contains('Never accepted stale canonical')),
                );
              } else {
                expect(
                  find.text(
                    shape == 'lower'
                        ? 'New compressed canonical'
                        : 'New anonymous canonical',
                  ),
                  findsOneWidget,
                );
              }
              expect(find.byType(MaterialBanner), findsNothing);
              expect(find.byType(LinearProgressIndicator), findsNothing);
              expect(wire.calls('prompt.submit'), hasLength(1));
              expect(tester.takeException(), isNull);
            } finally {
              final active = hold;
              if (active != null && !active.gate.isCompleted) {
                active.gate.complete();
              }
              await tester.runAsync(() async {
                chat.dispose();
                gateway.dispose();
                await wire.close();
              });
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.binding.setSurfaceSize(null);
              await tester.pump();
            }
          },
        );
      }
    }
  }
}

class _Hold {
  _Hold(this.status);
  final int status;
  final entered = Completer<void>();
  final gate = Completer<void>();
  final delivered = Completer<void>();
}
