import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

SavedConnection ngNavConnection({
  String id = 'ng-migration-d4-nav',
  String host = 'nav.invalid',
  String? profile,
  bool dashboardProxied = true,
}) => SavedConnection(
  id: id,
  label: 'Navigation fixture $id',
  host: host,
  port: 8642,
  apiKey: 'nav-key',
  desktopGatewayUrl: 'https://$host/hermes',
  dashboardPrefix: '/hermes',
  dashboardProxied: dashboardProxied,
  gatewayProfile: profile,
  singleLogin: true,
  signInMethod: 'none',
);

Map<String, Object?> ngNavSession(
  String id, {
  String? title,
  String source = 'desktop',
  int messageCount = 2,
  bool active = false,
  bool archived = false,
  bool pinned = false,
  bool pinKnown = true,
  bool unread = false,
  double startedAt = 1000,
  double lastActive = 2000,
  double? endedAt,
  String? lineageRootId,
  String preview = '',
}) => {
  'id': id,
  'title': title ?? id,
  'model': 'fixture-model',
  'source': source,
  'message_count': messageCount,
  'active': active,
  'is_active': active,
  'archived': archived,
  'pinned': pinned,
  'pin_known': pinKnown,
  'unread': unread,
  'started_at': startedAt,
  'last_active': lastActive,
  'ended_at': ?endedAt,
  '_lineage_root_id': ?lineageRootId,
  'preview': preview,
};

http.Response ngNavJson(Object? value, {int status = 200}) => http.Response(
  jsonEncode(value),
  status,
  headers: const {'content-type': 'application/json'},
);

http.Response ngNavSessions(
  List<Map<String, Object?>> rows, {
  bool hasMore = false,
  int? total,
}) => ngNavJson({
  'sessions': rows,
  'data': rows,
  'has_more': hasMore,
  'total': total ?? (hasMore ? rows.length + 1 : rows.length),
});

typedef NgNavHttpHandler = Future<http.Response> Function(http.Request request);

class NgMigrationD4NavFixture {
  NgMigrationD4NavFixture._({
    required this.preferences,
    required this.connection,
    required this.gateway,
    required this.requests,
  });

  final SharedPreferences preferences;
  final SavedConnection connection;
  final NextGenGateway gateway;
  final List<http.Request> requests;

  static Future<NgMigrationD4NavFixture> create({
    NgNavHttpHandler? handler,
    SavedConnection? connection,
    NextGenGateway Function(
      SavedConnection connection,
      DashboardClient dashboard,
    )?
    gatewayFactory,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final selected = connection ?? ngNavConnection();
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (handler != null) return handler(request);
      if (request.url.path.endsWith('/api/config')) {
        return ngNavJson({
          'sessions': {'show_subagents': false},
        });
      }
      if (request.url.path.endsWith('/api/sessions')) {
        return ngNavSessions(const []);
      }
      return ngNavJson({});
    });
    final dashboard = DashboardClient.fromConnection(
      selected,
      httpClient: client,
    );
    final gateway =
        gatewayFactory?.call(selected, dashboard) ??
        NextGenGateway(selected, dashboard: dashboard);
    final fixture = NgMigrationD4NavFixture._(
      preferences: preferences,
      connection: selected,
      gateway: gateway,
      requests: requests,
    );
    addTearDown(fixture.dispose);
    return fixture;
  }

  NgScope scope(Widget child) => NgScope(
    connManager: ConnectionManager(preferences),
    gateway: gateway,
    connections: [connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: child,
  );

  Widget app(
    Widget child, {
    Locale locale = const Locale('en'),
    Size size = const Size(1200, 900),
  }) => MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(size: size),
      child: NgLocalizationScope(child: scope(inner!)),
    ),
    home: child,
  );

  void dispose() {
    if (!gateway.isDisposed) gateway.dispose();
  }
}

Future<void> pumpNgNav(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

/// A real [NextGenGateway] with only its external WebSocket RPC boundary
/// substituted. Projects repositories, migration planning and UI remain the
/// production implementations.
class NgMigrationD4ProjectsGateway extends NextGenGateway {
  NgMigrationD4ProjectsGateway(
    super.connection, {
    required super.dashboard,
    this.projectRows = const [],
    this.failMoves = false,
    this.failCreates = false,
    this.failRenames = false,
    this.failProjectTrees = false,
  });

  List<Map<String, Object?>> projectRows;
  bool failMoves;
  bool failCreates;
  bool failRenames;
  bool failProjectTrees;
  Map<String, dynamic> projectTreeResult = const {'projects': <Object?>[]};
  final projectTreeReplies = <Future<Map<String, dynamic>>>[];
  final calls = <({String method, Map<String, dynamic> params})>[];
  final WsClient _socket = WsClient('https://nav.invalid/hermes');

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => _socket;

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method: method, params: Map.of(params)));
    switch (method) {
      case 'projects.list':
        return {'projects': projectRows};
      case 'projects.tree':
        if (failProjectTrees) {
          throw JsonRpcError(method, 'tree refused', code: -32000);
        }
        if (projectTreeReplies.isNotEmpty) {
          return projectTreeReplies.removeAt(0);
        }
        return projectTreeResult;
      case 'projects.create':
        if (failCreates) {
          throw JsonRpcError(method, 'create refused', code: -32000);
        }
        final name = '${params['name']}';
        final created = <String, Object?>{
          'id': 'created-${projectRows.length}',
          'name': name,
          'slug': name.toLowerCase().replaceAll(' ', '-'),
          'primary_path': '/srv/${name.toLowerCase().replaceAll(' ', '-')}',
          'folders': const [],
        };
        projectRows = [...projectRows, created];
        return {'project': created};
      case 'projects.update':
        if (failRenames) {
          throw JsonRpcError(method, 'rename refused', code: -32000);
        }
        final id = '${params['id']}';
        final name = '${params['name']}';
        final index = projectRows.indexWhere((row) => row['id'] == id);
        if (index < 0) {
          throw JsonRpcError(method, 'unknown project', code: -32004);
        }
        final updated = <String, Object?>{...projectRows[index], 'name': name};
        projectRows = [
          for (var i = 0; i < projectRows.length; i++)
            if (i == index) updated else projectRows[i],
        ];
        return {'project': updated};
      case 'session.workspace.move':
        if (failMoves) {
          throw JsonRpcError(method, 'move refused', code: -32000);
        }
        return {};
      default:
        return {};
    }
  }
}
