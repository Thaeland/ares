import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/session_search_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d2_workspace_browser.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/core/utils/home_digest.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/services/session_browser_loader.dart';
import 'package:hermes_android/core/utils/project_session_filter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

List<Map<String, dynamic>> _rows() => [
  {'id': 'empty', 'source': 'cron', 'message_count': 0},
  {
    'id': 'placeholder',
    'source': 'cron',
    'title': 'Untitled',
    'message_count': 0,
  },
  {'id': 'human', 'source': 'cli', 'message_count': 0},
  {'id': 'content', 'source': 'cron', 'message_count': 2},
  {'id': 'named', 'source': 'cron', 'title': 'Daily brief', 'message_count': 0},
  {
    'id': 'preview',
    'source': 'cron',
    'message_count': 0,
    'preview': 'Real work',
  },
  {'id': 'missing', 'source': 'cron'},
  {'id': 'null', 'source': 'cron', 'message_count': null},
  {'id': 'negative', 'source': 'cron', 'message_count': -1},
];

const _visible = [
  'human',
  'content',
  'named',
  'preview',
  'missing',
  'null',
  'negative',
];
List<Session> _sessions() => [
  for (final row in _rows())
    Session.fromJson({
      ...row,
      'started_at': 1750000000,
      'last_active': 1750000000,
      'archived': false,
    }),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('only proven empty cron rows are shells', () {
    final sessions = _sessions();
    expect(
      sessions.where((s) => !s.isUntitledCronShell).map((s) => s.id),
      _visible,
    );
  });

  test('malformed counts remain unknown rather than empty', () {
    for (final count in [
      '0',
      0.0,
      false,
      {},
      [],
      double.nan,
      double.infinity,
    ]) {
      final session = Session.fromJson({
        'id': 'sparse',
        'source': 'cron',
        'message_count': count,
      });
      expect(session.isUntitledCronShell, isFalse, reason: 'count: $count');
    }
  });

  test('shell matching stays narrow across sources and titles', () {
    for (final source in ['', 'cli', 'gateway', 'kanban', 'oneshot']) {
      expect(
        Session.fromJson({
          'id': 'cron_job_20261031_123456',
          'source': source,
          'message_count': 0,
        }).isUntitledCronShell,
        isFalse,
      );
    }
    for (final title in ['', 'Untitled']) {
      expect(
        Session.fromJson({
          'id': 'shell',
          'source': 'cron',
          'title': title,
          'message_count': 0,
        }).isUntitledCronShell,
        isTrue,
      );
    }
    for (final title in ['untitled', ' Untitled ', 'Cron report']) {
      expect(
        Session.fromJson({
          'id': 'named',
          'source': 'cron',
          'title': title,
          'message_count': 0,
        }).isUntitledCronShell,
        isFalse,
      );
    }
  });

  test('Home counts and project search do not resurrect shells', () {
    final sessions = _sessions();
    final digest = buildHomeDigest(
      sessions: sessions,
      now: DateTime.fromMillisecondsSinceEpoch(1750000000000),
      attention: {for (final s in sessions) s.id: 'Needs input'},
      sectionLimit: 20,
    );
    expect(digest.blockedCount, _visible.length);
    expect(
      digest.sections
          .expand((section) => section.items)
          .map((item) => item.session.id),
      _visible,
    );
    expect(filterProjectSessions(sessions, '').map((s) => s.id), _visible);
    expect(filterProjectSessions(sessions, 'empty'), isEmpty);
    expect(filterProjectSessions(sessions, 'real work').single.id, 'preview');
  });

  test(
    'transport retains sparse rows and full membership for non-UI consumers',
    () async {
      final api = ApiClient(
        baseUrl: 'http://localhost:8642',
        apiKey: 'test',
        httpClient: MockClient(
          (_) async => http.Response(jsonEncode({'data': _rows()}), 200),
        ),
      );
      addTearDown(api.close);
      final sessions = await api.getSessions();
      expect(sessions.map((s) => s.id), _rows().map((row) => row['id']));
      expect(
        sessions.where((s) => !s.isUntitledCronShell).map((s) => s.id),
        _visible,
      );
    },
  );

  test('all Session copies retain count and raw preview authority', () {
    for (final row in [
      {'id': 'unknown', 'source': 'cron'},
      {'id': 'shell', 'source': 'cron', 'message_count': 0},
      {
        'id': 'preview',
        'source': 'cron',
        'message_count': 0,
        'preview': AndroidPromptContext.suffix.trimLeft(),
      },
    ]) {
      final original = Session.fromJson(row);
      final copies = [
        original.withTitle('Untitled'),
        original.withArchived(true),
        original.withStoredId('stored'),
        original
            .withTitle('Untitled')
            .withArchived(true)
            .withStoredId('stored'),
      ];
      for (final copy in copies) {
        expect(copy.hasKnownMessageCount, original.hasKnownMessageCount);
        expect(copy.hasContentPreview, original.hasContentPreview);
        expect(copy.isUntitledCronShell, original.isUntitledCronShell);
      }
    }
    final note = Session.fromJson({
      'id': 'note',
      'source': 'cron',
      'message_count': 0,
      'preview': AndroidPromptContext.suffix.trimLeft(),
    });
    expect(note.preview, isEmpty);
    expect(
      note.isUntitledCronShell,
      isFalse,
      reason: 'presentation stripping cannot prove a raw row empty',
    );
  });

  test(
    'active paging retains all-shell windows and late progress replay',
    () async {
      final held = Completer<http.Response>();
      final preview = Completer<void>();
      final requests = <String>[];
      final shellRows = [
        for (var i = 0; i < 100; i++)
          {'id': 'shell-$i', 'source': 'cron', 'message_count': 0},
      ];
      final api = ApiClient(
        baseUrl: 'http://localhost:8642',
        apiKey: 'test',
        httpClient: MockClient((request) async {
          final q = request.url.queryParameters;
          requests.add('${q['limit']}:${q['offset']}');
          final rows = q['limit'] == '5'
              ? shellRows.take(5).toList()
              : q['offset'] == '0'
              ? shellRows
              : q['offset'] == '100'
              ? null
              : [];
          if (rows == null) return held.future;
          return http.Response(
            jsonEncode({'data': rows, 'has_more': false}),
            200,
          );
        }),
      );
      addTearDown(api.close);
      final loader = SessionBrowserLoader(api: api);
      addTearDown(loader.close);
      final first = loader.load(
        onProgress: (rows) {
          if (rows.length == 100 && !preview.isCompleted) preview.complete();
        },
      );
      await preview.future;
      final replay = <List<Session>>[];
      final second = loader.load(onProgress: replay.add);
      expect(replay.single, hasLength(100));
      expect(replay.single.where((s) => !s.isUntitledCronShell), isEmpty);
      held.complete(
        http.Response(
          jsonEncode({
            'data': [
              {'id': 'unknown', 'source': 'cron'},
              {'id': 'real', 'source': 'cron', 'message_count': 2},
            ],
          }),
          200,
        ),
      );
      final result = await first;
      expect(await second, hasLength(102));
      expect(result, hasLength(102));
      expect(requests, ['5:0', '100:0', '100:100', '100:200']);
      expect(result.where((s) => !s.isUntitledCronShell).map((s) => s.id), [
        'unknown',
        'real',
      ]);
    },
  );

  test(
    'dashboard archived paging keeps shell membership and raw totals',
    () async {
      final offsets = <int>[];
      final client = DashboardClient(
        host: 'localhost',
        port: 9119,
        proxied: true,
        httpClient: MockClient((request) async {
          final offset = int.parse(request.url.queryParameters['offset']!);
          final limit = int.parse(request.url.queryParameters['limit']!);
          offsets.add(offset);
          return http.Response(
            jsonEncode({
              'sessions': [
                for (var i = offset; i < offset + limit && i < 107; i++)
                  {
                    'id': 'archive-$i',
                    'source': 'cron',
                    'archived': true,
                    'message_count': i < 105 ? 0 : 2,
                  },
              ],
              'total': 107,
            }),
            200,
          );
        }),
      );
      addTearDown(client.close);
      final progress = <List<Session>>[];
      final rows = await client.getArchivedSessions(
        firstPageSize: 5,
        onProgress: progress.add,
      );
      expect(rows, hasLength(107));
      expect(progress.first, hasLength(5));
      expect(offsets, [0, 5, 105, 205]);
      expect(
        rows
            .where((s) => s.archived && !s.isUntitledCronShell)
            .map((s) => s.id),
        ['archive-105', 'archive-106'],
      );
    },
  );

  testWidgets('NextGen hidden shell reappears when refresh proves content', (
    tester,
  ) async {
    var content = false;
    final fixture = await WorkspaceFixture.create(
      tester,
      handle: (_) async => workspacePage([
        {
          'id': 'run',
          'source': 'cron',
          'message_count': content ? 2 : 0,
          if (content) 'preview': 'Completed report',
        },
      ]),
    );
    await fixture.sidebar(tester, crons: true);
    expect(fixture.model.sessions, isEmpty);
    content = true;
    await fixture.model.refresh();
    await workspaceFrames(tester);
    expect(find.text('Completed report'), findsWidgets);
    await tester.tap(find.text('Completed report').first);
    expect(fixture.opened.single.id, 'run');
    expect(fixture.opened.single.messageCount, 2);
    expect(fixture.opened.single.preview, 'Completed report');
  });

  for (final docked in [false, true]) {
    testWidgets(
      'NextGen Crons partitions and searches retained rows (docked=$docked)',
      (tester) async {
        final fixture = await WorkspaceFixture.create(
          tester,
          handle: (_) async => workspacePage([
            for (final row in _rows())
              {...row, 'model': 'model-${row['id']}', 'started_at': 1750000000},
          ]),
        );
        await fixture.sidebar(tester, crons: true, docked: docked);
        expect(fixture.model.sessions.map((s) => s.id), _visible);
        for (final id in ['empty', 'placeholder', ..._visible]) {
          await tester.enterText(workspaceSearch(), 'model-$id');
          await workspaceFrames(tester);
          final matching = fixture.model.sessions.where((s) => s.id == id);
          expect(matching.length, _visible.contains(id) ? 1 : 0, reason: id);
          final titles = workspaceRowText(
            id == 'named'
                ? 'Daily brief'
                : id == 'preview'
                ? 'Real work'
                : 'Untitled',
          );
          expect(
            titles,
            _visible.contains(id) && id != 'human'
                ? findsWidgets
                : findsNothing,
            reason: id,
          );
          if (_visible.contains(id) && id != 'human') {
            await tester.tap(titles.first);
            expect(fixture.opened.last.id, id);
            expect(
              fixture.opened.last.hasKnownMessageCount,
              !['missing', 'null', 'negative'].contains(id),
            );
          }
        }
        // Chat source partition is still separate, including during a local query.
        await tester.enterText(workspaceSearch(), '');
        await workspaceFrames(tester);
        await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
        await workspaceFrames(tester);
        expect(find.text('Daily brief'), findsNothing);
        expect(find.text('Real work'), findsNothing);
        expect(
          fixture.model.sessions
              .where(fixture.model.includesChat)
              .map((s) => s.id),
          ['human'],
        );
      },
    );
  }

  for (final archived in [false, true]) {
    testWidgets(
      'NextGen cron ${archived ? 'archive' : 'active'} paging preserves partial content and refresh authority',
      (tester) async {
        final held = workspaceHeld();
        var content = false;
        var hold = true;
        List<Map<String, dynamic>> rows() => [
          {
            'id': 'shell',
            'source': 'cron',
            'message_count': 0,
            'archived': archived,
            if (content) 'preview': 'Now real content',
          },
          {
            'id': 'unknown',
            'title': 'Unknown count',
            'source': 'cron',
            'archived': archived,
          },
          for (var i = 0; i < 6; i++)
            {
              ...workspaceRow(
                'real-$i',
                'Real run $i',
                source: 'cron',
                archived: archived,
              ),
            },
        ];
        final fixture = await WorkspaceFixture.create(
          tester,
          handle: (r) async {
            if (r.url.path.endsWith('/config')) return workspaceJson({});
            final offset = int.parse(r.url.queryParameters['offset'] ?? '0');
            if (offset > 0 && hold) return held.future;
            return workspacePage(
              offset == 0 ? rows() : [],
              total: offset == 0 && hold ? 9 : 0,
            );
          },
        );
        if (archived) {
          await fixture.mount(
            tester,
            NgArchivedPage(onOpenSession: fixture.opened.add),
          );
        } else {
          await fixture.sidebar(tester, crons: true);
        }
        // Retain successful first-page content while a later physical page waits.
        expect(find.text('Unknown count'), findsOneWidget);
        expect(find.text('Real run 0'), findsOneWidget);
        expect(find.text('Now real content'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        hold = false;
        held.complete(workspacePage([]));
        await workspaceFrames(tester);
        expect(find.text('Real run 5'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        content = true;
        if (archived) {
          final refresh = tester
              .widget<RefreshIndicator>(find.byType(RefreshIndicator))
              .onRefresh();
          await workspaceFrames(tester);
          await refresh;
        } else {
          await fixture.model.refresh();
          await workspaceFrames(tester);
        }
        expect(find.text('Now real content'), findsWidgets);
      },
    );
  }

  testWidgets(
    'NextGen full-text cron evidence retains sparse rows and excludes proven shells',
    (tester) async {
      final conn = workspaceConnection();
      final prefs = await SessionSearchPreferences.open();
      await prefs.saveMode(
        connectionIdentity: sessionSearchIdentity(conn),
        mode: SessionSearchMode.server,
      );
      var content = false;
      final fixture = await WorkspaceFixture.create(
        tester,
        connection: conn,
        handle: (request) async {
          if (request.url.path.endsWith('/sessions/search')) {
            return workspaceJson({
              'results': [
                {
                  'id': 'snippet',
                  'source': 'cron',
                  'message_count': 0,
                  'snippet': 'Real transcript evidence',
                },
                {'id': 'empty-hit', 'source': 'cron', 'message_count': 0},
              ],
            });
          }
          return workspacePage([
            {
              'id': 'shell',
              'source': 'cron',
              'message_count': 0,
              if (content) 'preview': 'Shell now contains a report',
            },
            {'id': 'unknown', 'source': 'cron', 'model': 'uncertain-model'},
          ]);
        },
      );
      await fixture.sidebar(tester, crons: true);
      expect(fixture.model.sessions.single.id, 'unknown');
      expect(fixture.model.sessions.single.hasKnownMessageCount, isFalse);
      content = true;
      await fixture.model.refresh();
      await workspaceFrames(tester);
      expect(fixture.model.sessions.map((s) => s.id), ['shell', 'unknown']);
      expect(find.text('Shell now contains a report'), findsWidgets);
      await tester.enterText(workspaceSearch(), 'transcript');
      await workspaceFrames(tester);
      expect(fixture.model.sessions.map((s) => s.id), ['snippet']);
      expect(find.text('Real transcript evidence'), findsOneWidget);
      await tester.tap(find.text('Real transcript evidence'));
      expect(fixture.opened.single.id, 'snippet');
    },
  );

  testWidgets(
    'NextGen archived cron browser suppresses shells without losing unknown counts',
    (tester) async {
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: (r) async => workspacePage(
          (r.url.queryParameters['offset'] ?? '0') == '0'
              ? [
                  for (final row in _rows())
                    {
                      ...row,
                      'archived': true,
                      if (!['empty', 'placeholder'].contains(row['id']))
                        'title': row['title'] ?? 'row-${row['id']}',
                    },
                ]
              : [],
        ),
      );
      await fixture.mount(
        tester,
        NgArchivedPage(onOpenSession: fixture.opened.add),
      );
      expect(find.text('row-missing'), findsOneWidget);
      expect(
        find.text('Untitled'),
        findsNothing,
        reason: 'known empty placeholder cron is not an archived conversation',
      );
      await tester.tap(find.text('row-missing'));
      expect(fixture.opened.single.hasKnownMessageCount, isFalse);
      expect(fixture.opened.single.archived, isTrue);
    },
  );
  testWidgets(
    'NextGen archive retains the cron-only source partition and open identity',
    (tester) async {
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: (request) async => workspacePage(
          request.url.queryParameters['offset'] == '0'
              ? [
                  workspaceRow('human', 'Human archive', archived: true),
                  workspaceRow(
                    'cron',
                    'Cron archive',
                    source: 'cron',
                    archived: true,
                  ),
                  {
                    'id': 'unknown',
                    'title': 'Unknown count cron',
                    'source': 'cron',
                    'archived': true,
                  },
                  {
                    'id': 'shell',
                    'source': 'cron',
                    'message_count': 0,
                    'archived': true,
                  },
                ]
              : [],
        ),
      );
      await fixture.mount(
        tester,
        NgArchivedPage(onOpenSession: fixture.opened.add),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Crons'));
      await workspaceFrames(tester);
      expect(find.text('Human archive'), findsNothing);
      expect(find.text('Cron archive'), findsOneWidget);
      expect(find.text('New chat'), findsNothing);
      await tester.tap(find.text('Unknown count cron'));
      expect(fixture.opened.single.id, 'unknown');
      expect(fixture.opened.single.archived, isTrue);
      expect(fixture.opened.single.hasKnownMessageCount, isFalse);
    },
  );
}
