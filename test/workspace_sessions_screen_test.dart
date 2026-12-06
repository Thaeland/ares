import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/session.dart';
import 'package:hermes_android/core/services/session_search_preferences.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/widgets/session_organisation.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d5_sidebar.dart';
import 'support/ng_migration_d5_chat.dart';
import 'support/ng_migration_d5_pump.dart';

Map<String, dynamic> _row(
  String id,
  String title, {
  String source = 'gateway',
  bool archived = false,
  bool pinned = false,
  bool active = false,
}) => {
  'id': id,
  'title': title,
  'model': 'custom-model',
  'source': source,
  'message_count': 42,
  'is_active': active,
  'preview': 'A preview that stays unchanged',
  'started_at': 1749999000,
  'last_active': 1750000000,
  'ended_at': 1750000001,
  'pinned': pinned,
  'archived': archived,
  'lineage_root_id': 'root-$id',
};
http.Response _json(Object data, {int status = 200}) => http.Response(
  jsonEncode(data),
  status,
  headers: {'content-type': 'application/json'},
);

class _Wire {
  final filed = <String>{'s1'};
  List<Map<String, dynamic>> rows = [
    _row('s1', 'Original title', pinned: true),
    _row('s2', 'Unrelated'),
  ];
  List<Map<String, dynamic>> archives = [
    _row('s9', 'Archived on server', archived: true),
  ];
  final reads = <Uri>[];
  int get listReads => reads.where((u) => u.path.endsWith('/sessions')).length;
  final writes = <http.Request>[];
  final rpcCalls = <(String, Map<String, dynamic>)>[];
  Future<http.Response> Function(http.Request)? onRead;
  Future<http.Response> Function(http.Request)? onWrite;
  late final client = MockClient((r) async {
    if (r.method != 'GET') {
      writes.add(r);
      if (onWrite != null) return onWrite!(r);
      final data = jsonDecode(r.body) as Map;
      for (final row in [...rows, ...archives]) {
        if (r.url.path.endsWith('/${row['id']}')) {
          row.addAll(Map<String, dynamic>.from(data));
        }
      }
      final id = r.url.path.split('/').last;
      final saved = [
        ...rows,
        ...archives,
      ].where((row) => row['id'] == id).firstOrNull;
      return _json({'ok': true, 'session': ?saved});
    }
    reads.add(r.url);
    if (r.url.path.endsWith('/config')) {
      return _json({
        'sessions': {'show_subagents': false},
      });
    }
    if (r.url.path.endsWith('/mutation-snapshot')) {
      return http.Response('route not found', 404);
    }
    if (r.url.path.endsWith('/sessions') ||
        r.url.path.endsWith('/sessions/search')) {
      if (onRead != null) return onRead!(r);
      final archived = r.url.queryParameters['archived'];
      final selected = archived == 'only' ? archives : rows;
      return _json({
        'sessions': selected,
        'data': selected,
        'has_more': false,
        'total': selected.length,
      });
    }
    final id = r.url.path.split('/').last;
    final row = [...rows, ...archives].where((s) => s['id'] == id).firstOrNull;
    if (row != null) return _json({'session': row});
    return _json({'data': [], 'sessions': [], 'config': {}});
  });
  Future<Map<String, dynamic>> rpc(String m, Map<String, dynamic> p) async {
    rpcCalls.add((m, p));
    if (m == 'session.workspace.move') {
      filed.add(p['session_key'] as String);
      return {'ok': true};
    }
    if (m == 'projects.list') {
      return {
        'projects': [
          {
            'id': 'research',
            'name': 'Research',
            'slug': 'research',
            'primary_path': '/srv/research',
          },
        ],
      };
    }
    if (m == 'projects.tree') {
      return {
        'projects': [
          {
            'id': 'research',
            'label': 'Research',
            'path': '/srv/research',
            'sessionIds': filed.toList(),
            'sessionCount': filed.length,
            'previewSessions': [],
          },
        ],
        'scoped_session_ids': filed.toList(),
      };
    }
    return ngD5RpcReply(m, p);
  }

  Future<NgD5SidebarFixture> mount(
    WidgetTester t, {
    ValueChanged<Session>? onOpen,
    bool wait = true,
    bool rest = false,
  }) => NgD5SidebarFixture.mount(
    t,
    active: client,
    rpc: rest ? null : rpc,
    onOpen: onOpen,
    waitForInitialRead: wait,
  );
}

Future<void> _menu(WidgetTester t, String title) async {
  await t.longPress(find.text(title).first);
  await pumpNgD5(t);
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> _rename(WidgetTester t, String title) async {
  await _menu(t, title);
  await t.tap(find.text('Rename').last);
  await pumpNgD5(t);
  await t.pump(const Duration(milliseconds: 400));
  expect(find.byType(AlertDialog), findsOneWidget);
}

Future<void> _submit(WidgetTester t, String title) async {
  await t.enterText(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    ),
    title,
  );
  await t.testTextInput.receiveAction(TextInputAction.done);
  await pumpNgD5(t);
  await t.pump(const Duration(milliseconds: 400));
}

void _metadata(Session actual, Session before) {
  expect(
    (
      actual.id,
      actual.model,
      actual.source,
      actual.messageCount,
      actual.preview,
      actual.startedAt,
      actual.lastActive,
      actual.endedAt,
      actual.pinned,
      actual.archived,
      actual.lineageRootId,
    ),
    (
      before.id,
      before.model,
      before.source,
      before.messageCount,
      before.preview,
      before.startedAt,
      before.lastActive,
      before.endedAt,
      before.pinned,
      before.archived,
      before.lineageRootId,
    ),
  );
}

void main() {
  _archiveParityContracts();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'active NextGen search merges current content hits and ignores superseded replies',
    (tester) async {
      final w = _Wire();
      final opened = <Session>[];
      final f = await w.mount(tester, onOpen: opened.add);
      await (await SessionSearchPreferences.open()).saveMode(
        connectionIdentity: sessionSearchIdentity(f.gateway.connection),
        mode: SessionSearchMode.server,
      );
      final held = Completer<http.Response>();
      var oldEntered = false;
      w.onRead = (r) async {
        final q = r.url.queryParameters['q'];
        if (q == 'old') {
          oldEntered = true;
          return held.future;
        }
        return _json({
          'results': [
            {..._row('s1', 'Sparse title'), 'snippet': 'Excerpt: current'},
          ],
          'q': q,
        });
      };
      final field = find.byKey(const Key('ng-session-search'));
      await pumpNgD5(tester);
      await tester.enterText(field, 'old');
      await tester.pump(const Duration(milliseconds: 310));
      await pumpNgD5(tester);
      expect(oldEntered, isTrue);
      await tester.enterText(field, 'current');
      await tester.pump(const Duration(milliseconds: 310));
      await pumpNgD5(tester);
      held.complete(http.Response('old failure', 503));
      await pumpNgD5(tester);
      expect(find.text('Original title'), findsOneWidget);
      expect(find.text('Sparse title'), findsNothing);
      expect(find.text('Excerpt: current'), findsOneWidget);
      await tester.tap(find.text('Original title'));
      expect(opened.single.id, 's1');
      expect(opened.single.pinned, isTrue);
      await tester.tap(find.byKey(const Key('ng-clear-search')));
      await pumpNgD5(tester);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(f.model.excerpts, isEmpty);
    },
  );
  for (final source in ['cron', 'kanban', 'oneshot', 'subagent']) {
    testWidgets('normal browser excludes $source without starving human rows', (
      tester,
    ) async {
      final w = _Wire();
      w.rows = [
        _row('machine', 'Machine', source: source),
        _row('human', 'Human'),
      ];
      final f = await w.mount(tester);
      expect(f.model.sessions.where(f.model.includesChat).map((s) => s.id), [
        'human',
      ]);
      expect(find.text('Human'), findsOneWidget);
      expect(find.text('Machine'), findsNothing);
    });
  }
  testWidgets(
    'All hides explicit server archive even if a legacy server leaks it',
    (tester) async {
      final w = _Wire();
      w.rows.add(_row('archived', 'Leaked archived', archived: true));
      final f = await w.mount(tester);
      expect(
        f.model.sessions.where(f.model.includesChat).map((s) => s.id),
        isNot(contains('archived')),
      );
      expect(find.text('Leaked archived'), findsNothing);
    },
  );
  testWidgets('NextGen grouped project rows never move pins out of Pinned', (
    tester,
  ) async {
    final w = _Wire();
    final f = await w.mount(tester);
    f.model.group = SessionGroup.project;
    f.model.replace(f.model.sessions.first);
    await pumpNgD5(tester);
    expect(find.text('PINNED'), findsOneWidget);
    expect(find.text('Research'), findsWidgets);
    expect(
      tester.getTopLeft(find.text('Original title')).dy,
      lessThan(tester.getTopLeft(find.text('Unrelated')).dy),
    );
  });
  testWidgets(
    'browser is retained without nested scaffolds and cached rows survive held metadata refresh',
    (tester) async {
      final w = _Wire();
      final f = await w.mount(tester);
      final held = Completer<http.Response>();
      w.onRead = (_) => held.future;
      final read = f.model.refresh();
      await pumpNgD5(tester);
      expect(find.byType(NgSessionsSidebar), findsOneWidget);
      expect(find.byType(Scaffold), findsOneWidget);
      expect(find.text('Original title'), findsOneWidget);
      expect(f.model.loading, isTrue);
      held.complete(
        _json({
          'sessions': [
            _row('s1', 'Fresh full chat'),
            _row('older', 'Older chat'),
          ],
          'has_more': false,
        }),
      );
      await read;
      await pumpNgD5(tester);
      expect(find.text('Older chat'), findsOneWidget);
      expect(find.text('Original title'), findsNothing);
    },
  );
  for (final query in ['Migration', 'Taxes']) {
    testWidgets('server query narrows current browse scope $query', (
      tester,
    ) async {
      final w = _Wire();
      final f = await w.mount(tester);
      await f.model.searchAccess.setServer(true);
      await pumpNgD5(tester);
      expect(f.model.searchAccess.value, isTrue);
      expect(f.model.searchAccess.mode, SessionSearchMode.server);
      w.onRead = (r) async {
        expect(r.url.queryParameters['q'], query);
        return _json({
          'results': [_row('hit', query)],
          'q': query,
        });
      };
      final decoded = await f.gateway.sessionApi.getSessionsPage(title: query);
      expect(
        decoded.sessions.map((s) => s.id),
        ['hit'],
        reason: 'the actual search decoder must accept fixture bytes',
      );
      await tester.enterText(find.byKey(const Key('ng-session-search')), query);
      await tester.pump(const Duration(milliseconds: 310));
      await pumpNgD5(tester);
      expect(
        w.reads.where((u) => u.path.endsWith('/sessions/search')),
        isNotEmpty,
        reason: 'physical search must start before testing hits',
      );
      expect(
        f.model.error,
        isNull,
        reason:
            'the actual browser must accept the same bytes its decoder accepted in preflight',
      );
      expect(f.model.sessions.map((s) => s.id), ['hit']);
      expect(
        find.byWidgetPredicate((w) => w is Text && w.data == query),
        findsOneWidget,
      );
      expect(find.text('Unrelated'), findsNothing);
    });
  }
  testWidgets('Copy session ID copies exact stored identity', (tester) async {
    final w = _Wire();
    await w.mount(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _menu(tester, 'Original title');
    await tester.tap(find.text('Copy session ID'));
    await pumpNgD5(tester);
    expect(copied, 's1');
    expect(w.writes, isEmpty);
  });
  testWidgets('local draft never exposes Copy session ID', (tester) async {
    final w = _Wire();
    w.rows = [_row('local', 'Local draft')];
    final f = await w.mount(tester);
    final row = f.model.sessions.single;
    f.model.replace(
      Session(
        id: row.id,
        title: row.title,
        model: row.model,
        source: row.source,
        messageCount: row.messageCount,
        isActive: row.isActive,
        preview: row.preview,
        startedAt: row.startedAt,
        isLocalDraft: true,
      ),
    );
    await pumpNgD5(tester);
    await _menu(tester, 'Local draft');
    expect(find.text('Copy session ID'), findsNothing);
    expect(w.writes, isEmpty);
  });
  for (final rest in [false, true]) {
    testWidgets(
      '${rest ? 'REST' : 'Dashboard'} rename preserves exact metadata and authoritative saved title',
      (tester) async {
        final w = _Wire();
        final opened = <Session>[];
        final f = await w.mount(tester, rest: rest, onOpen: opened.add);
        final before = f.model.sessions.first;
        w.onWrite = (r) async {
          expect(jsonDecode(r.body), {'title': 'Requested title'});
          w.rows.first['title'] = 'Authoritative title';
          return _json({'session': w.rows.first});
        };
        await _rename(tester, 'Original title');
        await _submit(tester, '  Requested title  ');
        expect(w.writes, hasLength(1));
        expect(find.text('Authoritative title'), findsOneWidget);
        expect(find.text('Original title'), findsNothing);
        await tester.tap(find.text('Authoritative title'));
        _metadata(opened.single, before);
        expect(opened.single.title, 'Authoritative title');
      },
    );
    testWidgets(
      '${rest ? 'REST' : 'Dashboard'} keeps server pin alongside Rename',
      (tester) async {
        final w = _Wire();
        final f = await w.mount(tester, rest: rest);
        await _menu(tester, 'Original title');
        expect(find.text('Rename'), findsOneWidget);
        await tester.tap(find.text('Unpin'));
        await pumpNgD5(tester);
        expect(jsonDecode(w.writes.single.body), {'pinned': false});
        expect(f.model.sessions.first.pinned, isFalse);
        await _menu(tester, 'Original title');
        await tester.tap(find.text('Pin'));
        await pumpNgD5(tester);
        expect(w.writes, hasLength(2));
        expect(f.model.sessions.first.pinned, isTrue);
      },
    );
  }
  for (final intent in ['cancel', 'blank', 'unchanged']) {
    testWidgets('$intent rename never writes', (tester) async {
      final w = _Wire();
      await w.mount(tester);
      await _rename(tester, 'Original title');
      if (intent == 'cancel') {
        await tester.tap(find.text('Cancel'));
        await pumpNgD5(tester);
      } else {
        await _submit(tester, intent == 'blank' ? '   ' : '  Original title  ');
      }
      expect(w.writes, isEmpty);
      expect(find.text('Original title'), findsWidgets);
    });
  }
  testWidgets(
    'failed rename retains old title, exposes localized failure and permits retry',
    (tester) async {
      final w = _Wire();
      await w.mount(tester);
      w.onWrite = (_) async => http.Response('Server rejected rename', 503);
      await _rename(tester, 'Original title');
      await _submit(tester, 'Rejected title');
      expect(w.writes, hasLength(1));
      expect(find.text('Original title'), findsOneWidget);
      expect(find.text('Rejected title'), findsNothing);
      expect(find.textContaining('503'), findsWidgets);
      await _rename(tester, 'Original title');
      await tester.tap(find.text('Cancel'));
      await pumpNgD5(tester);
    },
  );
  testWidgets(
    'late pre-save read cannot revert title or discard fresh row metadata',
    (tester) async {
      final w = _Wire();
      final f = await w.mount(tester);
      final stale = Completer<http.Response>();
      var reads = 0;
      w.onRead = (_) async {
        reads++;
        if (reads == 1) return stale.future;
        return _json({'sessions': w.rows, 'has_more': false});
      };
      final old = f.model.refresh();
      await pumpNgD5(tester);
      await _rename(tester, 'Original title');
      await _submit(tester, 'Saved title');
      expect(w.writes, hasLength(1));
      stale.complete(
        _json({
          'sessions': [
            {..._row('s1', 'Original title'), 'message_count': 99},
            _row('new', 'New unrelated row'),
          ],
          'has_more': false,
        }),
      );
      await old;
      await pumpNgD5(tester);
      expect(find.text('Saved title'), findsOneWidget);
      expect(find.text('Original title'), findsNothing);
      expect(f.model.sessions.first.title, 'Saved title');
      w.rows.first['title'] = 'Later server title';
      await f.model.refresh();
      await pumpNgD5(tester);
      expect(find.text('Later server title'), findsOneWidget);
    },
  );
  testWidgets(
    'held save merges into newest metadata and disables duplicate rename',
    (tester) async {
      final w = _Wire();
      final f = await w.mount(tester);
      final save = Completer<http.Response>();
      w.onWrite = (_) => save.future;
      await _rename(tester, 'Original title');
      await _submit(tester, 'Saved title');
      expect(w.writes, hasLength(1));
      await _menu(tester, 'Original title');
      final option = find.text('Rename').last;
      final list = find.ancestor(of: option, matching: find.byType(ListTile));
      expect(
        tester.widget<ListTile>(list).onTap,
        isNull,
        reason: 'a pending save cannot admit another rename',
      );
      await tester.tapAt(Offset.zero);
      await pumpNgD5(tester);
      w.rows = [
        {..._row('s1', 'Original title'), 'message_count': 99},
        _row('new', 'Added during save'),
      ];
      await f.model.refresh();
      w.rows.first['title'] = 'Saved title';
      save.complete(_json({'session': w.rows.first}));
      await pumpNgD5(tester);
      expect(f.model.sessions.first.messageCount, 99);
      expect(find.text('Saved title'), findsOneWidget);
      expect(find.text('Added during save'), findsOneWidget);
    },
  );
  for (final fails in [false, true]) {
    testWidgets(
      'disposed pending rename ${fails ? 'failure' : 'success'} is safe',
      (tester) async {
        final w = _Wire();
        await w.mount(tester);
        final save = Completer<http.Response>();
        w.onWrite = (_) => save.future;
        await _rename(tester, 'Original title');
        await _submit(tester, 'Requested title');
        expect(w.writes, hasLength(1));
        await tester.pumpWidget(const SizedBox.shrink());
        save.complete(
          fails
              ? http.Response('Late failure', 503)
              : _json({
                  'session': {...w.rows.first, 'title': 'Late success'},
                }),
        );
        await pumpNgD5(tester);
        expect(tester.takeException(), isNull);
        expect(find.byType(AlertDialog), findsNothing);
      },
    );
    testWidgets(
      'disposed queued refresh skips new reads after older load fails=$fails',
      (tester) async {
        final w = _Wire();
        final f = await w.mount(tester);
        final held = Completer<http.Response>();
        var n = 0;
        w.onRead = (_) {
          n++;
          return held.future;
        };
        final first = f.model.refresh();
        final trailing = f.model.refresh();
        await pumpNgD5(tester);
        expect(n, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        f.disposeModel();
        held.complete(
          fails
              ? http.Response('Late load failure', 503)
              : _json({'sessions': w.rows, 'has_more': false}),
        );
        await first;
        await trailing;
        await pumpNgD5(tester);
        expect(n, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('disposed popup teardown never opens a rename dialog or writes', (
    tester,
  ) async {
    final w = _Wire();
    await w.mount(tester);
    await _menu(tester, 'Original title');
    await tester.tap(find.text('Rename'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 400));
    expect(w.writes, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'held explicit refreshes own physical reads and await their completion',
    (tester) async {
      final w = _Wire();
      final f = await w.mount(tester);
      final old = Completer<http.Response>();
      final fresh = Completer<http.Response>();
      var n = 0;
      w.onRead = (_) {
        n++;
        return n == 1 ? old.future : fresh.future;
      };
      final first = f.model.refresh();
      await pumpNgD5(tester);
      final a = f.model.refresh();
      await pumpNgD5(tester);
      final b = f.model.refresh();
      expect(identical(a, b), isFalse);
      var done = false;
      unawaited(a.then((_) => done = true));
      await pumpNgD5(tester);
      expect(n, 3);
      expect(done, isFalse);
      old.complete(
        _json({
          'sessions': [_row('s1', 'Old snapshot')],
          'has_more': false,
        }),
      );
      await pumpNgD5(tester);
      expect(done, isFalse);
      fresh.complete(
        _json({
          'sessions': [_row('s1', 'Confirmed new title')],
          'has_more': false,
        }),
      );
      await first;
      await a;
      await b;
      await pumpNgD5(tester);
      expect(done, isTrue);
      expect(n, 3);
      expect(find.text('Confirmed new title'), findsOneWidget);
    },
  );
  testWidgets(
    'retained model event refresh is debounced, coalesced and background gated',
    (tester) async {
      final w = _Wire();
      final f = await w.mount(tester);
      final initial = w.listReads;
      f.model.paused = true;
      f.gateway.debugEmit(_changed());
      await tester.pump(const Duration(seconds: 10));
      await pumpNgD5(tester);
      expect(w.listReads, initial);
      f.model.paused = false;
      f.gateway.debugEmit(_changed());
      f.gateway.debugEmit(_changed());
      await tester.pump(const Duration(seconds: 6));
      await pumpNgD5(tester);
      expect(w.listReads, initial + 1);
    },
  );
  testWidgets(
    'server archive is separate from active, restore writes exact identity',
    (tester) async {
      final w = _Wire();
      final f = await w.mount(tester);
      final opened = <Session>[];
      await mountNgD5Widget(
        tester,
        f.gateway,
        NgArchivedPage(onOpenSession: opened.add),
      );
      await pumpNgD5(tester);
      expect(find.text('Archived on server'), findsOneWidget);
      expect(find.text('Original title'), findsNothing);
      await tester.tap(find.text('Restore'));
      await pumpNgD5(tester);
      expect(w.writes, hasLength(1));
      expect(w.writes.single.url.path, endsWith('/s9'));
      expect(jsonDecode(w.writes.single.body), {'archived': false});
      expect(find.text('Archived on server'), findsNothing);
    },
  );
  // Missing capabilities stay enabled RED, separately from passing core
  // operations: old archive search/promote, recent-window filtering and filing.
  for (final feature in [
    'Recent',
    'Archived Quick search',
    'Promote to project',
  ]) {
    testWidgets('actual NextGen preserves $feature browser operation', (
      tester,
    ) async {
      final w = _Wire();
      final f = await w.mount(tester);
      if (feature == 'Recent') {
        final chip = find.widgetWithText(ChoiceChip, 'Recent');
        expect(chip, findsOneWidget);
        await tester.tap(chip);
        await pumpNgD5(tester);
        expect(find.text('Unrelated'), findsNothing);
      } else {
        await mountNgD5Widget(
          tester,
          f.gateway,
          NgArchivedPage(onOpenSession: (_) {}),
        );
        await pumpNgD5(tester);
        if (feature == 'Archived Quick search') {
          final field = find.byType(TextField);
          expect(field, findsOneWidget);
          await tester.enterText(field, 'does-not-match');
          await pumpNgD5(tester);
          expect(find.text('Archived on server'), findsNothing);
        } else {
          await tester.tap(find.byTooltip('Promote to project'));
          await pumpNgD5(tester);
          expect(w.rpcCalls.where((c) => c.$1.contains('project')), isNotEmpty);
          expect(find.text('Archived on server'), findsNothing);
        }
      }
    });
  }
  testWidgets(
    'Unassigned excludes filed and machine rows and move removes only captured chat',
    (tester) async {
      final w = _Wire();
      w.rows.add(_row('machine', 'Machine', source: 'cron'));
      final f = await w.mount(tester);
      await mountNgD5Widget(
        tester,
        f.gateway,
        NgUnassignedPage(onOpenSession: (_) {}),
      );
      await pumpNgD5(tester);
      expect(find.text('Original title'), findsNothing);
      expect(find.text('Machine'), findsNothing);
      expect(find.text('Unrelated'), findsOneWidget);
      await tester.tap(find.byTooltip('Move to project'));
      await pumpNgD5(tester);
      await tester.tap(find.text('Research'));
      await pumpNgD5(tester);
      expect(
        w.rpcCalls
            .where((c) => c.$1 == 'session.workspace.move')
            .single
            .$2['session_key'],
        's2',
      );
      expect(find.text('Unrelated'), findsNothing);
    },
  );
  testWidgets(
    'actual sidebar move writes captured stored key and refreshes owning project label',
    (tester) async {
      final w = _Wire();
      final f = await w.mount(tester);
      await _menu(tester, 'Unrelated');
      await tester.tap(find.text('Move to project'));
      await pumpNgD5(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Research').last);
      await pumpNgD5(tester);
      expect(
        w.rpcCalls.where((c) => c.$1 == 'session.workspace.move').single.$2,
        {'session_key': 's2', 'cwd': '/srv/research'},
      );
      expect(w.filed, contains('s2'));
      f.model.details = true;
      f.model.replace(f.model.sessions.last);
      await pumpNgD5(tester);
      final row = find
          .ancestor(of: find.text('Unrelated'), matching: find.byType(Material))
          .first;
      expect(
        find.descendant(of: row, matching: find.textContaining('Research')),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'date grouping retains Today and Earlier ownership instead of a flat recency label',
    (tester) async {
      final w = _Wire();
      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      w.rows = [
        {..._row('today', 'Today chat'), 'last_active': now},
        {
          ..._row('earlier', 'Earlier chat'),
          'last_active': now - 20 * 24 * 60 * 60,
        },
      ];
      await w.mount(tester);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Earlier'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Today chat')).dy,
        lessThan(tester.getTopLeft(find.text('Earlier chat')).dy),
      );
    },
  );
  testWidgets(
    'retained visible browser refreshes on bounded silent interval without an event',
    (tester) async {
      final w = _Wire();
      await w.mount(tester);
      final before = w.listReads;
      await tester.pump(const Duration(seconds: 30));
      await pumpNgD5(tester);
      expect(
        w.listReads,
        greaterThan(before),
        reason:
            'an idle foreground browser must not leave remote activity stale forever',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      final stopped = w.listReads;
      await tester.pump(const Duration(seconds: 30));
      expect(w.listReads, stopped);
    },
  );
}

void _archiveParityContracts() {
  testWidgets(
    'local Quick archive joins server archives without dropping searchable stored chat',
    (tester) async {
      final w = _Wire();
      final f = await w.mount(tester);
      final store = QuickChatStore(
        await SharedPreferences.getInstance(),
        connectionId: f.gateway.connection.id,
      );
      final now = DateTime.now();
      await store.record(
        's2',
        expiresAt: now.subtract(const Duration(hours: 1)),
      );
      expect((await store.load()).archivedAt(now), contains('s2'));
      await mountNgD5Widget(
        tester,
        f.gateway,
        NgArchivedPage(onOpenSession: (_) {}),
      );
      await pumpNgD5(tester);
      expect(find.text('Unrelated'), findsOneWidget);
      expect(find.text('Archived on server'), findsOneWidget);
      final search = find.byType(TextField);
      await tester.enterText(search, 'Unrelated');
      await pumpNgD5(tester);
      expect(
        find.descendant(
          of: find.byType(ListView),
          matching: find.text('Unrelated'),
        ),
        findsOneWidget,
      );
      expect(find.text('Archived on server'), findsNothing);
    },
  );
  testWidgets('archived copy remains renameable without losing archive state', (
    tester,
  ) async {
    final w = _Wire();
    final f = await w.mount(tester);
    await mountNgD5Widget(
      tester,
      f.gateway,
      NgArchivedPage(onOpenSession: (_) {}),
    );
    await pumpNgD5(tester);
    expect(find.text('Archived on server'), findsOneWidget);
    await _menu(tester, 'Archived on server');
    expect(find.text('Rename'), findsOneWidget);
    await tester.tap(find.text('Rename'));
    await pumpNgD5(tester);
    await _submit(tester, 'Archived saved');
    expect(w.archives.single['archived'], isTrue);
    expect(w.archives.single['title'], 'Archived saved');
    expect(find.text('Archived saved'), findsOneWidget);
    expect(find.text('Archived on server'), findsNothing);
  });
}

StreamEvent _changed() => StreamEvent(type: 'sessions.changed', data: {});
