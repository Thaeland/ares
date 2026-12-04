import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d3_root_fixture.dart';

Map<String, dynamic> _archive(int i) =>
    rootRow('archived-$i', 'Archived run $i', source: 'cron', archived: true);

Future<void> _cronArchive(WidgetTester tester) async {
  await rootDestination(tester, 'Scheduled');
  await rootTap(tester, find.text('Daily task'));
  // The actual job detail is the NextGen history path. Its missing archive
  // selector is a product gap, not permission to discard the paging checks.
  await rootTap(tester, find.widgetWithText(ChoiceChip, 'Archived'));
}

http.Response? _jobs(http.Request r) {
  if (r.url.path.endsWith('/cron/jobs')) {
    return rootJson([
      {
        'id': 'daily',
        'name': 'Daily task',
        'schedule': '0 9 * * *',
        'enabled': true,
      },
    ]);
  }
  if (r.url.path.endsWith('/cron/jobs/daily')) {
    return rootJson({'id': 'daily', 'name': 'Daily task', 'enabled': true});
  }
  if (r.url.path.endsWith('/runs')) return rootJson({'runs': []});
  return null;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  rootTestWidgets(
    'complete cron archive is independent of held active history and its failure',
    (tester) async {
      final held = Completer<http.Response>();
      addTearDown(() {
        if (!held.isCompleted) held.complete(rootPage([]));
      });
      final f = await RootFixture.create(
        tester,
        respond: (r) async {
          if (r.url.queryParameters['archived'] == 'only') {
            return rootPage(List.generate(7, _archive));
          }
          if (r.url.path.endsWith('/sessions')) return held.future;
          return _jobs(r);
        },
      );
      await f.mount(tester, size: const Size(1100, 1400));
      await _cronArchive(tester);
      expect(f.archiveReads, isNotEmpty);
      expect(find.text('Archived run 0'), findsOneWidget);
      expect(find.text('Archived run 6'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      held.complete(rootJson({}, 503));
      await rootFrames(tester);
      expect(find.text('Archived run 0'), findsOneWidget);
      expect(find.text('Archived run 6'), findsOneWidget);
      expect(find.text('Could not load conversations'), findsNothing);
    },
  );
  rootTestWidgets(
    'later cron archive failure retains rows and Retry performs fresh I/O',
    (tester) async {
      final held = Completer<http.Response>();
      var retry = false;
      addTearDown(() {
        if (!held.isCompleted) held.complete(rootPage([]));
      });
      final f = await RootFixture.create(
        tester,
        respond: (r) async {
          if (r.url.queryParameters['archived'] != 'only') return _jobs(r);
          if (retry) return rootPage(List.generate(3, _archive));
          if (r.url.queryParameters['offset'] == '0') {
            return rootPage([_archive(0), _archive(1)], total: 101);
          }
          return held.future;
        },
      );
      await f.mount(tester);
      await _cronArchive(tester);
      expect(find.text('Archived run 0'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        f.archiveReads.map((r) => r.url.queryParameters['offset']),
        containsAll(['0', '100']),
      );
      held.complete(rootJson({}, 503));
      await rootFrames(tester);
      expect(find.text('Archived run 0'), findsOneWidget);
      expect(find.text('Archived run 1'), findsOneWidget);
      final before = f.archiveReads.length;
      retry = true;
      await rootTap(tester, find.widgetWithText(TextButton, 'Retry'));
      expect(f.archiveReads.length, greaterThan(before));
      expect(find.text('Archived run 2'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    },
  );
  rootTestWidgets('cron archive rows never leak into human Archived route', (
    tester,
  ) async {
    final f = await RootFixture.create(tester);
    f.archived = [
      _archive(0),
      rootRow('human', 'Archived human', archived: true),
    ];
    await f.mount(tester);
    await rootDestination(tester, 'Archived');
    expect(f.archiveReads, hasLength(2));
    expect(f.archiveReads.first.url.queryParameters['archived'], 'only');
    expect(find.text('Archived human'), findsOneWidget);
    expect(
      find.text('Archived run 0'),
      findsNothing,
      reason:
          'NgArchivedPage currently renders every source without human/cron separation.',
    );
  });
  rootTestWidgets(
    'archive page retains partial rows while a later physical page fails',
    (tester) async {
      final held = Completer<http.Response>();
      addTearDown(() {
        if (!held.isCompleted) held.complete(rootPage([]));
      });
      final f = await RootFixture.create(
        tester,
        respond: (r) async {
          if (r.url.queryParameters['archived'] != 'only') return null;
          if (r.url.queryParameters['offset'] == '0') {
            return rootPage([
              rootRow('a', 'Retained archive', archived: true),
            ], total: 101);
          }
          return held.future;
        },
      );
      await f.mount(tester);
      await rootDestination(tester, 'Archived');
      expect(f.archiveReads, hasLength(2));
      expect(
        find.text('Retained archive'),
        findsOneWidget,
        reason:
            'NgArchivedPage waits for the aggregate list and does not publish onProgress.',
      );
      held.complete(rootJson({}, 503));
      await rootFrames(tester);
      expect(find.text('Retained archive'), findsOneWidget);
      await rootTap(tester, find.text('Retry'));
      expect(f.archiveReads.length, greaterThan(2));
    },
  );
}
