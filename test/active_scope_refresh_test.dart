import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_workspace_browser.dart';

Future<void> _rootBrowser(WidgetTester tester, String target) async {
  tester
      .state<ScaffoldState>(
        find.byWidgetPredicate(
          (w) => w is Scaffold && w.drawer is NgSessionsSidebar,
        ),
      )
      .openDrawer();
  await workspaceFrames(tester);
  if (target == 'Crons') {
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Crons'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Crons'));
    await workspaceFrames(tester);
  } else if (target == 'Search') {
    final model = tester
        .widget<NgSessionsSidebar>(find.byType(NgSessionsSidebar))
        .model;
    // This is a server-refresh contract, not a local-only search exercise.
    // Grant only this real browser/account's persisted server-search access.
    await model.searchAccess.setServer(true);
    await workspaceFrames(tester);
    expect(model.searchAccess.value, isTrue);
    await tester.enterText(workspaceSearch(), 'Original');
    await workspaceFrames(tester);
  } else if (target == 'Unassigned') {
    await tester.tap(find.text('More').first);
    await workspaceFrames(tester);
    await tester.tap(find.byKey(const Key('ng-more-unassigned')));
    await workspaceFrames(tester);
  }
}

Future<void> _manualRefresh(WidgetTester tester, String target) async {
  if (target == 'Unassigned') {
    await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
  } else {
    // Invoke the real refresh operation and await its completion. A short
    // overscroll on this tall fixture can finish without arming the indicator.
    final sidebar = find.byType(NgSessionsSidebar);
    await tester
        .widget<RefreshIndicator>(
          find.descendant(of: sidebar, matching: find.byType(RefreshIndicator)),
        )
        .onRefresh();
  }
  await workspaceFrames(tester);
}

Finder _browserRowText(String title, String target) => target == 'Unassigned'
    ? find.descendant(
        of: find.byType(NgUnassignedPage),
        matching: find.text(title),
      )
    : workspaceRowText(title);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  for (final target in ['Chats', 'Crons', 'Search', 'Unassigned']) {
    testWidgets(
      'NextGen $target manual refresh and real chat return own fresh I/O',
      (tester) async {
        var reads = 0;
        var historyReads = 0;
        final rpcCalls = <String>[];
        var rows = [
          workspaceRow('human', 'Original human'),
          workspaceRow('cron', 'Original cron', source: 'cron'),
        ];
        final fixture = await WorkspaceFixture.create(
          tester,
          handle: (r) async {
            expectSync(r.headers['x-hermes-session-token'], 'workspace-token');
            if (r.url.path.endsWith('/sessions/search')) {
              reads++;
              expectSync(r.url.queryParameters['q'], 'Original');
              return workspaceJson({'results': rows});
            }
            if (r.url.path.endsWith('/sessions')) {
              reads++;
              return workspacePage(rows);
            }
            if (r.url.path.endsWith('/messages')) {
              historyReads++;
              return workspaceJson({
                'messages': [
                  {
                    'id': 1,
                    'role': 'user',
                    'content': 'Persisted user question',
                  },
                  {
                    'id': 2,
                    'role': 'assistant',
                    'content': 'Persisted assistant answer',
                  },
                ],
              });
            }
            return workspaceJson({});
          },
          rpc: (method, params) async {
            rpcCalls.add(method);
            if (method == 'projects.tree') return {'projects': []};
            if (method == 'session.resume') {
              return {
                'session_id': params['session_id'],
                'running': false,
                'open_requests': [],
              };
            }
            return {};
          },
        );
        await fixture.mount(tester, const NgMainPage());
        await _rootBrowser(tester, target);
        if (target != 'Unassigned') {
          final model = tester
              .widget<NgSessionsSidebar>(find.byType(NgSessionsSidebar))
              .model;
          expect(model.error, isNull, reason: workspaceModelDiagnostics(model));
          expect(
            model.sessions,
            isNotEmpty,
            reason: workspaceModelDiagnostics(model),
          );
        }
        final before = reads;
        rows = [
          ...rows,
          workspaceRow(
            'after-gesture',
            'Original persisted before manual refresh',
            source: target == 'Crons' ? 'cron' : 'gateway',
          ),
        ];
        await _manualRefresh(tester, target);
        expect(reads, greaterThan(before));
        expect(
          _browserRowText('Original persisted before manual refresh', target),
          findsOneWidget,
        );
        final selected = _browserRowText(
          target == 'Crons' ? 'Original cron' : 'Original human',
          target,
        );
        expect(selected, findsOneWidget);
        await tester.tap(selected);
        await workspaceFrames(tester);
        expect(find.byType(NgChatView), findsOneWidget);
        expect(historyReads, 1);
        expect(find.text('Persisted assistant answer'), findsOneWidget);
        expect(rpcCalls.where((m) => m == 'session.resume'), hasLength(1));
        expect(rpcCalls, isNot(contains('prompt.submit')));
        rows = [
          ...rows,
          workspaceRow(
            'after-chat',
            'Original persisted inside chat',
            source: target == 'Crons' ? 'cron' : 'gateway',
          ),
        ];
        final beforeReturn = reads;
        await _rootBrowser(tester, target);
        expect(reads, greaterThan(beforeReturn));
        expect(
          _browserRowText('Original persisted inside chat', target),
          findsOneWidget,
        );
        expect(
          _browserRowText('Original persisted before manual refresh', target),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final target in ['Chats', 'Crons']) {
    for (final oldFirst in [true, false]) {
      for (final oldFails in [false, true]) {
        testWidgets(
          'NextGen $target held physical refresh oldFirst=$oldFirst oldFails=$oldFails',
          (tester) async {
            final old = workspaceHeld();
            final fresh = workspaceHeld();
            var reads = 0;
            var hold = false;
            final source = target == 'Crons' ? 'cron' : 'gateway';
            final original = [
              workspaceRow('human', 'Original human', source: source),
            ];
            final newRows = [
              workspaceRow('human', 'Fresh shared title', source: source),
              workspaceRow(
                'new-row',
                'Persisted after old physical read',
                source: source,
              ),
            ];
            final fixture = await WorkspaceFixture.create(
              tester,
              handle: (r) async {
                if (r.url.path.endsWith('/config')) return workspaceJson({});
                reads++;
                if (!hold) return workspacePage(original);
                return reads == 2 ? old.future : fresh.future;
              },
            );
            await fixture.sidebar(tester, crons: target == 'Crons');
            hold = true;
            final oldRefresh = fixture.model.refresh();
            await workspaceFrames(tester);
            expect(reads, 2);
            var completed = false;
            final refreshed = fixture.model.refresh().then(
              (_) => completed = true,
            );
            await workspaceFrames(tester);
            expect(
              reads,
              3,
              reason:
                  'manual refresh owns a new physical read, not an older read plus queued work',
            );
            expect(completed, isFalse);
            void releaseOld() => old.complete(
              oldFails
                  ? workspaceJson({'error': 'old physical scan failed'}, 503)
                  : workspacePage(original),
            );
            if (oldFirst) {
              releaseOld();
              await workspaceFrames(tester);
              expect(completed, isFalse);
              expect(
                find.text('Persisted after old physical read'),
                findsNothing,
              );
            }
            fresh.complete(workspacePage(newRows));
            await workspaceFrames(tester);
            await refreshed;
            expect(completed, isTrue);
            expect(
              find.text('Persisted after old physical read'),
              findsOneWidget,
            );
            if (!oldFirst) {
              releaseOld();
              await workspaceFrames(tester);
            }
            await oldRefresh;
            expect(fixture.model.error, isNull);
            expect(fixture.model.loading, isFalse);
            expect(fixture.model.sessions.map((s) => (s.id, s.title)), [
              ('human', 'Fresh shared title'),
              ('new-row', 'Persisted after old physical read'),
            ]);
            // NgMainPage/Home and the sidebar consume this same model; reopening
            // the drawer must retain the fresh shared titles and no old errors.
            await fixture.sidebar(
              tester,
              crons: target == 'Crons',
              refresh: false,
            );
            expect(find.text('Fresh shared title'), findsOneWidget);
            expect(
              find.text('Persisted after old physical read'),
              findsOneWidget,
            );
          },
        );
      }
    }

    testWidgets(
      'NextGen $target active retry recovers while archive remains held',
      (tester) async {
        final archive = workspaceHeld();
        var recovered = false;
        var activeReads = 0;
        final source = target == 'Crons' ? 'cron' : 'gateway';
        final fixture = await WorkspaceFixture.create(
          tester,
          handle: (r) async {
            if (r.url.path.endsWith('/config')) return workspaceJson({});
            if (r.url.queryParameters['archived'] == 'only') {
              return archive.future;
            }
            activeReads++;
            return recovered
                ? workspacePage([
                    for (var i = 0; i < 7; i++)
                      workspaceRow(
                        'recovered-$i',
                        'Recovered row $i',
                        source: source,
                      ),
                  ])
                : workspaceJson({'error': 'active unavailable'}, 503);
          },
        );
        await fixture.sidebar(tester, crons: target == 'Crons');
        final sidebar = tester.widget<NgSessionsSidebar>(
          find.byType(NgSessionsSidebar),
        );
        await fixture.mount(
          tester,
          Column(
            children: [
              Expanded(child: sidebar),
              Expanded(
                child: NgArchivedPage(onOpenSession: fixture.opened.add),
              ),
            ],
          ),
        );
        expect(fixture.model.error, contains('active unavailable'));
        final before = activeReads;
        recovered = true;
        final retry = find.descendant(
          of: find.byType(NgSessionsSidebar),
          matching: find.text('Retry'),
        );
        expect(
          retry,
          findsOneWidget,
          reason:
              'the active browser must offer Retry while archives remain held',
        );
        await tester.tap(retry);
        await workspaceFrames(tester);
        expect(activeReads, greaterThan(before));
        expect(fixture.model.sessions.last.title, 'Recovered row 6');
        expect(fixture.model.loading, isFalse);
        expect(fixture.model.error, isNull);
        archive.complete(workspaceJson({'error': 'old archive failed'}, 503));
        await workspaceFrames(tester);
        expect(fixture.model.sessions.last.title, 'Recovered row 6');
        expect(fixture.model.error, isNull);
        expect(find.textContaining('old archive failed'), findsOneWidget);
      },
    );

    for (final archivesFirst in [true, false]) {
      for (final oldFails in [false, true]) {
        testWidgets(
          'NextGen $target overlapping scopes archivesFirst=$archivesFirst oldFails=$oldFails',
          (tester) async {
            final oldActive = workspaceHeld();
            final oldArchive = workspaceHeld();
            final freshActive = workspaceHeld();
            final freshArchive = workspaceHeld();
            var activeReads = 0;
            var archiveReads = 0;
            final source = target == 'Crons' ? 'cron' : 'gateway';
            final fixture = await WorkspaceFixture.create(
              tester,
              handle: (r) async {
                if (r.url.path.endsWith('/config')) return workspaceJson({});
                if (r.url.queryParameters['archived'] == 'only') {
                  if ((r.url.queryParameters['offset'] ?? '0') != '0') {
                    return workspacePage([]);
                  }
                  return ++archiveReads == 1
                      ? oldArchive.future
                      : freshArchive.future;
                }
                return ++activeReads == 1
                    ? oldActive.future
                    : freshActive.future;
              },
            );
            await fixture.sidebar(tester, crons: target == 'Crons');
            final sidebar = tester.widget<NgSessionsSidebar>(
              find.byType(NgSessionsSidebar),
            );
            await fixture.mount(
              tester,
              Column(
                children: [
                  Expanded(child: sidebar),
                  Expanded(
                    child: NgArchivedPage(onOpenSession: fixture.opened.add),
                  ),
                ],
              ),
            );
            final activeRefresh = fixture.model.refresh();
            await workspaceFrames(tester);
            expect(activeReads, 2);
            final archiveRefresh = tester
                .widget<RefreshIndicator>(
                  find.descendant(
                    of: find.byType(NgArchivedPage),
                    matching: find.byType(RefreshIndicator),
                  ),
                )
                .onRefresh();
            await workspaceFrames(tester);
            expect(archiveReads, 2);
            final activeRows = [
              for (var i = 0; i < 7; i++)
                workspaceRow('active-$i', 'Fresh active $i', source: source),
            ];
            final archiveRows = [
              for (var i = 0; i < 7; i++)
                workspaceRow(
                  'archive-$i',
                  'Fresh archive $i',
                  // The generic Archived route is the human archive; only
                  // the active half of this fixture follows the Crons filter.
                  archived: true,
                ),
            ];
            if (archivesFirst) {
              freshArchive.complete(workspacePage(archiveRows));
              await workspaceFrames(tester);
              await archiveRefresh;
              expect(find.text('Fresh archive 6'), findsOneWidget);
              expect(fixture.model.loading, isTrue);
              freshActive.complete(workspacePage(activeRows));
            } else {
              freshActive.complete(workspacePage(activeRows));
              await workspaceFrames(tester);
              await activeRefresh;
              expect(fixture.model.sessions.last.title, 'Fresh active 6');
              expect(fixture.model.loading, isFalse);
              freshArchive.complete(workspacePage(archiveRows));
            }
            await workspaceFrames(tester);
            await Future.wait([activeRefresh, archiveRefresh]);
            oldArchive.complete(
              oldFails
                  ? workspaceJson({'error': 'old archive failed'}, 503)
                  : workspacePage([]),
            );
            oldActive.complete(
              oldFails
                  ? workspaceJson({'error': 'old active failed'}, 503)
                  : workspacePage([]),
            );
            await workspaceFrames(tester);
            expect(fixture.model.sessions.last.title, 'Fresh active 6');
            expect(fixture.model.error, isNull);
            expect(fixture.model.loading, isFalse);
            expect(find.text('Fresh archive 6'), findsOneWidget);
            expect(find.textContaining('old archive failed'), findsNothing);
          },
        );
      }
    }
  }

  testWidgets('NextGen Unassigned manual refresh cannot join an older read', (
    tester,
  ) async {
    final old = workspaceHeld();
    final fresh = workspaceHeld();
    var reads = 0;
    final fixture = await WorkspaceFixture.create(
      tester,
      rpc: (method, params) async {
        expectSync(method, 'projects.tree');
        return {'projects': []};
      },
      handle: (_) => ++reads == 1 ? old.future : fresh.future,
    );
    await fixture.mount(
      tester,
      NgUnassignedPage(onOpenSession: fixture.opened.add),
    );
    await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
    await workspaceFrames(tester);
    expect(reads, 2);
    fresh.complete(
      workspacePage([workspaceRow('new', 'Persisted before manual refresh')]),
    );
    await workspaceFrames(tester);
    expect(find.text('Persisted before manual refresh'), findsOneWidget);
    old.complete(workspacePage([]));
    await workspaceFrames(tester);
    expect(find.text('Persisted before manual refresh'), findsOneWidget);
    expect(find.byKey(const Key('ng-unassigned-error')), findsNothing);
  });
  testWidgets(
    'NextGen local Search refresh owns a fresh active scan instead of cached rows',
    (tester) async {
      final old = workspaceHeld();
      var reads = 0;
      var hold = false;
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: (request) async {
          if (request.url.path.endsWith('/config')) return workspaceJson({});
          reads++;
          if (hold && reads == 2) return old.future;
          return workspacePage([
            workspaceRow(
              'human',
              reads > 2 ? 'Original fresh title' : 'Original human',
            ),
          ]);
        },
      );
      await fixture.sidebar(tester);
      hold = true;
      final pending = fixture.model.refresh();
      await workspaceFrames(tester);
      await tester.enterText(workspaceSearch(), 'Original');
      await workspaceFrames(tester);
      unawaited(fixture.model.refresh());
      await workspaceFrames(tester);
      expect(
        reads,
        3,
        reason:
            'a local query does not revoke the manual-refresh freshness contract',
      );
      expect(find.text('Original fresh title'), findsOneWidget);
      old.complete(workspacePage([workspaceRow('human', 'Original human')]));
      await workspaceFrames(tester);
      await pending;
      expect(find.text('Original fresh title'), findsOneWidget);
      expect(find.text('Original human'), findsNothing);
    },
  );
}
