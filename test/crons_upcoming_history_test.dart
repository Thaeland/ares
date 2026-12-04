// Crons = scheduled definitions plus each definition's run history.
// These tests mount the production NextGen page and exercise Dashboard REST.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/connection.dart';
import 'package:hermes_android/core/models/session.dart';
import 'package:hermes_android/nextgen/ui/scheduled_page.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_nav_fixture.dart';

Map<String, Object?> _job({
  String id = 'weekly-report',
  String name = 'Weekly report',
  String? nextRun = '2026-12-09T09:00:00+11:00',
  String? lastRun,
  bool enabled = true,
  String state = 'scheduled',
  String schedule = 'every monday 9am',
  String? deliver,
  String? timezone,
}) => {
  'id': id,
  'name': name,
  'prompt': 'Summarise the week',
  'schedule': schedule,
  'schedule_display': schedule,
  'enabled': enabled,
  'state': state,
  'last_run_at': lastRun,
  'next_run_at': nextRun,
  'deliver': ?deliver,
  'timezone': ?timezone,
};

Future<NgMigrationD4NavFixture> _mount(
  WidgetTester tester, {
  required NgNavHttpHandler handler,
  ValueChanged<Session>? opened,
  SavedConnection? connection,
}) async {
  final fixture = await NgMigrationD4NavFixture.create(
    handler: handler,
    connection: connection,
  );
  await tester.pumpWidget(
    fixture.app(
      NgScheduledPage(onOpenSession: opened ?? (_) {}),
      size: const Size(500, 1000),
    ),
  );
  await pumpNgNav(tester);
  return fixture;
}

NgNavHttpHandler _dashboard({
  required List<Map<String, Object?>> jobs,
  List<Map<String, Object?>> runs = const [],
  int jobsStatus = 200,
  void Function(http.Request)? onRequest,
}) => (request) async {
  onRequest?.call(request);
  final path = request.url.path;
  if (path.endsWith('/api/cron/jobs')) {
    return jobsStatus == 200
        ? ngNavJson(jobs)
        : http.Response('cron failure', jobsStatus);
  }
  if (path.endsWith('/runs')) return ngNavJson({'runs': runs});
  if (path.contains('/api/cron/jobs/')) {
    final id = Uri.decodeComponent(path.split('/').last);
    final job = jobs.firstWhere(
      (row) => row['id'] == id,
      orElse: () => jobs.first,
    );
    return ngNavJson({'job': job});
  }
  return ngNavJson({});
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('future job appears before it has ever run', (tester) async {
    await _mount(tester, handler: _dashboard(jobs: [_job()]));
    expect(find.text('Weekly report'), findsOneWidget);
    expect(find.text('every monday 9am'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.textContaining('Last:'), findsNothing);
  });

  testWidgets('next-run time states the timestamp timezone', (tester) async {
    await _mount(
      tester,
      handler: _dashboard(
        jobs: [
          _job(),
          _job(
            id: 'zoneless',
            name: 'Zoneless job',
            nextRun: '2026-12-10T06:30:00',
          ),
        ],
      ),
    );
    expect(find.text('Next: 2026-12-09 09:00 (UTC+11:00)'), findsOneWidget);
    expect(
      find.text('Next: 2026-12-10 06:30 (timezone unknown)'),
      findsOneWidget,
    );
  });

  testWidgets('UTC is not relabelled as the named schedule timezone', (
    tester,
  ) async {
    await _mount(
      tester,
      handler: _dashboard(
        jobs: [
          _job(nextRun: '2026-12-09T09:00:00Z', timezone: 'Australia/Sydney'),
        ],
      ),
    );
    expect(
      find.text(
        'Next: 2026-12-09 09:00 (UTC) · '
        'Schedule timezone: Australia/Sydney',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Next: 2026-12-09 09:00 (Australia/Sydney)'),
      findsNothing,
    );
  });

  testWidgets('finished one-off does not hide a future job', (tester) async {
    await _mount(
      tester,
      handler: _dashboard(
        jobs: [
          _job(
            id: 'yesterday',
            name: 'Yesterday reminder',
            nextRun: null,
            lastRun: '2026-12-03T18:00:00+11:00',
            enabled: false,
            state: 'completed',
            schedule: 'once at 2026-12-03 18:00',
          ),
          _job(id: 'next', name: 'Next Monday report'),
        ],
      ),
    );
    expect(find.text('Yesterday reminder'), findsOneWidget);
    expect(find.text('Next Monday report'), findsOneWidget);
    expect(find.text('Paused'), findsOneWidget);
  });

  testWidgets('late old connection response cannot replace selected rows', (
    tester,
  ) async {
    final old = Completer<http.Response>();
    addTearDown(() {
      if (!old.isCompleted) old.complete(http.Response('old cleanup', 503));
    });
    final first = await NgMigrationD4NavFixture.create(
      connection: ngNavConnection(id: 'first', host: 'first.invalid'),
      handler: (_) => old.future,
    );
    await tester.pumpWidget(first.app(NgScheduledPage(onOpenSession: (_) {})));
    await tester.pump();

    final second = await NgMigrationD4NavFixture.create(
      connection: ngNavConnection(id: 'second', host: 'second.invalid'),
      handler: _dashboard(jobs: [_job(name: 'Second server job')]),
    );
    await tester.pumpWidget(second.app(NgScheduledPage(onOpenSession: (_) {})));
    await pumpNgNav(tester);
    expect(find.text('Second server job'), findsOneWidget);
    old.complete(ngNavJson([_job(name: 'First server job')]));
    await pumpNgNav(tester);
    expect(find.text('First server job'), findsNothing);
    expect(find.text('Second server job'), findsOneWidget);
  });

  testWidgets(
    'selected connection clears old schedule before replacement answers',
    (tester) async {
      final first = await NgMigrationD4NavFixture.create(
        connection: ngNavConnection(id: 'first', host: 'first.invalid'),
        handler: _dashboard(jobs: [_job(name: 'Previous schedule')]),
      );
      await tester.pumpWidget(
        first.app(NgScheduledPage(onOpenSession: (_) {})),
      );
      await pumpNgNav(tester);
      expect(find.text('Previous schedule'), findsOneWidget);

      final replacement = Completer<http.Response>();
      addTearDown(() {
        if (!replacement.isCompleted) {
          replacement.complete(http.Response('replacement cleanup', 503));
        }
      });
      final second = await NgMigrationD4NavFixture.create(
        connection: ngNavConnection(id: 'second', host: 'second.invalid'),
        handler: (_) => replacement.future,
      );
      await tester.pumpWidget(
        second.app(NgScheduledPage(onOpenSession: (_) {})),
      );
      await tester.pump();
      expect(find.text('Previous schedule'), findsNothing);

      replacement.complete(http.Response('offline', 503));
      await pumpNgNav(tester);
      expect(find.text('Previous schedule'), findsNothing);
      expect(find.text("Couldn't load scheduled jobs"), findsOneWidget);
    },
  );

  testWidgets('API-only failure explains that Scheduled needs Dashboard', (
    tester,
  ) async {
    await _mount(
      tester,
      connection: ngNavConnection(id: 'api-only', dashboardProxied: false),
      handler: _dashboard(jobs: const [], jobsStatus: 404),
    );
    expect(find.text("Couldn't load scheduled jobs"), findsOneWidget);
    expect(
      find.textContaining('Scheduled jobs need a Dashboard connection'),
      findsOneWidget,
    );
    expect(find.text('Nothing scheduled'), findsNothing);
  });

  testWidgets('missing Dashboard cron route is a capability gap', (
    tester,
  ) async {
    await _mount(tester, handler: _dashboard(jobs: const [], jobsStatus: 404));
    expect(find.text("Couldn't load scheduled jobs"), findsOneWidget);
    expect(
      find.textContaining('Scheduled jobs need a Dashboard connection'),
      findsOneWidget,
    );
    expect(find.text('Nothing scheduled'), findsNothing);
  });

  testWidgets('empty schedule is empty, not unsupported', (tester) async {
    await _mount(tester, handler: _dashboard(jobs: const []));
    expect(find.text('Nothing scheduled'), findsOneWidget);
    expect(find.text("Couldn't load scheduled jobs"), findsNothing);
  });

  testWidgets('server fault offers an operational retry', (tester) async {
    var status = 500;
    var reads = 0;
    await _mount(
      tester,
      handler: (request) async {
        if (!request.url.path.endsWith('/api/cron/jobs')) {
          return ngNavJson({});
        }
        reads++;
        return status == 200
            ? ngNavJson([_job()])
            : http.Response('boom', status);
      },
    );
    expect(find.text("Couldn't load scheduled jobs"), findsOneWidget);
    expect(reads, 1);
    status = 200;
    // NextGen's actual retry affordance is pull-to-refresh, not Classic's
    // FilledButton. Exercise the gesture and require a second physical read.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 500));
    await pumpNgNav(tester);
    expect(reads, 2, reason: 'the error surface must permit an explicit retry');
    expect(find.text('Weekly report'), findsOneWidget);
  });

  testWidgets('failed refresh keeps last schedule behind a notice', (
    tester,
  ) async {
    var status = 200;
    await _mount(
      tester,
      handler: (request) async {
        if (!request.url.path.endsWith('/api/cron/jobs')) {
          return ngNavJson({});
        }
        return status == 200
            ? ngNavJson([_job()])
            : http.Response('gone', status);
      },
    );
    expect(find.text('Weekly report'), findsOneWidget);
    status = 503;
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 500));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Could not refresh'), findsOneWidget);
    expect(find.text('Weekly report'), findsOneWidget);
  });

  testWidgets('job detail shows delivery target and exact run history', (
    tester,
  ) async {
    final opened = <Session>[];
    await _mount(
      tester,
      opened: opened.add,
      handler: _dashboard(
        jobs: [_job(deliver: 'telegram:4242')],
        runs: [
          ngNavSession('cron-weekly-1', title: 'Weekly run', source: 'cron'),
        ],
      ),
    );
    await tester.tap(find.text('Weekly report'));
    await pumpNgNav(tester);
    expect(find.text('Delivers to telegram:4242'), findsOneWidget);
    expect(find.text('Weekly run'), findsOneWidget);
    await tester.tap(find.text('Weekly run'));
    expect(opened.single.id, 'cron-weekly-1');
  });

  testWidgets('resume re-reads the visible schedule', (tester) async {
    var reads = 0;
    await _mount(
      tester,
      handler: _dashboard(
        jobs: [_job()],
        onRequest: (request) {
          if (request.url.path.endsWith('/api/cron/jobs')) reads++;
        },
      ),
    );
    expect(reads, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpNgNav(tester);
    expect(reads, 2);
  });

  testWidgets('held read queues a fresh resume read', (tester) async {
    final held = Completer<http.Response>();
    var reads = 0;
    await _mount(
      tester,
      handler: (request) async {
        if (!request.url.path.endsWith('/api/cron/jobs')) {
          return ngNavJson({});
        }
        reads++;
        if (reads == 1) return held.future;
        return ngNavJson([_job(name: 'Fresh schedule')]);
      },
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    held.complete(ngNavJson(const []));
    await pumpNgNav(tester);
    expect(reads, 2);
    expect(find.text('Fresh schedule'), findsOneWidget);
  });

  testWidgets('Scheduled list and run history both remain reachable', (
    tester,
  ) async {
    await _mount(
      tester,
      handler: _dashboard(
        jobs: [_job()],
        runs: [
          ngNavSession('cron-old', title: 'Old scheduled run', source: 'cron'),
        ],
      ),
    );
    expect(find.text('Weekly report'), findsOneWidget);
    await tester.tap(find.text('Weekly report'));
    await pumpNgNav(tester);
    expect(find.text('Old scheduled run'), findsOneWidget);
    await tester.pageBack();
    await pumpNgNav(tester);
    expect(find.text('Weekly report'), findsOneWidget);
  });
}
