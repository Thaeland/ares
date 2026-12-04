import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'ng_migration_d5_rpc.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'ng_migration_d5_pump.dart';

class NgD5SidebarFixture {
  NgD5SidebarFixture(this.gateway, this.model);
  final NextGenGateway gateway;
  final NgSessionsModel model;
  bool _disposed = false;
  void disposeModel() {
    if (!_disposed) {
      _disposed = true;
      model.dispose();
    }
  }

  static Future<NgD5SidebarFixture> mount(
    WidgetTester tester, {
    required http.Client active,
    http.Client? archived,
    bool waitForInitialRead = true,
    Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? rpc,
    ValueChanged<Session>? onOpen,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final connection = SavedConnection(
      id: 'ng-d5-browser',
      label: 'Browser',
      host: 'fixture.invalid',
      port: 8642,
      apiKey: 'fixture-key',
      dashboardPortOverride: 8642,
      desktopGatewayUrl: rpc == null ? null : 'http://fixture.invalid:8642',
    );
    final dashboard = DashboardClient(
      host: 'fixture.invalid',
      port: 8642,
      proxied: true,
      httpClient: rpc == null ? archived : active,
    );
    final NextGenGateway gateway = rpc == null
        ? NgD5RestGateway(
            connection,
            client: active,
            dashboard: archived == null ? null : dashboard,
          )
        : NgD5RpcGateway(connection, dashboard: dashboard, respond: rpc);
    NgScope scope(Widget child) => NgScope(
      connManager: ConnectionManager(prefs),
      gateway: gateway,
      connections: [connection],
      switchTo: (_) async {},
      addGateway: () async {},
      signOut: (_) async {},
      reload: () async {},
      signInAgain: () async {},
      child: child,
    );
    final model = NgSessionsModel(scope(const SizedBox.shrink()));
    final fixture = NgD5SidebarFixture(gateway, model);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.disposeModel();
      gateway.dispose();
      await pumpNgD5(tester);
    });
    if (waitForInitialRead) {
      await model.refresh();
    } else {
      model.refresh();
    }
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(child: scope(child!)),
        home: Scaffold(
          body: IndexedStack(
            index: 0,
            children: [
              NgSessionsSidebar(
                model: model,
                currentSessionId: null,
                onOpen: onOpen ?? (_) {},
                onNewChat: () {},
                onDestination: (_) {},
                docked: true,
              ),
              if (archived != null) NgArchivedPage(onOpenSession: (_) {}),
            ],
          ),
        ),
      ),
    );
    await pumpNgD5(tester);
    return fixture;
  }
}
