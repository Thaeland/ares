// Archive authority, lineage and commit-order safety on actual NextGen routes.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_archive_ledger.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d1_browser.dart';
import 'support/ng_migration_d1_browser_flow.dart';

const _title = 'Reviewed archive conversation';
Session _row(
  String id, {
  String? root,
  bool archived = false,
  double started = 10,
}) => Session(
  id: id,
  title: _title,
  model: 'model',
  source: 'cli',
  messageCount: 2,
  isActive: false,
  preview: 'Rich conversation preview',
  startedAt: started,
  lastActive: started,
  lineageRootId: root,
  archived: archived,
);
Map<String, Object?> _jsonRow(
  bool archived, {
  String id = 'chat',
  String? root,
  double started = 10,
}) => {
  'id': id,
  'title': _title,
  'model': 'model',
  'source': 'cli',
  'message_count': 2,
  'preview': 'Rich conversation preview',
  'started_at': started,
  'last_active': started,
  'archived': archived,
  'is_active': false,
  'lineage_root_id': ?root,
};
http.Response _json(Object data) => http.Response(jsonEncode(data), 200);

class _Server {
  bool archived = false, activeFails = false;
  int reads = 0, archives = 0;
  List<Map<String, Object?>>? activeRows, archivedRows;
  Completer<http.Response>? heldRead, heldWrite;
  final writes = <Map<String, dynamic>>[];
  late final client = MockClient((request) async {
    if (request.url.path == '/') {
      return http.Response(
        'window.__HERMES_SESSION_TOKEN__="fixture-token";',
        200,
      );
    }
    if (request.method == 'PATCH') {
      final body = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      writes.add(body);
      expect(request.url.path, endsWith('/chat'));
      if (heldWrite != null) return heldWrite!.future;
      archived = body['archived'] as bool;
      return _json({'session': _jsonRow(archived)});
    }
    if (request.url.queryParameters['archived'] == 'only') {
      archives++;
      return _json({
        'sessions': archivedRows ?? (archived ? [_jsonRow(true)] : []),
        'total': archivedRows?.length ?? (archived ? 1 : 0),
      });
    }
    if (request.url.path.endsWith('/messages')) {
      return _json({
        'data': [
          {'id': 1, 'role': 'user', 'content': 'Question'},
          {'id': 2, 'role': 'assistant', 'content': 'Answer'},
        ],
      });
    }
    if (request.url.path.endsWith('/chat')) {
      return _json({'session': _jsonRow(archived)});
    }
    reads++;
    final held = heldRead;
    heldRead = null;
    if (held != null) return held.future;
    if (activeFails) {
      return http.Response('{"error":"active unavailable"}', 503);
    }
    return _json({
      'sessions': activeRows ?? (archived ? [] : [_jsonRow(false)]),
      'has_more': false,
    });
  });
  Future<NgD1Browser> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(650, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final browser = await NgD1Browser.create(
      client,
      id: 'archive-review',
      rpc: (m, p) => {'projects': []},
    );
    addTearDown(browser.dispose);
    await browser.mount(tester);
    await ngD1Frames(tester);
    return browser;
  }
}

Future<void> _archivePage(WidgetTester tester, NgD1Browser browser) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await browser.mount(
    tester,
    page: NgArchivedPage(onOpenSession: browser.opened.add),
  );
  await ngD1Frames(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));
  test('canonical rebinding retains the original verified alias', () {
    final original = _row('root-without-lineage');
    final canonical = original.withStoredId('stored-tip');
    expect(canonical.id, 'stored-tip');
    expect(canonical.isLocalDraft, isFalse);
    expect(canonical.lineageRootId, original.id);
    final ledger = SessionArchiveLedger();
    ledger.record(canonical, true);
    expect(ledger.apply([original], 0).single.archived, isTrue);
    ledger.record(canonical, false);
    expect(
      ledger.apply([original.withArchived(true)], 0).single.archived,
      isFalse,
    );
    expect(canonical.preview, original.preview);
    expect(canonical.messageCount, original.messageCount);
  });

  testWidgets(
    'fresh empty archive wins when active authority fails',
    (tester) async {
      final server = _Server()..archived = true;
      final browser = await server.mount(tester);
      await _archivePage(tester, browser);
      expect(find.text(_title), findsOneWidget);
      server.archived = false;
      server.activeFails = true;
      await _archivePage(tester, browser);
      expect(find.text(_title), findsNothing);
      expect(find.text('Nothing archived'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'compression aliases render one newest-tip archive and navigation',
    (tester) async {
      final server = _Server()
        ..activeRows = [_jsonRow(false, id: 'tip-1', root: 'root')]
        ..archivedRows = [
          _jsonRow(true, id: 'tip-2', root: 'root', started: 20),
        ];
      final browser = await server.mount(tester);
      expect(
        find.text(_title),
        findsNothing,
        reason: 'an archived canonical tip suppresses its active lineage alias',
      );
      await _archivePage(tester, browser);
      expect(find.text(_title), findsOneWidget);
      await tester.tap(find.text(_title));
      expect(browser.opened.single.id, 'tip-2');
      await tester.tap(find.text('Restore'));
      await ngD1Frames(tester);
      expect(server.writes.single['archived'], false);
      server.activeRows = [
        _jsonRow(false, id: 'tip-2', root: 'root', started: 20),
      ];
      await browser.mount(tester);
      await ngD1Frames(tester);
      await tester.tap(find.text(_title));
      expect(browser.opened.last.id, 'tip-2');
      expect(browser.opened.last.archived, isFalse);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final unassigned in [false, true]) {
    for (final aliased in [false, true]) {
      testWidgets(
        'NextGen ${unassigned ? 'unassigned' : 'search'} hides archived ${aliased ? 'lineage' : 'exact'} alias',
        (tester) async {
          final server = _Server()
            ..activeRows = [
              _jsonRow(
                false,
                id: aliased ? 'tip-1' : 'chat',
                root: aliased ? 'root' : null,
              ),
            ]
            ..archivedRows = [
              _jsonRow(
                true,
                id: aliased ? 'tip-2' : 'chat',
                root: aliased ? 'root' : null,
                started: 20,
              ),
            ];
          final browser = await server.mount(tester);
          if (unassigned) {
            await browser.mount(
              tester,
              page: NgUnassignedPage(
                onOpenSession: (_) => fail('archived alias actionable'),
              ),
            );
          } else {
            browser.model.search('Reviewed');
          }
          await ngD1Frames(tester);
          expect(find.text(_title), findsNothing);
          expect(browser.opened, isEmpty);
        },
        timeout: const Timeout(Duration(seconds: 45)),
      );
    }
    testWidgets(
      'NextGen ${unassigned ? 'unassigned' : 'search'} refreshes after late chat archive commit',
      (tester) async {
        final server = _Server();
        final gate = Completer<http.Response>();
        server.heldWrite = gate;
        addTearDown(() {
          if (!gate.isCompleted) {
            gate.complete(_json({'session': _jsonRow(true)}));
          }
        });
        final browser = await server.mount(tester);
        if (unassigned) {
          await browser.mount(
            tester,
            page: NgUnassignedPage(onOpenSession: browser.opened.add),
          );
          await ngD1Frames(tester);
        } else {
          browser.model.search('Reviewed');
          await ngD1Frames(tester);
        }
        await tester.tap(find.text(_title));
        await ngD1OpenChat(tester, browser, browser.opened.last);
        await ngD1ChatArchive(tester);
        expect(server.writes, hasLength(1));
        expect(server.writes.single, containsPair('pinned', false));
        await ngD1Pop(tester);
        await ngD1Frames(tester);
        expect(find.text(_title), findsOneWidget);
        final before = server.reads;
        server.archived = true;
        gate.complete(_json({'session': _jsonRow(true)}));
        await ngD1Frames(tester);
        expect(
          server.reads,
          greaterThan(before),
          reason: 'post-commit notification survives a popped chat',
        );
        expect(find.text(_title), findsNothing);
        expect(server.writes, hasLength(1));
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  for (final restoring in [true, false]) {
    testWidgets(
      'old NextGen read preserves ${restoring ? 'restoration' : 'archive'} for new search',
      (tester) async {
        final server = _Server()..archived = restoring;
        final browser = await server.mount(tester);
        final old = Completer<http.Response>();
        server.heldRead = old;
        addTearDown(() {
          if (!old.isCompleted) old.complete(_json({'sessions': []}));
        });
        final read = browser.model.refresh();
        await ngD1Frames(tester);
        if (restoring) {
          await _archivePage(tester, browser);
          await tester.tap(find.text('Restore'));
          await ngD1Frames(tester);
        } else {
          await ngD1RowAction(tester, _title, 'Archive');
        }
        expect(server.archived, !restoring);
        old.complete(
          _json({
            'sessions': restoring ? [] : [_jsonRow(false)],
            'has_more': false,
          }),
        );
        await read;
        await ngD1Frames(tester);
        final before = server.reads;
        await browser.mount(tester);
        await ngD1Frames(tester);
        browser.model.search('Reviewed');
        await ngD1Frames(tester);
        expect(server.reads, greaterThan(before));
        expect(find.text(_title), restoring ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  for (final competing in [false, true]) {
    testWidgets(
      'NextGen archive ownership across ${competing ? 'competing chat action' : 'chat pop before commit'}',
      (tester) async {
        final server = _Server();
        final browser = await server.mount(tester);
        final gate = Completer<http.Response>();
        server.heldWrite = gate;
        addTearDown(() {
          if (!gate.isCompleted) {
            gate.complete(_json({'session': _jsonRow(true)}));
          }
        });
        await ngD1OpenChat(tester, browser, browser.model.sessions.single);
        await ngD1ChatArchive(tester);
        expect(server.writes.map((w) => w['archived']), [true]);
        if (competing) {
          await ngD1ChatArchive(tester);
          expect(server.writes, hasLength(1));
        }
        await ngD1Pop(tester);
        await ngD1Frames(tester);
        server.archived = true;
        gate.complete(_json({'session': _jsonRow(true)}));
        await ngD1Frames(tester);
        expect(
          find.text(_title),
          findsNothing,
          reason:
              'archive commit belongs to retained browser, not disposed view',
        );
        server.heldWrite = null;
        await _archivePage(tester, browser);
        expect(find.text(_title), findsOneWidget);
        await tester.tap(find.text('Restore'));
        await ngD1Frames(tester);
        expect(server.writes.map((w) => w['archived']), [true, false]);
        await browser.mount(tester);
        await ngD1Frames(tester);
        expect(find.text(_title), findsOneWidget);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
