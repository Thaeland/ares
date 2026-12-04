import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/remote_files_client.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_c_chat.dart';

class _Fixture {
  _Fixture()
    : gateway = NgMigrationCTranscriptGateway(
        RemoteFilesClient(dashboard: DashboardClient(host: 'fixture.invalid')),
      ) {
    view = NgMigrationCChat.withGateway(
      gateway,
      sessionId: 'batch-clarify-session',
    );
    view.chat.runtimeId = 'batch-runtime';
  }
  final NgMigrationCTranscriptGateway gateway;
  late final NgMigrationCChat view;
  final answers = <(String, Map<String, dynamic>)>[];

  void request(
    String id,
    String method,
    Map<String, dynamic> params, {
    void Function()? duringResponse,
  }) {
    gateway.debugRequest(
      GatewayServerRequest.forTesting(
        id: id,
        method: method,
        params: {'session_id': 'batch-runtime', ...params},
        respond: (answer) {
          answers.add((id, Map.of(answer)));
          duringResponse?.call();
          return true;
        },
      ),
    );
  }

  void batch({void Function()? duringResponse}) => request('r1', 'clarify', {
    'questions': [
      {
        'qid': 'q1',
        'question': 'First question?',
        'choices': ['One A', 'One B'],
      },
      {
        'qid': 'q2',
        'question': 'Second question?',
        'choices': ['Two A', 'Two B'],
      },
    ],
  }, duringResponse: duringResponse);

  void approval() => request('approval-1', 'approval', {
    'command': 'echo safe',
    'description': 'Approve command?',
    'choices': ['once', 'deny'],
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      view.dispose();
      await tester.pump();
    });
    await view.pump(tester);
    await tester.pumpAndSettle();
  }
}

Future<void> _chooseBatch(WidgetTester tester) async {
  await tester.tap(find.text('One B'));
  await tester.pump();
  await tester.tap(find.text('Two A'));
  await tester.pump();
}

void _expectAnswers(
  _Fixture fixture,
  List<(String, Map<String, dynamic>)> expected,
) {
  expect(
    fixture.answers.map((entry) => entry.$1),
    expected.map((entry) => entry.$1),
  );
  expect(
    fixture.answers.map((entry) => entry.$2),
    expected.map((entry) => entry.$2),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  testWidgets('cancelled clarify below approval leaves approval open', (
    tester,
  ) async {
    final f = _Fixture();
    await f.pump(tester);
    f.batch();
    await tester.pumpAndSettle();
    expect(find.text('First question?'), findsOneWidget);
    f.approval();
    await tester.pumpAndSettle();
    expect(find.text('Approve command?'), findsOneWidget);
    f.gateway.resolveRequest('r1');
    await tester.pumpAndSettle();
    expect(find.text('First question?'), findsNothing);
    expect(find.text('Second question?'), findsNothing);
    expect(find.text('Approve command?'), findsOneWidget);
    expect(f.answers, isEmpty);
    await tester.tap(find.text('Allow once'));
    await tester.pumpAndSettle();
    _expectAnswers(f, [
      ('approval-1', {'choice': 'once'}),
    ]);
    expect(f.gateway.openRequests, isEmpty);
    expect(find.byType(NgChatView), findsOneWidget);
  });

  testWidgets('a newer approval does not strand unanswered batch questions', (
    tester,
  ) async {
    final f = _Fixture();
    await f.pump(tester);
    f.batch();
    await tester.pumpAndSettle();
    await tester.tap(find.text('One B'));
    await tester.pump();
    f.approval();
    await tester.pumpAndSettle();
    expect(find.text('Approve command?'), findsOneWidget);
    await tester.tap(find.text('Allow once'));
    await tester.pumpAndSettle();
    _expectAnswers(f, [
      ('approval-1', {'choice': 'once'}),
    ]);
    expect(f.gateway.openRequests.keys, ['r1']);
    // NextGen submits the whole batch together, not one Classic modal/qid.
    // Its outstanding batch must return after the unrelated approval settles.
    expect(find.text('First question?'), findsOneWidget);
    expect(find.text('Second question?'), findsOneWidget);
    expect(
      tester
          .widget<FilterChip>(find.widgetWithText(FilterChip, 'One B'))
          .selected,
      isTrue,
    );
    await tester.tap(find.text('Two A'));
    await tester.pump();
    await tester.tap(find.text('Answer'));
    await tester.pumpAndSettle();
    _expectAnswers(f, [
      ('approval-1', {'choice': 'once'}),
      (
        'r1',
        {
          'answers': {'q1': 'One B', 'q2': 'Two A'},
        },
      ),
    ]);
    expect(find.byType(NgChatView), findsOneWidget);
  });

  testWidgets('answers every question of a batch clarify request exactly once', (
    tester,
  ) async {
    final f = _Fixture();
    await f.pump(tester);
    f.batch();
    await tester.pumpAndSettle();
    expect(find.text('First question?'), findsOneWidget);
    expect(find.text('Second question?'), findsOneWidget);
    await _chooseBatch(tester);
    final answer = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Answer'),
    );
    await tester.tap(find.text('Answer'));
    answer
        .onPressed!(); // A stale callback in the same frame cannot send twice.
    await tester.pumpAndSettle();
    _expectAnswers(f, [
      (
        'r1',
        {
          'answers': {'q1': 'One B', 'q2': 'Two A'},
        },
      ),
    ]);
    expect(find.text('First question?'), findsNothing);
    expect(find.text('Second question?'), findsNothing);
    expect(f.gateway.openRequests, isEmpty);
    expect(find.byType(NgChatView), findsOneWidget);
  });

  testWidgets(
    'a cancellation mid-answer closes the card only once and later requests work',
    (tester) async {
      final f = _Fixture();
      await f.pump(tester);
      f.batch(duringResponse: () => f.gateway.resolveRequest('r1'));
      await tester.pumpAndSettle();
      await _chooseBatch(tester);
      await tester.tap(find.text('Answer'));
      await tester.pumpAndSettle();
      expect(find.text('First question?'), findsNothing);
      expect(find.text('Second question?'), findsNothing);
      _expectAnswers(f, [
        (
          'r1',
          {
            'answers': {'q1': 'One B', 'q2': 'Two A'},
          },
        ),
      ]);
      f.request('r2', 'clarify', {
        'questions': [
          {
            'qid': 'q3',
            'question': 'Third question?',
            'choices': ['Later A', 'Later B'],
          },
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('Third question?'), findsOneWidget);
      await tester.tap(find.text('Later A'));
      await tester.pump();
      await tester.tap(find.text('Answer'));
      await tester.pumpAndSettle();
      _expectAnswers(f, [
        (
          'r1',
          {
            'answers': {'q1': 'One B', 'q2': 'Two A'},
          },
        ),
        (
          'r2',
          {
            'answers': {'q3': 'Later A'},
          },
        ),
      ]);
      expect(f.answers, hasLength(2));
      expect(find.text('Third question?'), findsNothing);
      expect(find.byType(NgChatView), findsOneWidget);
    },
  );

  testWidgets('a stale approval callback cannot answer a newer approval', (
    tester,
  ) async {
    final f = _Fixture();
    await f.pump(tester);
    f.approval();
    await tester.pumpAndSettle();
    final stale = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Allow once'))
        .onPressed!;
    f.request('approval-2', 'approval', {
      'description': 'New approval',
      'choices': ['once', 'deny'],
    });
    await tester.idle();
    stale();
    await tester.pumpAndSettle();
    expect(f.answers, isEmpty);
    expect(f.view.chat.request?.request.id, 'approval-2');
    // A rejected stale callback can display transient feedback above the row.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow once'));
    await tester.pumpAndSettle();
    _expectAnswers(f, [
      ('approval-2', {'choice': 'once'}),
    ]);
    expect(f.view.chat.request?.request.id, 'approval-1');
  });

  testWidgets(
    'a replaced raw clarify with the same ID rejects the old callback',
    (tester) async {
      final f = _Fixture();
      await f.pump(tester);
      f.batch();
      await tester.pumpAndSettle();
      await _chooseBatch(tester);
      final stale = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Answer'))
          .onPressed!;
      f.batch(); // same spelling, different immutable raw request
      await tester.idle();
      stale();
      await tester.pumpAndSettle();
      expect(f.answers, isEmpty);
      expect(f.view.chat.request?.request.id, 'r1');
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'One B'))
            .selected,
        isFalse,
      );
      await _chooseBatch(tester);
      await tester.tap(find.text('Answer'));
      await tester.pumpAndSettle();
      _expectAnswers(f, [
        (
          'r1',
          {
            'answers': {'q1': 'One B', 'q2': 'Two A'},
          },
        ),
      ]);
    },
  );

  testWidgets('a stale clarify callback cannot answer a newer approval', (
    tester,
  ) async {
    final f = _Fixture();
    await f.pump(tester);
    f.batch();
    await tester.pumpAndSettle();
    await _chooseBatch(tester);
    final oldAnswer = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Answer'))
        .onPressed!;
    f.approval();
    // Deliver the request stream without a rendering frame: the old panel's
    // button is still mounted while the controller already owns the new card.
    await tester.idle();
    expect(f.view.chat.request?.request.id, 'approval-1');
    oldAnswer();
    await tester.pumpAndSettle();
    expect(
      f.answers,
      isEmpty,
      reason:
          'A callback owns its original request, not whichever request replaced it.',
    );
    expect(f.view.chat.request?.request.id, 'approval-1');
    expect(find.text('Approve command?'), findsOneWidget);
    expect(find.byType(NgChatView), findsOneWidget);
  });
}
