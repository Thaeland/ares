// Actual NextGen sidebar/model/pages, with controlled HTTP/RPC transport only.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

typedef NgD1Rpc =
    FutureOr<Map<String, dynamic>> Function(String, Map<String, dynamic>);

class _Socket extends Fake implements WsClient {}

class NgD1BrowserGateway extends NextGenGateway {
  NgD1BrowserGateway(super.connection, http.Client client, this.rpc)
    : super(
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: client,
        ),
        restHttpClient: client,
      );
  final NgD1Rpc? rpc;
  final calls = <(String, Map<String, dynamic>)>[];
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 30),
  }) async => _Socket();
  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, Map.of(params)));
    return await rpc?.call(method, params) ?? {};
  }
}

class NgD1Browser {
  NgD1Browser._(this.preferences, this.gateway) {
    manager = ConnectionManager(preferences);
    model = NgSessionsModel(scope(const SizedBox.shrink()));
  }
  final SharedPreferences preferences;
  final NgD1BrowserGateway gateway;
  late final ConnectionManager manager;
  late final NgSessionsModel model;
  final opened = <Session>[];
  bool _cleanupRegistered = false;
  static Future<NgD1Browser> create(
    http.Client client, {
    String id = 'ng-d1-browser',
    SavedConnection? connection,
    NgD1Rpc? rpc,
  }) async => NgD1Browser._(
    await SharedPreferences.getInstance(),
    NgD1BrowserGateway(
      connection ??
          SavedConnection(
            id: id,
            label: id,
            host: 'fixture.invalid',
            port: 8642,
            apiKey: 'fixture-key',
            dashboardProxied: true,
            desktopGatewayUrl: 'http://fixture.invalid:9119',
          ),
      client,
      rpc,
    ),
  );
  NgScope scope(Widget child) => NgScope(
    connManager: manager,
    gateway: gateway,
    connections: [gateway.connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: child,
  );
  Widget app({Widget? page, bool docked = true}) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: scope(
      page ??
          Scaffold(
            body: NgSessionsSidebar(
              model: model,
              currentSessionId: null,
              onOpen: opened.add,
              onNewChat: () {},
              onDestination: (_) {},
              docked: docked,
            ),
          ),
    ),
  );
  Future<void> mount(
    WidgetTester tester, {
    Widget? page,
    bool docked = true,
  }) async {
    if (!_cleanupRegistered) {
      _cleanupRegistered = true;
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    }
    await tester.pumpWidget(app(page: page, docked: docked));
    if (page == null) unawaited(model.refresh());
    await tester.pump();
  }

  void dispose() {
    model.dispose();
    gateway.dispose();
  }
}
