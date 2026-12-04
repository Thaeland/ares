import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/chat_pins.dart';
import 'package:hermes_android/core/services/local_chat_pin_store.dart';
import 'package:hermes_android/core/services/session_search_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_workspace_browser.dart';

const _now = 1750000000.0;

Session _session(
  String id,
  String title, {
  double activity = _now,
  bool pinned = false,
  String? root,
}) => Session(
  id: id,
  title: title,
  model: 'test',
  source: 'gateway',
  messageCount: 1,
  isActive: false,
  preview: '',
  startedAt: activity,
  lastActive: activity,
  pinned: pinned,
  lineageRootId: root,
);

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: const {'content-type': 'application/json'},
);

ApiClient _api(Future<http.Response> Function(http.Request) handler) {
  final client = MockClient(handler);
  addTearDown(client.close);
  return ApiClient(
    baseUrl: 'https://gateway.example',
    apiKey: 'test-key',
    httpClient: client,
  );
}

/// Server-side state shared with "Hermes Desktop": the `pinned` column.
class _Host {
  final rows = <String, Map<String, dynamic>>{};

  /// Rows the dashboard search finds but the first list page does not hold.
  final searchOnly = <String, Map<String, dynamic>>{};
  final requests = <String>[];

  void add(
    String id,
    String title, {
    double activity = _now,
    bool pinned = false,
  }) {
    rows[id] = {
      'id': id,
      'title': title,
      'model': 'test',
      'source': 'gateway',
      'message_count': 1,
      'preview': '',
      'started_at': activity,
      'last_active': activity,
      'pinned': pinned,
    };
  }

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    requests.add(
      '${request.method} $path${request.method == 'PATCH' ? ' ${request.body}' : ''}',
    );
    if (path == '/health') return _json({});
    // The dashboard page the search client reads its session token from.
    if (path == '/') {
      return http.Response(
        '<script>window.__HERMES_SESSION_TOKEN__="fixture-token";</script>',
        200,
      );
    }
    if (path.endsWith('/api/sessions/search')) {
      final query = request.url.queryParameters['q']!.toLowerCase();
      // Like the dashboard's add_lineage_result: no `pinned` on hits.
      return _json({
        'results': [
          for (final row in [...rows.values, ...searchOnly.values])
            if ((row['title'] as String).toLowerCase().contains(query))
              {
                ...row,
                'session_id': row['id'],
                'snippet': 'match',
                'role': 'user',
              }..remove('pinned'),
        ],
      });
    }
    if (path == '/api/sessions') {
      final offset = request.url.queryParameters['offset'];
      final page = offset == null || offset == '0'
          ? rows.values.toList()
          : <Map<String, dynamic>>[];
      return workspacePage(page);
    }
    if (path.endsWith('/mutation-snapshot')) {
      // This fixture models the older dashboard's exact bare PATCH contract.
      return workspaceJson({'detail': 'Not Found'}, 404);
    }
    if (path.startsWith('/api/sessions/')) {
      final id = Uri.decodeComponent(request.url.pathSegments.last);
      final row = rows[id];
      if (row == null) {
        return _json({
          'error': {'code': 'session_not_found'},
        }, 404);
      }
      if (request.method == 'PATCH') {
        row.addAll(jsonDecode(request.body) as Map<String, dynamic>);
      }
      return _json({'session': row});
    }
    return http.Response('unexpected', 404);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ApiClient.setSessionPinned', () {
    for (final pinned in [true, false]) {
      test(
        'PATCHes only `pinned`=$pinned and verifies the read-back',
        () async {
          final requests = <String>[];
          final api = _api((request) async {
            requests.add(
              '${request.method} ${request.url.path} ${request.body}',
            );
            return _json({
              'session': {'id': 'chat/1', 'pinned': pinned},
            });
          });
          expect(
            await api.setSessionPinned(sessionId: 'chat/1', pinned: pinned),
            pinned,
          );
          expect(requests, [
            'PATCH /api/sessions/chat%2F1 ${jsonEncode({'pinned': pinned})}',
            'GET /api/sessions/chat%2F1 ',
          ]);
        },
      );
    }

    test('a mismatched acknowledgement or read-back is not success', () async {
      for (final mismatch in ['patch', 'read']) {
        final api = _api((request) async {
          final stale = (mismatch == 'patch') == (request.method == 'PATCH');
          return _json({
            'session': {'id': 'chat', 'pinned': !stale},
          });
        });
        await expectLater(
          api.setSessionPinned(sessionId: 'chat', pinned: true),
          throwsFormatException,
          reason: mismatch,
        );
      }
      final wrongId = _api(
        (_) async => _json({
          'session': {'id': 'other', 'pinned': true},
        }),
      );
      await expectLater(
        wrongId.setSessionPinned(sessionId: 'chat', pinned: true),
        throwsFormatException,
      );
    });

    test('maps the gateway error codes', () async {
      final old = _api(
        (_) async => _json({
          'error': {'code': 'unsupported_session_field'},
        }, 400),
      );
      await expectLater(
        old.setSessionPinned(sessionId: 'chat', pinned: true),
        throwsA(isA<SyncedPinsUnsupportedException>()),
      );
      final gone = _api(
        (_) async => _json({
          'error': {'code': 'session_not_found'},
        }, 404),
      );
      await expectLater(
        gone.setSessionPinned(sessionId: 'chat', pinned: true),
        throwsA(isA<SessionNotFoundException>()),
      );
      final bare = _api((_) async => http.Response('Not Found', 404));
      await expectLater(
        bare.setSessionPinned(sessionId: 'chat', pinned: true),
        throwsA(isNot(isA<SessionNotFoundException>())),
      );
    });

    test('archiving a pinned chat clears its pin in the same PATCH', () async {
      final bodies = <String>[];
      final api = _api((request) async {
        if (request.method == 'PATCH') bodies.add(request.body);
        return _json({
          'session': {'id': 'chat', 'archived': true, 'pinned': false},
        });
      });
      expect(
        await api.setSessionArchived(
          sessionId: 'chat',
          archived: true,
          clearPin: true,
        ),
        isTrue,
      );
      expect(
        await api.setSessionArchived(sessionId: 'chat', archived: true),
        isTrue,
      );
      expect(bodies, [
        jsonEncode({'archived': true, 'pinned': false}),
        jsonEncode({'archived': true}),
      ]);
    });
  });

  test('archiving clears a pin the caller did not know about', () async {
    final row = <String, dynamic>{
      'id': 'chat',
      'archived': false,
      'pinned': true,
    };
    final requests = <String>[];
    final api = _api((request) async {
      requests.add('${request.method} ${request.body}'.trim());
      if (request.method == 'PATCH') {
        row.addAll(jsonDecode(request.body) as Map<String, dynamic>);
      }
      return _json({'session': row});
    });
    // The caller's row was stale (pinned on Desktop since it was read).
    expect(
      await api.setSessionArchived(sessionId: 'chat', archived: true),
      isTrue,
    );
    expect(row, {'id': 'chat', 'archived': true, 'pinned': false});
    expect(requests, [
      'PATCH {"archived":true}',
      'PATCH {"pinned":false}',
      'GET',
      'GET',
    ]);

    // A gateway without synced pins never receives the field.
    final old = <String, dynamic>{'id': 'chat', 'archived': false};
    final oldBodies = <String>[];
    final oldApi = _api((request) async {
      if (request.method == 'PATCH') {
        oldBodies.add(request.body);
        old.addAll(jsonDecode(request.body) as Map<String, dynamic>);
      }
      return _json({'session': old});
    });
    expect(
      await oldApi.setSessionArchived(sessionId: 'chat', archived: true),
      isTrue,
    );
    expect(oldBodies, [
      jsonEncode({'archived': true}),
    ]);
  });

  test('only payloads that report pinned make the pin state known', () {
    final base = <String, dynamic>{
      'id': 'chat',
      'title': 'Chat',
      'started_at': _now,
    };
    final unknown = Session.fromJson(base);
    expect(unknown.pinKnown, isFalse);
    expect(Session.fromJson({...base, 'pinned': false}).pinKnown, isTrue);
    expect(unknown.withTitle('Renamed').pinKnown, isFalse);
    expect(unknown.withArchived(true).pinKnown, isFalse);
    expect(unknown.withPinned(false).pinKnown, isTrue);
    expect(ConfirmedChatPins().apply(unknown, 0).pinKnown, isFalse);
    final pins = ConfirmedChatPins()..record(unknown, false, 1);
    expect(pins.apply(unknown, 0).pinKnown, isTrue);
  });

  group('ConfirmedChatPins', () {
    test('overrides only reads that began before the confirmed write', () {
      final pins = ConfirmedChatPins();
      final row = _session('tip', 'Chat', root: 'root');
      pins.record(_session('root', 'Chat'), true, 2);
      expect(pins.apply(row, 1).pinned, isTrue, reason: 'stale read');
      expect(pins.apply(row, 2).pinned, isFalse, reason: 'fresh read wins');
      pins.record(row, false, 3);
      expect(pins.apply(row.withPinned(true), 1).pinned, isFalse);
      expect(pins.apply(_session('other', 'Other'), 0).pinned, isFalse);
    });

    test('orders pinned chats first without reordering each group', () {
      expect(
        orderPinnedChatsFirst([
          _session('a', 'a'),
          _session('b', 'b', pinned: true),
          _session('c', 'c'),
          _session('d', 'd', pinned: true),
        ]).map((row) => row.id),
        ['b', 'd', 'a', 'c'],
      );
    });
  });

  testWidgets('NextGen orders server pins and fences a held pre-unpin read', (
    tester,
  ) async {
    final host = _Host()
      ..add('recent', 'Recent chat')
      ..add('old', 'Older chat', activity: _now - 86400 * 20, pinned: true);
    final held = workspaceHeld();
    var hold = false;
    final fixture = await WorkspaceFixture.create(
      tester,
      handle: (r) {
        if (hold && r.url.path.endsWith('/api/sessions')) {
          hold = false;
          return held.future;
        }
        return host.handle(r);
      },
      connection: _connection(),
    );
    await fixture.sidebar(tester);
    expect(
      tester.getTopLeft(find.text('Older chat')).dy,
      lessThan(tester.getTopLeft(find.text('Recent chat')).dy),
    );
    // The equivalent NextGen non-All filter must not let a pin bypass it.
    await tester.tap(find.text('Running').first);
    await workspaceFrames(tester);
    expect(find.text('Older chat'), findsNothing);
    await tester.tap(find.text('All').first);
    await workspaceFrames(tester);
    final stale = [
      for (final row in host.rows.values) Map<String, dynamic>.of(row),
    ];
    hold = true;
    final pending = fixture.model.refresh();
    await workspaceFrames(tester);
    await workspaceMenu(tester, 'Older chat', 'Unpin');
    expect(host.rows['old']!['pinned'], isFalse);
    expect(
      fixture.model.sessions.singleWhere((s) => s.id == 'old').pinned,
      isFalse,
    );
    // Observe every publication, including the old read before a trailing read.
    final published = <bool>[];
    fixture.model.addListener(
      () => published.add(
        fixture.model.sessions.firstWhere((s) => s.id == 'old').pinned,
      ),
    );
    held.complete(workspacePage(stale));
    await workspaceFrames(tester);
    await pending;
    expect(
      published,
      everyElement(isFalse),
      reason: 'a confirmed unpin must never flash back',
    );
    host.rows['recent']!['pinned'] = true;
    await fixture.model.refresh();
    await workspaceFrames(tester);
    expect(
      fixture.model.sessions.singleWhere((s) => s.id == 'recent').pinned,
      isTrue,
    );
    await workspaceMenu(tester, 'Recent chat', 'Unpin');
    await workspaceMenu(tester, 'Older chat', 'Pin');
    expect(host.requests.where((r) => r.startsWith('PATCH')), [
      'PATCH /api/sessions/old {"pinned":false}',
      'PATCH /api/sessions/recent {"pinned":false}',
      'PATCH /api/sessions/old {"pinned":true}',
    ]);
  });

  testWidgets(
    'NextGen unknown pin state uses device storage without a server write',
    (tester) async {
      final host = _Host()
        ..add('old', 'Old host chat')
        ..add('quick', 'Quick chat', pinned: true);
      host.rows['old']!.remove('pinned');
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: host.handle,
        connection: _connection(),
      );
      await fixture.sidebar(tester);
      await workspaceMenu(tester, 'Old host chat', 'Pin');
      expect(fixture.model.isPinnedLocally('old'), isTrue);
      expect(host.requests.where((r) => r.startsWith('PATCH')), isEmpty);
      await workspaceMenu(tester, 'Quick chat', 'Unpin');
      expect(host.rows['quick']!['pinned'], isFalse);
      expect(host.requests.where((r) => r.startsWith('PATCH')), [
        'PATCH /api/sessions/quick {"pinned":false}',
      ]);
    },
  );

  testWidgets(
    'NextGen failed server pin keeps content and Retry repeats the intent',
    (tester) async {
      final host = _Host()..add('a', 'Chat A');
      var attempts = 0;
      final fixture = await WorkspaceFixture.create(
        tester,
        connection: _connection(),
        handle: (r) async {
          if (r.method == 'PATCH' && ++attempts == 1) {
            return workspaceJson({'error': 'offline'}, 503);
          }
          return host.handle(r);
        },
      );
      await fixture.sidebar(tester);
      await workspaceMenu(tester, 'Chat A', 'Pin');
      expect(find.text('Chat A'), findsOneWidget);
      expect(fixture.model.sessions.single.pinned, isFalse);
      expect(attempts, 1);
      expect(find.textContaining('offline'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await workspaceFrames(tester);
      expect(attempts, 2);
      expect(host.rows['a']!['pinned'], isTrue);
    },
  );

  testWidgets('NextGen pins and unpins the shared flag across reopen', (
    tester,
  ) async {
    final host = _Host()
      ..add('recent', 'Recent chat')
      ..add('old', 'Older chat', activity: _now - 100);
    final fixture = await WorkspaceFixture.create(
      tester,
      handle: host.handle,
      connection: _connection(),
    );
    await fixture.sidebar(tester);
    expect(
      tester.getTopLeft(find.text('Recent chat')).dy,
      lessThan(tester.getTopLeft(find.text('Older chat')).dy),
    );
    await workspaceMenu(tester, 'Older chat', 'Pin');
    expect(host.rows['old']!['pinned'], isTrue);
    expect(
      host.requests,
      containsAllInOrder([
        'PATCH /api/sessions/old {"pinned":true}',
        'GET /api/sessions/old',
      ]),
    );
    await tester.pumpWidget(const SizedBox());
    final reopened = await WorkspaceFixture.create(
      tester,
      handle: host.handle,
      connection: _connection(),
    );
    await reopened.sidebar(tester);
    expect(
      tester.getTopLeft(find.text('Older chat')).dy,
      lessThan(tester.getTopLeft(find.text('Recent chat')).dy),
    );
    expect(
      await LocalChatPinStore(
        await SharedPreferences.getInstance(),
        connectionId: _connection().id,
      ).load(),
      isEmpty,
    );
    await workspaceMenu(tester, 'Older chat', 'Unpin');
    expect(host.rows['old']!['pinned'], isFalse);
    expect(
      tester.getTopLeft(find.text('Recent chat')).dy,
      lessThan(tester.getTopLeft(find.text('Older chat')).dy),
    );
  });

  testWidgets(
    'NextGen search inherits listed pins and keeps unknown hits local',
    (tester) async {
      final host = _Host()
        ..add('recent', 'Recent chat')
        ..add('old', 'Older chat', activity: _now - 100, pinned: true);
      host.searchOnly['far'] = {
        ...host.rows['recent']!,
        'id': 'far',
        'title': 'Far older chat',
      };
      final prefs = await SessionSearchPreferences.open();
      await prefs.saveMode(
        connectionIdentity: sessionSearchIdentity(_connection()),
        mode: SessionSearchMode.server,
      );
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: host.handle,
        connection: _connection(),
      );
      await fixture.sidebar(tester);
      await tester.enterText(workspaceSearch(), 'older');
      await workspaceFrames(tester);
      expect(
        fixture.model.sessions.singleWhere((s) => s.id == 'old').pinKnown,
        isTrue,
      );
      expect(
        fixture.model.sessions.singleWhere((s) => s.id == 'far').pinKnown,
        isFalse,
      );
      expect(fixture.model.excerpts['old'], 'match');
      await workspaceMenu(tester, 'Older chat', 'Unpin');
      expect(host.rows['old']!['pinned'], isFalse);
      final before = host.requests.where((r) => r.startsWith('PATCH')).length;
      await workspaceMenu(tester, 'Far older chat', 'Pin');
      expect(fixture.model.isPinnedLocally('far'), isTrue);
      expect(host.requests.where((r) => r.startsWith('PATCH')).length, before);
    },
  );

  testWidgets('NextGen refresh adopts a pin made on Desktop without writing', (
    tester,
  ) async {
    final host = _Host()
      ..add('recent', 'Recent chat')
      ..add('old', 'Older chat', activity: _now - 100);
    final fixture = await WorkspaceFixture.create(
      tester,
      handle: host.handle,
      connection: _connection(),
    );
    await fixture.sidebar(tester);
    host.rows['old']!['pinned'] = true;
    await fixture.model.refresh();
    await workspaceFrames(tester);
    expect(
      tester.getTopLeft(find.text('Older chat')).dy,
      lessThan(tester.getTopLeft(find.text('Recent chat')).dy),
    );
    expect(host.requests.where((r) => r.startsWith('PATCH')), isEmpty);
  });

  testWidgets('NextGen migrates older device pins to the supported server', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await LocalChatPinStore(
      prefs,
      connectionId: _connection().id,
    ).setPinned('old', pinned: true);
    final host = _Host()
      ..add('recent', 'Recent chat')
      ..add('old', 'Older chat', activity: _now - 100);
    final fixture = await WorkspaceFixture.create(
      tester,
      handle: host.handle,
      connection: _connection(),
    );
    await fixture.sidebar(tester);
    expect(host.rows['old']!['pinned'], isTrue);
    expect(host.requests, contains('PATCH /api/sessions/old {"pinned":true}'));
    expect(
      await LocalChatPinStore(prefs, connectionId: _connection().id).load(),
      isEmpty,
    );
    expect(
      tester.getTopLeft(find.text('Older chat')).dy,
      lessThan(tester.getTopLeft(find.text('Recent chat')).dy),
    );
  });
  testWidgets('NextGen pinned chats cannot bypass the recent-date filter', (
    tester,
  ) async {
    final host = _Host()
      ..add(
        'recent',
        'Recent chat',
        activity: DateTime.now().millisecondsSinceEpoch / 1000,
      )
      ..add(
        'old',
        'Older chat',
        activity: DateTime.now().millisecondsSinceEpoch / 1000 - 86400 * 20,
        pinned: true,
      );
    final fixture = await WorkspaceFixture.create(
      tester,
      handle: host.handle,
      connection: _connection(),
    );
    await fixture.sidebar(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Recent'));
    await workspaceFrames(tester);
    expect(find.text('Older chat'), findsNothing);
    expect(find.text('Recent chat'), findsOneWidget);
    expect(host.requests.where((r) => r.startsWith('PATCH')), isEmpty);
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await workspaceFrames(tester);
    expect(find.text('Older chat'), findsOneWidget);
    expect(
      fixture.model.sessions.singleWhere((s) => s.id == 'old').pinned,
      isTrue,
    );
  });
}

SavedConnection _connection() => SavedConnection(
  id: 'legacy',
  label: 'Gateway',
  host: 'fixture.test',
  port: 8642,
  apiKey: 'test-key',
  dashboardProxied: true,
);
