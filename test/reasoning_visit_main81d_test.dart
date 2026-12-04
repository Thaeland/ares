import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/services/chat_presentation_state.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tool_activity_group_pins.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/ng_migration_d2_chat.dart';
import 'support/ng_migration_d2_wire_transport.dart'
    show wirePump, wireComposer, wireTexts, widgetUntil;
import 'support/live_transcript_wire_peer.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

void main() {
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), null);
  });
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (_) async => 1,
        );
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    mockChatImageRecovery();
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
  });

  for (final reverse in [false, true]) {
    test(
      'MAIN81D independent bounded reasoning visits alias reverse=$reverse',
      () async {
        final registry = ChatPresentationRegistry('visits');
        final local = registry.chatFor('local');
        final stored = registry.chatFor('stored');
        final a = local.openReasoningVisit()..pin('same-id', true);
        final b = stored.openReasoningVisit()..pin('same-id', false);
        final tools = local.openToolVisit()..pin('tool', true);
        registry.bind(
          reverse ? 'stored' : 'local',
          reverse ? 'local' : 'stored',
        );
        expect(a['same-id'], isTrue);
        expect(b['same-id'], isFalse);
        expect(local.openReasoningVisit()['same-id'], isNull);
        for (var i = 0; i < 350; i++) {
          a.alias('r$i', 'durable$i');
          a.pin('r$i', true);
        }
        expect(a.length, ToolActivityGroupPins.maxPins);
        expect(a['r0'], isNull);
        a.pin('r0', false);
        expect(a['durable0'], isNull, reason: 'evicted alias cannot resurrect');
        expect(b['same-id'], isFalse);
        local.closeReasoningVisit(a);
        expect(a.length, 0);
        expect(b['same-id'], isFalse);
        expect(
          tools['tool'],
          isTrue,
          reason: 'reasoning close is not tool close',
        );
        expect(stored.openReasoningVisit()['same-id'], isNull);
        registry.close();
        expect(b.length, 0);
        expect(tools.length, 0);
        expect(() => local.openReasoningVisit(), throwsStateError);
        local.closeReasoningVisit(a);
        await Future<void>.delayed(Duration.zero);
      },
    );
  }

  for (final width in [400.0, 1000.0]) {
    for (final verbose in [false, true]) {
      for (final manual in [false, true]) {
        liveTranscriptTestWidgets(
          'MAIN81D C/R visit cover lazy reopen width=$width verbose=$verbose manual=$manual',
          (tester) async {
            SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
            await tester.binding.setSurfaceSize(Size(width, 2400));
            addTearDown(() => tester.binding.setSurfaceSize(null));
            final server = (await tester.runAsync(LiveTranscriptPeer.start))!
              ..creates = 1;
            server.rows.addAll(_savedRows());
            final h = LiveTranscriptChat(tester, server);
            final navigator = GlobalKey<NavigatorState>();
            liveTranscriptFinalizers.add(() async {
              await h.close();
              await tester.runAsync(server.close);
            });
            await tester.runAsync(h.chat.open);
            Widget screen() => Scaffold(
              body: NgChatView(
                chat: h.chat,
                voiceComposerAdapter: FakeVoiceComposerAdapter(),
                voiceRecorder: FakeRecorder(),
              ),
            );
            await tester.pumpWidget(
              await ngMigrationD2App(
                h.gateway,
                Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(2)),
                    child: Navigator(
                      key: navigator,
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                        builder: (context) => Scaffold(
                          body: TextButton(
                            onPressed: () => Navigator.of(context).push<void>(
                              MaterialPageRoute(builder: (_) => screen()),
                            ),
                            child: const Text('Open'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.tap(find.text('Open'));
            await wirePump(tester);
            final state = tester.state(find.byType(NgChatView));
            final route = ModalRoute.of(
              tester.element(find.byType(NgChatView)),
            )!;
            final composer = tester
                .widget<TextField>(wireComposer())
                .controller!;
            final scroll = _scroll(tester);
            final saved = h.chat.items.whereType<NgAssistantItem>().single;
            expect(saved.reasoning, 'Saved reasoning');
            await _reveal(tester, saved, scroll);
            expect(_expanded(tester, saved), verbose);
            if (verbose) {
              await _choose(tester, saved, manual, scroll);
            } else {
              expect(find.text('Saved reasoning'), findsNothing);
            }
            final savedKey = tester.widget(_cell(saved)).key;
            final savedState = tester.state(_block(saved));
            // Quiet mode deliberately hides partial assistant prose; use a
            // real tall user prompt to exercise lazy eviction in that mode.
            await h.send(
              verbose
                  ? 'Received prompt'
                  : 'Received prompt\n\n${'Visible user line.\n\n' * 200}'
                        .trimRight(),
              1,
            );
            server.event('reasoning.delta', {
              'text': 'Received reasoning',
              'verbose': true,
            });
            server.event('tool.start', {
              'name': 'terminal',
              'tool_id': 't',
              'context': 'Tool body',
            });
            await widgetUntil(
              tester,
              () => h.chat.items
                  .whereType<NgAssistantItem>()
                  .last
                  .tools
                  .isNotEmpty,
            );
            await wirePump(tester);
            // Retained source-local runs are distinct keyed cells, not one
            // synthetic assistant containing reasoning, tools and final prose.
            final received = h.chat.items
                .whereType<NgAssistantItem>()
                .singleWhere((i) => i.reasoning == 'Received reasoning');
            final receivedTool = h.chat.items
                .whereType<NgAssistantItem>()
                .singleWhere((i) => i.tools.isNotEmpty);
            await _reveal(tester, received, scroll);
            expect(_expanded(tester, received), verbose);
            if (verbose) {
              await _choose(tester, received, manual, scroll);
              await _choose(tester, receivedTool, true, scroll, tool: true);
            } else {
              expect(find.text('Received reasoning'), findsNothing);
              expect(find.text('Tool body'), findsNothing);
            }
            final receivedState = verbose
                ? tester.state(_block(received))
                : null;
            final receivedKey = ValueKey(received.key);
            final receiptKeys = h.chat.items.map((i) => i.key).toList();
            await tester.enterText(wireComposer(), 'Keep next draft');
            navigator.currentState!.push<void>(
              MaterialPageRoute(
                builder: (_) => const Scaffold(body: Text('Covered')),
              ),
            );
            await wirePump(tester);
            server.event('reasoning.available', {
              'text': 'Received reasoning updated',
              'verbose': true,
            });
            await wirePump(tester);
            navigator.currentState!.pop();
            await wirePump(tester);
            expect(tester.state(find.byType(NgChatView)), same(state));
            expect(
              ModalRoute.of(tester.element(find.byType(NgChatView))),
              same(route),
            );
            expect(
              tester.widget<TextField>(wireComposer()).controller,
              same(composer),
            );
            expect(composer.text, 'Keep next draft');
            expect(h.chat.items.map((i) => i.key), receiptKeys);
            expect(
              received.reasoning,
              'Received reasoning updated',
              reason: 'covered-route updates retain the same reasoning item',
            );
            if (verbose) {
              expect(tester.widget(_cell(received)).key, receivedKey);
              expect(tester.state(_block(received)), same(receivedState));
            } else {
              expect(_cell(received), findsNothing);
              expect(
                h.chat.items.singleWhere((i) => i.key == received.key),
                same(received),
              );
            }
            expect(_expanded(tester, received), verbose && manual);
            if (verbose) {
              expect(_expanded(tester, receivedTool, tool: true), isTrue);
            }
            if (width == 1000 && _cell(saved).evaluate().isNotEmpty) {
              expect(tester.state(_block(saved)), same(savedState));
            }
            // Received reasoning, tool and prose runs have separate keyed lazy
            // cells. Evict and rebuild them without borrowing another run's pin.
            server.event('message.delta', {
              'text': List.generate(
                200,
                (i) => 'Long received line $i',
              ).join('\n\n'),
            });
            await wirePump(tester);
            scroll.jumpTo(0); // reverse list: newest content is at zero
            await wirePump(tester);
            expect(_cell(saved), findsNothing);
            expect(
              find.text('Received reasoning updated').hitTestable(),
              findsNothing,
            );
            await _reveal(tester, saved, scroll);
            expect(tester.widget(_cell(saved)).key, savedKey);
            expect(
              _expanded(tester, saved),
              verbose && manual,
              reason:
                  'manual reasoning choice must survive lazy-cell eviction within a visit',
            );
            await _reveal(tester, received, scroll);
            expect(_expanded(tester, received), verbose && manual);
            if (verbose) {
              expect(_expanded(tester, receivedTool, tool: true), isTrue);
            }
            expect(_scroll(tester), same(scroll));
            server.event('tool.complete', {'name': 'terminal', 'tool_id': 't'});
            server.event('message.complete', {'text': 'Received final'});
            server.event('turn.end', {'status': 'completed'});
            await widgetUntil(tester, () => !h.chat.running);
            await wirePump(tester);
            // Dispose the exact visit under test rather than assuming that
            // a top-of-stack pop necessarily removes this origin route.
            navigator.currentState!.removeRoute(route);
            await wirePump(tester);
            expect(state.mounted, isFalse);
            await tester.tap(find.text('Open'));
            await wirePump(tester);
            expect(tester.state(find.byType(NgChatView)), isNot(same(state)));
            expect(
              tester.widget<TextField>(wireComposer()).controller!.text,
              'Keep next draft',
            );
            final reopenedScroll = _scroll(tester);
            expect(reopenedScroll.offset, closeTo(0, 1));
            await _reveal(tester, saved, reopenedScroll);
            expect(
              _expanded(tester, saved),
              verbose,
            ); // current NextGen preference default
            await _reveal(tester, received, reopenedScroll);
            expect(_expanded(tester, received), verbose);
            expect(received.reasoning, 'Received reasoning updated');
            expect(
              h.chat.items
                  .whereType<NgAssistantItem>()
                  .singleWhere((i) => i.text == 'Received final')
                  .text,
              'Received final',
            );
            expect(
              h.chat.items.singleWhere((i) => i.key == received.key),
              same(received),
            );
            expect(server.prompts, hasLength(1));
            expect(server.rows.map((r) => r['id']), [1, 2]);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final width in [400.0, 1000.0]) {
    for (final verbose in [false, true]) {
      liveTranscriptTestWidgets(
        'MAIN81D SSE retains stored reasoning manual choice width=$width verbose=$verbose',
        (tester) async {
          SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
          await tester.binding.setSurfaceSize(Size(width, 1800));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final client = _SseClient();
          final gateway = NextGenGateway(_connection, restHttpClient: client);
          final chat = NgChatController(gateway, sessionId: 'stored');
          liveTranscriptFinalizers.add(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            chat.dispose();
            gateway.dispose();
            await wirePump(tester);
          });
          await chat.open();
          Future<void> mount() async {
            await tester.pumpWidget(
              await ngMigrationD2App(
                gateway,
                NgChatView(
                  chat: chat,
                  voiceComposerAdapter: FakeVoiceComposerAdapter(),
                  voiceRecorder: FakeRecorder(),
                ),
              ),
            );
            await wirePump(tester);
          }

          await mount();
          final saved = chat.items.whereType<NgAssistantItem>().single;
          expect(saved.reasoning, 'Saved reasoning');
          final state = tester.state(find.byType(NgChatView));
          final scroll = _scroll(tester);
          final cellKey = tester.widget(_cell(saved)).key;
          if (verbose) {
            await _choose(tester, saved, true, scroll);
          } else {
            expect(find.text('Saved reasoning'), findsNothing);
          }
          await tester.enterText(wireComposer(), 'SSE prompt');
          await tester.pump();
          await tester.tap(find.byTooltip('Send'));
          await widgetUntil(tester, () => client.submissions.length == 1);
          client.emit(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': 'SSE streamed reply'},
                },
              ],
            })}\n\n',
          );
          await wirePump(tester);
          if (verbose) {
            expect(_expanded(tester, saved), isTrue);
            expect(tester.widget(_cell(saved)).key, cellKey);
            await _choose(tester, saved, false, scroll);
          } else {
            expect(find.text('Saved reasoning'), findsNothing);
            expect(wireTexts(chat), contains('SSE prompt'));
          }
          expect(tester.state(find.byType(NgChatView)), same(state));
          client.emit('data: [DONE]\n\n');
          await widgetUntil(tester, () => !chat.running);
          await wirePump(tester);
          expect(wireTexts(chat), contains('SSE streamed reply'));
          if (verbose) expect(_expanded(tester, saved), isFalse);
          expect(tester.widget(_cell(saved)).key, cellKey);
          await tester.pumpWidget(const SizedBox.shrink());
          await wirePump(tester);
          await mount();
          expect(_expanded(tester, saved), verbose);
          expect(saved.reasoning, 'Saved reasoning');
          expect(client.submissions, hasLength(1));
          expect(client.sessionHeaders, ['stored']);
          expect(
            (client.submissions.single['messages'] as List).last['content'],
            AndroidPromptContext.forModel('SSE prompt'),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final profile in [false, true]) {
    liveTranscriptTestWidgets(
      'MAIN81D same-State config replacement cannot lend reasoning pins profile=$profile',
      (tester) async {
        final firstClient = _SseClient();
        final firstGateway = NextGenGateway(
          _connection,
          restHttpClient: firstClient,
        );
        final first = NgChatController(firstGateway, sessionId: 'stored');
        await first.open();
        await ngMigrationD2Mount(tester, first);
        final state = tester.state(find.byType(NgChatView));
        final saved = first.items.whereType<NgAssistantItem>().single;
        // NextGen verbose defaults open. Pin closed so a leaked choice differs
        // from the replacement owner's preference default.
        await _choose(tester, saved, false, _scroll(tester));
        final changed = SavedConnection(
          id: _connection.id,
          label: 'Fixture',
          host: 'fixture.invalid',
          port: 8642,
          apiKey: profile ? 'fixture' : 'replacement',
          gatewayProfile: profile ? 'second' : null,
        );
        final secondClient = _SseClient(expectedKey: changed.apiKey);
        final secondGateway = NextGenGateway(
          changed,
          restHttpClient: secondClient,
        );
        final second = NgChatController(secondGateway, sessionId: 'stored');
        liveTranscriptFinalizers.add(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          first.dispose();
          second.dispose();
          firstGateway.dispose();
          secondGateway.dispose();
          await wirePump(tester);
        });
        await second.open();
        await ngMigrationD2Mount(tester, second);
        expect(tester.state(find.byType(NgChatView)), same(state));
        final replacement = second.items.whereType<NgAssistantItem>().single;
        expect(
          _expanded(tester, replacement),
          isTrue,
          reason:
              'same item keys in a replacement account/profile must not inherit another owner’s manual pin',
        );
        expect(firstClient.submissions, isEmpty);
        expect(secondClient.submissions, isEmpty);
        expect(secondGateway.profile, profile ? 'second' : null);
        expect(secondClient.reads, greaterThan(0));
      },
    );
  }

  liveTranscriptTestWidgets(
    'MAIN81D reasoning.available replaces a received snapshot without changing identity',
    (tester) async {
      final server = (await tester.runAsync(LiveTranscriptPeer.start))!
        ..creates = 1;
      final h = LiveTranscriptChat(tester, server);
      liveTranscriptFinalizers.add(() async {
        await h.close();
        await tester.runAsync(server.close);
      });
      await h.mount();
      await h.send('Received prompt', 1);
      server.event('reasoning.delta', {
        'text': 'Received reasoning',
        'verbose': true,
      });
      await widgetUntil(
        tester,
        () => h.chat.items.whereType<NgAssistantItem>().any(
          (i) => i.reasoning.isNotEmpty,
        ),
      );
      final received = h.chat.items.whereType<NgAssistantItem>().last;
      server.event('reasoning.available', {
        'text': 'Received reasoning updated',
        'verbose': true,
      });
      await wirePump(tester);
      expect(h.chat.items.whereType<NgAssistantItem>().last, same(received));
      expect(received.reasoning, 'Received reasoning updated');
      expect(find.text('Received reasoning updated'), findsOneWidget);
      expect(server.prompts, hasLength(1));
    },
  );

  for (final width in [400.0, 1000.0]) {
    for (final rest in [false, true]) {
      liveTranscriptTestWidgets(
        'MAIN81D quiet output requires finality width=$width rest=$rest',
        (tester) async {
          SharedPreferences.setMockInitialValues({'verbose_mode': false});
          await tester.binding.setSurfaceSize(Size(width, 1800));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final client = _SseClient(metadataFree: true);
          LiveTranscriptPeer? server;
          final NextGenGateway gateway;
          if (rest) {
            gateway = NextGenGateway(_connection, restHttpClient: client);
          } else {
            server = (await tester.runAsync(LiveTranscriptPeer.start))!
              ..creates = 1;
            server.rows.addAll(_savedRows());
            gateway = NextGenGateway(server.connection);
          }
          final chat = NgChatController(gateway, sessionId: 'stored');
          liveTranscriptFinalizers.add(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            chat.dispose();
            gateway.dispose();
            if (server != null) await tester.runAsync(server.close);
            await wirePump(tester);
          });
          await tester.runAsync(chat.open);
          await ngMigrationD2Mount(tester, chat);
          expect(find.text('Saved prompt'), findsOneWidget);
          if (rest) {
            expect(
              find.text('Saved answer'),
              findsNothing,
              reason:
                  'metadata-free stored output is not proof of finality in quiet mode',
            );
          } else {
            expect(find.text('Saved answer'), findsOneWidget);
          }
          await tester.enterText(wireComposer(), 'Quiet prompt');
          await tester.pump();
          await tester.tap(find.byTooltip('Send'));
          if (rest) {
            await widgetUntil(tester, () => client.submissions.length == 1);
            client.emit(
              'data: ${jsonEncode({
                'choices': [
                  {
                    'delta': {'content': 'Unfinished reply'},
                  },
                ],
              })}\n\n',
            );
          } else {
            await widgetUntil(tester, () => server!.prompts.length == 1);
            server!.event('message.delta', {'text': 'Unfinished reply'});
          }
          await wirePump(tester);
          expect(
            find.text('Unfinished reply'),
            findsNothing,
            reason:
                'quiet presentation does not promote received partial output to a final answer',
          );
          expect(find.text('Quiet prompt'), findsOneWidget);
          expect(find.text('Saved reasoning'), findsNothing);
          if (rest) {
            client.emit('data: [DONE]\n\n');
          } else {
            server!.event('message.complete', {'text': 'Unfinished reply'});
            await wirePump(tester);
            expect(
              chat.running,
              isTrue,
              reason: 'a reply receipt alone is not lifecycle settlement',
            );
            server.event('turn.end', {'status': 'completed'});
          }
          await widgetUntil(tester, () => !chat.running);
          await wirePump(tester);
          expect(find.text('Unfinished reply'), findsOneWidget);
          expect(rest ? client.submissions.length : server!.prompts.length, 1);
        },
      );
    }
  }

  // Keep the original saved-row dialect explicit. Native history tests above
  // must not conceal loss of pre-migration _gateway_reasoning metadata.
  for (final rest in [false, true]) {
    liveTranscriptTestWidgets(
      'MAIN81D legacy saved reasoning survives NextGen hydration rest=$rest',
      (tester) async {
        LiveTranscriptPeer? server;
        final client = _SseClient(legacy: true);
        final NextGenGateway gateway;
        if (rest) {
          gateway = NextGenGateway(_connection, restHttpClient: client);
        } else {
          server = (await tester.runAsync(LiveTranscriptPeer.start))!
            ..creates = 1;
          server.rows.addAll(_savedRows(legacy: true));
          gateway = NextGenGateway(server.connection);
        }
        final chat = NgChatController(gateway, sessionId: 'stored');
        liveTranscriptFinalizers.add(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          chat.dispose();
          gateway.dispose();
          if (server != null) await tester.runAsync(server.close);
          await wirePump(tester);
        });
        await tester.runAsync(chat.open);
        await ngMigrationD2Mount(tester, chat);
        expect(
          chat.items.whereType<NgAssistantItem>().single.reasoning,
          'Saved reasoning',
        );
        expect(find.text('Saved reasoning'), findsOneWidget);
        expect(wireTexts(chat), ['Saved prompt', 'Saved answer']);
        expect(client.submissions, isEmpty);
        if (server != null) expect(server.prompts, isEmpty);
      },
    );
  }
}

final _connection = SavedConnection(
  id: 'reasoning-main81d',
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'fixture',
);
List<Map<String, dynamic>> _savedRows({bool legacy = false}) => [
  {'id': 1, 'role': 'user', 'content': 'Saved prompt'},
  {
    'id': 2,
    'role': 'assistant',
    'content': 'Saved answer',
    'completed': true,
    if (legacy)
      '_gateway_reasoning': 'Saved reasoning'
    else
      'reasoning': 'Saved reasoning',
    if (legacy) '_gateway_reasoning_verbose': true,
  },
];
Finder _cell(NgAssistantItem item) => find.byKey(ValueKey(item.key));
Finder _block(NgAssistantItem item) => find.descendant(
  of: _cell(item),
  matching: find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_AssistantBlock',
  ),
);
ScrollController _scroll(WidgetTester tester) => tester
    .widget<ListView>(find.byKey(const ValueKey('ng-transcript')))
    .controller!;
Finder _toggle(NgAssistantItem item, {bool tool = false}) => find
    .descendant(
      of: find.descendant(
        of: _cell(item),
        matching: find.byWidgetPredicate(
          (w) =>
              w.runtimeType.toString() == '_Disclosure' &&
              (w as dynamic).icon ==
                  (tool ? Icons.build_outlined : Icons.psychology_outlined),
        ),
      ),
      matching: find.byType(InkWell),
    )
    .first;

bool _expanded(
  WidgetTester tester,
  NgAssistantItem item, {
  bool tool = false,
}) =>
    _cell(item).evaluate().isNotEmpty &&
    find
        .descendant(
          of: _toggle(item, tool: tool),
          matching: find.byIcon(Icons.expand_less),
        )
        .evaluate()
        .isNotEmpty;
Future<void> _reveal(
  WidgetTester tester,
  NgAssistantItem item,
  ScrollController scroll, {
  bool tool = false,
}) async {
  if (!verboseModeEnabled.value && !item.quietVisible) {
    expect(
      _cell(item),
      findsNothing,
      reason: 'quiet mode omits received trace-only cells',
    );
    return;
  }
  // A very tall live cell changes the reverse list's estimated extent as
  // older cells are built. Follow that physical extent, not one stale jump.
  for (
    var attempt = 0;
    attempt < 12 && _cell(item).evaluate().isEmpty;
    attempt++
  ) {
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await wirePump(tester);
  }
  expect(_cell(item), findsOneWidget);
  final toggle = _toggle(item, tool: tool);
  expect(toggle, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(toggle), alignment: 0.3);
  await wirePump(tester);
}

Future<void> _choose(
  WidgetTester tester,
  NgAssistantItem item,
  bool open,
  ScrollController scroll, {
  bool tool = false,
}) async {
  await _reveal(tester, item, scroll, tool: tool);
  final toggle = _toggle(item, tool: tool);
  expect(toggle, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(toggle), alignment: 0.3);
  await wirePump(tester);
  // Explicitly pin even a choice matching the current default.
  if (_expanded(tester, item, tool: tool) == open) {
    await tester.tap(toggle);
    await wirePump(tester);
  }
  await tester.tap(toggle);
  await wirePump(tester);
  expect(_expanded(tester, item, tool: tool), open);
}

class _SseClient extends http.BaseClient {
  _SseClient({
    this.expectedKey = 'fixture',
    this.legacy = false,
    this.metadataFree = false,
  });
  final String expectedKey;
  final bool legacy;
  final bool metadataFree;
  final stream = StreamController<List<int>>();
  final submissions = <Map<String, dynamic>>[];
  final sessionHeaders = <String?>[];
  int reads = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.headers['authorization'], 'Bearer $expectedKey');
    if (request.method == 'POST') {
      expect(request.url.path, '/v1/chat/completions');
      sessionHeaders.add(request.headers['x-hermes-session-id']);
      submissions.add(
        jsonDecode(await request.finalize().bytesToString())
            as Map<String, dynamic>,
      );
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    Object body = {};
    if (request.url.path.endsWith('/messages')) {
      reads++;
      final rows = _savedRows(legacy: legacy);
      if (metadataFree) rows.last.remove('completed');
      body = {'data': rows};
    } else if (request.url.path.endsWith('/models')) {
      body = {
        'data': [
          {'id': 'fixture'},
        ],
      };
    } else if (request.url.path.endsWith('/health')) {
      body = {'status': 'ok'};
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  void emit(String text) => stream.add(utf8.encode(text));
  @override
  void close() {
    unawaited(stream.close());
    super.close();
  }
}
