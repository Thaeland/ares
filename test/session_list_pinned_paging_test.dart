// Stock pin back-fill, exhaustion and generation safety on actual NextGen.
import 'dart:async';
import 'dart:convert';
import 'package:hermes_android/core/models/connection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d1_browser.dart';

const _now = 1750000000.0;

Map<String, dynamic> _windowRow(int index) => {
  'id': 'w$index',
  'title': 'Window chat $index',
  'model': 'gpt-oss-20b',
  'source': 'gateway',
  'message_count': 2,
  'preview': 'hello',
  'started_at': _now - index,
  'last_active': _now - index,
};

/// A pinned row: newest activity so it sorts to the top of every rendered
/// list, and `pinned: true` so the stock back-fill semantics apply.
Map<String, dynamic> _pinnedRow(String id) => {
  'id': id,
  'title': 'Pinned chat',
  'model': 'gpt-oss-20b',
  'source': 'gateway',
  'message_count': 2,
  'preview': 'pinned preview',
  'started_at': _now + 1000,
  'last_active': _now + 1000,
  'pinned': true,
};

/// Fake of the stock `GET /api/sessions` paging contract:
/// - serves `limit` window rows for the requested offset,
/// - APPENDS the pinned rows beyond `limit` (back-fill),
/// - repeats the pins on EVERY page,
/// - `has_more` is decided by the window rows only (pins don't count):
///   `has_more = (non-pinned rows in the combined response) >= limit`.
///
/// Records every paged offset so the test can assert the client advanced
/// by the REQUESTED window rather than the returned row count.
class _PinnedBackfillClient extends http.BaseClient {
  _PinnedBackfillClient({
    required this.totalWindow,
    required this.pinnedIds,
    this.pinnedWindowIndexes = const {},
    this.pinnedWindowRanges = const [],
  });

  final int totalWindow;
  final List<String> pinnedIds;

  /// Window indices that are THEMSELVES pinned — the case the reviewer
  /// flagged: a pin that already sits inside the base window makes the
  /// non-pinned count fall below `limit`, so the server reports
  /// has_more=false even while rows exist past the offset.
  final Set<int> pinnedWindowIndexes;

  /// Inclusive [start, end] window-index ranges that are THEMSELVES
  /// pinned — the full reviewer reproduction: a later base window made
  /// ENTIRELY of pins contributes zero unseen ids while unseen non-pinned
  /// rows still sit at a further offset.
  final List<List<int>> pinnedWindowRanges;

  final List<String> requestedOffsets = [];

  bool _isPinnedWindowIndex(int i) =>
      pinnedWindowIndexes.contains(i) ||
      pinnedWindowRanges.any((r) => i >= r[0] && i <= r[1]);

  http.StreamedResponse _json(Map<String, dynamic> body, {int status = 200}) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url;
    if (uri.path.endsWith('/health')) {
      return _json({'status': 'ok'});
    }
    if (uri.path.endsWith('/api/sessions')) {
      final offsetParam = uri.queryParameters['offset'];
      if (offsetParam == null) {
        // Health-check auth confirmation: no paging params, answer empty.
        return _json({'object': 'list', 'data': [], 'has_more': false});
      }
      final offset = int.parse(offsetParam);
      requestedOffsets.add(offsetParam);
      final limit = int.tryParse(uri.queryParameters['limit'] ?? '') ?? 50;
      final windowRows = [
        for (var i = offset; i < offset + limit && i < totalWindow; i++)
          if (_isPinnedWindowIndex(i)) _pinnedRow('w$i') else _windowRow(i),
      ];
      // Back-fill: stock appends EVERY pinned row the window missed
      // (external pins AND pinned window rows outside the current
      // window), deduped against the window.
      final windowIds = windowRows.map((r) => r['id']).toSet();
      final allPinned = [
        ...pinnedIds.map(_pinnedRow),
        for (var i = 0; i < totalWindow; i++)
          if (_isPinnedWindowIndex(i)) _pinnedRow('w$i'),
      ];
      final seenBackfill = <String>{};
      final backfill = allPinned
          .where(
            (r) => !windowIds.contains(r['id']) && seenBackfill.add(r['id']!),
          )
          .toList();
      // Pins lead the payload so they always render in the viewport; the
      // stock gateway repeats them on every page.
      final rows = [...backfill, ...windowRows];
      // The stock computation: only non-pinned rows decide has_more
      // (api_server.py: windowed = sum(not pinned); has_more = windowed
      // >= limit). A pinned-in-window row drops the count below limit.
      final windowed = rows.where((r) => r['pinned'] != true).length;
      return _json({
        'object': 'list',
        'data': rows,
        'limit': limit,
        'offset': offset,
        'has_more': windowed >= limit,
      });
    }
    return _json({'error': 'unexpected request ${uri.path}'}, status: 404);
  }
}

Map<String, dynamic> _namedRow(
  String id,
  String title, {
  bool pinned = false,
}) => {
  'id': id,
  'title': title,
  'model': 'gpt-oss-20b',
  'source': 'gateway',
  'message_count': 2,
  'preview': title,
  'started_at': _now,
  'last_active': _now,
  if (pinned) 'pinned': true,
};

class _StaleGenerationClient extends http.BaseClient {
  final offsets = <int>[];
  final entered = Completer<void>();
  final release = Completer<void>();
  int zeros = 0;
  int continuations = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/api/sessions')) {
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 404);
    }
    final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
    offsets.add(offset);
    List<Map<String, dynamic>> rows;
    if (offset == 0) {
      zeros++;
      rows = [
        for (var i = 0; i < 60; i++)
          _namedRow(
            '${zeros == 1 ? 'old' : 'fresh'}-$i',
            '${zeros == 1 ? 'Old' : 'Fresh'} $i',
          ),
      ];
    } else if (++continuations == 1) {
      entered.complete();
      await release.future;
      rows = [
        for (var i = 0; i < 120; i++)
          _namedRow('stale-pin-$i', 'Stale pin $i', pinned: true),
      ];
    } else {
      rows = [];
    }
    return http.StreamedResponse(
      Stream.value(
        utf8.encode(
          jsonEncode({
            'data': rows,
            'limit': 60,
            'offset': offset,
            'has_more': rows.isNotEmpty,
          }),
        ),
      ),
      200,
    );
  }
}

Future<void> _exhaust(NgD1Browser browser) async {
  for (var i = 0; i < 20 && browser.model.hasMore; i++) {
    await browser.model.loadMore();
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final docked in [false, true]) {
    for (final pinInside in [false, true]) {
      testWidgets(
        'NextGen ${docked ? 'docked' : 'drawer'} requested windows and unique pins; pinInside=$pinInside',
        (tester) async {
          final fake = _PinnedBackfillClient(
            totalWindow: 90,
            pinnedIds: ['pin-a', 'pin-b'],
            pinnedWindowIndexes: pinInside ? {10} : {},
          );
          final browser = await NgD1Browser.create(
            fake,
            connection: SavedConnection(
              id: 'paging',
              label: 'Paging',
              host: 'fixture',
              port: 8642,
              apiKey: 'fixture',
            ),
          );
          addTearDown(browser.dispose);
          await browser.model.refresh();
          await _exhaust(browser);
          expect(
            fake.requestedOffsets,
            contains('60'),
            reason: 'pins do not contribute to a requested base window',
          );
          expect(
            fake.requestedOffsets.every(
              (offset) => int.parse(offset) % 60 == 0,
            ),
            isTrue,
          );
          final ids = browser.model.sessions.map((s) => s.id).toList();
          expect(ids.toSet(), {
            for (var i = 0; i < 90; i++) 'w$i',
            'pin-a',
            'pin-b',
          });
          expect(ids, hasLength(ids.toSet().length));
          expect(
            browser.model.sessions.where((s) => s.id == 'pin-a').single.pinned,
            isTrue,
          );
          await browser.mount(tester, docked: docked);
          await tester.pump();
          expect(find.text('Pinned chat'), findsWidgets);
          await tester.scrollUntilVisible(
            find.text('Window chat 89'),
            500,
            scrollable: find.byType(Scrollable).first,
            maxScrolls: 60,
          );
          expect(find.text('Window chat 89'), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        timeout: const Timeout(Duration(seconds: 45)),
      );
    }
  }
  testWidgets(
    'a pin inside a later NextGen page cannot truncate subsequent non-pinned rows',
    (tester) async {
      final fake = _PinnedBackfillClient(
        totalWindow: 150,
        pinnedIds: ['pin-a'],
        pinnedWindowIndexes: {65},
      );
      final browser = await NgD1Browser.create(
        fake,
        connection: SavedConnection(
          id: 'paging',
          label: 'Paging',
          host: 'fixture',
          port: 8642,
          apiKey: 'fixture',
        ),
      );
      addTearDown(browser.dispose);
      await browser.model.refresh();
      await _exhaust(browser);
      expect(fake.requestedOffsets, contains('120'));
      expect(
        browser.model.sessions.map((s) => s.id),
        containsAll([for (var i = 0; i < 150; i++) 'w$i']),
      );
      expect(
        browser.model.sessions.map((s) => s.id).toSet(),
        hasLength(browser.model.sessions.length),
      );
      await browser.mount(tester);
      await tester.scrollUntilVisible(
        find.text('Window chat 149'),
        500,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 80,
      );
      expect(find.text('Window chat 149'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'pin-only base window cannot stop NextGen paging or prune legacy assignments',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'chat_spaces_v1_paging-pinonly',
        jsonEncode({
          'spaces': [
            {'id': 'sp1', 'name': 'Work', 'created_at': 1},
          ],
          'assignments': {'w120': 'sp1', 'gone': 'sp1'},
        }),
      );
      final fake = _PinnedBackfillClient(
        totalWindow: 180,
        pinnedIds: [],
        pinnedWindowRanges: [
          [60, 119],
        ],
      );
      final browser = await NgD1Browser.create(
        fake,
        connection: SavedConnection(
          id: 'paging-pinonly',
          label: 'Paging',
          host: 'fixture',
          port: 8642,
          apiKey: 'fixture',
        ),
      );
      addTearDown(browser.dispose);
      await browser.model.refresh();
      await _exhaust(browser);
      expect(fake.requestedOffsets, containsAll(['60', '120']));
      expect(browser.model.sessions.map((s) => s.id), contains('w179'));
      final stored =
          jsonDecode(prefs.getString('chat_spaces_v1_paging-pinonly')!) as Map;
      expect(
        stored['assignments'],
        {'w120': 'sp1', 'gone': 'sp1'},
        reason: 'absence from live OFFSET scans never proves deletion',
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'stale load-more cannot add pins or mutate refreshed exhaustion authority',
    (tester) async {
      final fake = _StaleGenerationClient();
      final browser = await NgD1Browser.create(
        fake,
        connection: SavedConnection(
          id: 'paging',
          label: 'Paging',
          host: 'fixture',
          port: 8642,
          apiKey: 'fixture',
        ),
      );
      addTearDown(browser.dispose);
      await browser.model.refresh();
      final old = browser.model.loadMore();
      await tester.pump();
      await fake.entered.future;
      expect(fake.offsets, [0, 60]);
      await browser.model.refresh();
      expect(fake.offsets, [0, 60, 0]);
      expect(browser.model.sessions.map((s) => s.id), contains('fresh-0'));
      fake.release.complete();
      await old;
      expect(
        browser.model.sessions.any(
          (s) => s.id.startsWith('stale-pin') || s.id.startsWith('old-'),
        ),
        isFalse,
      );
      await browser.model.loadMore();
      expect(fake.offsets, [0, 60, 0, 60]);
      await browser.model.loadMore();
      expect(fake.offsets, [0, 60, 0, 60]);
      expect(browser.model.hasMore, isFalse);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
