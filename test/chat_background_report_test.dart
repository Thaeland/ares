import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/cron_task_prompt_fixture.dart';
import 'support/internal_background_message_fixture.dart';
import 'support/lcm_summary_fixture.dart';
import 'support/preserved_task_list_fixture.dart';

import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'support/ng_migration_d3_app.dart';
import 'support/ng_migration_a_chat.dart';

const _quote =
    '[ASYNC DELEGATION COMPLETE] I am quoting a report, not sending one.';
const _body =
    ' \r\n<untrusted_tool_result>raw output</untrusted_tool_result>'
    '\n literal \\n\n  FINAL_MARKER  \n ';

class _Rig {
  _Rig(this.history, this.gateway, this.chat);
  final _History history;
  final NextGenGateway gateway;
  final NgChatController chat;
  static Future<_Rig> open(
    WidgetTester tester,
    _History history, {
    String id = 'stored-reports',
    SavedConnection? connection,
  }) async {
    final gateway = NextGenGateway(
      connection ?? history.connection,
      restHttpClient: MockClient(history.respond),
    );
    final chat = NgChatController(gateway, sessionId: id);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      chat.dispose();
      gateway.dispose();
    });
    final rig = _Rig(history, gateway, chat);
    await chat.open();
    await rig.mount(tester);
    return rig;
  }

  Future<void> mount(WidgetTester tester) async {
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
    await tester.pumpAndSettle();
  }

  Future<void> refresh(WidgetTester tester) async {
    await chat.reloadTranscript();
    await tester.pumpAndSettle();
  }

  Finder row(NgItem item) => find.byKey(ValueKey(item.key));
  Finder report(String body) => row(
    chat.items.whereType<NgSystemItem>().singleWhere(
      (item) => item.body == body,
    ),
  );
  bool expanded(WidgetTester tester, Finder row) => find
      .descendant(of: row, matching: find.byType(SelectableText))
      .evaluate()
      .isNotEmpty;
}

Finder get _composer => find.byKey(const ValueKey('ng-composer-field'));
String _draft(WidgetTester tester) =>
    tester.widget<TextField>(_composer).controller!.text;
Future<void> _editAndRetry(WidgetTester tester, _Rig rig, String text) async {
  final human = rig.chat.items.whereType<NgUserItem>().singleWhere(
    (u) => u.text == text,
  );
  final row = rig.row(human);
  final edit = find.descendant(
    of: row,
    matching: find.byKey(const Key('ng-user-edit')),
  );
  await tester.ensureVisible(edit);
  await tester.tap(edit);
  await tester.pumpAndSettle();
  // NextGen edits in a confirmation dialog rather than overwriting a draft.
  final editor = find.descendant(
    of: find.byType(Dialog),
    matching: find.byType(TextField),
  );
  expect(tester.widget<TextField>(editor).controller!.text, text);
  expect(rig.history.submits, 0);
  await tester.tap(find.text('Cancel').last);
  await tester.pumpAndSettle();
  await tester.enterText(_composer, 'Unsent draft');
  final retry = find.byTooltip('Retry');
  await tester.ensureVisible(retry);
  await tester.tap(retry);
  await pumpNgMigrationA(tester);
  expect(rig.history.submits, 1);
  expect(
    rig.history.submittedTexts.single,
    '$text${AndroidPromptContext.suffix}',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final internalFixtures = internalBackgroundMessageFixtures();
  for (final durableRow in [true, false]) {
    testWidgets(
      'REST completed-reply retry appends explicitly and keeps the draft '
      'durableRow=$durableRow',
      (tester) async {
        final history = _History();
        if (!durableRow) {
          for (final row in history.rows) {
            row.remove('id');
          }
        }
        final rig = await _Rig.open(tester, history);
        await tester.enterText(_composer, 'A newer unsent draft');
        await tester.ensureVisible(find.byTooltip('Retry'));
        await tester.tap(find.byTooltip('Retry'));
        await pumpNgMigrationA(tester);

        expect(history.submits, 1);
        expect(
          history.submittedTexts.single,
          '$_quote${AndroidPromptContext.suffix}',
        );
        expect(_draft(tester), 'A newer unsent draft');
        expect(
          rig.chat.items.whereType<NgUserItem>().where(
            (item) => item.text == _quote,
          ),
          hasLength(2),
          reason: 'REST repeats explicitly; it cannot truncate the saved turn.',
        );
        final submit = history.requests.singleWhere(
          (request) => request.method == 'POST',
        );
        final payload = jsonDecode(submit.body) as Map;
        expect(payload, isNot(contains('confirm_truncate')));
        expect(payload, isNot(contains('truncate_before_row_id')));
        expect(history.rows.last['content'], 'Ordinary answer');
        expect(
          history.requests.every((request) => request.url.port == 8642),
          isTrue,
          reason:
              'REST-only regeneration must not probe a dashboard transport.',
        );
      },
    );
  }
  for (final verbose in [false, true]) {
    testWidgets(
      'cron setup preserves real follow-up edit/retry verbose=$verbose',
      (tester) async {
        final prior = verboseModeEnabled.value;
        verboseModeEnabled.value = verbose;
        addTearDown(() => verboseModeEnabled.value = prior);
        tester.view.physicalSize = const Size(1000, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final task = Map<String, dynamic>.from(
          cronTaskPromptFixtures()['legacy_skills']!['api'] as Map,
        );
        final f = _History()..rows.clear();
        const followup = 'Please explain this scheduled result.';
        f.rows.addAll([
          {...task, 'id': 1},
          {...task, 'id': 2, 'content': followup},
          {
            'id': 3,
            'role': 'assistant',
            'content': 'Answer',
            'finish_reason': 'stop',
          },
        ]);
        final rig = await _Rig.open(tester, f);
        expect(rig.chat.items.whereType<NgUserItem>().map((u) => u.text), [
          followup,
        ]);
        await _editAndRetry(tester, rig, followup);
        expect(
          f.submittedTexts.single,
          isNot(contains('[IMPORTANT: The user has invoked')),
        );
      },
    );
  }
  for (final entry in mergedInternalBackgroundMessageFixtures().entries) {
    for (final verbose in [false, true]) {
      testWidgets(
        'merged ${entry.key} retains human edit/retry verbose=$verbose',
        (tester) async {
          final prior = verboseModeEnabled.value;
          verboseModeEnabled.value = verbose;
          addTearDown(() => verboseModeEnabled.value = prior);
          tester.view.physicalSize = const Size(1000, 1800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final row = Map<String, dynamic>.from(entry.value['api'] as Map)
            ..['id'] = 2;
          final body = row['content'] as String;
          final f = _History()..rows.clear();
          f.rows.addAll([
            {'id': 1, 'role': 'user', 'content': 'Unrelated older question'},
            row,
            {
              'id': 3,
              'role': 'assistant',
              'content': 'Answer',
              'finish_reason': 'stop',
            },
          ]);
          final rig = await _Rig.open(tester, f);
          expect(rig.chat.items.whereType<NgSystemItem>(), isEmpty);
          expect(
            rig.chat.items.whereType<NgUserItem>().map((u) => u.text),
            contains(body),
          );
          await _editAndRetry(tester, rig, body);
          expect(f.submittedTexts.single, contains(entry.value['human']));
        },
      );
    }
  }
  final taskCases = {
    for (final entry in cronTaskPromptFixtures().entries)
      'cron_${entry.key}': Map<String, dynamic>.from(entry.value['api'] as Map),
    ...preservedTaskListFixtures(),
    for (final entry in lcmSummaryFixtures().entries)
      'lcm_${entry.key}': Map<String, dynamic>.from(entry.value['api'] as Map),
    for (final name in [
      'model_switch',
      'legacy_model_switch',
      'personality_set',
      'auto_continue',
      'internal_notification',
      'length_continuation_output_limit',
      'legacy_delegation_batch',
      'heartbeat',
    ])
      name: Map<String, dynamic>.from(internalFixtures[name]!['row'] as Map),
  };
  for (final entry in taskCases.entries) {
    for (final verbose in [false, true]) {
      for (final arrivesOnRefresh in [false, true]) {
        testWidgets(
          'internal task ${entry.key} quiet/verbose body and scope stability verbose=$verbose arrivesOnRefresh=$arrivesOnRefresh',
          (tester) async {
            final prior = verboseModeEnabled.value;
            verboseModeEnabled.value = verbose;
            addTearDown(() => verboseModeEnabled.value = prior);
            tester.view.physicalSize = const Size(1000, 1400);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final body = entry.value['content'] as String;
            final f = _History()..rows.clear();
            f.rows.addAll([
              {'id': 1, 'role': 'user', 'content': 'Real user prompt'},
              {
                'id': 2,
                'role': 'assistant',
                'content': 'Ordinary answer',
                'finish_reason': 'stop',
              },
              if (!arrivesOnRefresh) {...entry.value, 'id': 3},
            ]);
            final rig = await _Rig.open(tester, f);
            if (arrivesOnRefresh) {
              expect(rig.chat.items.whereType<NgSystemItem>(), isEmpty);
              f.rows.add({...entry.value, 'id': 3});
              await rig.refresh(tester);
            }
            final system = rig.chat.items.whereType<NgSystemItem>().single;
            expect(system.body, body);
            expect(rig.chat.items.whereType<NgUserItem>().map((u) => u.text), [
              'Real user prompt',
            ]);
            final report = rig.row(system);
            // Quiet hides model-facing task reports; verbose starts collapsed. These
            // are intentional parity assertions, not obsolete Classic widget types.
            expect(report, verbose ? findsOneWidget : findsNothing);
            if (verbose) {
              expect(rig.expanded(tester, report), isFalse);
            }
            expect(find.text(body, skipOffstage: false), findsNothing);
            await tester.enterText(_composer, 'Keep this draft');
            if (verbose) {
              await tester.tap(report);
              await tester.pumpAndSettle();
              expect(rig.expanded(tester, report), isTrue);
              expect(find.text(body), findsOneWidget);
            }
            final key = system.key;
            await rig.refresh(tester);
            expect(rig.chat.items.whereType<NgSystemItem>().single.key, key);
            if (verbose) {
              expect(rig.expanded(tester, report), isTrue);
            } else {
              expect(report, findsNothing);
            }
            expect(_draft(tester), 'Keep this draft');
            expect(rig.chat.items.whereType<NgSystemItem>().single.body, body);
            await tester.pumpWidget(const SizedBox());
            await rig.mount(tester);
            if (verbose) {
              expect(rig.expanded(tester, report), isFalse);
            }
            expect(find.text(body, skipOffstage: false), findsNothing);
            expect(f.submits, 0);
            expect(f.requests.every((r) => r.method == 'GET'), isTrue);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
  for (final width in [400.0, 1000.0]) {
    for (final verbose in [false, true]) {
      testWidgets(
        'fetched user reports lazy eviction keeps expansion and exact raw body width=$width verbose=$verbose',
        (tester) async {
          final prior = verboseModeEnabled.value;
          verboseModeEnabled.value = verbose;
          addTearDown(() => verboseModeEnabled.value = prior);
          tester.view.physicalSize = Size(width, 1400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final f = _History();
          final rig = await _Rig.open(tester, f);
          expect(f.reads, greaterThan(0));
          final systems = rig.chat.items.whereType<NgSystemItem>().toList();
          expect(systems, hasLength(2));
          expect(systems.first.body, _body);
          expect(systems.first.summary, 'Task summary');
          expect(systems.first.hasIssues, isTrue);
          expect(systems.last.summary, 'Process summary');
          expect(rig.chat.items.whereType<NgUserItem>().single.text, _quote);
          final report = rig.row(systems.first);
          final other = rig.row(systems.last);
          if (!verbose) {
            expect(report, findsNothing);
            return;
          }
          expect(rig.expanded(tester, report), isFalse);
          expect(rig.expanded(tester, other), isFalse);
          await tester.tap(report);
          await tester.pumpAndSettle();
          expect(find.text(_body), findsOneWidget);
          expect(rig.expanded(tester, other), isFalse);
          await tester.enterText(_composer, 'Unsent draft stays here');
          await rig.refresh(tester);
          expect(rig.expanded(tester, report), isTrue);
          f.rows.addAll([
            {'id': 5, 'role': 'user', 'content': 'Filler prompt'},
            {
              'id': 6,
              'role': 'assistant',
              'content': List.generate(
                200,
                (i) => 'Filler line $i',
              ).join('\n\n'),
              'finish_reason': 'stop',
            },
          ]);
          await rig.refresh(tester);
          final scroll = tester
              .widget<ListView>(find.byType(ListView).first)
              .controller!;
          scroll.jumpTo(0);
          await tester.pumpAndSettle();
          expect(report, findsNothing);
          scroll.jumpTo(scroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
          expect(rig.expanded(tester, report), isTrue);
          expect(rig.expanded(tester, other), isFalse);
          expect(_draft(tester), 'Unsent draft stays here');
          await tester.tap(report);
          await tester.pumpAndSettle();
          expect(find.text(_body), findsNothing);
          expect(f.submits, 0);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets(
    'same-State alias, route cover, scope replacement and new visit preserve correct report owner',
    (tester) async {
      final prior = verboseModeEnabled.value;
      // Classic's expansion/ownership fixture explicitly enabled verbose mode
      // (512ccbd3:test/chat_background_report_test.dart:525,585).
      verboseModeEnabled.value = true;
      addTearDown(() => verboseModeEnabled.value = prior);
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = _History();
      final rig = await _Rig.open(tester, f);
      final state = tester.state(find.byType(NgChatView));
      final report = rig.report(_body);
      await tester.tap(report);
      await tester.pumpAndSettle();
      expect(rig.expanded(tester, report), isTrue);
      // Converge onto a pre-existing canonical scope, not only a new alias.
      rig.gateway.draftPresentation.chatFor('canonical-reports');
      rig.gateway.draftPresentation.bind('stored-reports', 'canonical-reports');
      rig.chat.storedId = 'canonical-reports';
      await rig.refresh(tester);
      await rig.mount(tester);
      expect(tester.state(find.byType(NgChatView)), same(state));
      expect(rig.expanded(tester, report), isTrue);
      final nav = Navigator.of(tester.element(find.byType(NgChatView)));
      nav.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Cover'))),
      );
      await tester.pumpAndSettle();
      nav.pop();
      await tester.pumpAndSettle();
      expect(rig.expanded(tester, report), isTrue);
      final other = NgChatController(rig.gateway, sessionId: 'other-chat');
      addTearDown(other.dispose);
      await other.open();
      await tester.pumpWidget(
        ngD3App(
          preferences: await SharedPreferences.getInstance(),
          gateway: rig.gateway,
          child: NgChatView(
            chat: other,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(NgChatView)), same(state));
      expect(find.text(_body), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await rig.mount(tester);
      expect(tester.state(find.byType(NgChatView)), isNot(same(state)));
      expect(find.text(_body), findsNothing);
    },
  );
  testWidgets(
    'same-State account and controller replacement reset report expansion',
    (tester) async {
      final prior = verboseModeEnabled.value;
      // Classic's account/controller expansion fixture enabled verbose mode
      // (512ccbd3:test/chat_background_report_test.dart:585).
      verboseModeEnabled.value = true;
      addTearDown(() => verboseModeEnabled.value = prior);
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = _History();
      final rig = await _Rig.open(tester, f);
      final state = tester.state(find.byType(NgChatView));
      await tester.tap(rig.report(_body));
      await tester.pumpAndSettle();
      expect(find.text(_body), findsOneWidget);
      final account = f.connection.copyWith(
        apiKey: 'different-fixture-account',
      );
      final other = await _Rig.open(tester, f, connection: account);
      expect(tester.state(find.byType(NgChatView)), same(state));
      expect(other.chat.gateway.connection.apiKey, 'different-fixture-account');
      expect(find.text(_body), findsNothing);
      await tester.tap(other.report(_body));
      await tester.pumpAndSettle();
      final replacement = await _Rig.open(tester, f, connection: account);
      expect(
        replacement.chat,
        same(tester.widget<NgChatView>(find.byType(NgChatView)).chat),
      );
      expect(find.text(_body), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

class _History {
  int reads = 0;
  int submits = 0;
  final submittedTexts = <String>[];
  final requests = <http.Request>[];
  final connection = SavedConnection(
    id: 'background-report-fixture',
    label: 'Fixture',
    host: 'fixture.invalid',
    port: 8642,
    apiKey: 'fixture',
  );
  final rows = <Map<String, dynamic>>[
    {
      'id': 1,
      'role': 'user',
      'content': _body,
      'display_kind': 'async_delegation_complete',
      'display_metadata': {'display_text': 'Task summary', 'failed_count': 1},
    },
    {
      'id': 2,
      'role': 'user',
      'content': 'Second report\nFULL_PROCESS_TAIL',
      'display_kind': 'process_complete',
      'display_metadata': {'display_text': 'Process summary'},
    },
    {'id': 3, 'role': 'user', 'content': _quote},
    // This ordinary bubble is a completed answer, not an untyped trace row.
    {
      'id': 4,
      'role': 'assistant',
      'content': 'Ordinary answer',
      'completed': true,
    },
  ];
  Future<http.Response> respond(http.Request request) async {
    requests.add(request);
    if (request.method == 'POST' &&
        request.url.path == '/v1/chat/completions') {
      expect(request.headers['Authorization'], 'Bearer fixture');
      expect(request.headers['X-Hermes-Session-Id'], isNotEmpty);
      submits++;
      final payload = jsonDecode(request.body) as Map;
      submittedTexts.add(payload['messages'].last['content'] as String);
      return http.Response(
        'data: {"choices":[{"delta":{"content":"Done"}}]}\n\ndata: [DONE]\n\n',
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    if (!request.url.path.endsWith('/messages')) {
      return http.Response('{}', 404);
    }
    reads++;
    return http.Response(
      jsonEncode({'data': rows}),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}
