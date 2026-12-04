import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/session_search_preferences.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_workspace_browser.dart';

Map<String, dynamic> _row(int i, {bool archived = false}) => workspaceRow(
  '${archived ? 'archived' : 'live'}-$i',
  '${archived ? 'Archived' : 'Live'} chat $i',
  archived: archived,
);

Future<Map<String, dynamic>> _projects(
  String method,
  Map<String, dynamic> params,
) async {
  expectSync(method, 'projects.tree');
  return {
    'projects': [
      {
        'id': 'filed',
        'label': 'Filed project',
        'sessionIds': [for (var i = 0; i < 5; i++) 'live-$i'],
      },
    ],
  };
}

Future<void> _searchMode(WidgetTester tester, bool server) async {
  await tester.tap(find.byType(PopupMenuButton<SessionSearchMode>));
  await workspaceFrames(tester);
  await tester.tap(
    find.widgetWithText(
      CheckedPopupMenuItem<SessionSearchMode>,
      server ? 'Full-text (gateway)' : 'On-device',
    ),
  );
  await workspaceFrames(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final savedLocal in [false, true]) {
    testWidgets(
      'NextGen sends no local queries and revokes held search (saved=$savedLocal)',
      (tester) async {
        final conn = workspaceConnection(id: 'privacy', profile: 'work');
        final prefs = await SessionSearchPreferences.open();
        final identity = sessionSearchIdentity(conn);
        if (savedLocal) {
          await prefs.saveMode(
            connectionIdentity: identity,
            mode: SessionSearchMode.local,
          );
        }
        expect(
          prefs.readMode(connectionIdentity: identity),
          SessionSearchMode.local,
        );
        final held = workspaceHeld();
        final queries = <String>[];
        final fixture = await WorkspaceFixture.create(
          tester,
          connection: conn,
          handle: (r) async {
            expectSync(r.headers['x-hermes-session-token'], 'workspace-token');
            expectSync(r.url.queryParameters['profile'], 'work');
            if (r.url.path.endsWith('/config')) return workspaceJson({});
            if (r.url.path.endsWith('/sessions/search')) {
              queries.add(r.url.queryParameters['q']!);
              return held.future;
            }
            return workspacePage([_row(1)]);
          },
        );
        await fixture.sidebar(tester);
        expect(
          fixture.model.error,
          isNull,
          reason: workspaceModelDiagnostics(fixture.model),
        );
        expect(
          fixture.model.sessions.map((s) => s.title),
          contains('Live chat 1'),
          reason: workspaceModelDiagnostics(fixture.model),
        );
        await tester.enterText(workspaceSearch(), 'private test query');
        await workspaceFrames(tester);
        expect(queries, isEmpty);
        await tester.enterText(workspaceSearch(), 'Live chat');
        await workspaceFrames(tester);
        expect(find.text('Live chat 1'), findsOneWidget);
        expect(queries, isEmpty);
        await _searchMode(tester, true);
        expect(queries, ['Live chat']);
        await _searchMode(tester, false);
        held.complete(
          workspaceJson({
            'results': [
              {'id': 'remote', 'snippet': 'secret excerpt'},
            ],
          }),
        );
        await workspaceFrames(tester);
        expect(find.text('secret excerpt'), findsNothing);
        expect(find.text('Live chat 1'), findsOneWidget);
        await tester.enterText(workspaceSearch(), 'private again');
        await workspaceFrames(tester);
        expect(queries, ['Live chat']);
        expect(
          fixture.model.excerpts.values,
          isNot(contains('secret excerpt')),
        );
        expect(
          prefs.readMode(connectionIdentity: identity),
          SessionSearchMode.local,
        );
      },
    );
  }

  for (final archived in [false, true]) {
    testWidgets(
      'NextGen ${archived ? 'Archived' : 'Unassigned'} retains first-page content during a long independent load',
      (tester) async {
        final older = workspaceHeld();
        final unrelated = workspaceHeld();
        final requests = <Uri>[];
        final fixture = await WorkspaceFixture.create(
          tester,
          rpc: _projects,
          handle: (r) async {
            if (r.url.path.endsWith('/config')) return workspaceJson({});
            final isArchive = r.url.queryParameters['archived'] == 'only';
            if (archived && !isArchive) return unrelated.future;
            requests.add(r.url);
            final offset = int.parse(r.url.queryParameters['offset'] ?? '0');
            if (offset == 0) {
              return workspacePage([
                for (var i = 0; i < 10; i++) _row(i, archived: archived),
              ], total: 17);
            }
            if (offset > (archived ? 100 : 10)) return workspacePage([]);
            return older.future;
          },
        );
        if (archived) unawaited(fixture.model.refresh());
        await fixture.mount(
          tester,
          archived
              ? NgArchivedPage(onOpenSession: fixture.opened.add)
              : NgUnassignedPage(onOpenSession: fixture.opened.add),
        );
        expect(
          find.text(archived ? 'Archived chat 0' : 'Live chat 5'),
          findsOneWidget,
        );
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        if (!archived) expect(find.text('Live chat 0'), findsNothing);
        await tester.pump(const Duration(seconds: 9));
        expect(
          find.text(archived ? 'Archived chat 0' : 'Live chat 5'),
          findsOneWidget,
        );
        // An empty terminal page proves completion independently of the other scope.
        older.complete(
          workspacePage([
            for (var i = 10; i < 17; i++) _row(i, archived: archived),
          ]),
        );
        await workspaceFrames(tester);
        expect(
          find.text(archived ? 'Archived chat 16' : 'Live chat 16'),
          findsOneWidget,
        );
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(requests.length, greaterThan(1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('NextGen active failure does not hide a successful archive', (
    tester,
  ) async {
    final fixture = await WorkspaceFixture.create(
      tester,
      handle: (r) async {
        if (r.url.path.endsWith('/config')) return workspaceJson({});
        if (r.url.queryParameters['archived'] != 'only') {
          return workspaceJson({'error': 'API offline'}, 503);
        }
        return workspacePage(
          r.url.queryParameters['offset'] == '0'
              ? [for (var i = 0; i < 21; i++) _row(i, archived: true)]
              : [],
        );
      },
    );
    await fixture.sidebar(tester);
    expect(fixture.model.error, contains('API offline'));
    await fixture.mount(
      tester,
      NgArchivedPage(onOpenSession: fixture.opened.add),
    );
    expect(find.textContaining('API offline'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Archived chat 20'),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Archived chat 20'), findsOneWidget);
    await tester.tap(find.text('Archived chat 20'));
    expect(fixture.opened.single.id, 'archived-20');
    expect(fixture.opened.single.archived, isTrue);
  });

  testWidgets(
    'NextGen late Unassigned retains successful pages before older-page failure',
    (tester) async {
      final later = workspaceHeld();
      final fixture = await WorkspaceFixture.create(
        tester,
        rpc: _projects,
        handle: (r) async {
          if (r.url.path.endsWith('/config')) return workspaceJson({});
          if (r.url.queryParameters['offset'] == '0') {
            return workspacePage([
              for (var i = 0; i < 100; i++) _row(i),
            ], total: 101);
          }
          return later.future;
        },
      );
      await fixture.sidebar(tester);
      await fixture.mount(
        tester,
        NgUnassignedPage(onOpenSession: fixture.opened.add),
      );
      expect(find.text('Live chat 5'), findsOneWidget);
      expect(find.text('Live chat 0'), findsNothing);
      later.complete(workspaceJson({'error': 'older page failed'}, 503));
      await workspaceFrames(tester);
      expect(find.text('Live chat 5'), findsOneWidget);
      expect(find.byKey(const Key('ng-unassigned-error')), findsOneWidget);
      expect(find.text('No unassigned chats'), findsNothing);
    },
  );

  testWidgets(
    'NextGen post-rename refresh starts a new physical authority epoch',
    (tester) async {
      final stale = workspaceHeld();
      final fresh = workspaceHeld();
      var title = 'Original title';
      var reads = 0;
      var held = false;
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: (r) async {
          if (r.url.path.endsWith('/config')) return workspaceJson({});
          if (r.url.path.endsWith('/mutation-snapshot')) {
            return workspaceJson({'detail': 'Not Found'}, 404);
          }
          if (r.method == 'PATCH') {
            title = (jsonDecode(r.body) as Map)['title'] as String;
            return workspaceJson({
              'session': {..._row(0), 'title': title},
            });
          }
          if (r.url.path.endsWith('/sessions/live-0')) {
            return workspaceJson({
              'session': {..._row(0), 'title': title},
            });
          }
          reads++;
          if (held) return reads == 2 ? stale.future : fresh.future;
          return workspacePage([
            {..._row(0), 'title': title},
          ]);
        },
      );
      await fixture.sidebar(tester);
      held = true;
      final oldRead = fixture.model.refresh();
      await workspaceFrames(tester);
      await workspaceMenu(tester, 'Original title', 'Rename');
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Confirmed new title',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await workspaceFrames(tester);
      final readsBefore = reads;
      var completed = false;
      final refresh = fixture.model.refresh().then((_) => completed = true);
      await workspaceFrames(tester);
      expect(
        reads,
        greaterThan(readsBefore),
        reason: 'post-save refresh cannot borrow the old physical read',
      );
      expect(completed, isFalse);
      stale.complete(
        workspacePage([
          {..._row(0), 'title': 'Original title'},
        ]),
      );
      await workspaceFrames(tester);
      expect(completed, isFalse);
      fresh.complete(
        workspacePage([
          {..._row(0), 'title': title},
        ]),
      );
      await workspaceFrames(tester);
      await Future.wait([oldRead, refresh]);
      expect(find.text('Confirmed new title'), findsOneWidget);
      expect(find.text('Original title'), findsNothing);
    },
  );

  testWidgets(
    'NextGen archive failure is retryable and never a false empty verdict',
    (tester) async {
      var failed = true;
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: (r) async {
          if (failed) return workspaceJson({'error': 'unavailable'}, 503);
          return workspacePage(
            r.url.queryParameters['offset'] == '0'
                ? [_row(0, archived: true)]
                : [],
          );
        },
      );
      await fixture.mount(
        tester,
        NgArchivedPage(onOpenSession: fixture.opened.add),
      );
      expect(find.text('Nothing archived'), findsNothing);
      expect(find.textContaining('unavailable'), findsOneWidget);
      failed = false;
      await tester.tap(find.text('Retry'));
      await workspaceFrames(tester);
      expect(find.text('Archived chat 0'), findsOneWidget);
      expect(find.textContaining('unavailable'), findsNothing);
    },
  );

  testWidgets(
    'NextGen archive uses explicit gateway origin prefix profile and credential',
    (tester) async {
      final requested = <Uri>[];
      final fixture = await WorkspaceFixture.create(
        tester,
        connection: workspaceConnection(id: 'explicit-origin', profile: 'work'),
        handle: (r) async {
          requested.add(r.url);
          expectSync(r.headers['x-hermes-session-token'], 'workspace-token');
          expectSync(r.headers['authorization'], isNull);
          return workspacePage(
            r.url.queryParameters['offset'] == '0'
                ? [_row(0, archived: true)]
                : [],
          );
        },
      );
      await fixture.mount(
        tester,
        NgArchivedPage(onOpenSession: fixture.opened.add),
      );
      expect(requested.map((u) => u.queryParameters['offset']), ['0', '100']);
      for (final uri in requested) {
        expect(uri.host, 'desktop.invalid');
        expect(uri.port, 9443);
        expect(uri.scheme, 'https');
        expect(uri.path, '/hermes/api/sessions');
        expect(uri.queryParameters['profile'], 'work');
        expect(uri.queryParameters['archived'], 'only');
      }
      expect(find.text('Archived chat 0'), findsOneWidget);
      await tester.tap(find.text('Archived chat 0'));
      expect(fixture.opened.single.id, 'archived-0');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NextGen Unassigned shares the loaded browse walk and manual refresh reads anew',
    (tester) async {
      var reads = 0;
      var refreshed = false;
      final fixture = await WorkspaceFixture.create(
        tester,
        rpc: _projects,
        handle: (r) async {
          if (r.url.path.endsWith('/config')) return workspaceJson({});
          reads++;
          return workspacePage(
            refreshed ? [_row(99)] : [for (var i = 0; i < 12; i++) _row(i)],
          );
        },
      );
      await fixture.sidebar(tester);
      expect(reads, 1);
      await fixture.mount(
        tester,
        NgUnassignedPage(onOpenSession: fixture.opened.add),
      );
      expect(find.text('Live chat 5'), findsOneWidget);
      expect(find.text('Live chat 0'), findsNothing);
      expect(
        reads,
        1,
        reason: 'same owner should reuse its completed browser walk',
      );
      await tester.enterText(
        find.byKey(const Key('ng-unassigned-search')),
        'Live chat 11',
      );
      await workspaceFrames(tester);
      expect(find.text('Live chat 11'), findsOneWidget);
      refreshed = true;
      await tester.enterText(find.byKey(const Key('ng-unassigned-search')), '');
      await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
      await workspaceFrames(tester);
      expect(reads, 2);
      expect(find.text('Live chat 99'), findsOneWidget);
    },
  );
}
