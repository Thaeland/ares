// Classic Home and Chats shared one progressive source. NextGen has no
// duplicate Home list: its landing/sidebar both consume NgSessionsModel.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_nav_fixture.dart';

Session _chat(
  int index, {
  String source = 'desktop',
  bool pinned = false,
  bool active = false,
  String? title,
}) => Session.fromJson(
  ngNavSession(
    'session-$index',
    title: title ?? (index == 101 ? 'Late unassigned' : 'Chat $index'),
    source: source,
    pinned: pinned,
    active: active,
    lastActive: 10000 - index.toDouble(),
  ),
);

class _Api extends DashboardApiClient {
  _Api(super.dashboard) : super.withDashboard();

  final calls = <({int offset, String? excluded})>[];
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
    calls.add((offset: offset, excluded: excludeSources));
    final reply = Completer<SessionListPage>();
    replies.add(reply);
    return reply.future;
  }

  void answer(int index, List<Session> rows, {bool more = false}) {
    replies[index].complete(SessionListPage(sessions: rows, hasMore: more));
  }
}

Future<({NgMigrationD4NavFixture fixture, NgSessionsModel model, _Api api})>
_fixture() async {
  final fixture = await NgMigrationD4NavFixture.create();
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
  addTearDown(model.dispose);
  return (fixture: fixture, model: model, api: api);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'sidebar scan retains old chats, server pins and unrelated Quick deadlines',
    (tester) async {
      final f = await _fixture();
      final quick = QuickChatStore(
        f.fixture.preferences,
        connectionId: f.fixture.connection.id,
      );
      await quick.record(
        'session-101',
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      await quick.record(
        'session-beyond-scan',
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );

      final refresh = f.model.refresh();
      await tester.runAsync(pumpEventQueue);
      f.api.answer(0, [
        for (var i = 0; i < 5; i++) _chat(i),
        for (var i = 5; i < 60; i++) _chat(i, source: 'cron'),
        _chat(100, pinned: true),
      ], more: true);
      await tester.runAsync(pumpEventQueue);
      f.api.answer(1, [_chat(101, pinned: true, active: true)]);
      await refresh;

      f.fixture.gateway.debugRequest(
        GatewayServerRequest.forTesting(
          id: 'approval-session-100',
          method: 'approval.request',
          params: {
            'session_id': 'session-100',
            'question': 'Approval required',
          },
          respond: (_) => true,
        ),
      );

      await tester.pumpWidget(
        f.fixture.app(
          Scaffold(
            body: NgSessionsSidebar(
              model: f.model,
              currentSessionId: null,
              onOpen: (_) {},
              onNewChat: () {},
              onDestination: (_) {},
              docked: true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('PINNED'), findsOneWidget);
      expect(find.text('Chat 100'), findsOneWidget);
      expect(find.text('Late unassigned'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('ng-session-session-100-waiting')),
        findsOneWidget,
      );
      expect(f.fixture.gateway.needsYou, contains('session-100'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Running'));
      await tester.pump();
      expect(find.text('Late unassigned'), findsOneWidget);
      expect(find.text('Chat 100'), findsNothing);
      expect(f.model.sessions.map((row) => row.id), contains('session-0'));
      expect((await quick.load()).expiries, contains('session-101'));
      expect(
        (await quick.load()).expiries,
        contains('session-beyond-scan'),
        reason: 'a bounded NextGen read cannot prove an absent chat deleted',
      );
    },
  );

  test(
    'explicit refreshes coalesce and finish with the trailing snapshot',
    () async {
      final f = await _fixture();
      final first = f.model.refresh();
      await pumpEventQueue();
      final same = f.model.refresh();
      expect(identical(first, same), isTrue);
      f.api.answer(0, [_chat(0)]);
      await pumpEventQueue();
      expect(f.api.calls, hasLength(2));
      f.api.answer(1, [_chat(0, title: 'Fresh title')]);
      await first;

      expect(f.model.sessions.single.title, 'Fresh title');
      expect(f.model.loading, isFalse);
    },
  );

  test(
    'switching from Chats to Crons reuses the pending physical page',
    () async {
      final f = await _fixture();
      final chats = f.model.refresh();
      await pumpEventQueue();
      f.model.browseCrons(true);
      await pumpEventQueue();

      expect(
        f.api.calls,
        hasLength(1),
        reason:
            'the old shared-source contract forbids a duplicate page-zero read',
      );
      f.api.answer(0, [_chat(0), _chat(10, source: 'cron')]);
      await pumpEventQueue();
      expect(
        f.api.calls,
        hasLength(1),
        reason: 'the selected projection should replay the shared page',
      );
      await chats;
      expect(
        f.model.sessions.where((row) => row.source == 'cron').single.id,
        'session-10',
      );
    },
  );

  test(
    'real Dashboard pages preserve profile and raw machine offsets',
    () async {
      final offsets = <int>[];
      final fixture = await NgMigrationD4NavFixture.create(
        connection: ngNavConnection(profile: 'work'),
        handler: (request) async {
          if (request.url.path.endsWith('/api/config')) {
            return ngNavJson({
              'sessions': {'show_subagents': false},
            });
          }
          expect(request.method, 'GET');
          expect(request.url.path, endsWith('/api/sessions'));
          expect(request.url.queryParameters['profile'], 'work');
          expect(request.url.queryParameters['limit'], '60');
          expect(request.url.queryParameters['order'], 'recent');
          expect(request.url.queryParameters['archived'], 'exclude');
          expect(
            request.url.queryParameters['exclude_sources'],
            'oneshot,subagent,kanban,tool',
          );
          final offset = int.parse(request.url.queryParameters['offset']!);
          offsets.add(offset);
          return ngNavSessions(
            offset == 0
                ? [
                    for (var i = 0; i < 60; i++)
                      ngNavSession('cron-$i', source: 'cron'),
                  ]
                : [ngNavSession('late-human', title: 'Late human')],
            total: 61,
          );
        },
      );
      final model = NgSessionsModel(fixture.scope(const SizedBox()));
      addTearDown(model.dispose);
      await model.refresh();
      expect(offsets, [0, 60]);
      expect(model.sessions.where(model.includesChat).map((row) => row.id), [
        'late-human',
      ]);
      expect(model.hasMore, isFalse);
      expect(model.error, isNull);
    },
  );

  test('chat projection fills past a cron-only first page', () async {
    final f = await _fixture();
    final refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.answer(0, [
      for (var i = 0; i < 60; i++) _chat(i, source: 'cron'),
    ], more: true);
    await pumpEventQueue();
    f.api.answer(1, [for (var i = 60; i < 80; i++) _chat(i)]);
    await refresh;

    expect(f.model.sessions.where(f.model.includesChat), hasLength(20));
    expect(f.model.sessions.where(f.model.includesChat).first.title, 'Chat 60');
    expect(f.api.calls.map((call) => call.offset), [0, 60]);
  });
}
