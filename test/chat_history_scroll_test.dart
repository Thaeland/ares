// UNRECONCILED POLICY: the original receipt-order, recovery, scroll and wire
// assertions remain binding. This port exercises the production NextGen
// controller/view; layout-only Classic machinery is mapped explicitly below.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/utils/chat_history_scroll.dart';
import 'package:hermes_android/core/widgets/command_palette.dart';
import 'package:hermes_android/core/widgets/markdown_code_block.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_a_chat.dart';
import 'support/ng_migration_d6_render_chat.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> clipboardWrites;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    clipboardWrites = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardWrites.add(
          (call.arguments as Map<Object?, Object?>)['text'] as String,
        );
      }
      return null;
    });
  });
  tearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );

  test('repeated live snapshots preserve a reader pause', () {
    final coordinator = ChatScrollCoordinator();
    coordinator.beginStreaming(isNearEnd: true);
    coordinator.updateFromUserScroll(isNearEnd: false);
    coordinator.beginStreaming(isNearEnd: true);
    expect(coordinator.shouldFollowStreaming, isFalse);
    expect(coordinator.streamingContentChanged(), isNull);
    coordinator.updateFromUserScroll(isNearEnd: true);
    expect(coordinator.shouldFollowStreaming, isTrue);
  });

  test('a new stream chooses follow from its own initial viewport', () {
    final coordinator = ChatScrollCoordinator();
    coordinator.beginStreaming(isNearEnd: false);
    coordinator.endStreaming();
    coordinator.beginStreaming(isNearEnd: true);
    expect(coordinator.shouldFollowStreaming, isTrue);
  });

  test('REST history stays chronological and appends the prompt once', () {
    final history = buildRestChatHistory([
      {'role': 'user', 'content': 'oldest question'},
      {'role': 'assistant', 'content': 'middle answer'},
    ]);
    final request = GatewayChatClient.buildChatCompletionMessages(
      message: 'current question',
      history: history,
    );
    expect(request, [
      {'role': 'user', 'content': 'oldest question'},
      {'role': 'assistant', 'content': 'middle answer'},
      {
        'role': 'user',
        'content': AndroidPromptContext.forModel('current question'),
      },
    ]);
    expect(
      request.where(
        (row) =>
            row['content'] == AndroidPromptContext.forModel('current question'),
      ),
      hasLength(1),
    );
  });

  group('retained scroll policy helpers', () {
    test('normal opening exposes only one end alignment', () {
      final coordinator = ChatScrollCoordinator();
      expect(coordinator.consumeInitialEndAlignment(), isA<ChatScrollTarget>());
      expect(coordinator.consumeInitialEndAlignment(), isNull);
      expect(coordinator.initialEndAlignmentConsumed, isTrue);
    });

    for (final transport in const ['REST', 'Remote']) {
      test('$transport completion follows only when stream began at end', () {
        final following = ChatScrollCoordinator();
        following.beginStreaming(isNearEnd: true);
        expect(following.streamingContentChanged(), isNotNull);
        expect(following.endStreaming(), isNotNull);
        final parked = ChatScrollCoordinator();
        parked.beginStreaming(isNearEnd: false);
        expect(parked.streamingContentChanged(), isNull);
        expect(parked.endStreaming(), isNull);
      });
    }

    test('direct user scrolling disables and resumes sticky follow', () {
      final coordinator = ChatScrollCoordinator();
      coordinator.beginStreaming(isNearEnd: true);
      coordinator.updateFromUserScroll(isNearEnd: false);
      expect(coordinator.streamingContentChanged(), isNull);
      coordinator.updateFromUserScroll(isNearEnd: true);
      expect(coordinator.streamingContentChanged(), isNotNull);
    });

    test('unread clears only at the actual end', () {
      final controller = ChatEndAffordanceController(
        showThreshold: 200,
        endTolerance: 1,
      );
      controller.updatePosition(pixels: 400, maxScrollExtent: 1000);
      expect(controller.registerMaterializedMessage(willFollow: false), isTrue);
      expect(controller.newMessageCount, 1);
      controller.updatePosition(pixels: 850, maxScrollExtent: 1000);
      expect(controller.isVisible, isFalse);
      expect(controller.newMessageCount, 1);
      controller.updatePosition(pixels: 999.5, maxScrollExtent: 1000);
      expect(controller.isAtEnd, isTrue);
      expect(controller.newMessageCount, 0);
    });

    test('followed messages never create transient unread state', () {
      final controller = ChatEndAffordanceController();
      controller.updatePosition(pixels: 500, maxScrollExtent: 1000);
      expect(controller.registerMaterializedMessage(willFollow: true), isFalse);
      expect(controller.newMessageCount, 0);
    });
  });

  for (final completionFlag in ['response_previewed', 'response_reused']) {
    testWidgets(
      'NextGen $completionFlag keeps receipt content and card identity without duplicates',
      (tester) async {
        final env = await _ng(tester);
        env.gateway.debugEmit(_event('message.start', {}, env));
        env.gateway.debugEmit(_event('message.delta', {'text': 'A'}, env));
        env.gateway.debugEmit(_event('reasoning.delta', {'text': 'R1'}, env));
        env.gateway.debugEmit(
          _event('message.interim', {
            'text': 'A',
            'already_streamed': true,
          }, env),
        );
        env.gateway.debugEmit(
          _event('tool.start', {'tool_id': 't1', 'name': 'terminal'}, env),
        );
        env.gateway.debugEmit(
          _event('reasoning.delta', {'text': 'R2', 'verbose': true}, env),
        );
        await tester.pump();

        final before = env.chat.items.whereType<NgAssistantItem>().single;
        final key = before.key;
        expect(before.text, 'A');
        expect(before.reasoning, contains('R1'));
        expect(before.reasoning, contains('R2'));
        expect(before.tools.map((tool) => tool.id), ['t1']);

        env.gateway.debugEmit(
          _event('message.complete', {'text': 'A', completionFlag: true}, env),
        );
        await tester.pump();
        final after = env.chat.items.whereType<NgAssistantItem>().single;
        expect(after.key, key);
        expect(identical(after, before), isTrue);
        expect(after.open, isFalse);
        expect(env.chat.items.whereType<NgAssistantItem>(), hasLength(1));
        expect(after.tools, hasLength(1));
      },
    );
  }

  for (final newline in ['\n', '\r\n']) {
    testWidgets(
      'NextGen fragmented REST SSE ${newline.length}-byte newline preserves UTF-8 order',
      (tester) async {
        final client = _ControlledRestClient([
          {'id': 1, 'role': 'user', 'content': 'oldest'},
          {'id': 2, 'role': 'assistant', 'content': 'middle'},
        ]);
        final fixture = await NgMigrationAChat.mount(
          tester,
          connection: _restConnection('sse-${newline.length}'),
          client: client,
          sessionId: 'stored',
        );
        await tester.enterText(
          find.byKey(const ValueKey('ng-composer-field')),
          'SSE order',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        for (var i = 0; i < 30 && !client.postStarted.isCompleted; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(
          client.postStarted.isCompleted,
          isTrue,
          reason: 'The rebuilt enabled composer must submit through REST',
        );

        String token(String text) =>
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': text},
                },
              ],
            })}'
            '$newline$newline';
        String progress(String tool, String detail) =>
            'event: hermes.tool.progress$newline'
            'data: ${jsonEncode({'tool': tool, 'detail': detail})}'
            '$newline$newline';
        client.emitFragmented(
          token('A 🐈') +
              progress('terminal', 'running one') +
              token('B') +
              progress('browser', 'running two') +
              token('C'),
        );
        client.finish();
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        final live = fixture.chat.items.whereType<NgAssistantItem>().last;
        expect(live.text, 'A 🐈BC');
        expect(live.tools.map((tool) => tool.name), ['terminal', 'browser']);
        expect(live.tools.map((tool) => tool.detail), [
          'running one',
          'running two',
        ]);
        expect(client.posts, hasLength(1));
        final body = jsonDecode(client.posts.single) as Map<String, dynamic>;
        final messages = (body['messages'] as List).cast<Map>();
        expect(messages.map((row) => row['content']).take(3), [
          'oldest',
          'middle',
          AndroidPromptContext.forModel('SSE order'),
        ]);

        // The saved receipt must replace the optimistic tool projections in
        // their wire order, not duplicate or discard them after hydration.
        fixture.chat.debugApplyHistory(const [
          {'id': 1, 'role': 'user', 'content': 'oldest'},
          {'id': 2, 'role': 'assistant', 'content': 'middle'},
          {'id': 3, 'role': 'user', 'content': 'SSE order'},
          {
            'id': 4,
            'role': 'assistant',
            'content': 'A 🐈BC',
            'tool_calls': [
              {
                'id': 'saved-t1',
                'function': {'name': 'terminal', 'arguments': '{}'},
              },
              {
                'id': 'saved-t2',
                'function': {'name': 'browser', 'arguments': '{}'},
              },
            ],
          },
          {
            'id': 5,
            'role': 'tool',
            'tool_call_id': 'saved-t1',
            'content': 'one',
          },
          {
            'id': 6,
            'role': 'tool',
            'tool_call_id': 'saved-t2',
            'content': 'two',
          },
        ]);
        await tester.pump();
        final durable = fixture.chat.items.whereType<NgAssistantItem>().last;
        expect(durable.text, 'A 🐈BC');
        expect(durable.tools.map((tool) => tool.name), ['terminal', 'browser']);
        expect(durable.tools.map((tool) => tool.output), ['one', 'two']);
      },
    );
  }

  testWidgets(
    'NextGen durable hydration replaces an optimistic run without duplicate prose or tools',
    (tester) async {
      final env = await _ng(tester);
      env.gateway.debugEmit(_event('message.start', {}, env));
      env.gateway.debugEmit(
        _event('message.delta', {'text': 'Live reply'}, env),
      );
      env.gateway.debugEmit(
        _event('tool.start', {'tool_id': 't1', 'name': 'terminal'}, env),
      );
      env.gateway.debugEmit(
        _event('tool.complete', {
          'tool_id': 't1',
          'name': 'terminal',
          'result_text': 'ok',
        }, env),
      );
      await tester.pump();
      env.chat.debugApplyHistory(const [
        {'id': 1, 'role': 'user', 'content': 'Question'},
        {
          'id': 2,
          'role': 'assistant',
          'content': 'Live reply',
          'tool_calls': [
            {
              'id': 't1',
              'function': {'name': 'terminal', 'arguments': '{}'},
            },
          ],
        },
        {'id': 3, 'role': 'tool', 'tool_call_id': 't1', 'content': 'ok'},
      ]);
      await tester.pump();

      expect(env.chat.items.whereType<NgUserItem>().single.text, 'Question');
      final reply = env.chat.items.whereType<NgAssistantItem>().single;
      expect(reply.text, 'Live reply');
      expect(reply.tools.map((tool) => tool.id), ['t1']);
      expect(find.text('Live reply', findRichText: true), findsOneWidget);
    },
  );

  testWidgets('NextGen interleaves all prose reasoning and tool receipts', (
    tester,
  ) async {
    final env = await _ng(tester);
    for (final event in [
      _event('message.start', {}, env),
      _event('message.delta', {'text': 'A'}, env),
      _event('reasoning.delta', {'text': 'R1'}, env),
      _event('tool.start', {'tool_id': 't1', 'name': 'terminal'}, env),
      _event('message.delta', {'text': ' commentary '}, env),
      _event('tool.complete', {'tool_id': 't1', 'result_text': 'one'}, env),
      _event('tool.start', {'tool_id': 't2', 'name': 'browser'}, env),
      _event('message.delta', {'text': 'final'}, env),
      _event('message.complete', {'text': 'A commentary final'}, env),
    ]) {
      env.gateway.debugEmit(event);
    }
    await tester.pump();
    final reply = env.chat.items.whereType<NgAssistantItem>().single;
    expect(reply.text, 'A commentary final');
    expect(reply.reasoning, contains('R1'));
    expect(reply.tools.map((tool) => tool.id), ['t1', 't2']);
    expect(reply.tools.first.output, 'one');
  });

  for (final verbose in [false, true]) {
    testWidgets(
      'NextGen transformed completion preserves preview commentary chronology verbose=$verbose',
      (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
        final env = await _ng(tester);
        for (final event in [
          _event('message.start', {}, env),
          _event('message.delta', {'text': 'Unfiltered preview'}, env),
          _event('message.interim', {
            'text': 'Unfiltered preview',
            'already_streamed': true,
          }, env),
          _event('message.delta', {'text': 'Later commentary'}, env),
          _event('message.interim', {
            'text': 'Later commentary',
            'already_streamed': true,
          }, env),
          _event('message.complete', {
            'text': 'Final answer',
            'response_transformed': true,
          }, env),
          _event('message.start', {}, env),
          _event('message.complete', {
            'text': 'Distinct reply',
            'response_previewed': true,
          }, env),
        ]) {
          env.gateway.debugEmit(event);
        }
        await tester.pump();

        final replies = env.chat.items.whereType<NgAssistantItem>().toList();
        expect(replies.map((item) => item.text), [
          if (verbose) 'Unfiltered previewLater commentary',
          'Final answer',
          'Distinct reply',
        ]);
        expect(find.text('Final answer', findRichText: true), findsOneWidget);
        expect(
          find.textContaining('Later commentary', findRichText: true),
          verbose ? findsOneWidget : findsNothing,
        );
        expect(find.text('Distinct reply', findRichText: true), findsOneWidget);
      },
    );
  }

  testWidgets(
    'NextGen one-tap code copy chooses the latest public received reply',
    (tester) async {
      await _ng(
        tester,
        history: const [
          {'id': 1, 'role': 'assistant', 'content': '```dart\nfirst();\n```'},
          {'id': 2, 'role': 'user', 'content': '```dart\nuser();\n```'},
          {
            'id': 3,
            'role': 'assistant',
            'content': '```dart\nhidden();\n```',
            'display_kind': 'hidden',
          },
          {
            'id': 4,
            'role': 'assistant',
            'content': '```dart\nreport();\n```',
            'display_kind': 'async_delegation_complete',
          },
          {'id': 5, 'role': 'assistant', 'content': '```dart\nlast();\n```'},
        ],
      );
      final block = tester
          .widgetList<MarkdownCodeBlock>(find.byType(MarkdownCodeBlock))
          .singleWhere((widget) => widget.code.contains('last'));
      await tester.tap(
        find.descendant(
          of: find.byWidget(block),
          matching: find.byKey(const Key('markdown-code-block-copy')),
        ),
      );
      await tester.pump();
      expect(clipboardWrites, ['last();\n']);
    },
  );

  for (final verbose in [false, true]) {
    testWidgets(
      'NextGen global copy-last-code ignores later user hidden and report rows verbose=$verbose',
      (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
        await _ng(
          tester,
          history: const [
            {
              'id': 1,
              'role': 'assistant',
              'content':
                  '```dart\nfirst();\n```\nThen\n```dart\r\n  last();\r\n```',
            },
            {'id': 2, 'role': 'user', 'content': '```dart\nuser();\n```'},
            {
              'id': 3,
              'role': 'assistant',
              'content': '```dart\nhidden();\n```',
              'display_kind': 'hidden',
            },
            {
              'id': 4,
              'role': 'assistant',
              'content': '```dart\nreport();\n```',
              'display_kind': 'async_delegation_complete',
            },
          ],
        );
        await _copyLastCode(tester);
        expect(clipboardWrites, ['  last();\r\n']);
      },
    );
  }

  for (final receipt in [false, true]) {
    testWidgets(
      'NextGen global copy-last-code follows explicit durable handoff receipt=$receipt',
      (tester) async {
        final rows = <Map<String, dynamic>>[
          {'id': 1, 'role': 'assistant', 'content': '```dart\nold();\n```'},
        ];
        final gateway = D6RenderGateway();
        final api = _PagedApi(gateway.dashboard, rows);
        gateway.api = api;
        final env = await _ng(tester, gateway: gateway, history: rows);
        env.gateway.debugEmit(_event('message.start', {}, env));
        env.gateway.debugEmit(
          _event('message.delta', {'text': '```dart\nnewest();\n```'}, env),
        );
        env.gateway.debugEmit(
          _event('message.complete', {
            'text': '```dart\nnewest();\n```',
            if (receipt)
              'persisted_turn': {
                'complete': true,
                'row_ids': [2, 3],
                'user_row_id': 2,
                'final_assistant_row_id': 3,
              },
          }, env),
        );
        await tester.pump();
        await _copyLastCode(tester);
        expect(clipboardWrites, ['newest();\n']);

        api.rows = const [
          {'id': 1, 'role': 'assistant', 'content': '```dart\nold();\n```'},
          {'id': 2, 'role': 'user', 'content': 'new code please'},
          {'id': 3, 'role': 'assistant', 'content': '```dart\nsaved();\n```'},
        ];
        await env.chat.open();
        await tester.pump();
        await _copyLastCode(tester);
        expect(clipboardWrites, [
          'newest();\n',
          receipt ? 'saved();\n' : 'newest();\n',
        ]);
      },
    );
  }

  testWidgets(
    'actual app command palette filters locally and preserves draft',
    (tester) async {
      final gateway = D6RenderGateway();
      gateway.api = _PagedApi(gateway.dashboard, const []);
      final env = await _ng(tester, gateway: gateway);
      final composer = find.byKey(const ValueKey('ng-composer-field'));
      await tester.enterText(composer, 'Keep this draft');
      unawaited(
        showAppCommandPalette(
          tester.element(find.byType(NgChatView)),
          actions: const [
            PaletteAction(id: 'refresh', label: 'Refresh', icon: Icons.refresh),
            PaletteAction(id: 'rename', label: 'Rename', icon: Icons.edit),
          ],
          onSelected: (action) async {
            if (action.id == 'refresh') await env.chat.open();
          },
        ),
      );
      await tester.pumpAndSettle();
      final query = find.byKey(const Key('app-command-palette-query'));
      await tester.enterText(query, 'no matching command');
      await tester.pump();
      expect(find.text('No matching actions'), findsOneWidget);
      await tester.enterText(query, 'rEfReSh');
      await tester.pump();
      await tester.tap(find.widgetWithText(ListTile, 'Refresh'));
      await tester.pumpAndSettle();
      expect(env.gateway.callsFor('session.resume'), hasLength(1));
      expect(
        tester.widget<TextField>(composer).controller!.text,
        'Keep this draft',
      );
      expect(env.gateway.callsFor('prompt.submit'), isEmpty);
    },
  );

  testWidgets(
    'NextGen formatting retains bold and reversed-selection actions',
    (tester) async {
      await _ng(tester);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('ng-composer-field')),
      );
      final controller = field.controller!;
      controller.text = 'draft';
      await tester.pump();
      // Product RED: NextGen removed the formatting toolbar without an
      // equivalent bold/italic operation for keyboard or touch users.
      final bold = find.byIcon(Icons.format_bold);
      expect(bold, findsOneWidget);
      await tester.tap(bold);
      await tester.pump();
      expect(controller.text, 'draft****');
      controller.value = const TextEditingValue(
        text: 'hello world',
        selection: TextSelection(baseOffset: 5, extentOffset: 0),
      );
      await tester.tap(find.byIcon(Icons.format_italic));
      await tester.pump();
      expect(controller.text, '*hello* world');
      expect(controller.selection, const TextSelection.collapsed(offset: 7));
    },
  );

  testWidgets('NextGen compact composer remains bounded at 200%', (
    tester,
  ) async {
    for (final width in [320.0, 360.0]) {
      tester.view.physicalSize = Size(width, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _ng(tester, textScale: 2);
      final field = find.byKey(const ValueKey('ng-composer-field'));
      expect(field.hitTestable(), findsOneWidget);
      for (final tooltip in const ['Attach', 'Dictate', 'Send']) {
        final action = find.byTooltip(tooltip);
        expect(action.hitTestable(), findsOneWidget);
        expect(tester.getRect(action).right, lessThanOrEqualTo(width));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('NextGen opens long history at its reversed-list end', (
    tester,
  ) async {
    final env = await _ng(tester, history: _longHistory());
    final scroll = _transcriptScroll(tester);
    expect(scroll.offset, closeTo(0, 0.5));
    expect(
      find.textContaining('message 23', findRichText: true),
      findsOneWidget,
    );
    expect(env.chat.items, hasLength(24));
  });

  testWidgets('NextGen find and prompt timeline seek exact materialized rows', (
    tester,
  ) async {
    await _ng(
      tester,
      history: [
        for (var i = 0; i < 22; i++) ...[
          {
            'id': i * 2,
            'role': 'user',
            'content': i == 0
                ? 'Target first Target'
                : i == 21
                ? 'Target last'
                : 'Prompt $i',
          },
          {'id': i * 2 + 1, 'role': 'assistant', 'content': 'Reply $i'},
        ],
      ],
    );
    await tester.tap(find.byTooltip('Find in transcript'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('transcript-query')), 'Target');
    await tester.pumpAndSettle();
    expect(find.text('1/3'), findsOneWidget);
    await tester.tap(find.byTooltip('Next match'));
    await tester.tap(find.byTooltip('Next match'));
    await tester.pumpAndSettle();
    expect(find.text('3/3'), findsOneWidget);
    expect(find.text('Target last').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Prompt timeline'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Prompt 2'));
    await tester.pumpAndSettle();
    expect(find.text('Prompt 2').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'NextGen top scroll pages older rows without losing parsed replies',
    (tester) async {
      final rows = _turnRows(40);
      final gateway = D6RenderGateway();
      final api = _PagedApi(gateway.dashboard, rows);
      gateway.api = api;
      final env = await _ng(
        tester,
        gateway: gateway,
        history: rows.sublist(rows.length - 60),
      );
      env.chat.debugApplyHistory(rows.sublist(rows.length - 60), pageLimit: 60);
      env.gateway.debugEmit(_event('message.start', {}, env));
      env.gateway.debugEmit(
        _event('message.delta', {'text': 'Live receipt'}, env),
      );
      env.gateway.debugEmit(
        _event('tool.start', {'tool_id': 'live-t', 'name': 'terminal'}, env),
      );
      env.gateway.debugEmit(
        _event('tool.complete', {
          'tool_id': 'live-t',
          'name': 'terminal',
          'result_text': 'pinned output',
        }, env),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final live = env.chat.items.whereType<NgAssistantItem>().last;
      expect(live.text, 'Live receipt');
      expect(live.tools.single.output, 'pinned output');
      _transcriptScroll(tester).jumpTo(0);
      await tester.pump(const Duration(milliseconds: 300));
      final disclosure = find.byIcon(Icons.build_outlined);
      expect(disclosure, findsOneWidget);
      final disclosureTap = find.ancestor(
        of: disclosure,
        matching: find.byType(InkWell),
      );
      expect(disclosureTap, findsOneWidget);
      if (find.byIcon(Icons.check).evaluate().isEmpty) {
        tester.widget<InkWell>(disclosureTap).onTap!();
        await tester.pump(const Duration(milliseconds: 300));
      }
      final toolTap = find.ancestor(
        of: find.byIcon(Icons.check),
        matching: find.byType(InkWell),
      );
      expect(toolTap, findsOneWidget);
      tester.widget<InkWell>(toolTap).onTap!();
      await tester.pump();
      expect(find.textContaining('pinned output'), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('ng-transcript')),
        const Offset(0, 20000),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(api.calls, isNotEmpty);
      expect(api.calls.last.$2, greaterThan(0));
      expect(
        env.chat.items.whereType<NgUserItem>().map((item) => item.text),
        contains('Prompt 0'),
      );
      expect(env.chat.items.whereType<NgAssistantItem>().last, same(live));
      expect(env.chat.items, contains(same(live)));
      expect(live.tools.single.output, 'pinned output');
      _transcriptScroll(tester).jumpTo(0);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('pinned output'), findsOneWidget);
    },
  );

  for (final fail in [false, true]) {
    for (final readerParked in [false, true]) {
      testWidgets(
        'NextGen delayed opening keeps retained history aligned fail=$fail readerParked=$readerParked',
        (tester) async {
          final gateway = D6RenderGateway();
          final api = _DelayedPagedApi(
            gateway.dashboard,
            _longHistory(),
            fail: fail,
          );
          gateway.api = api;
          final env = await _ng(
            tester,
            gateway: gateway,
            history: _longHistory(),
          );
          final scroll = _transcriptScroll(tester);
          expect(scroll.offset, closeTo(0, 0.5));
          final opening = env.chat.open();
          await tester.pump();
          expect(env.chat.loadingHistory, isTrue);
          expect(
            find.textContaining('message 23', findRichText: true),
            findsOneWidget,
          );
          if (readerParked) {
            await tester.drag(
              find.byKey(const ValueKey('ng-transcript')),
              const Offset(0, 500),
            );
            await tester.pump();
          }
          final before = scroll.offset;
          api.release();
          await opening;
          await tester.pump();
          expect(scroll.offset, closeTo(before, 1));
          expect(env.chat.historyError == null, !fail);
          expect(env.chat.items, hasLength(24));
        },
      );
    }
  }

  testWidgets('NextGen empty first read preserves later opening alignment', (
    tester,
  ) async {
    final gateway = D6RenderGateway();
    final api = _PagedApi(gateway.dashboard, const []);
    gateway.api = api;
    final env = await _ng(tester, gateway: gateway);
    await env.chat.open();
    await tester.pump();
    expect(env.chat.items, isEmpty);
    api.rows = _longHistory();
    await env.chat.open();
    await tester.pump();
    expect(env.chat.items, hasLength(24));
    expect(_transcriptScroll(tester).offset, closeTo(0, 0.5));
    expect(find.textContaining('message 23'), findsOneWidget);
  });

  testWidgets('NextGen REST sends exact chronological history once', (
    tester,
  ) async {
    final client = _ControlledRestClient(const [
      {'id': 1, 'role': 'user', 'content': 'oldest question'},
      {'id': 2, 'role': 'assistant', 'content': 'middle answer'},
    ]);
    await NgMigrationAChat.mount(
      tester,
      connection: _restConnection('chronological'),
      client: client,
      sessionId: 'stored',
    );
    await tester.enterText(
      find.byKey(const ValueKey('ng-composer-field')),
      'current question',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    for (var i = 0; i < 30 && !client.postStarted.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(
      client.postStarted.isCompleted,
      isTrue,
      reason: 'The rebuilt enabled composer must submit through REST',
    );
    final body = jsonDecode(client.posts.single) as Map<String, dynamic>;
    expect((body['messages'] as List).map((row) => row['content']), [
      'oldest question',
      'middle answer',
      AndroidPromptContext.forModel('current question'),
    ]);
    expect(client.posts, hasLength(1));
    client.finish();
  });

  testWidgets(
    'NextGen reverse transcript follows end and preserves a parked reader',
    (tester) async {
      final env = await _ng(tester, history: _longHistory());
      final scroll = _transcriptScroll(tester);
      expect(scroll.offset, closeTo(0, 0.5));
      env.gateway.debugEmit(_event('message.start', {}, env));
      env.gateway.debugEmit(_event('message.delta', {'text': 'growing'}, env));
      await tester.pump();
      expect(scroll.offset, closeTo(0, 0.5));
      await tester.drag(
        find.byKey(const ValueKey('ng-transcript')),
        const Offset(0, 500),
      );
      await tester.pump();
      final parked = scroll.offset;
      expect(parked, greaterThan(0));
      env.gateway.debugEmit(_event('message.delta', {'text': ' more'}, env));
      env.gateway.debugEmit(
        _event('message.complete', {'text': 'growing more'}, env),
      );
      await tester.pump();
      expect(scroll.offset, closeTo(parked, 1));
      expect(
        env.chat.items.whereType<NgAssistantItem>().last.text,
        'growing more',
      );
    },
  );

  testWidgets('NextGen non-local Attach keeps the server file browser', (
    tester,
  ) async {
    final env = await _ng(tester);
    await tester.tap(find.byTooltip('Attach'));
    await tester.pumpAndSettle();
    // Product RED shared with the server-files migration: the real NextGen
    // sheet still omits the owner-bound server browser.
    expect(find.text('Browse server files'), findsOneWidget);
    await tester.tap(find.text('Browse server files'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('ng-composer-field')))
          .controller!
          .text,
      '@file:/srv/project/README.md ',
    );
    expect(env.gateway.callsFor('prompt.submit'), isEmpty);
  });

  testWidgets('opening the keyboard returns the transcript to the end', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _ng(tester, history: _longHistory());
    final scroll = _transcriptScroll(tester);
    await tester.drag(
      find.byKey(const ValueKey('ng-transcript')),
      const Offset(0, 500),
    );
    await tester.pump();
    expect(scroll.offset, greaterThan(0));
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.showKeyboard(find.byKey(const ValueKey('ng-composer-field')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(scroll.offset, closeTo(0, 1));
  });

  testWidgets('a held-open keyboard does not re-jump after scrolling away', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final env = await _ng(tester, history: _longHistory());
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.showKeyboard(find.byKey(const ValueKey('ng-composer-field')));
    await tester.pump(const Duration(milliseconds: 200));
    final scroll = _transcriptScroll(tester);
    await tester.drag(
      find.byKey(const ValueKey('ng-transcript')),
      const Offset(0, 500),
    );
    await tester.pump();
    final parked = scroll.offset;
    env.gateway.debugEmit(_event('message.start', {}, env));
    env.gateway.debugEmit(_event('message.delta', {'text': 'live'}, env));
    await tester.pump(const Duration(milliseconds: 300));
    expect(scroll.offset, closeTo(parked, 1));
  });

  testWidgets('a command-palette keyboard leaves the parked reader and draft', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _ng(tester, history: _longHistory());
    final composer = find.byKey(const ValueKey('ng-composer-field'));
    await tester.enterText(composer, 'Keep draft');
    final scroll = _transcriptScroll(tester);
    await tester.drag(
      find.byKey(const ValueKey('ng-transcript')),
      const Offset(0, 500),
    );
    await tester.pump();
    final parked = scroll.offset;
    unawaited(
      showAppCommandPalette(
        tester.element(find.byType(NgChatView)),
        actions: const [
          PaletteAction(id: 'one', label: 'One', icon: Icons.looks_one),
        ],
        onSelected: (_) {},
      ),
    );
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.showKeyboard(
      find.byKey(const Key('app-command-palette-query')),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(scroll.offset, closeTo(parked, 1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(composer).controller!.text, 'Keep draft');
    expect(scroll.offset, closeTo(parked, 1));
  });

  for (final receipt in ['response_previewed', 'response_reused']) {
    for (final verbose in [false, true]) {
      testWidgets(
        'NextGen copy-last-code follows the newest received turn, $receipt, verbose=$verbose',
        (tester) async {
          SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
          clipboardWrites.clear();
          final env = await _ng(tester);
          for (final (code, flag) in [
            ('first();', receipt),
            ('last();', receipt),
          ]) {
            env.gateway.debugEmit(_event('message.start', {}, env));
            env.gateway.debugEmit(
              _event('message.delta', {'text': '```dart\n$code\n```'}, env),
            );
            env.gateway.debugEmit(
              _event('message.interim', {
                'text': '```dart\n$code\n```',
                'already_streamed': true,
              }, env),
            );
            env.gateway.debugEmit(
              _event('message.complete', {
                'text': '```dart\n$code\n```',
                flag: true,
              }, env),
            );
          }
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }

          expect(env.chat.items.whereType<NgAssistantItem>(), hasLength(2));
          final blocks = tester
              .widgetList<MarkdownCodeBlock>(find.byType(MarkdownCodeBlock))
              .toList();
          expect(
            blocks.map((block) => block.code),
            unorderedEquals(['first();\n', 'last();\n']),
          );
          final latest = blocks.singleWhere(
            (block) => block.code == 'last();\n',
          );
          await tester.tap(
            find.descendant(
              of: find.byWidget(latest),
              matching: find.byKey(const Key('markdown-code-block-copy')),
            ),
          );
          await tester.pump();
          expect(clipboardWrites, ['last();\n']);
        },
      );
    }
  }

  testWidgets(
    'NextGen preview completion displays the gateway rendered replacement',
    (tester) async {
      final env = await _ng(tester);
      env.gateway.debugEmit(_event('message.start', {}, env));
      env.gateway.debugEmit(
        _event('message.delta', {'text': 'Raw answer'}, env),
      );
      env.gateway.debugEmit(
        _event('message.interim', {
          'text': 'Raw answer',
          'already_streamed': true,
        }, env),
      );
      env.gateway.debugEmit(
        _event('message.complete', {
          'text': 'Raw answer',
          'rendered': 'Rendered answer',
          'response_previewed': true,
        }, env),
      );
      await tester.pump();

      // Product RED: the actual controller currently ignores `rendered` on
      // completion and leaves the raw interim text in the transcript.
      expect(
        env.chat.items.whereType<NgAssistantItem>().single.text,
        'Rendered answer',
      );
      expect(find.text('Rendered answer', findRichText: true), findsOneWidget);
      expect(find.text('Raw answer', findRichText: true), findsNothing);
    },
  );

  for (final event in ['reasoning.delta', 'reasoning.available']) {
    testWidgets(
      'NextGen completed preview retains late $event without a duplicate reply',
      (tester) async {
        final env = await _ng(tester);
        env.gateway.debugEmit(_event('message.start', {}, env));
        env.gateway.debugEmit(
          _event('message.delta', {'text': 'Answer for $event'}, env),
        );
        env.gateway.debugEmit(
          _event('reasoning.delta', {'text': 'Partial. '}, env),
        );
        env.gateway.debugEmit(_event(event, {'text': 'Late reasoning'}, env));
        env.gateway.debugEmit(
          _event('message.complete', {
            'text': 'Answer for $event',
            'response_previewed': true,
          }, env),
        );
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        final reply = env.chat.items.whereType<NgAssistantItem>().single;
        expect(reply.text, 'Answer for $event');
        expect(
          reply.reasoning,
          event == 'reasoning.available'
              ? 'Late reasoning'
              : 'Partial. Late reasoning',
        );
        expect(find.text(reply.reasoning.trim()), findsNothing);
        final disclosure = find.ancestor(
          of: find.byIcon(Icons.psychology_outlined),
          matching: find.byType(InkWell),
        );
        expect(disclosure, findsOneWidget);
        tester.widget<InkWell>(disclosure).onTap!();
        await tester.pump();
        expect(find.text(reply.reasoning.trim()), findsOneWidget);
      },
    );
  }

  for (final width in [360.0, 1000.0]) {
    testWidgets(
      'NextGen mixed-height history opens at latest at width $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _ng(
          tester,
          history: [
            for (var index = 0; index < 48; index++)
              {
                'id': index,
                'role': index.isEven ? 'user' : 'assistant',
                'content': index % 7 == 0
                    ? 'Tall $index\n${List.filled(12, 'line').join('\n')}'
                    : 'Short $index',
              },
          ],
        );
        expect(_transcriptScroll(tester).offset, closeTo(0, 0.5));
        expect(find.text('Short 47', findRichText: true), findsOneWidget);
      },
    );
  }

  testWidgets(
    'NextGen unread counts messages once across deltas completion and repeated saved projections',
    (tester) async {
      final semantics = tester.ensureSemantics();
      addTearDown(semantics.dispose);
      final history = _longHistory();
      final env = await _ng(tester, history: history);
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'Unsent next draft',
      );
      await tester.drag(
        find.byKey(const ValueKey('ng-transcript')),
        const Offset(0, 500),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(_transcriptScroll(tester).offset, greaterThan(0));
      final strings = AppLocalizations.of(
        tester.element(find.byType(NgChatView)),
      )!;
      final end = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == strings.go_to_end,
      );
      String? unreadValue() => end.evaluate().isEmpty
          ? null
          : (end.evaluate().single.widget as Semantics).properties.value;
      final observations = <String?>[];
      env.gateway.debugEmit(_event('message.start', {}, env));
      env.gateway.debugEmit(_event('message.delta', {'text': 'First'}, env));
      await tester.pump();
      observations.add(unreadValue());
      env.gateway.debugEmit(_event('message.delta', {'text': ' answer'}, env));
      env.gateway.debugEmit(
        _event('reasoning.delta', {'text': 'Thinking'}, env),
      );
      env.gateway.debugEmit(
        _event('tool.start', {
          'tool_id': 'count-tool',
          'name': 'terminal',
        }, env),
      );
      env.gateway.debugEmit(
        _event('tool.complete', {
          'tool_id': 'count-tool',
          'name': 'terminal',
          'result_text': 'ok',
        }, env),
      );
      env.gateway.debugEmit(
        _event('message.complete', {'text': 'First answer'}, env),
      );
      await tester.pump();
      observations.add(unreadValue());
      final oneSaved = <Map<String, dynamic>>[
        ...history,
        {'id': 24, 'role': 'assistant', 'content': 'First answer'},
      ];
      env.chat.debugApplyHistory(oneSaved);
      env.chat.debugApplyHistory(oneSaved);
      await tester.pump();
      observations.add(unreadValue());
      env.gateway.debugEmit(_event('message.start', {}, env));
      env.gateway.debugEmit(
        _event('message.delta', {'text': 'Second answer'}, env),
      );
      env.gateway.debugEmit(
        _event('message.complete', {'text': 'Second answer'}, env),
      );
      await tester.pump();
      observations.add(unreadValue());
      final bothSaved = <Map<String, dynamic>>[
        ...oneSaved,
        {'id': 25, 'role': 'assistant', 'content': 'Second answer'},
      ];
      env.chat.debugApplyHistory(bothSaved);
      env.chat.debugApplyHistory(bothSaved);
      await tester.pump();
      observations.add(unreadValue());
      expect(env.gateway.callsFor('prompt.submit'), isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('ng-composer-field')))
            .controller!
            .text,
        'Unsent next draft',
      );
      expect(
        observations,
        [
          strings.new_messages(1),
          strings.new_messages(1),
          strings.new_messages(1),
          strings.new_messages(2),
          strings.new_messages(2),
        ],
        reason:
            'deltas, tools, completion and saved-source repeats are not new messages',
      );
      await tester.tap(end);
      await tester.pump(const Duration(milliseconds: 500));
      expect(_transcriptScroll(tester).offset, closeTo(0, 1));
      expect(unreadValue(), anyOf(isNull, strings.no_new_messages));
    },
  );

  testWidgets(
    'NextGen parked transcript exposes its operational latest-message action',
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final env = await _ng(tester, history: _longHistory());
      await tester.drag(
        find.byKey(const ValueKey('ng-transcript')),
        const Offset(0, 500),
      );
      env.gateway.debugEmit(_event('message.start', {}, env));
      env.gateway.debugEmit(
        _event('message.delta', {'text': 'New reply'}, env),
      );
      await tester.pump();

      // Product RED: the reversed NextGen TranscriptReader has find/timeline
      // navigation but no persistent end/unread affordance for a parked user.
      expect(find.text('1 new'), findsOneWidget);
      expect(find.byTooltip('Jump to latest'), findsOneWidget);
      await tester.tap(find.byTooltip('Jump to latest'));
      await tester.pump();
      expect(_transcriptScroll(tester).offset, closeTo(0, 1));
    },
  );

  testWidgets(
    'NextGen command palette remains usable above IME at 200% on 320px',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _ng(tester, textScale: 2);
      unawaited(
        showAppCommandPalette(
          tester.element(find.byType(NgChatView)),
          actions: const [
            PaletteAction(id: 'refresh', label: 'Refresh', icon: Icons.refresh),
          ],
          onSelected: (_) {},
        ),
      );
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.showKeyboard(
        find.byKey(const Key('app-command-palette-query')),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        tester
            .getRect(find.byKey(const Key('app-command-palette-query')))
            .bottom,
        lessThanOrEqualTo(390),
      );
      expect(
        find.widgetWithText(ListTile, 'Refresh').hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NextGen keyboard cycles re-arm follow without focus-roundtrip jumps',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final env = await _ng(tester, history: _longHistory());
      final transcript = find.byKey(const ValueKey('ng-transcript'));
      final composer = find.byKey(const ValueKey('ng-composer-field'));
      final scroll = _transcriptScroll(tester);

      await tester.drag(transcript, const Offset(0, 500));
      tester.view.viewInsets = const FakeViewPadding(bottom: 340);
      await tester.showKeyboard(composer);
      await tester.pump(const Duration(milliseconds: 200));
      expect(scroll.offset, closeTo(0, 1));

      await tester.drag(transcript, const Offset(0, 500));
      await tester.pump();
      final focusParked = scroll.offset;
      unawaited(
        showAppCommandPalette(
          tester.element(find.byType(NgChatView)),
          actions: const [
            PaletteAction(id: 'close', label: 'Close test', icon: Icons.close),
          ],
          onSelected: (_) {},
        ),
      );
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(composer);
      await tester.pump();
      expect(scroll.offset, closeTo(focusParked, 1));

      tester.view.viewInsets = const FakeViewPadding();
      await tester.pump(const Duration(milliseconds: 100));
      tester.view.viewInsets = const FakeViewPadding(bottom: 340);
      await tester.showKeyboard(composer);
      await tester.pump(const Duration(milliseconds: 200));
      expect(scroll.offset, closeTo(0, 1));

      await tester.drag(transcript, const Offset(0, 500));
      await tester.pump();
      final streamParked = scroll.offset;
      env.gateway.debugEmit(_event('message.start', {}, env));
      env.gateway.debugEmit(
        _event('message.delta', {'text': 'disarm probe'}, env),
      );
      await tester.pump();
      expect(scroll.offset, closeTo(streamParked, 1));

      tester.view.viewInsets = const FakeViewPadding();
      await tester.pump(const Duration(milliseconds: 100));
      tester.view.viewInsets = const FakeViewPadding(bottom: 340);
      await tester.showKeyboard(composer);
      await tester.pump(const Duration(milliseconds: 200));
      expect(scroll.offset, closeTo(0, 1));
      env.gateway.debugEmit(
        _event('message.delta', {'text': ' followed'}, env),
      );
      await tester.pump();
      expect(scroll.offset, closeTo(0, 1));
    },
  );
}

Future<D6RenderChat> _ng(
  WidgetTester tester, {
  List<Map<String, dynamic>> history = const [],
  D6RenderGateway? gateway,
  double textScale = 1,
}) async {
  final env = await D6RenderChat.create(gateway: gateway, history: history);
  addTearDown(env.dispose);
  await env.pump(tester, textScale: textScale);
  return env;
}

StreamEvent _event(String type, Map<String, dynamic> data, D6RenderChat env) =>
    StreamEvent(type: type, data: data, sessionId: env.chat.runtimeId);

Future<void> _copyLastCode(WidgetTester tester) async {
  // Product RED: Classic's global selector was removed. Keep the operation
  // and all downstream clipboard assertions enabled so a per-block copy
  // button cannot accidentally satisfy latest-public-reply selection.
  final actions = find.byTooltip('Chat actions');
  expect(actions, findsOneWidget);
  await tester.tap(actions);
  await tester.pumpAndSettle();
  final copy = find.widgetWithText(ListTile, 'Copy last code block');
  expect(copy.hitTestable(), findsOneWidget);
  await tester.tap(copy);
  await tester.pumpAndSettle();
}

ScrollController _transcriptScroll(WidgetTester tester) => tester
    .widget<ListView>(find.byKey(const ValueKey('ng-transcript')))
    .controller!;

List<Map<String, dynamic>> _longHistory() => [
  for (var index = 0; index < 24; index++)
    {
      'id': index,
      'role': index.isEven ? 'user' : 'assistant',
      'content': 'message $index\n${List.filled(5, 'history line').join('\n')}',
    },
];

List<Map<String, dynamic>> _turnRows(int count) => [
  for (var i = 0; i < count; i++) ...[
    {'id': 'u$i', 'role': 'user', 'content': 'Prompt $i'},
    {'id': 'a$i', 'role': 'assistant', 'content': 'Reply $i'},
  ],
];

SavedConnection _restConnection(String id) => SavedConnection(
  id: id,
  label: 'REST fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'fixture-key',
  singleLogin: false,
);

class _ControlledRestClient extends http.BaseClient {
  _ControlledRestClient(this.rows);
  final List<Map<String, dynamic>> rows;
  final postStarted = Completer<void>();
  final posts = <String>[];
  StreamController<List<int>>? stream;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.headers['Authorization'], 'Bearer fixture-key');
    if (request.method == 'GET' && request.url.path.endsWith('/messages')) {
      return _response(jsonEncode({'data': rows}));
    }
    if (request.method == 'POST' &&
        request.url.path.endsWith('/v1/chat/completions')) {
      posts.add((request as http.Request).body);
      stream = StreamController<List<int>>();
      if (!postStarted.isCompleted) postStarted.complete();
      return http.StreamedResponse(
        stream!.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    return _response('{}');
  }

  void emitFragmented(String text) {
    for (final byte in utf8.encode(text)) {
      stream!.add([byte]);
    }
  }

  void finish() {
    stream!
      ..add(utf8.encode('data: [DONE]\n\n'))
      ..close();
  }

  http.StreamedResponse _response(String text) => http.StreamedResponse(
    Stream.value(utf8.encode(text)),
    200,
    headers: {'content-type': 'application/json'},
  );
}

class _PagedApi extends DashboardApiClient {
  _PagedApi(super.dashboard, this.rows) : super.withDashboard();
  List<Map<String, dynamic>> rows;
  final calls = <(int?, int)>[];

  @override
  Future<Uint8List> getMessagesBytes(
    String sessionId, {
    int? limit,
    int offset = 0,
    bool latest = false,
  }) async {
    calls.add((limit, offset));
    final end = (rows.length - offset).clamp(0, rows.length);
    final start = (end - (limit ?? rows.length)).clamp(0, end);
    return Uint8List.fromList(
      utf8.encode(jsonEncode({'messages': rows.sublist(start, end)})),
    );
  }
}

class _DelayedPagedApi extends DashboardApiClient {
  _DelayedPagedApi(super.dashboard, this.rows, {required this.fail})
    : super.withDashboard();

  final List<Map<String, dynamic>> rows;
  final bool fail;
  final Completer<void> _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Future<Uint8List> getMessagesBytes(
    String sessionId, {
    int? limit,
    int offset = 0,
    bool latest = false,
  }) async {
    await _gate.future;
    if (fail) throw StateError('delayed history failed');
    return Uint8List.fromList(utf8.encode(jsonEncode({'messages': rows})));
  }
}
