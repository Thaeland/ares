// Refresh-generation authority on the actual NextGen chat and archive views.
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

Session _row(
  String id,
  String title, {
  String source = 'gateway',
  bool archived = false,
}) => Session(
  id: id,
  title: title,
  model: 'm',
  source: source,
  messageCount: 1,
  isActive: false,
  preview: '',
  startedAt: 1,
  lastActive: 1,
  archived: archived,
);

SavedConnection _connection(String id) => SavedConnection(
  id: id,
  label: 'Refresh fixture',
  host: 'fixture.invalid',
  port: 9119,
  apiKey: '',
  desktopGatewayUrl: 'http://fixture.invalid:9119',
  dashboardProxied: true,
  singleLogin: true,
  signInMethod: 'none',
);

class _RefreshApi extends DashboardApiClient {
  _RefreshApi(super.dashboard) : super.withDashboard();

  String title = 'Original chat';
  int scans = 0;
  Completer<void>? heldScan;
  List<Session>? heldSnapshot;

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
    scans++;
    final snapshot =
        heldSnapshot ??
        [_row('human', this.title), _row('cron', 'Cron run', source: 'cron')];
    if (heldScan case final gate?) {
      heldScan = null;
      await gate.future;
    }
    return SessionListPage(
      sessions: offset == 0 ? snapshot : const [],
      hasMore: false,
    );
  }

  @override
  Future<String> renameSession({
    required String sessionId,
    required String title,
  }) async {
    this.title = title;
    return title;
  }
}

class _ArchiveWire {
  int calls = 0;
  bool fail = false;
  Completer<http.Response>? first;
  List<Session> rows = const [];

  Future<http.Response> request(http.Request request) async {
    if (!request.url.path.endsWith('/api/sessions') ||
        request.url.queryParameters['archived'] != 'only') {
      return http.Response('{}', 200);
    }
    calls++;
    if (first case final held?) {
      first = null;
      return held.future;
    }
    if (fail) return http.Response('offline', 503);
    return response(rows);
  }

  static http.Response response(List<Session> rows) => http.Response(
    jsonEncode({
      'sessions': [
        for (final row in rows)
          {
            'id': row.id,
            'title': row.title,
            'model': row.model,
            'source': row.source,
            'message_count': row.messageCount,
            'started_at': row.startedAt,
            'last_active': row.lastActive,
            'archived': true,
          },
      ],
      'total': rows.length,
    }),
    200,
  );
}

class _RefreshGateway extends NextGenGateway {
  factory _RefreshGateway(String id, _ArchiveWire wire) {
    final connection = _connection(id);
    final dashboard = DashboardClient.fromConnection(
      connection,
      httpClient: MockClient(wire.request),
    );
    final gateway = _RefreshGateway._(connection, dashboard);
    final api = _RefreshApi(dashboard);
    gateway.api = api;
    gateway.fixtureApi = api;
    return gateway;
  }

  _RefreshGateway._(super.connection, DashboardClient dashboard)
    : super(dashboard: dashboard);

  late final _RefreshApi fixtureApi;
  final socketStub = WsClient('http://fixture.invalid:9119');

  @override
  void start() {}

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => socketStub;
}

class _Harness {
  _Harness(this.gateway, this.model);
  final _RefreshGateway gateway;
  final NgSessionsModel model;
  bool _closed = false;

  Future<void> close(WidgetTester tester) async {
    if (_closed) return;
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    model.dispose();
    gateway.dispose();
  }
}

Future<_Harness> _mountSidebar(
  WidgetTester tester, {
  required _ArchiveWire wire,
  String id = 'refresh-owner',
}) async {
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final gateway = _RefreshGateway(id, wire);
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
        connections: [gateway.connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: Builder(
          builder: (context) {
            model ??= NgSessionsModel(NgScope.of(context))
              ..sessions = [
                _row('human', gateway.fixtureApi.title),
                _row('cron', 'Cron run', source: 'cron'),
              ];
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
  final harness = _Harness(gateway, model!);
  addTearDown(() => harness.close(tester));
  return harness;
}

Future<void> _saveRename(_Harness harness, String title) async {
  final row = harness.model.sessions.singleWhere(
    (session) => session.id == 'human',
  );
  final saved = await harness.gateway.fixtureApi.renameSession(
    sessionId: row.id,
    title: title,
  );
  harness.model.replace(row.withTitle(saved));
}

Future<void> _mountArchived(
  WidgetTester tester,
  _RefreshGateway gateway,
) async {
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
      home: NgScope(
        connManager: ConnectionManager(prefs),
        gateway: gateway,
        connections: [gateway.connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: NgArchivedPage(onOpenSession: (_) {}),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('post-rename Chats refresh cannot reuse an older Crons scan', (
    tester,
  ) async {
    final h = await _mountSidebar(tester, wire: _ArchiveWire());
    final api = h.gateway.fixtureApi;
    api.heldSnapshot = [
      _row('human', 'Original chat'),
      _row('cron', 'Cron run', source: 'cron'),
    ];
    final oldScan = api.heldScan = Completer<void>();
    h.model.browseCrons(true);
    await tester.pump();
    h.model.browseCrons(false);
    await _saveRename(h, 'Confirmed rename');
    expect(api.title, 'Confirmed rename');
    final postRenameRefresh = h.model.refresh();
    expect(
      api.scans,
      1,
      reason: 'the older Crons scan is still the only physical read',
    );
    api.heldSnapshot = null;
    oldScan.complete();
    await postRenameRefresh;
    await tester.pumpAndSettle();
    expect(
      api.scans,
      2,
      reason: 'the post-rename Chats refresh starts a new physical read',
    );
    expect(find.text('Confirmed rename'), findsOneWidget);
    expect(find.text('Original chat'), findsNothing);
    await h.close(tester);
  });

  testWidgets(
    'late old Crons scan cannot rewrite the NextGen chat title cache',
    (tester) async {
      final h = await _mountSidebar(tester, wire: _ArchiveWire());
      final api = h.gateway.fixtureApi;
      api.heldSnapshot = [
        _row('human', 'Original chat'),
        _row('cron', 'Cron run', source: 'cron'),
      ];
      final oldScan = api.heldScan = Completer<void>();
      h.model.browseCrons(true);
      await tester.pump();
      h.model.browseCrons(false);
      await _saveRename(h, 'Confirmed rename');
      final postRenameRefresh = h.model.refresh();
      api.heldSnapshot = null;
      oldScan.complete();
      await postRenameRefresh;
      await tester.pumpAndSettle();
      expect(
        h.model.sessions.singleWhere((row) => row.id == 'human').title,
        'Confirmed rename',
      );
      await h.close(tester);
    },
  );

  testWidgets('archive retry is independent of a held active chat scan', (
    tester,
  ) async {
    final wire = _ArchiveWire()
      ..fail = true
      ..rows = [_row('archive', 'Recovered archive', archived: true)];
    final h = await _mountSidebar(
      tester,
      wire: wire,
      id: 'archive-independent-mounted',
    );
    final heldActive = h.gateway.fixtureApi.heldScan = Completer<void>();
    final pendingActive = h.model.refresh();
    await tester.pump();
    await _mountArchived(tester, h.gateway);
    await tester.pumpAndSettle();
    expect(find.textContaining('HTTP 503'), findsOneWidget);
    final before = wire.calls;
    wire.fail = false;
    expect(
      find.byType(RefreshIndicator),
      findsOneWidget,
      reason: 'Archived must expose an operational retry after a failed read',
    );
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(wire.calls, greaterThan(before));
    expect(find.text('Recovered archive'), findsOneWidget);
    heldActive.complete();
    await pendingActive;
    expect(find.text('Recovered archive'), findsOneWidget);
    await h.close(tester);
  });

  testWidgets('recovered archive survives completion of an older active scan', (
    tester,
  ) async {
    final wire = _ArchiveWire()
      ..fail = true
      ..rows = [
        for (var i = 0; i < 7; i++)
          _row('archive-$i', 'Recovered archive $i', archived: true),
      ];
    final h = await _mountSidebar(tester, wire: wire, id: 'archive-survives');
    final heldActive = h.gateway.fixtureApi.heldScan = Completer<void>();
    final active = h.model.refresh();
    await tester.pump();
    await _mountArchived(tester, h.gateway);
    await tester.pumpAndSettle();
    wire.fail = false;
    expect(
      find.byType(RefreshIndicator),
      findsOneWidget,
      reason: 'Archived recovery needs a real refresh owner',
    );
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(find.text('Recovered archive 0'), findsOneWidget);
    expect(find.text('Recovered archive 6'), findsOneWidget);
    heldActive.complete();
    await active;
    await tester.pump();
    expect(find.text('Recovered archive 0'), findsOneWidget);
    expect(find.text('Recovered archive 6'), findsOneWidget);
    await h.close(tester);
  });

  testWidgets(
    'explicit Archived refresh must not finish on pre-refresh snapshot',
    (tester) async {
      final held = Completer<http.Response>();
      final wire = _ArchiveWire()
        ..first = held
        ..rows = [
          _row('original', 'Original archived run', archived: true),
          _row('new', 'Newly persisted archived run', archived: true),
        ];
      final gateway = _RefreshGateway('archive-generation', wire);
      addTearDown(gateway.dispose);
      await _mountArchived(tester, gateway);
      expect(wire.calls, 1);
      expect(
        find.byType(RefreshIndicator),
        findsOneWidget,
        reason: 'Archived needs explicit refresh generation authority',
      );
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pump();
      expect(wire.calls, 2);
      held.complete(
        _ArchiveWire.response([
          _row('original', 'Original archived run', archived: true),
        ]),
      );
      await refresh;
      await tester.pumpAndSettle();
      expect(find.text('Newly persisted archived run'), findsOneWidget);
    },
  );
}
