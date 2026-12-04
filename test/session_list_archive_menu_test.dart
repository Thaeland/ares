// Archive authority through the production NextGen sidebar and archive page.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
import 'package:hermes_android/core/services/session_search_preferences.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _title = 'Telescope conversation';
const _query = 'telescope';

Session _row(
  String id,
  String title, {
  bool archived = false,
  bool pinned = false,
  String model = 'list-model',
  int messages = 2,
  String preview = 'List preview',
  String? lineage,
}) => Session(
  id: id,
  title: title,
  model: model,
  source: 'api_server',
  messageCount: messages,
  isActive: false,
  preview: preview,
  startedAt: 10,
  lastActive: 19,
  endedAt: 20,
  archived: archived,
  pinned: pinned,
  lineageRootId: lineage,
);

Session _richHit({bool archived = true, bool pinned = true}) => _row(
  'chat-id',
  _title,
  archived: archived,
  pinned: pinned,
  model: 'search-model',
  messages: 9,
  preview: 'Rich search preview',
  lineage: 'lineage-root',
);

SavedConnection _connection(String id) => SavedConnection(
  id: id,
  label: 'Archive fixture',
  host: 'fixture.invalid',
  port: 9119,
  apiKey: '',
  desktopGatewayUrl: 'http://fixture.invalid:9119',
  dashboardProxied: true,
  singleLogin: true,
  signInMethod: 'none',
);

class _ArchiveApi extends DashboardApiClient {
  _ArchiveApi(super.dashboard) : super.withDashboard();

  List<Session> rows = [
    _row('chat-id', _title),
    _row('other-id', 'Other conversation'),
  ];
  List<Session> searchRows = [_richHit()];
  final writes = <(String, bool, bool)>[];
  final pages = <int>[];
  final searchQueries = <String>[];
  int searches = 0;
  Completer<void>? pageGate;
  Completer<void>? archiveGate;
  Object? archiveError;
  Future<SessionListPage> Function(int offset, int request)? page;
  Future<SessionListPage> Function(String query, int request)? search;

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
  }) async {
    if (title != null) {
      searches++;
      searchQueries.add(title);
      if (search != null) return search!(title, searches);
      return SessionListPage(
        sessions: searchRows,
        hasMore: false,
        searchExcerpts: const {'chat-id': 'Initial matching excerpt'},
      );
    }
    pages.add(offset);
    await pageGate?.future;
    if (page != null) return page!(offset, pages.length);
    return SessionListPage(
      sessions: offset == 0 ? rows : const [],
      hasMore: false,
    );
  }

  @override
  Future<bool> setSessionArchived({
    required String sessionId,
    required bool archived,
    bool clearPin = false,
  }) async {
    writes.add((sessionId, archived, clearPin));
    await archiveGate?.future;
    if (archiveError case final error?) throw error;
    rows = archived
        ? rows.where((row) => row.id != sessionId).toList()
        : [
            _richHit(archived: false, pinned: false),
            ...rows.where((row) => row.id != sessionId),
          ];
    searchRows = [
      for (final row in searchRows)
        if (row.id == sessionId)
          row.withArchived(archived).withPinned(clearPin ? false : row.pinned)
        else
          row,
    ];
    return true;
  }
}

class _ArchiveGateway extends NextGenGateway {
  factory _ArchiveGateway(String id) {
    final connection = _connection(id);
    late _ArchiveApi api;
    final dashboard = DashboardClient.fromConnection(
      connection,
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/api/sessions') &&
            request.url.queryParameters['archived'] == 'only') {
          return http.Response(
            jsonEncode({
              'sessions': [
                for (final row in api.searchRows.where((row) => row.archived))
                  {
                    'id': row.id,
                    'title': row.title,
                    'model': row.model,
                    'source': row.source,
                    'message_count': row.messageCount,
                    'preview': row.preview,
                    'started_at': row.startedAt,
                    'last_active': row.lastActive,
                    'ended_at': row.endedAt,
                    'archived': true,
                    'pinned': row.pinned,
                  },
              ],
              'total': api.searchRows.where((row) => row.archived).length,
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    final gateway = _ArchiveGateway._(connection, dashboard);
    api = _ArchiveApi(dashboard);
    gateway.api = api;
    gateway.fixtureApi = api;
    return gateway;
  }

  _ArchiveGateway._(super.connection, DashboardClient dashboard)
    : super(dashboard: dashboard);

  late final _ArchiveApi fixtureApi;
  final socketStub = WsClient('http://fixture.invalid:9119');
  final rewrites = <({String query, String provider, String model})>[];

  @override
  void start() {}

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => socketStub;

  @override
  bool get canRewriteSessionSearch => true;

  @override
  Future<String> rewriteSessionSearch(String query, AiSearchModel model) async {
    rewrites.add((query: query, provider: model.provider, model: model.model));
    return 'telescope optics';
  }
}

class _Harness {
  _Harness(this.gateway, this.model, this.opened);
  final _ArchiveGateway gateway;
  final NgSessionsModel model;
  final List<Session> opened;
  bool _closed = false;

  Future<void> close(WidgetTester tester) async {
    if (_closed) return;
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    model.dispose();
    gateway.dispose();
  }
}

class _LegacyHarness {
  _LegacyHarness(this.gateway, this.model, this.requests);

  final NextGenGateway gateway;
  final NgSessionsModel model;
  final List<http.Request> requests;
  bool _closed = false;

  Future<void> close(WidgetTester tester) async {
    if (_closed) return;
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    model.dispose();
    gateway.dispose();
  }
}

Future<_LegacyHarness> _mountLegacy(
  WidgetTester tester,
  Future<http.Response> Function(http.Request request) respond, {
  String id = 'legacy-archive',
}) async {
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final requests = <http.Request>[];
  final client = MockClient((request) {
    requests.add(request);
    return respond(request);
  });
  final connection = SavedConnection(
    id: id,
    label: 'Legacy REST',
    host: 'fixture.invalid',
    port: 8642,
    apiKey: 'test-key',
    gatewayPrefix: '/mobile',
  );
  final gateway = NextGenGateway(connection, restHttpClient: client);
  final prefs = await SharedPreferences.getInstance();
  NgSessionsModel? model;
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
      home: NgScope(
        connManager: ConnectionManager(prefs),
        gateway: gateway,
        connections: [connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: Builder(
          builder: (context) {
            model ??= NgSessionsModel(NgScope.of(context))
              ..sessions = [_row('chat-id', _title, pinned: true)];
            return Scaffold(
              body: NgSessionsSidebar(
                model: model!,
                currentSessionId: null,
                onOpen: (_) {},
                onNewChat: () {},
                onDestination: (_) {},
                docked: true,
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.pump();
  final harness = _LegacyHarness(gateway, model!, requests);
  addTearDown(() => harness.close(tester));
  return harness;
}

Future<_Harness> _mount(
  WidgetTester tester, {
  String id = 'archive-owner',
  _ArchiveGateway? gateway,
  SessionSearchMode mode = SessionSearchMode.local,
  Widget Function(List<Session> opened)? child,
}) async {
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final owner = gateway ?? _ArchiveGateway(id);
  final prefs = await SharedPreferences.getInstance();
  final searchPreferences = SessionSearchPreferences(prefs);
  await searchPreferences.saveMode(
    connectionIdentity: sessionSearchIdentity(owner.connection),
    mode: mode,
  );
  await searchPreferences.saveAiModel(
    connectionIdentity: sessionSearchIdentity(owner.connection),
    selection: const AiSearchModel(
      provider: 'test-provider',
      model: 'test-small-model',
    ),
  );
  final manager = ConnectionManager(prefs);
  final opened = <Session>[];
  NgSessionsModel? model;
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
      home: NgScope(
        connManager: manager,
        gateway: owner,
        connections: [owner.connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: Builder(
          builder: (context) {
            model ??= NgSessionsModel(NgScope.of(context))
              ..sessions = List.of(owner.fixtureApi.rows);
            return child?.call(opened) ??
                Scaffold(
                  body: NgSessionsSidebar(
                    model: model!,
                    currentSessionId: null,
                    onOpen: opened.add,
                    onNewChat: () {},
                    onDestination: (_) {},
                    docked: true,
                  ),
                );
          },
        ),
      ),
    ),
  );
  await tester.pump();
  final harness = _Harness(owner, model!, opened);
  addTearDown(() => harness.close(tester));
  return harness;
}

Future<void> _confirmArchive(_Harness harness) async {
  final row = harness.model.sessions.singleWhere(
    (session) => session.id == 'chat-id',
  );
  await harness.gateway.sessionApi.setSessionArchived(
    sessionId: row.id,
    archived: true,
    clearPin: true,
  );
  harness.model.remove(row.id);
}

Future<void> _openActions(WidgetTester tester) async {
  await tester.longPress(find.text(_title));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _archive(WidgetTester tester) async {
  await _openActions(tester);
  await tester.tap(find.text('Archive'));
  await tester.pump();
}

Future<void> _search(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('ng-session-search')), _query);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pumpAndSettle();
}

SessionListPage _page(
  List<Session> sessions, {
  bool hasMore = false,
  Map<String, String> excerpts = const {},
}) => SessionListPage(
  sessions: sessions,
  hasMore: hasMore,
  searchExcerpts: excerpts,
);

void _expectRich(Session row, {required bool archived, required bool pinned}) {
  expect(row.id, 'chat-id');
  expect(row.title, _title);
  expect(row.archived, archived);
  expect(row.pinned, pinned);
  expect(row.model, 'search-model');
  expect(row.messageCount, 9);
  expect(row.preview, 'Rich search preview');
  expect(row.lineageRootId, 'lineage-root');
  expect(row.startedAt, 10);
  expect(row.endedAt, 20);
  expect(row.lastActive, 19);
  expect(row.source, 'api_server');
  expect(row.isActive, isFalse);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'legacy REST archive keeps the Bearer owner, exact path and read-back',
    (tester) async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        expect(request.headers['authorization'], 'Bearer test-key');
        expect(request.url.path, '/mobile/api/sessions/chat-id');
        if (request.method == 'PATCH') {
          expect(jsonDecode(request.body), {'archived': true, 'pinned': false});
        } else {
          expect(request.method, 'GET');
        }
        return http.Response(
          jsonEncode({
            'session': {
              'id': 'chat-id',
              'title': _title,
              'model': 'list-model',
              'source': 'api_server',
              'message_count': 2,
              'preview': 'List preview',
              'started_at': 10,
              'last_active': 19,
              'ended_at': 20,
              'archived': true,
              'pinned': false,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final connection = SavedConnection(
        id: 'legacy-archive',
        label: 'Legacy REST',
        host: 'fixture.invalid',
        port: 8642,
        apiKey: 'test-key',
        gatewayPrefix: '/mobile',
      );
      final gateway = NextGenGateway(connection, restHttpClient: client);
      final prefs = await SharedPreferences.getInstance();
      late NgSessionsModel model;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
          home: NgScope(
            connManager: ConnectionManager(prefs),
            gateway: gateway,
            connections: [connection],
            switchTo: (_) async {},
            addGateway: () async {},
            signOut: (_) async {},
            reload: () async {},
            signInAgain: () async {},
            child: Builder(
              builder: (context) {
                model = NgSessionsModel(NgScope.of(context))
                  ..sessions = [_row('chat-id', _title, pinned: true)];
                return Scaffold(
                  body: NgSessionsSidebar(
                    model: model,
                    currentSessionId: null,
                    onOpen: (_) {},
                    onNewChat: () {},
                    onDestination: (_) {},
                    docked: true,
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      var closed = false;
      addTearDown(() async {
        if (closed) return;
        closed = true;
        await tester.pumpWidget(const SizedBox.shrink());
        model.dispose();
        gateway.dispose();
      });
      await _archive(tester);
      await tester.pumpAndSettle();
      expect(requests.map((request) => request.method), ['PATCH', 'GET']);
      expect(find.text(_title), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      model.dispose();
      gateway.dispose();
      closed = true;
    },
  );

  for (final failReadback in [false, true]) {
    testWidgets(
      'legacy REST archive ${failReadback ? 'GET' : 'PATCH'} failure retains '
      'the row and exposes an exact retry',
      (tester) async {
        var patches = 0;
        var reads = 0;
        final h = await _mountLegacy(tester, (request) async {
          expect(request.headers['authorization'], 'Bearer test-key');
          expect(request.url.path, '/mobile/api/sessions/chat-id');
          if (request.method == 'PATCH') {
            patches++;
            expect(jsonDecode(request.body), {
              'archived': true,
              'pinned': false,
            });
            if (!failReadback && patches == 1) {
              return http.Response(
                jsonEncode({'error': 'Rejected'}),
                500,
                headers: {'content-type': 'application/json'},
              );
            }
          } else {
            expect(request.method, 'GET');
            reads++;
            if (failReadback && reads == 1) {
              return http.Response(
                jsonEncode({'error': 'Read-back failed'}),
                500,
                headers: {'content-type': 'application/json'},
              );
            }
          }
          return http.Response(
            jsonEncode({
              'session': {'id': 'chat-id', 'archived': true, 'pinned': false},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }, id: 'legacy-failure-$failReadback');
        await _archive(tester);
        await tester.pumpAndSettle();
        expect(find.text(_title), findsOneWidget);
        expect(find.textContaining('HTTP 500'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(patches, 2);
        expect(reads, failReadback ? 2 : 1);
        expect(find.text(_title), findsNothing);
        await h.close(tester);
      },
    );
  }

  for (final holdReadback in [false, true]) {
    testWidgets('dispose during legacy REST archive '
        '${holdReadback ? 'GET' : 'PATCH'} is silent', (tester) async {
      final held = Completer<http.Response>();
      final h = await _mountLegacy(tester, (request) async {
        expect(request.url.path, '/mobile/api/sessions/chat-id');
        if ((request.method == 'GET') == holdReadback) return held.future;
        return http.Response(
          jsonEncode({
            'session': {'id': 'chat-id', 'archived': true, 'pinned': false},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }, id: 'legacy-dispose-$holdReadback');
      await _archive(tester);
      await tester.pump();
      expect(
        h.requests.map((request) => request.method),
        holdReadback ? ['PATCH', 'GET'] : ['PATCH'],
      );
      await tester.pumpWidget(const SizedBox.shrink());
      held.complete(
        http.Response(
          jsonEncode({
            'session': {'id': 'chat-id', 'archived': true, 'pinned': false},
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await h.close(tester);
    });
  }

  for (final heldRead in ['none', 'older', 'full']) {
    testWidgets(
      'archive restarts physical paging after $heldRead pre-change read',
      (tester) async {
        final gateway = _ArchiveGateway('paging-$heldRead');
        final api = gateway.fixtureApi;
        final oldPage = Completer<SessionListPage>();
        addTearDown(() {
          if (!oldPage.isCompleted) oldPage.complete(_page(const []));
        });
        final before = [_row('chat-id', _title), _row('b', 'Conversation B')];
        final after = [
          _row('b', 'Conversation B'),
          _row('c', 'Conversation C'),
          _row('d', 'Conversation D'),
          _row('e', 'Conversation E'),
        ];
        api.rows = before;
        api.page = (offset, request) async {
          if (request == 1) return _page(before);
          if (request == 2 && heldRead != 'none') return oldPage.future;
          if (api.writes.isEmpty) {
            return _page(offset == 0 ? before : const [], hasMore: true);
          }
          final rows = after.skip(offset).take(2).toList();
          return _page(rows, hasMore: offset + rows.length < after.length);
        };
        final h = await _mount(tester, gateway: gateway);
        await tester.pumpWidget(const SizedBox.shrink());
        h.model.hasMore = true;
        await h.model.loadMore();
        h.model.hasMore = true;
        await tester.pump();

        Future<void>? held;
        if (heldRead == 'older') held = h.model.loadMore();
        if (heldRead == 'full') held = h.model.refresh();
        await tester.pump();
        await _confirmArchive(h);
        expect(api.writes, [('chat-id', true, true)]);
        if (held != null) {
          oldPage.complete(_page(before, hasMore: true));
          for (var frame = 0; frame < 10 && h.model.loading; frame++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(h.model.loading, isFalse);
        }
        await tester.pump();

        final priorReads = List<int>.of(api.pages);
        await h.model.loadMore();
        await tester.pump();
        expect(
          api.pages,
          [...priorReads, 0],
          reason: 'a confirmed archive resets the physical server cursor',
        );
        expect(h.model.sessions.map((row) => row.id), containsAll(['b', 'c']));
        expect(
          h.model.sessions.map((row) => row.id),
          isNot(contains('chat-id')),
        );

        await h.model.loadMore();
        await tester.pump();
        expect(api.pages, [...priorReads, 0, 2]);
        expect(
          h.model.sessions.map((row) => row.id),
          containsAll(['b', 'c', 'd', 'e']),
        );
        await h.close(tester);
      },
    );
  }

  testWidgets(
    'held older page and archived server-pin backfill cannot undo archive',
    (tester) async {
      final gateway = _ArchiveGateway('older-pin-backfill');
      final api = gateway.fixtureApi;
      final oldPage = Completer<SessionListPage>();
      addTearDown(() {
        if (!oldPage.isCompleted) oldPage.complete(_page(const []));
      });
      api.page = (offset, request) async {
        if (request == 1) {
          return _page([
            _row('chat-id', _title),
            _row('other-id', 'Other conversation'),
          ]);
        }
        if (offset == 2) return oldPage.future;
        return _page([
          _row('chat-id', _title),
          _row('other-id', 'Other conversation'),
        ], hasMore: true);
      };
      final h = await _mount(tester, gateway: gateway);
      await tester.pumpWidget(const SizedBox.shrink());
      h.model.hasMore = true;
      await h.model.loadMore();
      h.model.hasMore = true;
      unawaited(h.model.loadMore());
      await tester.pump();
      expect(api.pages, [0, 2]);
      await _confirmArchive(h);
      oldPage.complete(
        _page([
          _row('chat-id', _title),
          _row('older', 'Older conversation'),
          _row(
            'archived-pin',
            'Archived server pin',
            archived: true,
            pinned: true,
          ),
        ]),
      );
      for (var frame = 0; frame < 10 && h.model.loading; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(h.model.loading, isFalse);
      final ids = h.model.sessions.map((row) => row.id);
      expect(ids, isNot(contains('chat-id')));
      expect(ids, isNot(contains('archived-pin')));
      expect(ids, containsAll(['other-id', 'older']));
      await h.close(tester);
    },
  );

  testWidgets('archive waits for transport confirmation before removing row', (
    tester,
  ) async {
    final h = await _mount(tester);
    h.gateway.fixtureApi.archiveGate = Completer<void>();
    await _archive(tester);
    expect(h.gateway.fixtureApi.writes, [('chat-id', true, true)]);
    expect(
      h.model.sessions.where((row) => row.id == 'chat-id'),
      hasLength(1),
      reason: 'no optimistic removal before transport confirmation',
    );
    h.gateway.fixtureApi.archiveGate!.complete();
    await tester.pumpAndSettle();
    expect(h.model.sessions.where((row) => row.id == 'chat-id'), isEmpty);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('Archived'),
      ),
      findsOneWidget,
    );
    await h.close(tester);
  });

  testWidgets('held pre-archive refresh cannot resurrect the archived row', (
    tester,
  ) async {
    final gateway = _ArchiveGateway('held-full-backfill');
    final h = await _mount(tester, gateway: gateway);
    final api = h.gateway.fixtureApi;
    final oldPage = Completer<SessionListPage>();
    addTearDown(() {
      if (!oldPage.isCompleted) oldPage.complete(_page(const []));
    });
    api.page = (offset, request) async {
      if (request == 1) return oldPage.future;
      return _page(offset == 0 ? api.rows : const []);
    };
    final refresh = h.model.refresh();
    await tester.pump();
    await _archive(tester);
    oldPage.complete(
      _page([
        _row('chat-id', _title),
        _row('other-id', 'Other conversation'),
        _row(
          'archived-pin',
          'Archived server pin',
          archived: true,
          pinned: true,
        ),
      ]),
    );
    await refresh;
    await tester.pump();
    expect(api.pages, isNotEmpty);
    expect(h.model.sessions.map((row) => row.id), isNot(contains('chat-id')));
    expect(
      h.model.sessions.map((row) => row.id),
      isNot(contains('archived-pin')),
    );
    expect(h.model.sessions.map((row) => row.id), contains('other-id'));
    api.rows = [
      _row('chat-id', _title),
      _row('other-id', 'Other conversation'),
    ];
    await h.model.refresh();
    await tester.pump();
    expect(find.text(_title), findsOneWidget);
    await h.close(tester);
  });

  testWidgets('a later physical refresh can observe another-device unarchive', (
    tester,
  ) async {
    final h = await _mount(tester);
    await _archive(tester);
    await tester.pumpAndSettle();
    h.gateway.fixtureApi.rows = [_row('chat-id', _title)];
    await h.model.refresh();
    await tester.pumpAndSettle();
    expect(find.text(_title), findsOneWidget);
    await h.close(tester);
  });

  testWidgets(
    'archive failure retains the rich row and a later action retries',
    (tester) async {
      final h = await _mount(tester);
      h.gateway.fixtureApi.archiveError = StateError('offline');
      await _archive(tester);
      await tester.pumpAndSettle();
      expect(find.text(_title), findsOneWidget);
      expect(find.textContaining('offline'), findsOneWidget);
      h.gateway.fixtureApi.archiveError = null;
      await _archive(tester);
      await tester.pumpAndSettle();
      expect(h.gateway.fixtureApi.writes, hasLength(2));
      expect(find.text(_title), findsNothing);
      await h.close(tester);
    },
  );

  testWidgets(
    'duplicate and conflicting stale callbacks produce one archive write',
    (tester) async {
      final h = await _mount(tester);
      h.gateway.fixtureApi.archiveGate = Completer<void>();
      await _openActions(tester);
      final archive = tester.widget<ListTile>(
        find.widgetWithText(ListTile, 'Archive'),
      );
      final rename = tester.widget<ListTile>(
        find.widgetWithText(ListTile, 'Rename'),
      );
      final delete = tester.widget<ListTile>(
        find.widgetWithText(ListTile, 'Delete'),
      );
      archive.onTap!();
      await tester.pumpAndSettle();
      expect(h.gateway.fixtureApi.writes, hasLength(1));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(TextField), findsOneWidget);

      final staleErrors = <Object>[];
      for (final callback in [archive.onTap!, rename.onTap!, delete.onTap!]) {
        try {
          callback();
        } catch (error) {
          staleErrors.add(error);
        }
      }
      h.gateway.fixtureApi.archiveGate!.complete();
      await tester.pumpAndSettle();
      expect(h.gateway.fixtureApi.writes, hasLength(1));
      expect(find.byType(AlertDialog), findsNothing);
      expect(staleErrors, isEmpty);
      await h.close(tester);
    },
  );

  testWidgets('dispose during a held archive response is silent', (
    tester,
  ) async {
    final h = await _mount(tester);
    h.gateway.fixtureApi.archiveGate = Completer<void>();
    await _archive(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    h.gateway.fixtureApi.archiveGate!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await h.close(tester);
  });

  for (final mode in [SessionSearchMode.server, SessionSearchMode.ai]) {
    for (final staleFailure in [false, true]) {
      testWidgets('${mode.name} archive/unarchive fences stale search '
          '${staleFailure ? 'failure' : 'success'} and retains rich metadata', (
        tester,
      ) async {
        final gateway = _ArchiveGateway(
          'rich-${mode.name}-${staleFailure ? 'failure' : 'success'}',
        );
        final api = gateway.fixtureApi
          ..searchRows = [_richHit(archived: false)];
        final stale = Completer<SessionListPage>();
        addTearDown(() {
          if (!stale.isCompleted) stale.complete(_page(const []));
        });
        api.search = (query, request) async {
          if (request == 2) return stale.future;
          return _page(
            [_richHit(archived: false)],
            excerpts: const {'chat-id': 'Initial matching excerpt'},
          );
        };
        final h = await _mount(tester, gateway: gateway, mode: mode);
        await _search(tester);
        expect(api.searches, 1);
        final staleRead = h.model.refresh();
        await tester.pump();
        expect(api.searches, 2);

        await _archive(tester);
        await tester.pump();
        expect(api.writes, [('chat-id', true, true)]);
        if (staleFailure) {
          stale.completeError(StateError('obsolete search failure'));
        } else {
          stale.complete(
            _page(
              [_richHit(archived: false)],
              excerpts: const {'chat-id': 'Delayed matching excerpt'},
            ),
          );
        }
        await staleRead;
        await tester.pump();

        expect(h.model.sessions, hasLength(1));
        _expectRich(h.model.sessions.single, archived: true, pinned: false);
        expect(
          h.model.excerpts['chat-id'],
          staleFailure
              ? 'Initial matching excerpt'
              : 'Delayed matching excerpt',
        );
        expect(h.model.query, _query);
        expect(
          api.searchQueries,
          mode == SessionSearchMode.ai
              ? ['telescope optics', 'telescope optics']
              : [_query, _query],
        );
        if (mode == SessionSearchMode.ai) {
          expect(gateway.rewrites, [
            (
              query: _query,
              provider: 'test-provider',
              model: 'test-small-model',
            ),
            (
              query: _query,
              provider: 'test-provider',
              model: 'test-small-model',
            ),
          ]);
        }

        await _openActions(tester);
        expect(find.text('Unarchive'), findsOneWidget);
        await tester.tap(find.text('Unarchive'));
        await tester.pump();
        expect(api.writes, [
          ('chat-id', true, true),
          ('chat-id', false, false),
        ]);
        expect(h.model.sessions, hasLength(1));
        _expectRich(h.model.sessions.single, archived: false, pinned: false);
        expect(h.model.query, _query);
        await h.close(tester);
      });
    }
  }

  testWidgets(
    'archived rich hit remains searchable when ordinary list is empty',
    (tester) async {
      final gateway = _ArchiveGateway('archived-search-empty');
      final api = gateway.fixtureApi
        ..rows = []
        ..searchRows = [_richHit()];
      final h = await _mount(
        tester,
        gateway: gateway,
        mode: SessionSearchMode.server,
      );
      await h.model.refresh();
      await _search(tester);
      expect(api.searches, 1);
      expect(h.model.sessions, hasLength(1));
      _expectRich(h.model.sessions.single, archived: true, pinned: true);
      expect(h.model.excerpts['chat-id'], 'Initial matching excerpt');
      await _openActions(tester);
      expect(find.text('Unarchive'), findsOneWidget);
      await tester.tap(find.text('Unarchive'));
      await tester.pump();
      expect(api.writes, [('chat-id', false, false)]);
      h.model.clearSearch();
      await tester.pump(const Duration(milliseconds: 350));
      await h.model.refresh();
      await tester.pump();
      final restored = h.model.sessions.singleWhere(
        (row) => row.id == 'chat-id',
      );
      _expectRich(restored, archived: false, pinned: false);
      await h.close(tester);
    },
  );

  testWidgets(
    'ordinary read omitting confirmed unarchive retains the rich row',
    (tester) async {
      final gateway = _ArchiveGateway('unarchive-ordinary-fence');
      final api = gateway.fixtureApi
        ..rows = [_row('other-id', 'Other conversation')]
        ..searchRows = [_richHit()];
      final h = await _mount(
        tester,
        gateway: gateway,
        mode: SessionSearchMode.server,
      );
      await h.model.refresh();
      await _search(tester);
      await _openActions(tester);
      expect(find.text('Unarchive'), findsOneWidget);
      api.archiveGate = Completer<void>();
      await tester.tap(find.text('Unarchive'));
      await tester.pump();
      expect(api.writes, [('chat-id', false, false)]);

      final oldList = Completer<SessionListPage>();
      addTearDown(() {
        if (!oldList.isCompleted) oldList.complete(_page(const []));
      });
      api.page = (_, _) => oldList.future;
      h.model.clearSearch();
      await tester.pump(const Duration(milliseconds: 350));
      api.archiveGate!.complete();
      oldList.complete(_page([_row('other-id', 'Other conversation')]));
      await tester.pump();
      await tester.pump();
      final restored = h.model.sessions.singleWhere(
        (row) => row.id == 'chat-id',
      );
      _expectRich(restored, archived: false, pinned: false);
      expect(h.model.sessions.map((row) => row.id), contains('other-id'));
      await h.close(tester);
    },
  );

  testWidgets(
    'server search retains an archived rich hit so it can be restored',
    (tester) async {
      final prefs = await SessionSearchPreferences.open();
      await prefs.saveMode(
        connectionIdentity: sessionSearchIdentity(
          _connection('archive-search'),
        ),
        mode: SessionSearchMode.server,
      );
      final h = await _mount(tester, id: 'archive-search');
      await _search(tester);
      expect(h.gateway.fixtureApi.searches, 1);
      expect(find.text(_title), findsOneWidget);
      expect(find.text('Initial matching excerpt'), findsOneWidget);
      expect(find.text('Rich search preview'), findsNothing);
      await tester.tap(find.text(_title));
      final opened = h.opened.single;
      expect(opened.archived, isTrue);
      expect(opened.model, 'search-model');
      expect(opened.messageCount, 9);
      expect(opened.preview, 'Rich search preview');
      expect(opened.pinned, isTrue);
      expect(opened.lineageRootId, 'lineage-root');
      expect(opened.startedAt, 10);
      expect(opened.endedAt, 20);
      expect(opened.lastActive, 19);
      expect(opened.source, 'api_server');
      expect(opened.isActive, isFalse);
      await h.close(tester);
    },
  );

  testWidgets('Archived page restores through the same scoped session API', (
    tester,
  ) async {
    final h = await _mount(
      tester,
      id: 'archive-page',
      child: (opened) => NgArchivedPage(onOpenSession: opened.add),
    );
    await tester.pumpAndSettle();
    expect(find.text(_title), findsOneWidget);
    expect(find.text('Restore'), findsOneWidget);
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(h.gateway.fixtureApi.writes, [('chat-id', false, false)]);
    expect(find.text(_title), findsNothing);
    expect(find.text('Restored'), findsOneWidget);
    await h.close(tester);
  });
}
