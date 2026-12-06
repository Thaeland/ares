import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d5_sidebar.dart';
import 'support/ng_migration_d5_pump.dart';

Map<String, Object?> _row(
  String id,
  String title, {
  String source = 'gateway',
}) => {
  'id': id,
  'title': title,
  'source': source,
  'message_count': 1,
  'started_at': 1750000000,
};
http.Response _page(List<Map<String, Object?>> rows) =>
    http.Response(jsonEncode({'data': rows, 'has_more': false}), 200);
http.Response _archives() => http.Response('{"sessions":[],"total":0}', 200);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final target in ['Chats', 'Crons']) {
    testWidgets(
      'NextGen $target explicit refresh includes post-gesture physical I/O',
      (tester) async {
        var physicalReads = 0;
        var holdNext = false;
        final held = Completer<http.Response>();
        final entered = Completer<void>();
        var rows = [
          _row('human', 'Original human chat'),
          _row('cron', 'Original cron run', source: 'cron'),
        ];
        List<Map<String, Object?>>? captured;
        addTearDown(() {
          if (!held.isCompleted) held.complete(_page(captured ?? []));
        });
        final fixture = await NgD5SidebarFixture.mount(
          tester,
          active: MockClient((request) async {
            if (request.url.path != '/api/sessions') return _page([]);
            physicalReads++;
            expectSync(request.headers['Authorization'], 'Bearer fixture-key');
            if (holdNext) {
              holdNext = false;
              captured = List.of(rows);
              entered.complete();
              return held.future;
            }
            return _page(rows);
          }),
        );
        expect(physicalReads, 1);
        // NextGen has one retained browser model with scoped filter generations,
        // not separate Classic panes or their five-row preview requests.
        if (target == 'Chats') {
          holdNext = true;
          await _selectFilter(tester, 'Crons');
          await pumpNgD5(tester);
          expect(entered.isCompleted, isTrue);
          await _selectFilter(tester, 'All');
        } else {
          // Start and hold the older All read by an actual Crons→All
          // transition, then select the target while that read is in flight.
          await _selectFilter(tester, 'Crons');
          await pumpNgD5(tester);
          holdNext = true;
          await _selectFilter(tester, 'All');
          await pumpNgD5(tester);
          expect(entered.isCompleted, isTrue);
          await _selectFilter(tester, 'Crons');
        }
        await pumpNgD5(tester);
        final before = physicalReads;
        rows = [
          ...rows,
          _row(
            'new-row',
            'Persisted after old read',
            source: target == 'Crons' ? 'cron' : 'gateway',
          ),
        ];
        final refreshed = tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator))
            .onRefresh();
        await pumpNgD5(tester);
        held.complete(_page(captured!));
        await refreshed;
        await pumpNgD5(tester);
        expect(
          physicalReads,
          greaterThan(before),
          reason: 'the gesture cannot complete on a pre-gesture in-flight read',
        );
        expect(find.text('Persisted after old read'), findsOneWidget);
        expect(fixture.model.error, isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'NextGen active retry does not wait for unrelated archived history',
    (tester) async {
      var recovered = false;
      var activeRequests = 0;
      var archiveRequests = 0;
      final archiveHeld = Completer<http.Response>();
      addTearDown(() {
        if (!archiveHeld.isCompleted) archiveHeld.complete(_archives());
      });
      final fixture = await NgD5SidebarFixture.mount(
        tester,
        active: MockClient((request) async {
          activeRequests++;
          if (!recovered) return http.Response('unavailable', 503);
          return _page([_row('recovered', 'Recovered human chat')]);
        }),
        archived: MockClient((_) {
          archiveRequests++;
          return archiveHeld.future;
        }),
      );
      expect(
        archiveRequests,
        greaterThan(0),
        reason: 'a real retained archive read is held',
      );
      expect(fixture.model.error, contains('503'));
      final before = activeRequests;
      recovered = true;
      // Actual NextGen recovery is pull-to-refresh, not a Classic Retry button.
      final retry = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await pumpNgD5(tester);
      final duringArchiveRead = activeRequests;
      expect(archiveHeld.isCompleted, isFalse);
      expect(find.text('Recovered human chat'), findsOneWidget);
      expect(
        duringArchiveRead,
        greaterThan(before),
        reason:
            'active retry must perform I/O before archived history finishes',
      );
      archiveHeld.complete(_archives());
      await retry;
      await pumpNgD5(tester);
      expect(find.text('Recovered human chat'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _selectFilter(WidgetTester tester, String label) async {
  final chip = find.widgetWithText(ChoiceChip, label);
  await tester.ensureVisible(chip);
  await tester.pump();
  await tester.tap(chip);
}
