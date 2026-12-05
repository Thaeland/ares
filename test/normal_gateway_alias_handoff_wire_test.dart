import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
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

  testWidgets(
    'NextGen rejected create rolls back admission and never emits a prompt',
    (tester) async {
      final wire = (await tester.runAsync(
        () => StrictAuthorityGateway.start(
          handler: (method, _) => method == 'session.create'
              ? {
                  'error': {
                    'code': -32602,
                    'message': 'Rejected binding',
                    'data': {'reason': 'invalid_params'},
                  },
                }
              : null,
          http: _emptyHistory,
        ),
      ))!;
      late final NextGenGateway gateway;
      await tester.runAsync(() async {
        gateway = NextGenGateway(wire.connection())..start();
        await gateway.connected();
      });
      final chat = NgChatController(gateway, title: 'Rejected binding');
      try {
        await tester.pumpWidget(
          ngD6WireApp(
            preferences: await SharedPreferences.getInstance(),
            gateway: gateway,
            chat: chat,
          ),
        );
        await tester.enterText(ngD6Composer(), 'Never on wire');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await pumpD6Wire(
          tester,
          until: () =>
              chat.items.whereType<NgUserItem>().isNotEmpty &&
              chat.items.whereType<NgUserItem>().last.failure != null,
        );
        expect(wire.calls('session.create'), hasLength(1));
        expect(wire.calls('prompt.submit'), isEmpty);
        expect(chat.storedId, isNull);
        expect(chat.runtimeId, isNull);
        expect(chat.running, isFalse);
        expect(
          chat.items.whereType<NgUserItem>().single.failure,
          contains('Rejected binding'),
        );
      } finally {
        await tester.runAsync(() async {
          chat.dispose();
          gateway.dispose();
          await wire.close();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );

  testWidgets(
    'successful create followed by local binding failure never emits and '
    'explicit known-id retry is the only successor',
    (tester) async {
      final wire = (await tester.runAsync(
        () => StrictAuthorityGateway.start(http: _emptyHistory),
      ))!;
      late final NextGenGateway gateway;
      await tester.runAsync(() async {
        gateway = NextGenGateway(wire.connection())..start();
        await gateway.connected();
      });
      var rejectBinding = true;
      final created = <String>[];
      final chat = NgChatController(
        gateway,
        title: 'Local binding failure',
        onCreated: (id) {
          created.add(id);
          if (rejectBinding) throw StateError('Rejected local binding');
        },
      );
      try {
        await tester.pumpWidget(
          ngD6WireApp(
            preferences: await SharedPreferences.getInstance(),
            gateway: gateway,
            chat: chat,
          ),
        );
        await pumpD6Wire(tester);
        await tester.enterText(ngD6Composer(), 'Never on first wire');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await pumpD6Wire(
          tester,
          until: () =>
              chat.items.whereType<NgUserItem>().isNotEmpty &&
              chat.items.whereType<NgUserItem>().last.failure != null,
        );
        expect(wire.calls('session.create'), hasLength(1));
        expect(wire.calls('prompt.submit'), isEmpty);
        expect(created, hasLength(1));
        expect(
          chat.items.whereType<NgUserItem>().last.failure,
          contains('Rejected local binding'),
        );

        rejectBinding = false;
        final accepted = await tester.runAsync(
          () => chat.send('Explicit known-id retry'),
        );
        expect(accepted, isTrue);
        expect(wire.calls('session.create'), hasLength(1));
        expect(wire.calls('prompt.submit'), hasLength(1));
        expect(
          wire.calls('prompt.submit').single['text'],
          AndroidPromptContext.forModel('Explicit known-id retry'),
        );
      } finally {
        await tester.runAsync(() async {
          chat.dispose();
          gateway.dispose();
          await wire.close();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );

  for (final canonicalViewBeforeCreateReply in [false, true]) {
    testWidgets('NextGen delayed create converges in the retained controller; '
        'canonical view before reply=$canonicalViewBeforeCreateReply', (
      tester,
    ) async {
      final entered = Completer<void>();
      final release = Completer<void>();
      late StrictAuthorityGateway wire;
      wire = (await tester.runAsync(
        () => StrictAuthorityGateway.start(
          handler: (method, params) async {
            if (method == 'session.create') {
              if (!entered.isCompleted) entered.complete();
              await release.future;
              return wire.snapshot('runtime-stored')
                ..['stored_session_id'] = 'stored';
            }
            if (method == 'prompt.submit') {
              return {
                'status': 'started',
                'execution_generation': 1,
                'admission_id': 'adm-1',
                'ref': {'profile_id': '/home/hermes', 'session_id': 'stored'},
                'sequence': 1,
              };
            }
            return null;
          },
          http: _emptyHistory,
        ),
      ))!;
      late final NextGenGateway gateway;
      await tester.runAsync(() async {
        gateway = NextGenGateway(wire.connection())..start();
        await gateway.connected();
      });
      final created = <String>[];
      final chat = NgChatController(
        gateway,
        title: 'Original',
        workingDirectory: '/project',
        onCreated: created.add,
      );
      final prefs = await SharedPreferences.getInstance();
      try {
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            home: ngD6WireApp(preferences: prefs, gateway: gateway, chat: chat),
          ),
        );
        await pumpD6Wire(tester);
        final sourceState = tester.state(find.byType(NgChatView));
        await tester.enterText(ngD6Composer(), 'First explicit send');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await drainD6Wire(tester, until: () => entered.isCompleted);

        if (canonicalViewBeforeCreateReply) {
          unawaited(
            navigator.currentState!.push<void>(
              MaterialPageRoute(
                builder: (_) => ngD6WireApp(
                  preferences: prefs,
                  gateway: gateway,
                  chat: chat,
                ),
              ),
            ),
          );
          await pumpD6Wire(tester);
          expect(
            tester
                .widgetList<NgChatView>(
                  find.byType(NgChatView, skipOffstage: false),
                )
                .map((view) => view.chat),
            everyElement(same(chat)),
          );
        }

        release.complete();
        await pumpD6Wire(
          tester,
          until: () => wire.calls('prompt.submit').length == 1,
        );
        expect(created, ['stored']);
        expect(chat.storedId, 'stored');
        expect(chat.runtimeId, 'runtime-stored');
        expect(chat.draftKey, startsWith('local-draft/'));
        expect(wire.calls('session.create'), hasLength(1));
        expect(
          wire.calls('prompt.submit').single['text'],
          AndroidPromptContext.forModel('First explicit send'),
        );
        expect(
          wire.calls('prompt.submit').single['session_id'],
          'runtime-stored',
        );
        expect(wire.calls('prompt.submit').single['submission_id'], isNotEmpty);
        expect(wire.calls('prompt.submit').single['profile'], isNull);

        // prompt_turn.py:1188-1190 emits message.start before run_body.
        wire.emit('message.start', sessionId: 'runtime-stored', payload: {});
        wire.emit(
          'message.complete',
          sessionId: 'runtime-stored',
          payload: {'text': 'First answer', 'status': 'complete'},
          envelope: const {
            'replay_epoch': 'strict-epoch',
            'seq': 1,
            'execution_generation': 1,
          },
        );
        await pumpD6Wire(tester, until: () => !chat.running);
        expect(ngD6AssistantText(chat), contains('First answer'));
        expect(wire.calls('prompt.submit'), hasLength(1));
        if (canonicalViewBeforeCreateReply) {
          navigator.currentState!.pop();
          await tester.pumpAndSettle();
          expect(tester.state(find.byType(NgChatView)), same(sourceState));
          expect(find.text('First answer'), findsOneWidget);
        }
      } finally {
        if (!release.isCompleted) release.complete();
        await tester.runAsync(() async {
          chat.dispose();
          gateway.dispose();
          await wire.close();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    });
  }

  testWidgets(
    'two real NextGen routes over one controller retain one turn and the newer draft',
    (tester) async {
      final f = (await tester.runAsync(
        () => NgMigrationD6WireChat.start(
          handler: (method, _) => method == 'prompt.submit'
              ? {
                  'status': 'started',
                  'execution_generation': 1,
                  'admission_id': 'adm-route',
                  'ref': {'profile_id': '/home/hermes', 'session_id': 'stored'},
                  'sequence': 1,
                }
              : null,
        ),
      ))!;
      try {
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(navigatorKey: navigator, home: f.app()),
        );
        await pumpD6Wire(tester);
        await tester.enterText(ngD6Composer(), 'Original route prompt');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await pumpD6Wire(
          tester,
          until: () => f.server.calls('prompt.submit').length == 1,
        );
        unawaited(
          navigator.currentState!.push<void>(
            MaterialPageRoute(builder: (_) => f.app()),
          ),
        );
        await pumpD6Wire(tester);
        // Finish the route animation without waiting on the live spinner.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(find.byType(NgChatView), findsOneWidget);
        expect(
          tester
              .widgetList<NgChatView>(
                find.byType(NgChatView, skipOffstage: false),
              )
              .map((view) => view.chat),
          everyElement(same(f.chat)),
        );
        await tester.enterText(
          ngD6Composer().last,
          'Newer canonical next draft',
        );
        // prompt_turn.py:1188-1190 emits message.start before run_body.
        f.server.emit(
          'message.start',
          sessionId: f.chat.runtimeId,
          payload: {},
        );
        f.server.emit(
          'message.complete',
          sessionId: f.chat.runtimeId,
          payload: {'text': 'Shared live answer', 'status': 'complete'},
          envelope: const {'replay_epoch': 'strict-epoch', 'seq': 1},
        );
        await pumpD6Wire(tester, until: () => !f.chat.running);
        expect(find.text('Shared live answer'), findsOneWidget);
        expect(f.server.calls('prompt.submit'), hasLength(1));
        expect(
          tester.widget<TextField>(ngD6Composer().last).controller!.text,
          'Newer canonical next draft',
        );
        navigator.currentState!.pop();
        await pumpD6Wire(tester);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(find.text('Shared live answer'), findsOneWidget);
        expect(f.server.calls('prompt.submit'), hasLength(1));
      } finally {
        await f.dispose(tester);
      }
    },
  );

  testWidgets(
    'canonical reopen reads the migrated new-chat draft and never replays the receipt',
    (tester) async {
      final f = (await tester.runAsync(
        () => NgMigrationD6WireChat.start(sessionId: null),
      ))!;
      try {
        await f.mount(tester);
        await tester.enterText(ngD6Composer(), 'Unsent original');
        await pumpD6Wire(tester);
        final localKey = f.chat.draftKey;
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpD6Wire(tester);
        expect(
          await ComposerDraftStore.read(
            connectionId: f.connection.id,
            sessionId: localKey,
          ),
          'Unsent original',
        );
        expect(f.server.calls('prompt.submit'), isEmpty);
        expect(f.server.calls('session.create'), isEmpty);
      } finally {
        await f.dispose(tester);
      }
    },
  );

  testWidgets(
    'canonical-first restart recovers an active owner receipt without replay',
    (tester) async {
      var active = false;
      late StrictAuthorityGateway wire;
      wire = (await tester.runAsync(
        () => StrictAuthorityGateway.start(
          handler: (method, _) {
            if (method == 'session.resume') {
              return wire.snapshot('stored', running: active);
            }
            if (method == 'prompt.submit') {
              active = true;
              return {
                'status': 'started',
                'execution_generation': 1,
                'admission_id': 'adm-restart',
                'ref': {'profile_id': '/home/hermes', 'session_id': 'stored'},
                'sequence': 1,
              };
            }
            return null;
          },
          http: _emptyHistory,
        ),
      ))!;
      late NextGenGateway firstGateway;
      late NgChatController first;
      NextGenGateway? secondGateway;
      NgChatController? second;
      var firstDisposed = false;
      try {
        await tester.runAsync(() async {
          firstGateway = NextGenGateway(wire.connection())..start();
          await firstGateway.connected();
          first = NgChatController(
            firstGateway,
            sessionId: 'stored',
            title: 'Before restart',
          );
          await first.open();
        });
        await tester.pumpWidget(
          ngD6WireApp(
            preferences: await SharedPreferences.getInstance(),
            gateway: firstGateway,
            chat: first,
          ),
        );
        await pumpD6Wire(tester);
        await tester.enterText(ngD6Composer(), 'Survive owner restart');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await pumpD6Wire(
          tester,
          until: () => wire.calls('prompt.submit').length == 1,
        );
        expect(first.running, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          first.dispose();
          firstGateway.dispose();
          firstDisposed = true;
        });

        await tester.runAsync(() async {
          secondGateway = NextGenGateway(wire.connection())..start();
          await secondGateway!.connected();
          second = NgChatController(
            secondGateway!,
            sessionId: 'stored',
            title: 'After restart',
          );
          await second!.open();
        });
        await tester.pumpWidget(
          ngD6WireApp(
            preferences: await SharedPreferences.getInstance(),
            gateway: secondGateway!,
            chat: second!,
          ),
        );
        await pumpD6Wire(tester);
        expect(second!.running, isTrue);
        expect(wire.calls('prompt.submit'), hasLength(1));
        active = false;
        // prompt_turn.py:1188-1190 emits message.start before run_body.
        wire.emit('message.start', sessionId: 'stored', payload: {});
        wire.emit(
          'message.complete',
          sessionId: 'stored',
          payload: {'text': 'Recovered answer', 'status': 'complete'},
          envelope: const {
            'replay_epoch': 'strict-epoch',
            'seq': 1,
            'execution_generation': 1,
          },
        );
        await pumpD6Wire(tester, until: () => !second!.running);
        expect(ngD6AssistantText(second!), contains('Recovered answer'));
        expect(wire.calls('prompt.submit'), hasLength(1));
      } finally {
        await tester.runAsync(() async {
          if (!firstDisposed) {
            first.dispose();
            firstGateway.dispose();
          }
          second?.dispose();
          secondGateway?.dispose();
          await wire.close();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );
}

Future<(int, Object?)?> _emptyHistory(HttpRequest request) async {
  if (request.uri.path.endsWith('/messages')) return (200, {'data': []});
  if (request.uri.path == '/api/model/info') {
    return (200, {'model': 'gpt-test', 'provider': 'openai'});
  }
  return null;
}
