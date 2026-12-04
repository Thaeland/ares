import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/controllers/delegated_task_controller.dart';
import 'package:hermes_android/core/models/gateway_insight.dart';
import 'package:hermes_android/core/services/delegated_task_history.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/theme/hermes_theme.dart';
import 'package:hermes_android/core/widgets/delegated_task_labels.dart';
import 'package:hermes_android/core/widgets/delegated_task_timeline.dart';
import 'package:hermes_android/core/widgets/gateway_insight_card.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/session_control.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'delegated_task_history_test.dart' show FakeHistory, rows, task;
import 'delegated_task_spec_regression_test.dart' show delegationRows, fixture;
import 'support/ng_migration_d6_render_chat.dart';

Widget _sharedApp(Widget home) => MaterialApp(
  theme: hermesTheme(Brightness.light),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

Future<D6RenderChat> _ng(
  WidgetTester tester, {
  List<Map<String, dynamic>> history = const [],
  D6RenderGateway? gateway,
}) async {
  final fixture = await D6RenderChat.create(gateway: gateway, history: history);
  addTearDown(fixture.dispose);
  await fixture.pump(tester);
  return fixture;
}

Future<void> _expandSubagentDock(WidgetTester tester) async {
  final toggle = find.byKey(const ValueKey('ng-dock-subagents'));
  expect(toggle, findsOneWidget);
  final onTap = tester.widget<InkWell>(toggle).onTap;
  expect(onTap, isNotNull);
  onTap!();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': true}));

  test(
    'every shipped locale resolves task labels and typed failures',
    () async {
      for (final locale in AppLocalizations.supportedLocales) {
        final l10n = await AppLocalizations.delegate.load(locale);
        expect(l10n.task_timeline, isNotEmpty);
        expect(l10n.task_call_details('call', '{}'), contains('call'));
        expect(
          l10n.task_status(l10n.status_running),
          contains(l10n.status_running),
        );
        expect(
          delegatedTaskGoal(
            l10n,
            const GatewaySubagentActivity(
              id: 'r',
              goal: '',
              phase: GatewaySubagentPhase.running,
            ),
          ),
          l10n.task_default_goal,
        );
        for (final problem in TaskHistoryProblem.values) {
          expect(taskHistoryProblemLabel(l10n, problem), isNotEmpty);
        }
      }
    },
  );

  for (final (status, icon, label) in [
    ('failed', Icons.error_outline, 'Failed'),
    ('error', Icons.error_outline, 'Failed'),
    ('interrupted', Icons.pause_circle_outline, 'Interrupted'),
    ('cancelled', Icons.cancel_outlined, 'Cancelled'),
    ('completed', Icons.check_circle_outline, 'Completed'),
  ]) {
    testWidgets('$status has an accessible honest terminal icon and heading', (
      tester,
    ) async {
      final activity = GatewaySubagentActivity.fromGatewayEvent(
        'subagent.complete',
        {'subagent_id': 'r', 'goal': 'Inspect', 'status': status},
      )!;
      await tester.pumpWidget(
        _sharedApp(Scaffold(body: GatewaySubagentCard(activities: [activity]))),
      );
      final succeeded = status == 'completed';
      expect(
        find.text(
          succeeded
              ? '1 delegated task(s) completed'
              : '1 delegated task(s) finished',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byType(ExpansionTile));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('delegated-task-r'));
      final leading = tester.widget<ListTile>(row).leading! as Icon;
      expect(leading.icon, icon);
      expect(leading.semanticLabel, label);
      if (!succeeded) {
        expect(find.byIcon(Icons.check_circle_outline), findsNothing);
      }
      if (status == 'failed' || status == 'error') {
        expect(leading.color, Theme.of(tester.element(row)).colorScheme.error);
      }
    });
  }

  testWidgets(
    'backend commentary-only row renders prose with one reasoning carrier',
    (tester) async {
      final projected = (fixture['with_compacted']['messages'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((row) => row.containsKey('display_commentary'));
      final history = FakeHistory()..data = [projected];
      final controller = DelegatedTaskController(task: task, history: history);
      await tester.pumpWidget(
        _sharedApp(
          Scaffold(body: DelegatedTaskTimeline(controller: controller)),
        ),
      );
      await tester.pump();
      expect(
        tester.widget<MarkdownBody>(find.byType(MarkdownBody)).data,
        'Public progress',
      );
      expect(find.widgetWithText(ExpansionTile, 'Reasoning'), findsOneWidget);
      await tester.tap(find.text('Reasoning'));
      await tester.pumpAndSettle();
      final exposedReasoning = find.text('Exposed reasoning');
      expect(exposedReasoning, findsOneWidget);
      await tester.ensureVisible(exposedReasoning);
      await tester.pumpAndSettle();
      expect(exposedReasoning.hitTestable(), findsOneWidget);
      expect(find.text('Public progress\n\nExposed reasoning'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final action in ['steer', 'stop']) {
    testWidgets(
      'NextGen hydrate $action ACK preserves the live child until terminal event',
      (tester) async {
        final env = await _ng(
          tester,
          history: const [
            {'id': 10, 'role': 'user', 'content': 'Delegate'},
            {'id': 11, 'role': 'assistant', 'content': 'Delegating'},
          ],
        );
        env.gateway.debugEmit(
          StreamEvent(
            type: 'subagent.start',
            data: const {
              'subagent_id': 'runtime',
              'child_session_id': 'stored-child',
              'goal': 'Inspect',
            },
            sessionId: env.chat.runtimeId,
          ),
        );
        await tester.pump();

        env.chat.debugApplyHistory([
          const {'id': 10, 'role': 'user', 'content': 'Delegate'},
          const {'id': 11, 'role': 'assistant', 'content': 'Delegating'},
          ...delegationRows(
            action,
            fixture['${action}_ack'] as Map<String, dynamic>,
          ).map((row) => {...row, 'id': (row['id'] as int) + 11}),
        ]);
        env.gateway.debugEmit(
          StreamEvent(
            type: 'subagent.thinking',
            data: const {'subagent_id': 'runtime', 'text': 'Late progress'},
            sessionId: env.chat.runtimeId,
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final live = env.chat.subagents.single;
        expect(live.id, 'runtime');
        expect(live.status, NgSubagentStatus.running);
        expect(live.current, 'Late progress');
        await _expandSubagentDock(tester);
        expect(
          find.byKey(const ValueKey('ng-subagent-runtime')),
          findsOneWidget,
        );

        env.gateway.debugEmit(
          StreamEvent(
            type: 'subagent.complete',
            data: const {'subagent_id': 'runtime', 'status': 'completed'},
            sessionId: env.chat.runtimeId,
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(live.status, NgSubagentStatus.done);
        expect(env.chat.subagents, hasLength(1));
      },
    );
  }

  testWidgets(
    'widget lifecycle pauses polling and disposal fences a pending response',
    (tester) async {
      final history = FakeHistory()..data = rows(1, 2);
      final controller = DelegatedTaskController(task: task, history: history);
      await tester.pumpWidget(
        _sharedApp(
          Scaffold(body: DelegatedTaskTimeline(controller: controller)),
        ),
      );
      await tester.pump();
      expect(history.offsets, [0]);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(seconds: 10));
      expect(history.offsets, [0]);
      history.gate = Completer<List<Map<String, dynamic>>>();
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(history.offsets, [0, 0]);
      await tester.pumpWidget(const SizedBox());
      history.gate!.complete(rows(1, 3));
      await tester.pump();
      expect(controller.rows, hasLength(2));
      expect(history.closed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  for (final retained in [true, false]) {
    testWidgets(
      'NextGen completed stored delegation reopens with retained reference=$retained',
      (tester) async {
        final childReads = <Map<String, dynamic>>[];
        final gateway = D6RenderGateway(
          onCall: (method, params) async {
            if (method == 'session.messages') {
              childReads.add(Map<String, dynamic>.from(params));
              return {
                'messages': const [
                  {
                    'id': 1,
                    'role': 'assistant',
                    'content': 'Recorded child reply',
                  },
                ],
              };
            }
            return const {};
          },
        );
        await _ng(
          tester,
          gateway: gateway,
          history: [
            const {'id': 1, 'role': 'user', 'content': 'Delegate this'},
            const {
              'id': 2,
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                {
                  'id': 'delegation-call',
                  'function': {
                    'name': 'delegate_task',
                    'arguments': '{"goal":"Stored task"}',
                  },
                },
              ],
            },
            {
              'id': 3,
              'role': 'tool',
              'tool_call_id': 'delegation-call',
              'content': jsonEncode({
                'results': [
                  {
                    'status': 'completed',
                    'summary': 'Task finished',
                    if (retained) 'child_session_id': 'stored-child',
                  },
                ],
              }),
            },
          ],
        );

        // Product RED: the NextGen dock only renders a currently-live batch;
        // durable delegate_task rows have no reachable timeline/card at all.
        final card = find.byType(GatewaySubagentCard);
        expect(card, findsOneWidget);
        await tester.tap(
          find.descendant(of: card, matching: find.byType(ExpansionTile)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stored task'));
        await tester.pumpAndSettle();
        expect(find.text('Status: Completed'), findsOneWidget);
        if (retained) {
          expect(childReads, [containsPair('session_id', 'stored-child')]);
          expect(find.text('Recorded child reply'), findsOneWidget);
        } else {
          expect(childReads, isEmpty);
          expect(
            find.textContaining('did not retain its session reference'),
            findsOneWidget,
          );
        }
      },
    );
  }

  testWidgets(
    'overlay loading/error/retry rich transcript and stable collapsed details',
    (tester) async {
      final history = FakeHistory()
        ..gate = Completer<List<Map<String, dynamic>>>();
      final controller = DelegatedTaskController(task: task, history: history);
      await tester.pumpWidget(
        _sharedApp(
          Scaffold(body: DelegatedTaskTimeline(controller: controller)),
        ),
      );
      expect(find.text('Loading task history…'), findsOneWidget);
      history.gate!.completeError(Exception('offline'));
      await tester.pump();
      expect(
        find.textContaining('Could not refresh task history'),
        findsOneWidget,
      );
      history.gate = null;
      history.data = [
        {
          'id': 1,
          'role': 'assistant',
          'content': '**Recorded prose**',
          'reasoning_details': '[{"text":"Exposed thought"}]',
          'tool_calls': [
            {
              'id': 'c',
              'function': {
                'name': 'terminal',
                'arguments': '{"command":"pwd"}',
              },
            },
          ],
        },
        {
          'id': 2,
          'role': 'tool',
          'tool_call_id': 'c',
          'content': 'actual result',
        },
      ];
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(find.byType(MarkdownBody), findsOneWidget);
      final reasoning = find.widgetWithText(ExpansionTile, 'Reasoning');
      expect(
        tester.widget<ExpansionTile>(reasoning).initiallyExpanded,
        isFalse,
      );
      await tester.tap(find.text('Reasoning'));
      await tester.pumpAndSettle();
      final exposedThought = find.text('Exposed thought');
      expect(exposedThought, findsOneWidget);
      await tester.ensureVisible(exposedThought);
      await tester.pumpAndSettle();
      expect(exposedThought.hitTestable(), findsOneWidget);
      await tester.tap(find.text('Tool call · terminal'));
      await tester.pumpAndSettle();
      final command = find.textContaining('"command":"pwd"');
      expect(command, findsOneWidget);
      await tester.ensureVisible(command);
      await tester.pumpAndSettle();
      expect(command.hitTestable(), findsOneWidget);
      history.data.first['reasoning'] = 'New sidecar';
      await controller.refresh();
      await tester.pump();
      expect(exposedThought, findsOneWidget);
      await tester.ensureVisible(exposedThought);
      await tester.pumpAndSettle();
      expect(exposedThought.hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<ExpansionTile>(
              find.byKey(const PageStorageKey('reasoning:1:reasoning:0')),
            )
            .initiallyExpanded,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
      expect(history.closed, isTrue);
    },
  );

  testWidgets('empty differs from unavailable and older paging is explicit', (
    tester,
  ) async {
    final history = FakeHistory()..data = rows(51, 100);
    final controller = DelegatedTaskController(task: task, history: history);
    await tester.pumpWidget(
      _sharedApp(Scaffold(body: DelegatedTaskTimeline(controller: controller))),
    );
    await tester.pump();
    expect(history.offsets, [0]);
    expect(find.text('Load older'), findsOneWidget);
    history.data = rows(1, 50);
    await tester.tap(find.text('Load older'));
    await tester.pump();
    expect(history.offsets, [0, 50]);
    expect(controller.rows, hasLength(100));
    await tester.pumpWidget(const SizedBox());

    final empty = DelegatedTaskController(task: task, history: FakeHistory());
    await tester.pumpWidget(
      _sharedApp(Scaffold(body: DelegatedTaskTimeline(controller: empty))),
    );
    await tester.pump();
    expect(find.textContaining('No recorded messages yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    final absent = DelegatedTaskController(
      task: const GatewaySubagentActivity(
        id: 'r',
        goal: 'Legacy',
        phase: GatewaySubagentPhase.completed,
      ),
      history: FakeHistory(),
    );
    await tester.pumpWidget(
      _sharedApp(Scaffold(body: DelegatedTaskTimeline(controller: absent))),
    );
    expect(
      find.textContaining('did not retain its session reference'),
      findsOneWidget,
    );
    expect(find.textContaining('No recorded messages yet'), findsNothing);
  });

  for (final (width, completeWhileOpen) in [
    (430.0, true),
    (1000.0, true),
    (430.0, false),
    (1000.0, false),
  ]) {
    testWidgets(
      'NextGen parent stream stays frozen under task detail at width $width; complete while open=$completeWhileOpen',
      (tester) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final history = <Map<String, dynamic>>[
          for (var i = 0; i < 30; i++) ...[
            {'id': i * 2, 'role': 'user', 'content': 'Parent question $i'},
            {
              'id': i * 2 + 1,
              'role': 'assistant',
              'content': 'Parent answer $i\n\n${'detail ' * 10}',
            },
          ],
        ];
        final env = await _ng(tester, history: history);
        await tester.enterText(
          find.byKey(const ValueKey('ng-composer-field')),
          'Keep this draft',
        );
        await tester.drag(
          find.byKey(const ValueKey('ng-transcript')),
          const Offset(0, 500),
        );
        await tester.pump();
        final scroll = tester
            .widget<ListView>(find.byKey(const ValueKey('ng-transcript')))
            .controller!;
        expect(scroll.offset, greaterThan(0));
        final parked = scroll.offset;

        env.gateway.debugEmit(
          StreamEvent(
            type: 'subagent.start',
            data: const {
              'subagent_id': 'runtime',
              'child_session_id': 'stored-child',
              'goal': 'Inspect',
            },
            sessionId: env.chat.runtimeId,
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await _expandSubagentDock(tester);
        final row = find.byKey(const ValueKey('ng-subagent-runtime'));
        expect(row, findsOneWidget);
        await tester.tap(row);
        await tester.pump(const Duration(milliseconds: 300));

        // Product RED: unlike the retained shared task timeline, NextGen's
        // subagent row has no route to the child transcript/history.
        expect(find.text('Task timeline'), findsOneWidget);
        expect(
          width >= 700 ? find.byType(Dialog) : find.byType(BottomSheet),
          findsOneWidget,
        );

        env.gateway.debugEmit(
          StreamEvent(
            type: 'message.start',
            data: const {},
            sessionId: env.chat.runtimeId,
          ),
        );
        env.gateway.debugEmit(
          StreamEvent(
            type: 'message.delta',
            data: const {'text': 'Parent text while inspecting'},
            sessionId: env.chat.runtimeId,
          ),
        );
        env.gateway.debugEmit(
          StreamEvent(
            type: 'reasoning.delta',
            data: const {'text': 'Parent reasoning while inspecting'},
            sessionId: env.chat.runtimeId,
          ),
        );
        env.gateway.debugEmit(
          StreamEvent(
            type: 'tool.start',
            data: const {
              'tool': 'terminal',
              'tool_id': 'parent-tool',
              'label': 'Parent tool while inspecting',
            },
            sessionId: env.chat.runtimeId,
          ),
        );
        if (completeWhileOpen) {
          env.gateway.debugEmit(
            StreamEvent(
              type: 'message.complete',
              data: const {'text': 'Parent completed while inspecting'},
              sessionId: env.chat.runtimeId,
            ),
          );
        }
        await tester.pump();
        expect(scroll.offset, parked);
        expect(
          tester
              .widget<TextField>(
                find.byKey(
                  const ValueKey('ng-composer-field'),
                  skipOffstage: false,
                ),
              )
              .controller!
              .text,
          'Keep this draft',
        );
        expect(
          env.chat.items.whereType<NgAssistantItem>().last.text,
          contains('Parent'),
        );
        expect(
          env.chat.items.whereType<NgAssistantItem>().last.tools.single.id,
          'parent-tool',
        );

        env.gateway.debugEmit(
          StreamEvent(
            type: 'subagent.complete',
            data: const {
              'subagent_id': 'runtime',
              'status': 'failed',
              'summary': 'Failed safely',
            },
            sessionId: env.chat.runtimeId,
          ),
        );
        env.gateway.debugEmit(
          StreamEvent(
            type: 'subagent.progress',
            data: const {'subagent_id': 'runtime', 'text': 'Late'},
            sessionId: env.chat.runtimeId,
          ),
        );
        await tester.pump();
        expect(env.chat.subagents.single.status, NgSubagentStatus.failed);
      },
    );
  }
}
