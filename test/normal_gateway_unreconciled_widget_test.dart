import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/controllers/hands_free_conversation_controller.dart'
    show HandsFreeSpeechOutcome;
import 'package:hermes_android/core/services/auto_speak_replies.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/read_aloud.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_wire_chat.dart';
import 'support/strict_authority_server.dart';
import 'support/voice_live_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previous;
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() {
    HttpOverrides.global = previous;
    autoSpeakRepliesEnabled.value = false;
    AutoReadLedger.reset();
  });

  for (final width in [400.0, 1000.0]) {
    for (final verbose in [false, true]) {
      testWidgets(
        'NextGen live output has no retired Classic NOTICE chrome at $width '
        'with verbose $verbose',
        (tester) async {
          SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
          await tester.binding.setSurfaceSize(Size(width, 1400));
          final f = (await tester.runAsync(
            () => _DynamicFixture.start(
              rows: [
                {'id': 37, 'role': 'assistant', 'content': 'Saved context'},
              ],
            ),
          ))!;
          try {
            await f.mount(tester, textScale: 1.7);
            await _send(tester, f, 'Prompt');
            f.emit('message.start', const {}, seq: 1);
            f.emit('message.delta', {'text': 'Received reply'}, seq: 2);
            await pumpD6Wire(tester);
            expect(find.text('Saved context'), findsOneWidget);
            expect(
              find.text('Received reply'),
              verbose ? findsOneWidget : findsNothing,
              reason: 'quiet mode must withhold an uncompleted received reply',
            );
            expect(find.textContaining('match to saved history'), findsNothing);
            expect(find.textContaining('Received ·'), findsNothing);

            f.emit('reasoning.delta', {'text': 'Private reasoning'}, seq: 3);
            f.emit('message.complete', {
              'text': 'Received reply',
              'status': 'complete',
            }, seq: 4);
            await pumpD6Wire(tester, until: () => !f.chat.running);
            expect(find.text('Received reply'), findsOneWidget);
            expect(
              find.textContaining('Private reasoning'),
              verbose ? findsWidgets : findsNothing,
            );
            expect(f.server.calls('prompt.submit'), hasLength(1));
            expect(tester.takeException(), isNull);
          } finally {
            await f.dispose(tester);
            await tester.binding.setSurfaceSize(null);
          }
        },
      );
    }
  }

  for (final width in [400.0, 1000.0]) {
    for (final mode in ['loading', '500']) {
      testWidgets(
        'NextGen accepted stored rows remain usable during $mode at $width',
        (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 1400));
          final f = (await tester.runAsync(
            () => _DynamicFixture.start(
              rows: [
                {
                  'id': 37,
                  'role': 'assistant',
                  'content': 'Already accepted saved context',
                },
              ],
            ),
          ))!;
          try {
            await f.mount(tester);
            final original = f.chat.items.whereType<NgAssistantItem>().single;
            f.mode = mode;
            unawaited(f.chat.reloadTranscript().catchError((_) {}));
            await drainD6Wire(
              tester,
              until: () => f.entered?.isCompleted ?? false,
            );
            await tester.pump();
            expect(find.text('Already accepted saved context'), findsOneWidget);
            expect(
              f.chat.items.whereType<NgAssistantItem>().single,
              same(original),
            );
            expect(find.byType(Scrollable), findsWidgets);
            expect(f.server.calls('prompt.submit'), isEmpty);
            if (mode == '500') {
              f.release();
              await pumpD6Wire(tester, until: () => f.delivered.isCompleted);
            }
            expect(find.text('Already accepted saved context'), findsOneWidget);
            expect(tester.takeException(), isNull);
          } finally {
            await f.dispose(tester);
            await tester.binding.setSurfaceSize(null);
          }
        },
      );
    }
  }

  for (final width in [400.0, 1000.0]) {
    testWidgets(
      'NextGen transcript keeps controller, draft, live reasoning/tools and '
      'ordered export at $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 2200));
        final shared = <String>[];
        final f = (await tester.runAsync(
          () => _DynamicFixture.start(
            rows: [
              {'id': 37, 'role': 'assistant', 'content': 'Old saved context'},
            ],
          ),
        ))!;
        try {
          await f.mount(
            tester,
            textScale: 1.7,
            shareTranscript: (_, text) async => shared.add(text),
          );
          final viewState = tester.state(find.byType(NgChatView));
          final scroll = tester
              .widget<Scrollable>(find.byType(Scrollable).first)
              .controller;
          await _send(tester, f, 'Local prompt context');
          f.emit('message.start', const {}, seq: 1);
          f.emit('reasoning.delta', {'text': 'Inspect reasoning'}, seq: 2);
          f.emit('tool.start', {
            'name': 'read_file',
            'tool_id': 'tool-id',
          }, seq: 3);
          f.emit('message.delta', {'text': 'Current received answer'}, seq: 4);
          await pumpD6Wire(tester);
          final assistant = f.chat.items.whereType<NgAssistantItem>().last;
          final tool = assistant.tools.single;
          expect(assistant.reasoning, 'Inspect reasoning');
          expect(tool.name, 'read_file');
          expect(tool.running, isTrue);
          await tester.enterText(ngD6Composer(), 'Keep draft');
          final composer = tester.widget<TextField>(ngD6Composer()).controller!;
          composer.selection = const TextSelection(
            baseOffset: 2,
            extentOffset: 6,
          );
          final draft = composer.value;

          f.rows.add({
            'id': 41,
            'role': 'assistant',
            'content': 'Concurrent saved context',
          });
          await tester.runAsync(f.chat.reloadTranscript);
          await pumpD6Wire(tester);
          expect(find.text('Concurrent saved context'), findsOneWidget);
          expect(find.text('Current received answer'), findsOneWidget);

          f.emit('tool.complete', {
            'name': 'read_file',
            'tool_id': 'tool-id',
            'status': 'completed',
          }, seq: 5);
          f.emit('message.complete', {
            'text': 'Current received answer',
            'status': 'complete',
          }, seq: 6);
          await pumpD6Wire(tester, until: () => !f.chat.running);
          expect(tester.state(find.byType(NgChatView)), same(viewState));
          expect(
            tester.widget<Scrollable>(find.byType(Scrollable).first).controller,
            same(scroll),
          );
          expect(composer.value, draft);
          expect(
            f.chat.items.whereType<NgAssistantItem>().last,
            same(assistant),
          );
          expect(assistant.tools.single, same(tool));
          expect(tool.running, isFalse);

          final toolsMenu = width < 480
              ? find.byKey(const ValueKey('chat-tools-menu'))
              : find.byKey(const ValueKey('ng-chat-actions-menu'));
          await tester.tap(toolsMenu);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Export / share').hitTestable());
          await tester.pumpAndSettle();
          expect(shared, hasLength(1));
          expect(shared.single, contains('Old saved context'));
          expect(shared.single, contains('Concurrent saved context'));
          expect(shared.single, contains('Local prompt context'));
          expect(shared.single, contains('Current received answer'));
          expect(shared.single, contains('Inspect reasoning'));
          expect(
            shared.single.indexOf('Old saved context'),
            lessThan(shared.single.indexOf('Concurrent saved context')),
          );
          expect(
            shared.single.indexOf('Concurrent saved context'),
            lessThan(shared.single.indexOf('Current received answer')),
          );
          expect(f.server.calls('prompt.submit'), hasLength(1));
          expect(tester.takeException(), isNull);
        } finally {
          await f.dispose(tester);
          await tester.binding.setSurfaceSize(null);
        }
      },
    );
  }

  for (final width in [400.0, 1000.0]) {
    for (final mode in ['loading', '404', '500']) {
      testWidgets(
        'NextGen completed live output survives empty/unavailable history '
        '$mode at $width',
        (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 1400));
          final f = (await tester.runAsync(_DynamicFixture.start))!;
          try {
            await f.mount(tester);
            await _send(tester, f, 'Prompt');
            f.emit('message.start', const {}, seq: 1);
            f.emit('message.delta', {'text': 'Usable received'}, seq: 2);
            f.emit('message.complete', {
              'text': 'Usable received',
              'status': 'complete',
            }, seq: 3);
            await pumpD6Wire(tester, until: () => !f.chat.running);
            final received = f.chat.items.whereType<NgAssistantItem>().single;
            f.mode = mode;
            unawaited(f.chat.reloadTranscript().catchError((_) {}));
            await drainD6Wire(
              tester,
              until: () => f.entered?.isCompleted ?? false,
            );
            await tester.pump();
            expect(find.text('Usable received'), findsOneWidget);
            expect(
              f.chat.items.whereType<NgAssistantItem>().single,
              same(received),
            );
            expect(find.byType(Scrollable), findsWidgets);
            expect(f.server.calls('prompt.submit'), hasLength(1));
            if (mode != 'loading') {
              f.release();
              await pumpD6Wire(tester, until: () => f.delivered.isCompleted);
              expect(find.text('Usable received'), findsOneWidget);
            }
            expect(tester.takeException(), isNull);
          } finally {
            await f.dispose(tester);
            await tester.binding.setSurfaceSize(null);
          }
        },
      );
    }
  }

  testWidgets(
    'repeated saved rows retain one live unread and do not duplicate it',
    (tester) async {
      final rows = [
        for (var id = 1; id <= 30; id++)
          {
            'id': id,
            'role': id.isOdd ? 'user' : 'assistant',
            'content': 'History $id',
          },
      ];
      final f = (await tester.runAsync(
        () => _DynamicFixture.start(rows: rows),
      ))!;
      try {
        await f.mount(tester);
        final list = find.byType(Scrollable).first;
        await tester.drag(list, const Offset(0, 600));
        await tester.pump();
        await _send(tester, f, 'Unread prompt');
        f.emit('message.start', const {}, seq: 1);
        f.emit('message.delta', {'text': 'Received unread'}, seq: 2);
        for (var i = 0; i < 120 && find.text('1 new').evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(
          find.text('1 new'),
          findsOneWidget,
          reason: 'the single offscreen live answer adds exactly one unread',
        );
        f.rows.addAll([
          {'id': 100, 'role': 'user', 'content': 'Unread prompt'},
          {'id': 101, 'role': 'assistant', 'content': 'Received unread'},
          {'id': 103, 'role': 'assistant', 'content': 'Foreign saved'},
        ]);
        f.emit('message.complete', {
          'text': 'Received unread',
          'status': 'complete',
        }, seq: 3);
        await pumpD6Wire(tester, until: () => !f.chat.running);
        await tester.runAsync(f.chat.reloadTranscript);
        await tester.runAsync(f.chat.reloadTranscript);
        await pumpD6Wire(tester);
        expect(f.chat.items.whereType<NgUserItem>(), hasLength(16));
        expect(f.chat.items.whereType<NgAssistantItem>(), hasLength(17));
        expect(find.text('History 30'), findsOneWidget);
        expect(find.text('Received unread'), findsOneWidget);
        expect(find.text('1 new'), findsOneWidget);
        expect(f.server.calls('prompt.submit'), hasLength(1));
        expect(tester.takeException(), isNull);
      } finally {
        await f.dispose(tester);
      }
    },
  );

  testWidgets(
    'current NextGen completion is auto-read once, never the latest saved text',
    (tester) async {
      SharedPreferences.setMockInitialValues({'verbose_mode': true});
      autoSpeakRepliesEnabled.value = true;
      AutoReadLedger.reset();
      final speaker = _RecordingSpeaker();
      final reader = NgReadAloud(speaker: speaker);
      final f = (await tester.runAsync(_DynamicFixture.start))!;
      try {
        await tester.pumpWidget(f.app(readAloudFactory: () => reader));
        await pumpD6Wire(tester);
        expect(speaker.spoken, isEmpty, reason: 'history is never auto-spoken');
        await _send(tester, f, 'Voice prompt');
        f.emit('message.start', const {}, seq: 1);
        f.emit('message.delta', {'text': 'Current spoken answer'}, seq: 2);
        f.rows.add({
          'id': 1,
          'role': 'assistant',
          'content': 'Foreign saved answer',
        });
        await tester.runAsync(f.chat.reloadTranscript);
        await pumpD6Wire(tester);
        expect(speaker.spoken, isEmpty);
        f.emit('message.complete', {
          'text': 'Current spoken answer',
          'status': 'complete',
        }, seq: 3);
        await pumpD6Wire(tester, until: () => !f.chat.running);
        expect(speaker.spoken, ['Current spoken answer']);
        await tester.pumpWidget(f.app(readAloudFactory: () => reader));
        await pumpD6Wire(tester);
        await tester.runAsync(f.chat.reloadTranscript);
        await pumpD6Wire(tester);
        expect(speaker.spoken, ['Current spoken answer']);
        expect(f.server.calls('prompt.submit'), hasLength(1));
      } finally {
        await f.dispose(tester);
      }
    },
  );
}

// Observe the native speech boundary, not NgReadAloud.read: production must
// claim the current reply and actually dispatch it through its speaker.
class _RecordingSpeaker extends HarnessReplySpeaker {
  final spoken = <String>[];
  @override
  Future<HandsFreeSpeechOutcome> speak(
    String text, {
    required bool Function() isCurrent,
  }) async {
    if (isCurrent()) spoken.add(text);
    return super.speak(text, isCurrent: isCurrent);
  }
}

class _DynamicFixture {
  _DynamicFixture._(
    this.server,
    this.gateway,
    this.chat,
    this.rows,
    this.preferences,
  );
  final StrictAuthorityGateway server;
  final NextGenGateway gateway;
  final NgChatController chat;
  final List<Map<String, dynamic>> rows;
  final SharedPreferences preferences;
  String? mode;
  Completer<void>? entered;
  Completer<void>? held;
  final delivered = Completer<void>();
  bool _disposed = false;

  static Future<_DynamicFixture> start({
    List<Map<String, dynamic>> rows = const [],
  }) async {
    final mutableRows = [
      for (final row in rows) Map<String, dynamic>.from(row),
    ];
    late _DynamicFixture fixture;
    final server = await StrictAuthorityGateway.start(
      handler: (method, _) => method == 'prompt.submit'
          ? {
              'status': 'started',
              'execution_generation': 1,
              'admission_id': 'adm-policy',
              'ref': {'profile_id': '/home/hermes', 'session_id': 'stored'},
              'sequence': 1,
            }
          : null,
      http: (request) async {
        if (request.uri.path.endsWith('/messages')) {
          final mode = fixture.mode;
          if (mode != null) {
            fixture.entered ??= Completer<void>();
            fixture.held ??= Completer<void>();
            if (!fixture.entered!.isCompleted) fixture.entered!.complete();
            await fixture.held!.future;
            if (!fixture.delivered.isCompleted) fixture.delivered.complete();
            if (mode == '404') return (404, {'detail': 'Not found'});
            if (mode == '500') return (500, {'detail': 'Unavailable'});
            return (200, {'data': <Object>[]});
          }
          return (200, {'data': mutableRows});
        }
        if (request.uri.path == '/api/model/info') {
          return (200, {'model': 'gpt-test', 'provider': 'openai'});
        }
        return null;
      },
    );
    final gateway = NextGenGateway(server.connection())..start();
    await gateway.connected();
    final chat = NgChatController(
      gateway,
      sessionId: 'stored',
      title: 'Policy',
    );
    final preferences = await SharedPreferences.getInstance();
    fixture = _DynamicFixture._(
      server,
      gateway,
      chat,
      mutableRows,
      preferences,
    );
    await chat.open();
    return fixture;
  }

  Widget app({NgReadAloud Function()? readAloudFactory}) =>
      _wireAppWithReader(this, readAloudFactory);

  Future<void> mount(
    WidgetTester tester, {
    double textScale = 1,
    Future<void> Function(String, String)? shareTranscript,
  }) async {
    await tester.pumpWidget(
      ngD6WireApp(
        preferences: preferences,
        gateway: gateway,
        chat: chat,
        textScale: textScale,
        shareTranscript: shareTranscript,
      ),
    );
    await pumpD6Wire(tester);
  }

  void emit(String type, Map<String, dynamic> payload, {required int seq}) {
    server.emit(
      type,
      sessionId: chat.runtimeId ?? 'stored',
      payload: payload,
      envelope: {
        'replay_epoch': 'strict-epoch',
        'seq': seq,
        'execution_generation': 1,
      },
    );
  }

  void release() {
    final gate = held;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  Future<void> dispose(WidgetTester tester) async {
    if (_disposed) return;
    _disposed = true;
    release();
    await tester.runAsync(() async {
      chat.dispose();
      gateway.dispose();
      await server.close();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }
}

Widget _wireAppWithReader(_DynamicFixture f, NgReadAloud Function()? reader) =>
    ngD6WireApp(
      preferences: f.preferences,
      gateway: f.gateway,
      chat: f.chat,
      readAloudFactory: reader,
    );

Future<void> _send(WidgetTester tester, _DynamicFixture f, String text) async {
  await tester.enterText(ngD6Composer(), text);
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await pumpD6Wire(
    tester,
    until: () => f.server.calls('prompt.submit').isNotEmpty,
  );
}
