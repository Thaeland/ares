// Project moves through the real NextGen session row and Projects authority.
// Classic filter-chip/card variants are intentionally not recreated here.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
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

const _chat = Session(
  id: 's1',
  title: 'Original title',
  model: 'custom-model',
  source: 'cli',
  messageCount: 42,
  isActive: false,
  preview: 'Original preview',
  startedAt: 1750000000,
  lastActive: 1750001000,
  endedAt: 1750000500,
  pinned: true,
  lineageRootId: 'root',
);
const _other = Session(
  id: 's2',
  title: 'Other chat',
  model: 'other-model',
  source: 'cli',
  messageCount: 7,
  isActive: true,
  preview: 'Newer preview',
  startedAt: 1750000900,
  lastActive: 1750002000,
);
const _archived = Session(
  id: 'archive',
  title: 'Server archived',
  model: 'model',
  source: 'cli',
  messageCount: 5,
  isActive: false,
  preview: 'Archive preview',
  startedAt: 1750000000,
  archived: true,
);

SavedConnection _connection(String id) => SavedConnection(
  id: id,
  label: 'Move fixture',
  host: 'fixture.invalid',
  port: 9119,
  apiKey: '',
  desktopGatewayUrl: 'http://fixture.invalid:9119',
  dashboardProxied: true,
  singleLogin: true,
  signInMethod: 'none',
);

class _SessionsApi extends DashboardApiClient {
  _SessionsApi(super.dashboard, this.rows) : super.withDashboard();
  List<Session> rows;
  int reads = 0;
  final renames = <(String, String)>[];
  Future<SessionListPage> Function(int request)? page;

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
    reads++;
    if (page != null) return page!(reads);
    return SessionListPage(
      sessions: offset == 0 ? rows : const [],
      hasMore: false,
    );
  }

  @override
  Future<String> renameSession({
    required String sessionId,
    required String title,
  }) async {
    renames.add((sessionId, title));
    rows = [
      for (final row in rows)
        if (row.id == sessionId) row.withTitle(title) else row,
    ];
    return title;
  }
}

class _MoveGateway extends NextGenGateway {
  _MoveGateway(String id)
    : super(
        _connection(id),
        dashboard: DashboardClient.fromConnection(
          _connection(id),
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/api/sessions') &&
                request.url.queryParameters['archived'] == 'only') {
              return http.Response(
                jsonEncode({
                  'sessions': [
                    {
                      'id': _archived.id,
                      'title': _archived.title,
                      'model': _archived.model,
                      'source': _archived.source,
                      'message_count': _archived.messageCount,
                      'preview': _archived.preview,
                      'started_at': _archived.startedAt,
                      'archived': true,
                    },
                  ],
                  'total': 1,
                }),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        ),
      ) {
    api = _SessionsApi(dashboard, [_chat, _other]);
  }

  final socketStub = WsClient('http://fixture.invalid:9119');
  final calls = <({String method, Map<String, dynamic> params})>[];
  Completer<void>? listGate;
  Completer<void>? moveGate;
  Object? moveError;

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
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method: method, params: Map.of(params)));
    if (method == 'projects.list') {
      await listGate?.future;
      return {
        'projects': [
          {
            'id': 'p1',
            'slug': 'project-b',
            'name': 'Project B',
            'archived': false,
            'created_at': 1750000000,
            'primary_path': '/srv/project-b',
            'folders': const <Object>[],
          },
        ],
      };
    }
    if (method == 'session.workspace.move') {
      await moveGate?.future;
      if (moveError case final error?) throw error;
    }
    return {};
  }
}

class _Harness {
  _Harness(this.gateway, this.model, this.opened);
  final _MoveGateway gateway;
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

Future<_Harness> _mount(
  WidgetTester tester, {
  _MoveGateway? gateway,
  List<Session> sessions = const [_chat, _other],
  Widget? child,
}) async {
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final owner = gateway ?? _MoveGateway('move-owner');
  (owner.api as _SessionsApi).rows = sessions;
  final prefs = await SharedPreferences.getInstance();
  final manager = ConnectionManager(prefs);
  NgSessionsModel? model;
  final opened = <Session>[];
  Widget scope(Widget body) => NgScope(
    connManager: manager,
    gateway: owner,
    connections: [owner.connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: body,
  );
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
      home: scope(
        Builder(
          builder: (context) {
            model ??= NgSessionsModel(NgScope.of(context))
              ..sessions = List.of(sessions);
            return child ??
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

Future<void> _openActions(WidgetTester tester, String title) async {
  await tester.longPress(find.text(title));
  await _frames(tester);
}

Future<void> _frames(WidgetTester tester, [int count = 6]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _chooseMove(
  WidgetTester tester,
  String title, {
  bool pick = true,
}) async {
  await _openActions(tester, title);
  await tester.tap(find.text('Move to project'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  if (pick) {
    await tester.tap(find.text('Project B').last);
    await tester.pump();
  }
}

Future<void> _saveRename(_Harness harness, String nextTitle) async {
  final row = harness.model.sessions.singleWhere(
    (session) => session.id == 's1',
  );
  final saved = await (harness.gateway.api as _SessionsApi).renameSession(
    sessionId: row.id,
    title: nextTitle,
  );
  harness.model.replace(row.withTitle(saved));
}

Iterable<({String method, Map<String, dynamic> params})> _moves(
  _MoveGateway gateway,
) => gateway.calls.where((call) => call.method == 'session.workspace.move');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'NextGen row exposes Move alongside Pin and Rename from its real action sheet',
    (tester) async {
      final h = await _mount(tester);
      await _openActions(tester, _chat.title);
      expect(find.text('Unpin'), findsOneWidget);
      expect(find.text('Move to project'), findsOneWidget);
      expect(find.text('Rename'), findsOneWidget);
      await h.close(tester);
    },
  );

  testWidgets(
    'move sends the stored row identity and destination folder once',
    (tester) async {
      final h = await _mount(tester);
      await _chooseMove(tester, _chat.title);
      await _frames(tester);
      expect(_moves(h.gateway).map((call) => call.params), [
        {'session_key': 's1', 'cwd': '/srv/project-b'},
      ]);
      expect(
        h.model.sessions.singleWhere((row) => row.id == 's1'),
        same(_chat),
      );
      await tester.tap(find.text(_chat.title));
      final opened = h.opened.single;
      expect(opened.id, _chat.id);
      expect(opened.title, _chat.title);
      expect(opened.messageCount, _chat.messageCount);
      expect(opened.preview, _chat.preview);
      expect(opened.model, _chat.model);
      expect(opened.source, _chat.source);
      expect(opened.startedAt, _chat.startedAt);
      expect(opened.lastActive, _chat.lastActive);
      expect(opened.endedAt, _chat.endedAt);
      expect(opened.pinned, _chat.pinned);
      expect(opened.lineageRootId, _chat.lineageRootId);
      expect(opened.archived, _chat.archived);
      expect(opened.isLocalDraft, _chat.isLocalDraft);
      await h.close(tester);
    },
  );

  testWidgets(
    'a held project read cannot retarget the selected chat or duplicate the move',
    (tester) async {
      final gateway = _MoveGateway('held-projects')
        ..listGate = Completer<void>();
      final h = await _mount(tester, gateway: gateway);
      await _chooseMove(tester, _chat.title, pick: false);
      expect(_moves(gateway), isEmpty);
      gateway.listGate!.complete();
      await _frames(tester);
      await tester.tap(find.text('Project B').last);
      await _frames(tester);
      expect(_moves(gateway).map((call) => call.params['session_key']), ['s1']);
      expect(find.text(_other.title), findsOneWidget);
      await h.close(tester);
    },
  );

  testWidgets(
    'move completion preserves session data refreshed while RPC is pending',
    (tester) async {
      final gateway = _MoveGateway('refresh-during-move')
        ..moveGate = Completer<void>();
      final h = await _mount(tester, gateway: gateway);
      await _chooseMove(tester, _chat.title);
      await _frames(tester);
      expect(_moves(gateway), hasLength(1));

      final refreshed = _chat.withTitle('Fresh server title');
      final api = gateway.api as _SessionsApi;
      api.rows = [refreshed, _other];
      await h.model.refresh();
      await _frames(tester);
      gateway.moveGate!.complete();
      await _frames(tester);

      expect(_moves(gateway).map((call) => call.params), [
        {'session_key': 's1', 'cwd': '/srv/project-b'},
      ]);
      expect(
        h.model.sessions.singleWhere((row) => row.id == 's1'),
        same(refreshed),
      );
      expect(
        h.model.sessions.singleWhere((row) => row.id == 's2'),
        same(_other),
      );
      await tester.tap(find.text('Fresh server title'));
      final opened = h.opened.single;
      expect(opened.messageCount, _chat.messageCount);
      expect(opened.preview, _chat.preview);
      expect(opened.model, _chat.model);
      expect(opened.source, _chat.source);
      expect(opened.startedAt, _chat.startedAt);
      expect(opened.lastActive, _chat.lastActive);
      expect(opened.endedAt, _chat.endedAt);
      expect(opened.pinned, _chat.pinned);
      expect(opened.lineageRootId, _chat.lineageRootId);
      await h.close(tester);
    },
  );

  testWidgets(
    'held pre-move metadata cannot regress a move or concurrent rename',
    (tester) async {
      final gateway = _MoveGateway('held-session-metadata');
      final api = gateway.api as _SessionsApi;
      final oldRead = Completer<SessionListPage>();
      addTearDown(() {
        if (!oldRead.isCompleted) {
          oldRead.complete(SessionListPage(sessions: const [], hasMore: false));
        }
      });
      api.page = (request) async {
        if (request == 1) return oldRead.future;
        return SessionListPage(sessions: api.rows, hasMore: false);
      };
      final h = await _mount(tester, gateway: gateway);
      final heldRefresh = h.model.refresh();
      await tester.pump();
      await _chooseMove(tester, _chat.title);
      await _frames(tester);
      await _saveRename(h, 'Renamed during move');
      final renameRefresh = h.model.refresh();
      expect(api.renames, [('s1', 'Renamed during move')]);
      expect(_moves(gateway).map((call) => call.params), [
        {'session_key': 's1', 'cwd': '/srv/project-b'},
      ]);

      oldRead.complete(
        SessionListPage(sessions: const [_chat, _other], hasMore: false),
      );
      await heldRefresh;
      await renameRefresh;
      await _frames(tester);
      expect(api.reads, 2, reason: 'rename queues a fresh physical read');
      final saved = h.model.sessions.singleWhere((row) => row.id == 's1');
      expect(saved.title, 'Renamed during move');
      expect(saved.messageCount, _chat.messageCount);
      expect(saved.preview, _chat.preview);
      expect(saved.model, _chat.model);
      expect(saved.source, _chat.source);
      expect(saved.startedAt, _chat.startedAt);
      expect(saved.lastActive, _chat.lastActive);
      expect(saved.endedAt, _chat.endedAt);
      expect(saved.pinned, _chat.pinned);
      expect(saved.lineageRootId, _chat.lineageRootId);
      expect(h.model.sessions.map((row) => row.id), contains('s2'));
      await h.close(tester);
    },
  );

  testWidgets('another row can move while the first move RPC is pending', (
    tester,
  ) async {
    final gateway = _MoveGateway('independent-moves')
      ..moveGate = Completer<void>();
    final h = await _mount(tester, gateway: gateway);
    await _chooseMove(tester, _chat.title);
    await _frames(tester);
    await _chooseMove(tester, _other.title);
    await _frames(tester);
    expect(_moves(gateway).map((call) => call.params), [
      {'session_key': 's1', 'cwd': '/srv/project-b'},
      {'session_key': 's2', 'cwd': '/srv/project-b'},
    ]);
    gateway.moveGate!.complete();
    await _frames(tester);
    expect(find.text(_chat.title), findsOneWidget);
    expect(find.text(_other.title), findsOneWidget);
    await h.close(tester);
  });

  testWidgets('disposal during project picker load never invokes move', (
    tester,
  ) async {
    final gateway = _MoveGateway('disposed-picker')
      ..listGate = Completer<void>();
    final h = await _mount(tester, gateway: gateway);
    await _chooseMove(tester, _chat.title, pick: false);
    expect(_moves(gateway), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    gateway.listGate!.complete();
    await _frames(tester);
    expect(_moves(gateway), isEmpty);
    expect(tester.takeException(), isNull);
    await h.close(tester);
  });

  testWidgets('project picker cancel is silent and a later move can retry', (
    tester,
  ) async {
    final h = await _mount(tester);
    await _chooseMove(tester, _chat.title, pick: false);
    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(_moves(h.gateway), isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    await _chooseMove(tester, _chat.title);
    await _frames(tester);
    expect(_moves(h.gateway), hasLength(1));
    await h.close(tester);
  });

  testWidgets('the action sheet itself single-flights a double move tap', (
    tester,
  ) async {
    final h = await _mount(tester);
    await _openActions(tester, _chat.title);
    final action = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'Move to project'),
    );
    action.onTap!();
    action.onTap!();
    await _frames(tester);
    expect(find.text('Project B'), findsOneWidget);
    await tester.tap(find.text('Project B'));
    await _frames(tester);
    expect(_moves(h.gateway), hasLength(1));
    await h.close(tester);
  });

  for (final fail in [false, true]) {
    testWidgets(
      'disposal during remote move ${fail ? 'failure' : 'success'} is safe',
      (tester) async {
        final gateway = _MoveGateway('disposed-$fail')
          ..moveGate = Completer<void>();
        if (fail) gateway.moveError = StateError('offline');
        final h = await _mount(tester, gateway: gateway);
        await _chooseMove(tester, _chat.title);
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        gateway.moveGate!.complete();
        await _frames(tester);
        expect(tester.takeException(), isNull);
        await h.close(tester);
      },
    );
  }

  testWidgets(
    'archived NextGen row retains move-to-project parity before restore',
    (tester) async {
      final gateway = _MoveGateway('archived-move');
      final h = await _mount(
        tester,
        gateway: gateway,
        sessions: const [],
        child: NgArchivedPage(onOpenSession: (_) {}),
      );
      await _frames(tester);
      expect(find.text(_archived.title), findsOneWidget);
      await _openActions(tester, _archived.title);
      expect(find.text('Move to project'), findsOneWidget);
      await tester.tap(find.text('Move to project'));
      await _frames(tester);
      await tester.tap(find.text('Project B').last);
      await _frames(tester);
      expect(_moves(gateway).map((call) => call.params), [
        {'session_key': 'archive', 'cwd': '/srv/project-b'},
      ]);
      await h.close(tester);
    },
  );
}
