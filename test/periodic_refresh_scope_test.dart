// Request-level parity: a missing timer is RED, never a zero-traffic success.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d3_root_fixture.dart';

const _interval = Duration(seconds: 10);
Future<void> _ticks(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(_interval);
    await rootFrames(tester);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final filter in ['All', 'Crons']) {
    rootTestWidgets(
      '$filter periodic refresh reads active history without archive paging',
      (tester) async {
        final f = await RootFixture.create(tester);
        f.rows = [
          rootRow('human', 'Human chat'),
          rootRow('cron', 'Cron run', source: 'cron'),
        ];
        await f.mount(tester);
        if (filter == 'Crons') {
          await rootTap(tester, find.widgetWithText(ChoiceChip, 'Crons'));
        }
        final active = f.activeReads.length, archived = f.archiveReads.length;
        await _ticks(tester, 3);
        expect(
          f.activeReads.length,
          active + 3,
          reason:
              'Visible history must catch up even without a socket event; NgSessionsModel has no periodic timer.',
        );
        expect(f.archiveReads.length, archived);
      },
    );
  }
  for (final filter in ['Recent', 'Unassigned']) {
    rootTestWidgets('$filter retains active-only periodic freshness', (
      tester,
    ) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      if (filter == 'Unassigned') {
        await rootDestination(tester, 'More');
        await rootTap(tester, find.byKey(const Key('ng-more-unassigned')));
      } else {
        // Retain the original Recent operation; there is no Recent filter in
        // NgSessionsSidebar (a section heading is not the same operation).
        await rootTap(tester, find.widgetWithText(ChoiceChip, 'Recent'));
      }
      final active = f.activeReads.length, archived = f.archiveReads.length;
      await _ticks(tester, 3);
      expect(f.activeReads.length, greaterThan(active));
      expect(f.archiveReads.length, archived);
    });
  }
  rootTestWidgets('Archived ticks re-read and publish renamed archive rows', (
    tester,
  ) async {
    final f = await RootFixture.create(tester);
    f.archived = [rootRow('old', 'Archived chat', archived: true)];
    await f.mount(tester);
    await rootDestination(tester, 'Archived');
    expect(find.text('Archived chat'), findsOneWidget);
    final reads = f.archiveReads.length;
    f.archived = [rootRow('old', 'Renamed elsewhere', archived: true)];
    await _ticks(tester, 2);
    expect(f.archiveReads.length, reads * 3);
    expect(find.text('Renamed elsewhere'), findsOneWidget);
  });
  rootTestWidgets(
    'active-only refresh preserves server pins and expired Quick archives',
    (tester) async {
      final f = await RootFixture.create(tester);
      final quick = QuickChatStore(f.prefs, connectionId: f.connection.id);
      await quick.record(
        'quick',
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      f.rows = [
        rootRow('human', 'Human chat', pinned: true),
        rootRow('quick', 'Expired quick chat'),
      ];
      f.archived = [rootRow('old', 'Archived chat', archived: true)];
      await f.mount(tester);
      final model = f.model(tester);
      final archiveReads = f.archiveReads.length;
      await model.refresh();
      await rootFrames(tester);
      expect(
        model.isSessionPinned(
          model.sessions.firstWhere((s) => s.id == 'human'),
        ),
        isTrue,
      );
      expect(f.archiveReads.length, archiveReads);
      expect((await quick.load()).archivedAt(DateTime.now()), {'quick'});
      await rootDestination(tester, 'Archived');
      expect(find.text('Archived chat'), findsOneWidget);
      expect(
        find.text('Expired quick chat'),
        findsOneWidget,
        reason: 'NgArchivedPage omits device-local Quick expiry.',
      );
    },
  );
  rootTestWidgets(
    'archive snapshot survives held and failed catch-up with retry',
    (tester) async {
      final f = await RootFixture.create(tester);
      f.archived = [rootRow('old', 'Archived chat', archived: true)];
      await f.mount(tester);
      await rootDestination(tester, 'Archived');
      expect(find.text('Archived chat'), findsOneWidget);
      final before = f.archiveReads.length;
      await rootBack(tester);
      await rootFrames(tester);
      final held = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      f.respond = (r) async {
        if (r.url.queryParameters['archived'] == 'only') {
          await held.future;
          return rootJson({}, 503);
        }
        return null;
      };
      await rootDestination(tester, 'Archived');
      expect(f.archiveReads.length, greaterThan(before));
      expect(find.text('Archived chat'), findsOneWidget);
      held.complete();
      await rootFrames(tester);
      expect(find.text('Archived chat'), findsOneWidget);
      f.respond = null;
      await rootTap(tester, find.text('Retry'));
      expect(find.text('Archived chat'), findsOneWidget);
    },
  );
  rootTestWidgets(
    'opening Archived catches up immediately and unchanged revisit avoids duplicate reads',
    (tester) async {
      final f = await RootFixture.create(tester);
      await f.mount(tester);
      await _ticks(tester, 2);
      f.archived = [rootRow('late', 'Archived while away', archived: true)];
      final before = f.archiveReads.length;
      await rootDestination(tester, 'Archived');
      expect(f.archiveReads.length, greaterThan(before));
      expect(find.text('Archived while away'), findsOneWidget);
      final settled = f.archiveReads.length;
      await rootBack(tester);
      await rootFrames(tester);
      await rootDestination(tester, 'Archived');
      expect(
        f.archiveReads.length,
        settled,
        reason: 'Unchanged archive authority was already current.',
      );
    },
  );
  rootTestWidgets('explicit refresh is active-only and publishes new rows', (
    tester,
  ) async {
    final f = await RootFixture.create(tester);
    await f.mount(tester);
    final before = f.activeReads.length, archives = f.archiveReads.length;
    f.rows.add(rootRow('later', 'Persisted before refresh'));
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator).first)
        .onRefresh();
    await rootFrames(tester);
    await refresh;
    expect(f.activeReads.length, before + 1);
    expect(f.archiveReads.length, archives);
    expect(find.text('Persisted before refresh'), findsWidgets);
  });
  rootTestWidgets('hidden route issues no periodic requests', (tester) async {
    final f = await RootFixture.create(tester);
    await f.mount(tester);
    await rootDestination(tester, 'More');
    expect(find.byType(NgMorePage), findsOneWidget);
    final active = f.activeReads.length, archives = f.archiveReads.length;
    await _ticks(tester, 3);
    expect(f.activeReads.length, active);
    expect(f.archiveReads.length, archives);
  });
  rootTestWidgets(
    'real WS changes refresh visible owner and pause in background',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      var reads = f.activeReads.length;
      f.rows.add(rootRow('fresh', 'Socket announced chat'));
      f.event('sessions.changed', {});
      await rootFrames(tester);
      await tester.pump(const Duration(seconds: 3));
      await rootFrames(tester);
      expect(f.activeReads.length, reads + 1);
      expect(find.text('Socket announced chat'), findsWidgets);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      reads = f.activeReads.length;
      f.event('sessions.changed', {});
      await rootFrames(tester);
      await _ticks(tester, 3);
      expect(f.activeReads.length, reads);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await rootFrames(tester);
      expect(f.activeReads.length, reads + 1);
    },
  );
}
