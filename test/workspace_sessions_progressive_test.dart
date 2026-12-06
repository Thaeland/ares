// NextGen replaced Classic's many WorkspaceSessionView projections with one
// session model, sidebar filters and dedicated Unassigned/Archived pages.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_nav_fixture.dart';

Session _chat(
  String id, {
  String? title,
  String source = 'desktop',
  bool active = false,
  bool archived = false,
  bool pinned = false,
  bool unread = false,
  double lastActive = 2000,
}) => Session.fromJson(
  ngNavSession(
    id,
    title: title ?? id,
    source: source,
    active: active,
    archived: archived,
    pinned: pinned,
    unread: unread,
    lastActive: lastActive,
  ),
);

class _Api extends DashboardApiClient {
  _Api(super.dashboard) : super.withDashboard();

  final calls = <({int offset, String? title, String? excluded})>[];
  final replies = <Completer<SessionListPage>>[];

  @override
  Future<bool?> showSubagentSessions({String? profile}) async => false;

  @override
  Future<SessionListPage> getSessionsPage({
    int limit = 50,
    int offset = 0,
    String? title,
    String? excludeSources,
    bool Function()? maySendSearch,
    Duration timeout = ApiClient.requestTimeout,
  }) {
    calls.add((offset: offset, title: title, excluded: excludeSources));
    final reply = Completer<SessionListPage>();
    replies.add(reply);
    return reply.future;
  }

  void answer(int index, List<Session> rows, {bool more = false}) {
    replies[index].complete(SessionListPage(sessions: rows, hasMore: more));
  }
}

Future<({NgMigrationD4NavFixture fixture, NgSessionsModel model, _Api api})>
_model({SavedConnection? connection}) async {
  final fixture = await NgMigrationD4NavFixture.create(connection: connection);
  final api = _Api(fixture.gateway.dashboard);
  fixture.gateway.api = api;
  final model = NgSessionsModel(fixture.scope(const SizedBox()));
  addTearDown(() {
    for (final reply in api.replies) {
      if (!reply.isCompleted) {
        reply.complete(const SessionListPage(sessions: [], hasMore: false));
      }
    }
  });
  addTearDown(() {
    try {
      model.dispose();
    } catch (_) {
      // The disposal-fence probe deliberately closes it first.
    }
  });
  return (fixture: fixture, model: model, api: api);
}

Future<void> _mountSidebar(
  WidgetTester tester,
  NgMigrationD4NavFixture fixture,
  NgSessionsModel model,
) => tester.pumpWidget(
  fixture.app(
    Scaffold(
      body: NgSessionsSidebar(
        model: model,
        currentSessionId: null,
        onOpen: (_) {},
        onNewChat: () {},
        onDestination: (_) {},
        docked: true,
      ),
    ),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'sidebar All, Running, Needs you and Crons keep disjoint semantics',
    (tester) async {
      final f = await _model();
      f.model.sessions = [
        _chat('human', title: 'Human chat'),
        _chat('running', title: 'Running chat', active: true),
        _chat('waiting', title: 'Waiting chat'),
        _chat('cron', title: 'Cron run', source: 'cron'),
        _chat('tool', title: 'Tool run', source: 'tool'),
      ];
      f.fixture.gateway.debugRequest(
        GatewayServerRequest.forTesting(
          id: 'needs-user',
          method: 'approval.request',
          params: {'session_id': 'waiting'},
          respond: (_) => true,
        ),
      );
      await _mountSidebar(tester, f.fixture, f.model);
      await tester.pump();
      expect(find.text('Human chat'), findsOneWidget);
      expect(find.text('Cron run'), findsNothing);
      expect(find.text('Tool run'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Running'));
      await tester.pump();
      expect(find.text('Running chat'), findsOneWidget);
      expect(find.text('Human chat'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Needs you · 1'));
      await tester.pump();
      expect(find.text('Waiting chat'), findsOneWidget);
      expect(find.text('Cron run'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Crons'));
      await tester.pump();
      expect(find.text('Cron run'), findsOneWidget);
      expect(find.text('Waiting chat'), findsNothing);
    },
  );

  testWidgets('Recent projection remains available for time-scoped browsing', (
    tester,
  ) async {
    final f = await _model();
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    f.model.sessions = [
      _chat('fresh', title: 'Fresh chat', lastActive: now),
      _chat(
        'old',
        title: 'Old chat',
        lastActive: now - const Duration(days: 30).inSeconds,
      ),
    ];
    await _mountSidebar(tester, f.fixture, f.model);
    await tester.pump();

    final recent = find.widgetWithText(ChoiceChip, 'Recent');
    final recentAvailable = recent.evaluate().length == 1;
    var freshVisible = false;
    var oldVisible = true;
    if (recentAvailable) {
      await tester.tap(recent);
      await tester.pump();
      freshVisible = find.text('Fresh chat').evaluate().isNotEmpty;
      oldVisible = find.text('Old chat').evaluate().isNotEmpty;
    }
    await tester.pumpWidget(const SizedBox.shrink());

    expect(
      recentAvailable,
      isTrue,
      reason: 'the old Recent scope was behavioral, not duplicate layout',
    );
    expect(freshVisible, isTrue);
    expect(oldVisible, isFalse);
  });

  testWidgets('Unassigned excludes archived, machine and claimed chats', (
    tester,
  ) async {
    late NgMigrationD4ProjectsGateway gateway;
    final fixture = await NgMigrationD4NavFixture.create(
      gatewayFactory: (connection, dashboard) {
        gateway = NgMigrationD4ProjectsGateway(
          connection,
          dashboard: dashboard,
        );
        return gateway;
      },
      handler: (request) async {
        if (request.url.path.endsWith('/api/sessions')) {
          return ngNavSessions([
            ngNavSession('human', title: 'Human unassigned'),
            ngNavSession('archived', title: 'Archived human', archived: true),
            ngNavSession('cron', title: 'Cron machine', source: 'cron'),
            ngNavSession('tool', title: 'Tool machine', source: 'tool'),
          ]);
        }
        return ngNavJson({});
      },
    );
    await tester.pumpWidget(
      fixture.app(NgUnassignedPage(onOpenSession: (_) {})),
    );
    await pumpNgNav(tester, frames: 20);
    expect(find.text('Human unassigned'), findsOneWidget);
    expect(find.text('Archived human'), findsNothing);
    expect(find.text('Cron machine'), findsNothing);
    expect(find.text('Tool machine'), findsNothing);
    expect(
      gateway.calls.where((call) => call.method == 'projects.tree'),
      hasLength(1),
    );
  });

  testWidgets('Archived excludes machine sources despite archive metadata', (
    tester,
  ) async {
    final opened = <String>[];
    final fixture = await NgMigrationD4NavFixture.create(
      handler: (request) async {
        if (request.url.path.endsWith('/api/sessions')) {
          expect(request.url.queryParameters['archived'], 'only');
          if (request.url.queryParameters['offset'] != '0') {
            return ngNavSessions(const []);
          }
          return ngNavSessions([
            ngNavSession('human', title: 'Archived human', archived: true),
            ngNavSession(
              'cron',
              title: 'Archived cron',
              source: 'cron',
              archived: true,
            ),
            ngNavSession(
              'tool',
              title: 'Archived tool',
              source: 'tool',
              archived: true,
            ),
          ]);
        }
        return ngNavJson({});
      },
    );
    await tester.pumpWidget(
      fixture.app(
        NgArchivedPage(onOpenSession: (session) => opened.add(session.id)),
      ),
    );
    await pumpNgNav(tester);
    expect(find.text('Archived human'), findsOneWidget);
    expect(find.text('Archived cron'), findsNothing);
    expect(find.text('Archived tool'), findsNothing);
    await tester.tap(find.text('Archived human'));
    expect(opened, ['human']);
  });

  testWidgets('expired Quick chats remain reachable without machine runs', (
    tester,
  ) async {
    final fixture = await NgMigrationD4NavFixture.create(
      handler: (request) async {
        if (request.url.path.endsWith('/api/config')) {
          return ngNavJson({
            'sessions': {'show_subagents': false},
          });
        }
        if (request.url.path.endsWith('/api/sessions')) {
          if (request.url.queryParameters['archived'] == 'only') {
            return ngNavSessions(const []);
          }
          return ngNavSessions([
            ngNavSession('quick-human', title: 'Expired Quick chat'),
            ngNavSession(
              'quick-cron',
              title: 'Expired Quick cron',
              source: 'cron',
            ),
          ]);
        }
        return ngNavJson({});
      },
    );
    final quick = QuickChatStore(
      fixture.preferences,
      connectionId: fixture.connection.id,
    );
    final expired = DateTime.now().subtract(const Duration(days: 1));
    await quick.record('quick-human', expiresAt: expired);
    await quick.record('quick-cron', expiresAt: expired);

    await tester.pumpWidget(fixture.app(const NgMainPage(coldStart: false)));
    await pumpNgNav(tester, frames: 20);
    await tester.tap(find.text('Archived'));
    await pumpNgNav(tester);

    expect(find.byType(NgArchivedPage), findsOneWidget);
    expect(
      find.text('Expired Quick chat'),
      findsOneWidget,
      reason: 'expiry must not make a Quick chat unreachable',
    );
    expect(find.text('Expired Quick cron'), findsNothing);
    expect(
      (await quick.load()).expiries.keys,
      unorderedEquals(['quick-human', 'quick-cron']),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
    await tester.pump(const Duration(seconds: 21));
  });

  test('refresh preserves rows through error and a later retry', () async {
    final f = await _model();
    var refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.answer(0, [for (var i = 0; i < 8; i++) _chat('old-$i')]);
    await refresh;

    refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.replies[1].completeError(StateError('offline'));
    await refresh;
    expect(f.model.sessions, hasLength(8));
    expect(f.model.error, 'Bad state: offline');

    refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.answer(2, [_chat('fresh')]);
    await refresh;
    expect(f.model.sessions.single.id, 'fresh');
    expect(f.model.error, isNull);
  });

  test(
    'later page is exposed progressively while the final page is held',
    () async {
      final f = await _model();
      final refresh = f.model.refresh();
      await pumpEventQueue();
      f.api.answer(0, [_chat('preview')], more: true);
      await pumpEventQueue();
      expect(f.api.calls, hasLength(2));
      expect(
        f.model.sessions.map((row) => row.id),
        ['preview'],
        reason: 'NextGen must keep the usable progressive preview visible',
      );
      f.api.answer(1, [_chat('final')]);
      await refresh;
    },
  );

  test('cold later-page failure keeps the completed first page', () async {
    final f = await _model();
    final refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.answer(0, [_chat('partial')], more: true);
    await pumpEventQueue();
    f.api.replies[1].completeError(StateError('later page offline'));
    await refresh;

    expect(
      f.model.sessions.map((row) => row.id),
      ['partial'],
      reason: 'a later failure must not discard an already completed page',
    );
    expect(f.model.error, 'Bad state: later page offline');
    expect(f.model.loading, isFalse);
  });

  test(
    'a bounded machine-only scan keeps honest continuation authority',
    () async {
      final f = await _model();
      final refresh = f.model.refresh();
      await pumpEventQueue();
      for (var page = 0; page < 10; page++) {
        f.api.answer(page, [
          for (var row = 0; row < 60; row++)
            _chat('cron-${page * 60 + row}', source: 'cron'),
        ], more: true);
        await pumpEventQueue();
      }
      await refresh;
      expect(f.model.sessions.where(f.model.includesChat), isEmpty);
      expect(f.model.hasMore, isTrue);
      expect(f.api.calls, hasLength(10));
    },
  );

  test(
    'rename revision is not overwritten by an older refresh snapshot',
    () async {
      final f = await _model();
      var refresh = f.model.refresh();
      await pumpEventQueue();
      f.api.answer(0, [_chat('chat', title: 'Original')]);
      await refresh;

      refresh = f.model.refresh();
      await pumpEventQueue();
      f.model.replace(_chat('chat', title: 'Renamed locally'));
      f.api.answer(1, [_chat('chat', title: 'Original')]);
      await refresh;
      expect(f.model.sessions.single.title, 'Renamed locally');
    },
  );

  test('removal during a refresh fences the obsolete returned row', () async {
    final f = await _model();
    var refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.answer(0, [_chat('chat')]);
    await refresh;

    refresh = f.model.refresh();
    await pumpEventQueue();
    f.model.remove('chat');
    f.api.answer(1, [_chat('chat')]);
    await refresh;
    expect(f.model.sessions, isEmpty);
  });

  test('queued refresh coalesces and the trailing snapshot wins', () async {
    final f = await _model();
    final first = f.model.refresh();
    expect(identical(first, f.model.refresh()), isTrue);
    expect(identical(first, f.model.refresh()), isTrue);
    await pumpEventQueue();
    expect(f.api.calls, hasLength(1));
    f.api.answer(0, [_chat('obsolete')]);
    await pumpEventQueue();
    expect(f.api.calls, hasLength(2));
    f.api.answer(1, [_chat('final')]);
    await first;
    expect(f.model.sessions.single.id, 'final');
  });

  test('scope replacement clears rows and fences the departed owner', () async {
    final first = await _model(
      connection: ngNavConnection(id: 'first', profile: 'work'),
    );
    final held = first.model.refresh();
    await pumpEventQueue();
    final second = await NgMigrationD4NavFixture.create(
      connection: ngNavConnection(id: 'second', profile: 'personal'),
    );
    final secondApi = _Api(second.gateway.dashboard);
    second.gateway.api = secondApi;
    addTearDown(() {
      for (final reply in secondApi.replies) {
        if (!reply.isCompleted) {
          reply.complete(const SessionListPage(sessions: [], hasMore: false));
        }
      }
    });
    first.model.scope = second.scope(const SizedBox());
    expect(first.model.sessions, isEmpty);
    first.api.answer(0, [_chat('foreign', title: 'Departed profile row')]);
    await held;
    expect(first.model.sessions, isEmpty);

    final current = first.model.refresh();
    await pumpEventQueue();
    secondApi.answer(0, [_chat('current', title: 'Current profile row')]);
    await current;
    expect(first.model.sessions.single.title, 'Current profile row');
  });

  test('dispose fences held success and queued work', () async {
    final f = await _model();
    final held = f.model.refresh();
    await pumpEventQueue();
    f.model.refresh();
    f.model.dispose();
    f.api.answer(0, [_chat('late')]);
    await held;
    expect(f.api.calls, hasLength(1));
    expect(f.model.sessions, isEmpty);
  });

  test('dispose fences held failure and queued work', () async {
    final f = await _model();
    final held = f.model.refresh();
    await pumpEventQueue();
    f.model.refresh();
    f.model.dispose();
    f.api.replies.single.completeError(StateError('disposed read'));
    await held;
    expect(f.api.calls, hasLength(1));
    expect(f.model.sessions, isEmpty);
    expect(f.model.error, isNull);
  });

  testWidgets(
    'background pause suppresses socket-driven refresh until visible',
    (tester) async {
      final f = await _model();
      var refresh = f.model.refresh();
      await tester.runAsync(pumpEventQueue);
      f.api.answer(0, [_chat('initial')]);
      await refresh;
      final baseline = f.api.calls.length;

      f.model.paused = true;
      f.fixture.gateway.debugEmit(
        StreamEvent(type: 'sessions.changed', data: {}),
      );
      await tester.pump(const Duration(milliseconds: 10));
      expect(f.api.calls, hasLength(baseline));

      f.model.paused = false;
      f.fixture.gateway.debugEmit(
        StreamEvent(type: 'sessions.changed', data: {}),
      );
      await tester.pump(const Duration(seconds: 6));
      expect(f.api.calls, hasLength(baseline + 1));
      f.api.answer(baseline, [_chat('caught-up')]);
      await tester.runAsync(pumpEventQueue);
      expect(f.model.sessions.single.id, 'caught-up');
    },
  );

  testWidgets('Unassigned membership error is explicit and refresh retries', (
    tester,
  ) async {
    late NgMigrationD4ProjectsGateway gateway;
    final fixture = await NgMigrationD4NavFixture.create(
      gatewayFactory: (connection, dashboard) {
        gateway = NgMigrationD4ProjectsGateway(
          connection,
          dashboard: dashboard,
        );
        return gateway;
      },
      handler: (request) async => request.url.path.endsWith('/api/sessions')
          ? ngNavSessions([ngNavSession('chat', title: 'Recovered chat')])
          : ngNavJson({}),
    );
    gateway.failProjectTrees = true;
    await tester.pumpWidget(
      fixture.app(NgUnassignedPage(onOpenSession: (_) {})),
    );
    await pumpNgNav(tester);
    expect(find.byKey(const Key('ng-unassigned-error')), findsOneWidget);
    expect(find.text('Recovered chat'), findsNothing);

    gateway.failProjectTrees = false;
    await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
    await pumpNgNav(tester);
    expect(
      gateway.calls.where((call) => call.method == 'projects.tree'),
      hasLength(2),
    );
    expect(find.byKey(const Key('ng-unassigned-error')), findsNothing);
    expect(find.text('Recovered chat'), findsOneWidget);
  });

  testWidgets('Unassigned session error is explicit and refresh retries', (
    tester,
  ) async {
    var failSessions = true;
    late NgMigrationD4ProjectsGateway gateway;
    final fixture = await NgMigrationD4NavFixture.create(
      gatewayFactory: (connection, dashboard) {
        gateway = NgMigrationD4ProjectsGateway(
          connection,
          dashboard: dashboard,
        );
        return gateway;
      },
      handler: (request) async {
        if (request.url.path.endsWith('/api/sessions')) {
          return failSessions
              ? ngNavJson({'error': 'session read refused'}, status: 503)
              : ngNavSessions([
                  ngNavSession('chat', title: 'Recovered session row'),
                ]);
        }
        return ngNavJson({});
      },
    );
    await tester.pumpWidget(
      fixture.app(NgUnassignedPage(onOpenSession: (_) {})),
    );
    await pumpNgNav(tester);
    expect(find.byKey(const Key('ng-unassigned-error')), findsOneWidget);
    expect(find.text('Recovered session row'), findsNothing);

    failSessions = false;
    await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
    await pumpNgNav(tester);
    expect(find.byKey(const Key('ng-unassigned-error')), findsNothing);
    expect(find.text('Recovered session row'), findsOneWidget);
    expect(
      gateway.calls.where((call) => call.method == 'projects.tree'),
      hasLength(2),
    );
  });

  testWidgets(
    'Unassigned failed refresh retains classified rows beside its error',
    (tester) async {
      var failSessions = false;
      final fixture = await NgMigrationD4NavFixture.create(
        gatewayFactory: (connection, dashboard) =>
            NgMigrationD4ProjectsGateway(connection, dashboard: dashboard),
        handler: (request) async {
          if (request.url.path.endsWith('/api/sessions')) {
            return failSessions
                ? ngNavJson({'error': 'refresh refused'}, status: 503)
                : ngNavSessions([
                    ngNavSession('kept', title: 'Classified unassigned row'),
                  ]);
          }
          return ngNavJson({});
        },
      );
      await tester.pumpWidget(
        fixture.app(NgUnassignedPage(onOpenSession: (_) {})),
      );
      await pumpNgNav(tester);
      expect(find.text('Classified unassigned row'), findsOneWidget);

      failSessions = true;
      await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
      await pumpNgNav(tester);
      expect(find.byKey(const Key('ng-unassigned-error')), findsOneWidget);
      expect(
        find.text('Classified unassigned row'),
        findsOneWidget,
        reason: 'a failed reconciliation must not blank a usable projection',
      );
    },
  );

  testWidgets('Archived failure has an explicit operational retry', (
    tester,
  ) async {
    var fail = true;
    var reads = 0;
    final fixture = await NgMigrationD4NavFixture.create(
      handler: (request) async {
        if (request.url.path.endsWith('/api/sessions') &&
            request.url.queryParameters['archived'] == 'only') {
          reads++;
          return fail
              ? ngNavJson({'error': 'archive read refused'}, status: 503)
              : ngNavSessions([
                  ngNavSession(
                    'archive',
                    title: 'Recovered archive',
                    archived: true,
                  ),
                ]);
        }
        return ngNavJson({});
      },
    );
    await tester.pumpWidget(fixture.app(NgArchivedPage(onOpenSession: (_) {})));
    await pumpNgNav(tester);
    expect(find.text("Couldn't load archived chats"), findsOneWidget);
    expect(reads, 1);

    fail = false;
    expect(
      find.text('Retry'),
      findsOneWidget,
      reason: 'archive read failures need an explicit retry action',
    );
    await tester.tap(find.text('Retry'));
    await pumpNgNav(tester);
    expect(reads, 2);
    expect(find.text('Recovered archive'), findsOneWidget);
  });

  testWidgets('visible Archived page catches up when the app resumes', (
    tester,
  ) async {
    var reads = 0;
    final fixture = await NgMigrationD4NavFixture.create(
      handler: (request) async {
        if (request.url.path.endsWith('/api/sessions') &&
            request.url.queryParameters['archived'] == 'only') {
          reads++;
          return ngNavSessions([
            ngNavSession(
              'archive-$reads',
              title: reads == 1 ? 'Old archive' : 'Fresh archive',
              archived: true,
            ),
          ]);
        }
        return ngNavJson({});
      },
    );
    await tester.pumpWidget(fixture.app(NgArchivedPage(onOpenSession: (_) {})));
    await pumpNgNav(tester);
    expect(find.text('Old archive'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpNgNav(tester);
    expect(reads, 2);
    expect(find.text('Fresh archive'), findsOneWidget);
    expect(find.text('Old archive'), findsNothing);
  });

  testWidgets('visible Archived page polls and unmounted page stops polling', (
    tester,
  ) async {
    var reads = 0;
    final fixture = await NgMigrationD4NavFixture.create(
      handler: (request) async {
        if (request.url.path.endsWith('/api/sessions') &&
            request.url.queryParameters['archived'] == 'only') {
          reads++;
          return ngNavSessions([
            ngNavSession(
              'archive-$reads',
              title: 'Archive revision $reads',
              archived: true,
            ),
          ]);
        }
        return ngNavJson({});
      },
    );
    await tester.pumpWidget(fixture.app(NgArchivedPage(onOpenSession: (_) {})));
    await pumpNgNav(tester);
    expect(reads, 1);

    await tester.pump(const Duration(seconds: 10));
    await pumpNgNav(tester);
    final visibleReads = reads;
    final latestVisible = find.text('Archive revision 2').evaluate().isNotEmpty;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));

    expect(
      visibleReads,
      2,
      reason: 'the visible archive authority must refresh on its cadence',
    );
    expect(latestVisible, isTrue);
    expect(reads, visibleReads, reason: 'disposed archive polling must stop');
  });

  testWidgets(
    'Archived resume failure retains old rows behind a retryable notice',
    (tester) async {
      var fail = false;
      var reads = 0;
      final fixture = await NgMigrationD4NavFixture.create(
        handler: (request) async {
          if (request.url.path.endsWith('/api/sessions') &&
              request.url.queryParameters['archived'] == 'only') {
            reads++;
            return fail
                ? ngNavJson({'error': 'refresh refused'}, status: 503)
                : ngNavSessions([
                    ngNavSession(
                      'archive',
                      title: 'Retained archive',
                      archived: true,
                    ),
                  ]);
          }
          return ngNavJson({});
        },
      );
      await tester.pumpWidget(
        fixture.app(NgArchivedPage(onOpenSession: (_) {})),
      );
      await pumpNgNav(tester);
      expect(find.text('Retained archive'), findsOneWidget);

      fail = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpNgNav(tester);
      expect(reads, 2);
      expect(find.text("Couldn't load archived chats"), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(
        find.text('Retained archive'),
        findsOneWidget,
        reason: 'a failed archive poll must retain the last usable rows',
      );
    },
  );

  testWidgets('Archived rows are fenced to the selected profile owner', (
    tester,
  ) async {
    final held = Completer<http.Response>();
    addTearDown(() {
      if (!held.isCompleted) held.complete(ngNavSessions(const []));
    });
    final first = await NgMigrationD4NavFixture.create(
      connection: ngNavConnection(id: 'owner', profile: 'work'),
      handler: (request) async {
        expect(request.url.queryParameters['profile'], 'work');
        return ngNavSessions([
          ngNavSession('work', title: 'Work archive', archived: true),
        ]);
      },
    );
    await tester.pumpWidget(first.app(NgArchivedPage(onOpenSession: (_) {})));
    await pumpNgNav(tester);
    expect(find.text('Work archive'), findsOneWidget);

    final second = await NgMigrationD4NavFixture.create(
      connection: ngNavConnection(id: 'owner', profile: 'personal'),
      handler: (request) {
        expect(request.url.queryParameters['profile'], 'personal');
        return held.future;
      },
    );
    await tester.pumpWidget(second.app(NgArchivedPage(onOpenSession: (_) {})));
    await tester.pump();
    expect(
      find.text('Work archive'),
      findsNothing,
      reason: 'a departed profile must clear before its replacement answers',
    );
    held.complete(
      ngNavSessions([
        ngNavSession('personal', title: 'Personal archive', archived: true),
      ]),
    );
    await pumpNgNav(tester);
    expect(find.text('Work archive'), findsNothing);
    expect(find.text('Personal archive'), findsOneWidget);
  });

  test('project move fences a held membership overview revision', () async {
    late NgMigrationD4ProjectsGateway gateway;
    final fixture = await NgMigrationD4NavFixture.create(
      gatewayFactory: (connection, dashboard) {
        gateway = NgMigrationD4ProjectsGateway(
          connection,
          dashboard: dashboard,
          projectRows: const [
            {
              'id': 'destination-project',
              'slug': 'destination',
              'name': 'Destination',
              'primary_path': '/srv/destination',
              'folders': <Object?>[],
            },
          ],
        );
        return gateway;
      },
    );
    final repository = gateway.projects(fixture.preferences).repository;
    await repository.refresh();
    final heldTree = Completer<Map<String, dynamic>>();
    gateway.projectTreeReplies.add(heldTree.future);
    gateway.projectTreeResult = const {
      'projects': <Object?>[
        {
          'id': 'destination-project',
          'label': 'Destination',
          'sessionIds': <String>['chat'],
        },
      ],
      'scoped_session_ids': <String>['chat'],
    };

    final heldOverview = repository.overview(refresh: true);
    await pumpEventQueue();
    expect(
      gateway.calls.where((call) => call.method == 'projects.tree'),
      hasLength(1),
    );
    await repository.moveSessionToProject('chat', 'destination-project');
    heldTree.complete(const {
      'projects': <Object?>[
        {
          'id': 'old-project',
          'label': 'Old project',
          'sessionIds': <String>['chat'],
        },
      ],
      'scoped_session_ids': <String>['chat'],
    });
    final accepted = await heldOverview;

    expect(
      gateway.calls.where((call) => call.method == 'projects.tree'),
      hasLength(2),
    );
    expect(accepted.sessionProjects['chat'], 'destination-project');
    expect(
      gateway.calls
          .where((call) => call.method == 'session.workspace.move')
          .single
          .params,
      {'session_key': 'chat', 'cwd': '/srv/destination'},
    );
  });

  testWidgets('Unassigned search filters only the classified projection', (
    tester,
  ) async {
    final fixture = await NgMigrationD4NavFixture.create(
      gatewayFactory: (connection, dashboard) =>
          NgMigrationD4ProjectsGateway(connection, dashboard: dashboard),
      handler: (request) async => request.url.path.endsWith('/api/sessions')
          ? ngNavSessions([ngNavSession('chat', title: 'Recovered chat')])
          : ngNavJson({}),
    );
    await tester.pumpWidget(
      fixture.app(NgUnassignedPage(onOpenSession: (_) {})),
    );
    await pumpNgNav(tester);
    await tester.enterText(
      find.byKey(const Key('ng-unassigned-search')),
      'absent',
    );
    await tester.pump();
    expect(find.text('Recovered chat'), findsNothing);
  });
}
