import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/scheduled_page.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_nav_fixture.dart';

Future<({NgMigrationD4NavFixture fixture, NgSessionsModel model})> _sidebar(
  WidgetTester tester,
  List<Map<String, Object?>> rows, {
  ValueChanged<String>? opened,
}) async {
  final fixture = await NgMigrationD4NavFixture.create(
    handler: (request) async {
      if (request.url.path.endsWith('/api/config')) {
        return ngNavJson({
          'sessions': {'show_subagents': false},
        });
      }
      if (request.url.path.endsWith('/api/sessions/search')) {
        final q = request.url.queryParameters['q']?.toLowerCase() ?? '';
        return ngNavJson({
          'results': rows
              .where((row) => '${row['title']}'.toLowerCase().contains(q))
              .toList(),
        });
      }
      if (request.url.path.endsWith('/api/sessions')) {
        return ngNavSessions(rows);
      }
      return ngNavJson({});
    },
  );
  final model = NgSessionsModel(fixture.scope(const SizedBox()));
  addTearDown(model.dispose);
  await model.refresh();
  await tester.pumpWidget(
    fixture.app(
      Scaffold(
        body: NgSessionsSidebar(
          model: model,
          currentSessionId: null,
          onOpen: (session) => opened?.call(session.id),
          onNewChat: () {},
          onDestination: (_) {},
          docked: true,
        ),
      ),
    ),
  );
  await pumpNgNav(tester);
  return (fixture: fixture, model: model);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('NextGen chat root has Scheduled, not a duplicate Home destination', () {
    expect(NgDestination.values, [
      NgDestination.scheduled,
      NgDestination.insights,
      NgDestination.capabilities,
      NgDestination.archived,
      NgDestination.more,
      NgDestination.settings,
    ]);
  });

  testWidgets('chat sidebar opens by default with only human conversations', (
    tester,
  ) async {
    await _sidebar(tester, [
      ngNavSession('human', title: 'Human conversation'),
      ngNavSession('cron', title: 'Scheduled run', source: 'cron'),
      ngNavSession('kanban', title: 'Kanban task', source: 'kanban'),
      ngNavSession('one', title: 'One-shot task', source: 'oneshot'),
    ]);

    expect(find.text('Human conversation'), findsOneWidget);
    expect(find.text('Scheduled run'), findsNothing);
    expect(find.text('Kanban task'), findsNothing);
    expect(find.text('One-shot task'), findsNothing);
    expect(find.text('Home'), findsNothing);
    expect(find.text('Scheduled'), findsOneWidget);
    expect(find.text('Insights'), findsOneWidget);
    expect(find.text('New chat'), findsOneWidget);
  });

  testWidgets('Needs you opens actionable human work without leaking crons', (
    tester,
  ) async {
    final opened = <String>[];
    final mounted = await _sidebar(tester, [
      ngNavSession('approval', title: 'Approval chat'),
      ngNavSession('running', title: 'Running chat', active: true),
      ngNavSession('cron-approval', title: 'Cron approval', source: 'cron'),
    ], opened: opened.add);
    for (final (id, session) in [
      ('request-human', 'approval'),
      ('request-cron', 'cron-approval'),
    ]) {
      mounted.fixture.gateway.debugRequest(
        GatewayServerRequest.forTesting(
          id: id,
          method: 'approval.request',
          params: {'session_id': session, 'question': 'Approve this request'},
          respond: (_) => true,
        ),
      );
    }
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Needs you · 1'));
    await tester.pump();

    expect(find.text('Approval chat'), findsOneWidget);
    expect(find.text('Cron approval'), findsNothing);
    await tester.tap(find.text('Approval chat'));
    expect(opened, ['approval']);
  });

  testWidgets('Crons filter includes ended runs and keeps independent search', (
    tester,
  ) async {
    final opened = <String>[];
    final mounted = await _sidebar(tester, [
      ngNavSession('human', title: 'Human conversation'),
      ngNavSession('daily', title: 'Daily report', source: 'cron'),
      ngNavSession('old', title: 'Old ended run', source: 'cron', endedAt: 2),
      ngNavSession('kanban', title: 'Kanban task', source: 'kanban'),
    ], opened: opened.add);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Crons'));
    await pumpNgNav(tester);
    expect(find.text('Daily report'), findsOneWidget);
    expect(find.text('Old ended run'), findsOneWidget);
    expect(find.text('Human conversation'), findsNothing);
    expect(find.text('Kanban task'), findsNothing);

    await mounted.model.searchAccess.setServer(true);
    await tester.enterText(
      find.byKey(const Key('ng-session-search')),
      'Old ended',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await pumpNgNav(tester);
    expect(find.text('Daily report'), findsNothing);
    expect(find.text('Old ended run'), findsOneWidget);
    await tester.tap(find.text('Old ended run'));
    expect(opened, ['old']);
  });

  testWidgets('attention disappears when the gateway settles the request', (
    tester,
  ) async {
    final mounted = await _sidebar(tester, [
      ngNavSession('approval', title: 'Approval chat'),
    ]);
    mounted.fixture.gateway.debugRequest(
      GatewayServerRequest.forTesting(
        id: 'approval-request',
        method: 'approval.request',
        params: {'session_id': 'approval'},
        respond: (_) => true,
      ),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('ng-session-approval-waiting')),
      findsOneWidget,
    );

    mounted.fixture.gateway.forgetRequest('approval-request');
    await tester.pump();
    expect(
      find.byKey(const ValueKey('ng-session-approval-waiting')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('ng-session-approval')), findsOneWidget);
  });

  testWidgets('Scheduled navigation is a pushed production page', (
    tester,
  ) async {
    final fixture = await NgMigrationD4NavFixture.create(
      handler: (request) async {
        if (request.url.path.endsWith('/api/config')) {
          return ngNavJson({
            'sessions': {'show_subagents': false},
          });
        }
        if (request.url.path.endsWith('/api/cron/jobs')) {
          return ngNavJson(const []);
        }
        if (request.url.path.endsWith('/api/sessions')) {
          return ngNavSessions(const []);
        }
        return ngNavJson({});
      },
    );
    await tester.pumpWidget(fixture.app(const NgMainPage(coldStart: false)));
    await pumpNgNav(tester);
    await tester.tap(find.text('Scheduled'));
    await pumpNgNav(tester);
    expect(find.byType(NgScheduledPage), findsOneWidget);
    expect(find.text('Nothing scheduled'), findsOneWidget);
  });
}
