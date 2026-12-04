import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/session.dart';
import 'package:hermes_android/core/theme/hermes_theme.dart';
import 'package:hermes_android/core/utils/home_digest.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d5_sidebar.dart';
import 'support/ng_migration_d5_pump.dart';

final _now = DateTime.utc(2026, 8, 27, 12);
Session _session(
  String id, {
  Duration ago = const Duration(minutes: 5),
  Duration? endedAgo,
  bool active = false,
}) => Session(
  id: id,
  title: id,
  model: 'fixture',
  source: 'gateway',
  messageCount: 4,
  isActive: active,
  preview: 'preview',
  startedAt: _now.subtract(ago).millisecondsSinceEpoch / 1000,
  lastActive: _now.subtract(ago).millisecondsSinceEpoch / 1000,
  endedAt: endedAgo == null
      ? null
      : _now.subtract(endedAgo).millisecondsSinceEpoch / 1000,
);
http.Response _rows(List<String> titles) => http.Response(
  jsonEncode({
    'data': [
      for (final title in titles)
        {
          'id': title,
          'title': title,
          'message_count': 4,
          'source': 'gateway',
          'started_at': 1787828400,
        },
    ],
    'has_more': false,
  }),
  200,
);
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  // The decision boundary survives in core. These are not claimed as proof
  // that NextGen consumes the digest; actual browser integration follows.
  test(
    'attention order, reason, project label and exclusive running ownership',
    () {
      final d = buildHomeDigest(
        sessions: [
          _session('done', endedAgo: const Duration(hours: 2)),
          _session('idle'),
          _session('live'),
          _session('blocked'),
        ],
        now: _now,
        attention: {'blocked': 'Approval needed'},
        running: {'blocked', 'live'},
        projectNames: {'blocked': 'Research'},
      );
      expect(d.sections.map((s) => s.kind), HomeSectionKind.values);
      final blocked = d.sections.first.items.single;
      expect(blocked.session.id, 'blocked');
      expect(blocked.status, HermesStatus.blocked);
      expect(blocked.attentionLabel, 'Approval needed');
      expect(blocked.projectName, 'Research');
      expect(d.sections[1].items.map((s) => s.session.id), ['live']);
      expect(d.blockedCount, 1);
    },
  );
  test(
    'remote recency is not live-turn authority and orders by last activity',
    () {
      final d = buildHomeDigest(
        sessions: [
          _session('stale', ago: const Duration(hours: 1)),
          _session('remote', ago: const Duration(minutes: 1), active: true),
        ],
        now: _now,
      );
      final items = d.sections.single.items;
      expect(items.map((i) => i.session.id), ['remote', 'stale']);
      expect(items.first.recentlyActive, isTrue);
      expect(items.first.status, HermesStatus.idle);
      expect(d.sections.any((s) => s.kind == HomeSectionKind.running), isFalse);
    },
  );
  test(
    'caps report hidden work and stale attention never manufactures a row',
    () {
      final d = buildHomeDigest(
        sessions: [for (var i = 0; i < 8; i++) _session('b$i')],
        now: _now,
        attention: {
          for (var i = 0; i < 8; i++) 'b$i': 'Approval needed',
          'missing': 'Secret required',
        },
      );
      expect(d.blockedCount, 8);
      expect(d.sections.single.totalCount, 8);
      expect(d.sections.single.items.length, kHomeSectionLimit);
      expect(d.sections.single.overflow, 3);
      expect(
        d.sections.single.items.map((i) => i.session.id),
        isNot(contains('missing')),
      );
      expect(
        buildHomeDigest(
          sessions: [],
          now: _now,
          attention: {'missing': 'Approval'},
        ).isEmpty,
        isTrue,
      );
    },
  );
  testWidgets('NextGen holds loading state until physical first read lands', (
    tester,
  ) async {
    final held = Completer<http.Response>();
    final f = await NgD5SidebarFixture.mount(
      tester,
      waitForInitialRead: false,
      active: MockClient((_) => held.future),
    );
    expect(f.model.loading, isTrue);
    expect(f.model.sessions, isEmpty);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    held.complete(_rows(['Roadmap']));
    await pumpNgD5(tester);
    expect(f.model.loading, isFalse);
    expect(f.model.sessions.single.id, 'Roadmap');
    expect(find.text('Roadmap'), findsOneWidget);
  });
  testWidgets(
    'empty first slice with more pages is not mistaken for empty Home',
    (tester) async {
      var reads = 0;
      final f = await NgD5SidebarFixture.mount(
        tester,
        active: MockClient((_) async {
          reads++;
          return reads == 1
              ? http.Response(
                  '{"data":[{"id":"shell","source":"cron","message_count":0}],"has_more":true}',
                  200,
                )
              : _rows(['Beyond first slice']);
        }),
      );
      expect(reads, 2);
      expect(f.model.sessions.map((s) => s.id), contains('Beyond first slice'));
      expect(find.text('Beyond first slice'), findsOneWidget);
    },
  );
  for (final first in [false, true]) {
    testWidgets(
      '${first ? 'first' : 'later'} failure preserves usable data and retry physically recovers',
      (tester) async {
        var fails = first;
        var reads = 0;
        final f = await NgD5SidebarFixture.mount(
          tester,
          active: MockClient((_) async {
            reads++;
            return fails
                ? http.Response('offline', 503)
                : _rows(['Old blocked']);
          }),
        );
        if (!first) {
          fails = true;
          await f.model.refresh();
          await pumpNgD5(tester);
          expect(find.text('Old blocked'), findsOneWidget);
        }
        expect(f.model.error, contains('503'));
        expect(f.model.loading, isFalse);
        final before = reads;
        fails = false;
        await f.model.refresh();
        await pumpNgD5(tester);
        expect(reads, greaterThan(before));
        expect(f.model.error, isNull);
        expect(find.text('Old blocked'), findsOneWidget);
      },
    );
  }
  testWidgets(
    'refresh keeps old work, queues fresh physical read and ignores disposed completion',
    (tester) async {
      final held = Completer<http.Response>();
      var reads = 0;
      final f = await NgD5SidebarFixture.mount(
        tester,
        active: MockClient((_) async {
          reads++;
          if (reads == 2) return held.future;
          return _rows([reads == 1 ? 'Old blocked' : 'Fresh blocked']);
        }),
      );
      final first = f.model.refresh();
      await pumpNgD5(tester);
      expect(reads, 2);
      expect(find.text('Old blocked'), findsOneWidget);
      final next = f.model.refresh();
      await pumpNgD5(tester);
      expect(reads, 2);
      held.complete(_rows(['Obsolete snapshot']));
      await first;
      await next;
      await pumpNgD5(tester);
      expect(reads, 3);
      expect(find.text('Fresh blocked'), findsOneWidget);
      expect(find.text('Obsolete snapshot'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'actual NextGen attention policy outranks stale running and stale ids cannot add rows',
    (tester) async {
      final f = await NgD5SidebarFixture.mount(
        tester,
        active: MockClient((_) async => _rows(['blocked', 'live'])),
      );
      final blocked = f.model.sessions.first;
      expect(
        f.model.attentionOf(blocked, needsYou: {'blocked', 'missing'}),
        NgChatAttention.waiting,
      );
      expect(f.model.sessions.map((s) => s.id), ['blocked', 'live']);
      expect(f.model.sessions.where((s) => s.id == 'missing'), isEmpty);
      // A server-active hint alone is not a local observed running turn.
      expect(f.gateway.hasRunningChat, isFalse);
    },
  );
  testWidgets('tapping actual NextGen row reports the captured session once', (
    tester,
  ) async {
    final opened = <Session>[];
    await NgD5SidebarFixture.mount(
      tester,
      onOpen: opened.add,
      active: MockClient((_) async => _rows(['Roadmap'])),
    );
    await tester.tap(find.text('Roadmap'));
    await tester.pump();
    expect(opened.map((s) => s.id), ['Roadmap']);
    expect(opened.single.messageCount, 4);
  });
  testWidgets('NextGen calm empty state has no phantom actionable session', (
    tester,
  ) async {
    final f = await NgD5SidebarFixture.mount(
      tester,
      active: MockClient((_) async => _rows([])),
    );
    expect(f.model.loading, isFalse);
    expect(f.model.error, isNull);
    expect(f.model.sessions, isEmpty);
    expect(f.model.unreadCount, 0);
    expect(find.byKey(const Key('ng-session-more-missing')), findsNothing);
  });
  testWidgets(
    'actual NextGen attention row states its reason and outranks recent idle work',
    (tester) async {
      final f = await NgD5SidebarFixture.mount(
        tester,
        active: MockClient((_) async => _rows(['Recent idle', 'Old blocked'])),
      );
      f.gateway.debugRequest(
        GatewayServerRequest.synthetic(
          id: 'approval-home',
          respond: (_) => false,
          method: 'approval',
          params: {'session_id': 'Old blocked', 'command': 'Review deployment'},
        ),
      );
      await pumpNgD5(tester);
      expect(f.gateway.needsYou, contains('Old blocked'));
      expect(
        f.model.attentionOf(f.model.sessions.last),
        NgChatAttention.waiting,
      );
      expect(
        tester.getTopLeft(find.text('Old blocked')).dy,
        lessThan(tester.getTopLeft(find.text('Recent idle')).dy),
        reason:
            'attention-first Home intent must survive the shell replacement',
      );
      expect(find.text('Approval needed'), findsOneWidget);
    },
  );
}
