// The Classic Activity feed was a second projection of the session source.
// NextGen has one authoritative projection: NgSessionsModel. These probes keep
// the old race, lineage and bounded-scan contracts at that production boundary.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_nav_fixture.dart';

Session _row(
  String id, {
  String? title,
  String source = 'desktop',
  String? root,
  int messages = 2,
}) => Session.fromJson(
  ngNavSession(
    id,
    title: title,
    source: source,
    messageCount: messages,
    lineageRootId: root,
  ),
);

class _ControlledApi extends DashboardApiClient {
  _ControlledApi(super.dashboard) : super.withDashboard();

  final calls = <({int offset, int limit, String? excluded})>[];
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
    calls.add((offset: offset, limit: limit, excluded: excludeSources));
    final reply = Completer<SessionListPage>();
    replies.add(reply);
    return reply.future;
  }

  void answer(int index, List<Session> sessions, {bool hasMore = false}) {
    replies[index].complete(
      SessionListPage(sessions: sessions, hasMore: hasMore),
    );
  }
}

Future<
  ({NgMigrationD4NavFixture fixture, NgSessionsModel model, _ControlledApi api})
>
_fixture() async {
  final fixture = await NgMigrationD4NavFixture.create();
  final api = _ControlledApi(fixture.gateway.dashboard);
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

  test(
    'late first read cannot regress a queued newer session snapshot',
    () async {
      final f = await _fixture();
      final first = f.model.refresh();
      await pumpEventQueue();
      final newer = f.model.refresh();
      expect(identical(first, newer), isTrue);
      f.api.answer(0, [_row('chat', title: 'Obsolete title')]);
      await pumpEventQueue();
      expect(f.api.calls, hasLength(2));
      f.api.answer(1, [_row('chat', title: 'New title')]);
      await first;

      expect(f.model.sessions.single.title, 'New title');
      expect(f.model.loading, isFalse);
      expect(f.api.calls.map((call) => call.offset), [0, 0]);
    },
  );

  for (final failOldRead in [false, true]) {
    test(
      'queued refresh fences an obsolete ${failOldRead ? 'failure' : 'response'}',
      () async {
        final f = await _fixture();
        final held = f.model.refresh();
        await pumpEventQueue();
        f.model.refresh();
        if (failOldRead) {
          f.api.replies.single.completeError(StateError('obsolete offline'));
        } else {
          f.api.answer(0, [_row('chat', title: 'Obsolete activity title')]);
        }
        await pumpEventQueue();
        f.api.answer(1, [_row('chat', title: 'Newest title')]);
        await held;

        expect(f.model.sessions.single.title, 'Newest title');
        expect(f.model.error, isNull);
        expect(f.model.loading, isFalse);
      },
    );
  }

  testWidgets('lineage refresh shows and opens only the current tip', (
    tester,
  ) async {
    final f = await _fixture();
    var refresh = f.model.refresh();
    await tester.runAsync(pumpEventQueue);
    f.api.answer(0, [_row('root', title: 'Before compression')]);
    await refresh;

    refresh = f.model.refresh();
    await tester.runAsync(pumpEventQueue);
    f.api.answer(1, [_row('tip-1', root: 'root', title: 'First continuation')]);
    await refresh;
    refresh = f.model.refresh();
    await tester.runAsync(pumpEventQueue);
    f.api.answer(2, [
      _row('tip-2', root: 'root', title: 'Current continuation'),
    ]);
    await refresh;

    final opened = <String>[];
    await tester.pumpWidget(
      f.fixture.app(
        Scaffold(
          body: NgSessionsSidebar(
            model: f.model,
            currentSessionId: null,
            onOpen: (session) => opened.add(session.id),
            onNewChat: () {},
            onDestination: (_) {},
            docked: true,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Before compression'), findsNothing);
    expect(find.text('First continuation'), findsNothing);
    expect(find.text('Current continuation'), findsOneWidget);
    await tester.tap(find.text('Current continuation'));
    expect(opened, ['tip-2']);
  });

  test(
    'cron-heavy activity scan is bounded and remains explicitly partial',
    () async {
      final f = await _fixture();
      final refresh = f.model.refresh();
      await pumpEventQueue();
      for (var page = 0; page < 10; page++) {
        f.api.answer(page, [
          for (var row = 0; row < 60; row++)
            _row('cron-${page * 60 + row}', source: 'cron', messages: 0),
        ], hasMore: true);
        await pumpEventQueue();
      }
      await refresh;

      expect(f.api.calls, hasLength(10));
      expect(f.api.calls.map((call) => call.offset), [
        for (var page = 0; page < 10; page++) page * 60,
      ]);
      expect(f.model.sessions.where(f.model.includesChat), isEmpty);
      expect(f.model.hasMore, isTrue);
      expect(f.model.loading, isFalse);
    },
  );

  test(
    'short machine pages still advance raw offsets to the scan bound',
    () async {
      final f = await _fixture();
      final refresh = f.model.refresh();
      await pumpEventQueue();
      for (var page = 0; page < 10; page++) {
        f.api.answer(page, [
          _row('cron-$page', source: 'cron', messages: 0),
        ], hasMore: true);
        await pumpEventQueue();
      }
      await refresh;

      expect(f.api.calls.map((call) => call.offset), [
        for (var page = 0; page < 10; page++) page,
      ]);
      expect(f.model.sessions.where(f.model.includesChat), isEmpty);
      expect(f.model.hasMore, isTrue);
    },
  );

  test(
    'a filled visible page stops the bounded scan without over-reading',
    () async {
      final f = await _fixture();
      final refresh = f.model.refresh();
      await pumpEventQueue();
      f.api.answer(0, [
        for (var row = 0; row < 60; row++) _row('chat-$row'),
      ], hasMore: true);
      await refresh;

      expect(f.api.calls.map((call) => call.offset), [0]);
      expect(f.model.sessions.where(f.model.includesChat), hasLength(60));
      expect(f.model.hasMore, isTrue);
    },
  );

  test('a full filtered page hedges an under-reported has_more flag', () async {
    final f = await _fixture();
    final refresh = f.model.refresh();
    await pumpEventQueue();
    for (var page = 0; page < 3; page++) {
      if (f.api.replies.length <= page) break;
      f.api.answer(page, [
        for (var row = 0; row < 60; row++)
          _row('cron-${page * 60 + row}', source: 'cron', messages: 0),
      ]);
      await pumpEventQueue();
    }
    await refresh;

    expect(
      f.api.calls.map((call) => call.offset),
      [0, 60, 120],
      reason:
          'a full raw page is not proof that filtered useful work is absent',
    );
    expect(f.model.sessions.where(f.model.includesChat), isEmpty);
  });

  test('activity scan seeks beyond an initial machine-only page', () async {
    final f = await _fixture();
    final refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.answer(0, [
      for (var i = 0; i < 60; i++) _row('empty-$i', source: 'cron'),
    ], hasMore: true);
    await pumpEventQueue();
    f.api.answer(1, [_row('real-work', title: 'Actual recent work')]);
    await refresh;

    expect(f.api.calls.map((call) => call.offset), [0, 60]);
    expect(
      f.model.sessions.where(f.model.includesChat).map((row) => row.title),
      ['Actual recent work'],
    );
    expect(f.model.hasMore, isFalse);
  });

  test('activity projection seeks beyond an initial empty-chat page', () async {
    final f = await _fixture();
    final refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.answer(0, [
      for (var i = 0; i < 60; i++) _row('empty-$i', messages: 0),
    ], hasMore: true);
    await pumpEventQueue();
    if (f.api.replies.length > 1) {
      f.api.answer(1, [_row('real-work', title: 'Actual recent work')]);
    }
    await refresh;

    expect(f.api.calls.map((call) => call.offset), [0, 60]);
    expect(
      f.model.sessions.where(f.model.includesChat).map((row) => row.title),
      ['Actual recent work'],
    );
  });

  test('one refresh never restores metadata from its earlier page', () async {
    final f = await _fixture();
    final refresh = f.model.refresh();
    await pumpEventQueue();
    f.api.answer(0, [_row('chat', title: 'Preview title')], hasMore: true);
    await pumpEventQueue();
    f.api.answer(1, [_row('chat', title: 'Current title')]);
    await refresh;

    expect(f.model.sessions, hasLength(1));
    expect(f.model.sessions.single.title, 'Current title');
    expect(
      f.model.sessions.map((row) => row.id).toSet(),
      {'chat'},
      reason: 'later duplicate pages must not create a second row',
    );
  });
}
