// ActivityPane was removed. Keep its authoritative decision utility and real
// NextGen request ownership; do not substitute analytics for operational work.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/gateway_turn_contract.dart';
import 'package:hermes_android/core/services/gateway_turn_journal.dart';
import 'package:hermes_android/core/services/gateway_turn_recovery.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'package:hermes_android/core/utils/activity_feed.dart';
import 'package:hermes_android/core/utils/operational_activity_feed.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d3_root_fixture.dart';

final _now = DateTime.utc(2026, 8, 28, 12);
GatewayTurnJournalBinding _binding(String id) => GatewayTurnJournalBinding(
  connectionId: 'owner',
  endpointDigest: 'a' * 64,
  localSessionId: id,
  mobileSessionId: '11111111-1111-4111-8111-111111111111',
  storedSessionId: 'stored-$id',
  bindingVersion: 1,
  updatedAtEpochMs: _now.millisecondsSinceEpoch,
);
GatewayTurnJournalEntry _entry(
  GatewayTurnJournalBinding b,
  int i,
  GatewayRecoveryTurnStatus status,
) => GatewayTurnJournalEntry(
  bindingIdentity: b.bindingIdentity,
  clientTurnId: '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
  turnId: 'server-$i',
  status: status,
  lastSeq: 3,
  eventPayloadBytes: 0,
  terminalEventRecorded: status.isTerminal,
  terminalResult: status == GatewayRecoveryTurnStatus.completed
      ? GatewayTurnTerminalResult(
          messageId: 'message-$i',
          assistantText: 'Done.',
        )
      : null,
  ackUncertain: false,
  updatedAtEpochMs: _now
      .subtract(const Duration(minutes: 7))
      .millisecondsSinceEpoch,
);
ActivityFeed _feed(
  List<GatewayTurnJournalBinding> bindings,
  List<GatewayTurnJournalEntry> entries, {
  int limit = 20,
  Map<String, String> titles = const {},
}) => buildActivityFeed(
  snapshot: GatewayTurnJournalSnapshot(bindings: bindings, entries: entries),
  now: _now,
  connectionId: 'owner',
  endpointDigest: 'a' * 64,
  sessionTitles: titles,
  groupLimit: limit,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'authoritative feed preserves attention order, labels, timestamps and untitled turns',
    () {
      final b = _binding('ghost');
      final feed = _feed(
        [b],
        [
          _entry(b, 4, GatewayRecoveryTurnStatus.completed),
          _entry(b, 1, GatewayRecoveryTurnStatus.failed),
          _entry(b, 2, GatewayRecoveryTurnStatus.running),
          _entry(b, 3, GatewayRecoveryTurnStatus.waitingInput),
        ],
      );
      expect(feed.groups.map((g) => g.kind), [
        ActivityGroupKind.needsYou,
        ActivityGroupKind.running,
        ActivityGroupKind.failed,
        ActivityGroupKind.completed,
      ]);
      final item = feed.groups.first.items.single;
      expect(item.sessionId, 'ghost');
      expect(item.title, isNull);
      expect(item.label, 'Waiting for your input');
      expect(_now.difference(item.updatedAt), const Duration(minutes: 7));
      expect(feed.blockedCount, 1);
      expect(feed.runningCount, 1);
    },
  );
  test('capped group keeps uncapped badge count and hidden-row count', () {
    final b = _binding('known');
    final feed = _feed(
      [b],
      List.generate(
        4,
        (i) => _entry(b, i, GatewayRecoveryTurnStatus.waitingInput),
      ),
      limit: 1,
      titles: {'known': 'Approve deployment'},
    );
    expect(feed.groups.single.items.single.title, 'Approve deployment');
    expect(feed.groups.single.overflow, 3);
    expect(feed.blockedCount, 4);
  });
  test('empty, partial and stale feed are distinct contracts', () async {
    final empty = _feed([], []);
    expect(empty.isEmpty, isTrue);
    expect(empty.isPartial, isFalse);
    expect(empty.isStale, isFalse);
    const partial = ActivityFeed(
      groups: [],
      blockedCount: 0,
      runningCount: 0,
      isPartial: true,
    );
    const stale = ActivityFeed(
      groups: [],
      blockedCount: 0,
      runningCount: 0,
      isStale: true,
    );
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    final projectedPartial = buildOperationalActivityFeed(
      journalFeed: partial,
      records: [],
      sessions: [],
      now: _now,
      l10n: l10n,
    );
    final projectedStale = buildOperationalActivityFeed(
      journalFeed: stale,
      records: [],
      sessions: [],
      now: _now,
      l10n: l10n,
    );
    expect(projectedPartial.isPartial, isTrue);
    expect(projectedStale.isStale, isTrue);
    // Presentation of these states has no surviving operational root surface;
    // the enabled root test below requires that missing operation.
  });
  rootTestWidgets(
    'real WS approval updates owner attention without session-list I/O and answers once',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      await rootTap(tester, find.text('Roadmap slice'));
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.storedId, 's1');
      expect(f.calls('session.resume').single['params']['session_id'], 's1');
      final reads = f.activeReads.length;
      f.request('approval-1', 'approval', {
        'session_id': chat.runtimeId,
        'command': 'private command',
      });
      await rootFrames(tester);
      expect(f.gateway.needsYou, contains('s1'));
      expect(chat.request?.request.id, 'approval-1');
      expect(f.activeReads.length, reads);
      expect(chat.answerApproval('deny'), isTrue);
      await rootFrames(tester);
      expect(f.answers.where((r) => r['id'] == 'approval-1').single['result'], {
        'choice': 'deny',
      });
      expect(f.gateway.needsYou, isNot(contains('s1')));
      expect(chat.answerApproval('deny'), isFalse);
      expect(f.calls('prompt.submit'), isEmpty);
    },
  );
  rootTestWidgets(
    'held refresh queues one trailing physical read and publishes the fresh row',
    (tester) async {
      final f = await RootFixture.create(tester);
      await f.mount(tester);
      final model = f.model(tester);
      final held = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      var reads = 0;
      f.respond = (r) async {
        if (!r.url.path.endsWith('/sessions')) return null;
        if (++reads == 1) {
          await held.future;
          return rootPage([rootRow('s1', 'Old state')]);
        }
        return rootPage([rootRow('s1', 'Finished')]);
      };
      final first = model.refresh();
      await rootFrames(tester);
      final second = model.refresh();
      held.complete();
      await rootFrames(tester);
      await Future.wait([first, second]);
      expect(reads, 2);
      expect(model.sessions.single.title, 'Finished');
      expect(find.text('Old state'), findsNothing);
    },
  );
  rootTestWidgets(
    'root Activity operation opens the operational turn and preserves private request isolation',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      await rootTap(tester, find.text('Roadmap slice'));
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      f.request('blocked', 'approval', {
        'session_id': chat.runtimeId,
        'command': 'private command',
      });
      await rootFrames(tester);
      final reads = f.activeReads.length;
      await rootOperationalActivity(tester);
      // NgMainPage currently routes /activity to usage analytics. No invented
      // Activity widget: retain the actual intended open-row operation downstream.
      await rootTap(tester, find.text('Roadmap slice'));
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat,
        same(chat),
      );
      expect(f.activeReads.length, reads);
      expect(chat.request?.request.id, 'blocked');
      expect(f.answers, isEmpty);
    },
  );
  for (final inbox in [false, true]) {
    rootTestWidgets(
      '${inbox ? 'Inbox' : 'Activity'} has a real refresh operation and never calls empty analytics an exhaustive verdict',
      (tester) async {
        final f = await RootFixture.create(tester);
        await f.mount(tester);
        if (inbox) {
          await rootTap(tester, find.byTooltip('Open inbox (0)'));
        } else {
          await rootOperationalActivity(tester);
        }
        final before = f.activeReads.length;
        f.respond = (r) async =>
            r.url.path.endsWith('/sessions') ? rootJson({}, 503) : null;
        final refresh = tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator).last)
            .onRefresh();
        await rootFrames(tester);
        await refresh;
        expect(f.activeReads.length, greaterThan(before));
        expect(find.text('Inbox is clear'), findsNothing);
        expect(find.text('No recent activity'), findsNothing);
        expect(find.text('Could not read activity'), findsOneWidget);
        f.respond = null;
        await rootTap(tester, find.text('Retry'));
        expect(find.text('Roadmap slice'), findsOneWidget);
      },
    );
  }
  rootTestWidgets(
    'REST metadata remains Recently updated, never fabricated Running or Completed',
    (tester) async {
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester);
      final model = f.model(tester);
      final feed = buildOperationalActivityFeed(
        journalFeed: _feed([], []),
        records: [],
        sessions: model.sessions,
        now: _now,
        l10n: await AppLocalizations.delegate.load(const Locale('en')),
      );
      expect(feed.groups.single.kind, ActivityGroupKind.recentlyUpdated);
      expect(feed.groups.single.items.single.title, 'Roadmap slice');
      expect(feed.runningCount, 0);
      expect(feed.blockedCount, 0);
      expect(f.activeReads.first.headers['authorization'], 'Bearer root-key');
      await rootOperationalActivity(tester);
      await rootTap(tester, find.text('Roadmap slice'));
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
        's1',
      );
    },
  );
  rootTestWidgets(
    'local WS observation cannot replace a queued manual physical refresh',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      final held = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      var reads = 0;
      f.respond = (r) async {
        if (!r.url.path.endsWith('/sessions')) return null;
        if (++reads == 1) {
          await held.future;
          return rootPage([rootRow('s1', 'Old state')]);
        }
        return rootPage([rootRow('s1', 'Fresh state')]);
      };
      final model = f.model(tester);
      final first = model.refresh();
      await rootFrames(tester);
      final manual = model.refresh();
      f.request('local-observation', 'approval', {
        'session_id': 's1',
        'command': 'private command',
      });
      await rootFrames(tester);
      held.complete();
      await rootFrames(tester);
      await Future.wait([first, manual]);
      expect(reads, 2);
      expect(model.sessions.single.title, 'Fresh state');
      expect(f.gateway.needsYou, {'s1'});
      expect(f.answers, isEmpty);
    },
  );
  for (final hide in ['More destination', 'covering route', 'background']) {
    rootTestWidgets(
      'operational Activity polling pauses during $hide and refreshes on return',
      (tester) async {
        final f = await RootFixture.create(tester);
        await f.mount(tester);
        await rootOperationalActivity(tester);
        // This must be the operational route's refresh, never the offstage
        // sidebar's refresh or Insights analytics loader.
        final refresh = find.byType(RefreshIndicator);
        expect(
          refresh,
          findsOneWidget,
          reason:
              'No operational Activity refresh path exists in NgMainPage._onPendingDeepLink.',
        );
        final before = f.activeReads.length;
        await tester.pump(const Duration(seconds: 10));
        await rootFrames(tester);
        expect(f.activeReads.length, before + 1);
        final navigator = Navigator.of(tester.element(refresh));
        if (hide == 'background') {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
        } else if (hide == 'More destination') {
          HermesDeepLinkService.shared.pendingLink.value =
              const HermesDeepLink.open('/more');
          await rootFrames(tester);
        } else {
          unawaited(
            navigator.push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Cover')),
              ),
            ),
          );
          await rootFrames(tester);
        }
        final paused = f.activeReads.length;
        await tester.pump(const Duration(seconds: 30));
        await rootFrames(tester);
        expect(f.activeReads.length, paused);
        if (hide == 'background') {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        } else {
          navigator.pop();
        }
        await rootFrames(tester);
        expect(f.activeReads.length, paused + 1);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 30));
        expect(f.activeReads.length, paused + 1);
      },
    );
  }
  rootTestWidgets(
    'operational Activity retains rows behind an offline notice and retries real I/O',
    (tester) async {
      final f = await RootFixture.create(tester);
      await f.mount(tester);
      await rootOperationalActivity(tester);
      expect(find.text('Roadmap slice'), findsOneWidget);
      f.respond = (r) async =>
          r.url.path.endsWith('/sessions') ? rootJson({}, 503) : null;
      final before = f.activeReads.length;
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await rootFrames(tester);
      await refresh;
      expect(f.activeReads.length, greaterThan(before));
      expect(find.text('Roadmap slice'), findsOneWidget);
      expect(
        find.textContaining('Offline', findRichText: true),
        findsOneWidget,
      );
      f.respond = null;
      await rootTap(tester, find.text('Retry'));
      expect(f.activeReads.length, greaterThan(before + 1));
      expect(find.text('Roadmap slice'), findsOneWidget);
    },
  );
  rootTestWidgets(
    'operational Activity never shows an empty verdict while its first session read is held',
    (tester) async {
      final held = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      final f = await RootFixture.create(
        tester,
        respond: (r) async {
          if (!r.url.path.endsWith('/sessions')) return null;
          await held.future;
          return rootPage([rootRow('s1', 'Read completed')]);
        },
      );
      await f.mount(tester);
      await rootOperationalActivity(tester);
      expect(find.text('No recent activity'), findsNothing);
      expect(find.text('Inbox is clear'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      held.complete();
      await rootFrames(tester);
      expect(find.text('Read completed'), findsOneWidget);
      await rootTap(tester, find.text('Read completed'));
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
        's1',
      );
    },
  );
}
