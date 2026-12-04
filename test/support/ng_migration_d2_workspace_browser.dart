import 'dart:async';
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
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

export 'package:hermes_android/core/services/connection_manager.dart';
export 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';

http.Response workspaceJson(Object value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> workspaceRow(
  String id,
  String title, {
  String source = 'gateway',
  bool archived = false,
  bool? pinned = false,
}) => {
  'id': id,
  'title': title,
  'source': source,
  'archived': archived,
  'pinned': ?pinned,
  'message_count': 2,
  'preview': 'Content of $id',
  'model': 'fixture-model',
  'started_at': 1750000000,
  'last_active': 1750000000,
};

http.Response workspacePage(List<Map<String, dynamic>> rows, {int? total}) =>
    workspaceJson({
      'sessions': rows,
      'data': rows,
      'total': total ?? rows.length,
      'has_more': total != null && total > rows.length,
    });

SavedConnection workspaceConnection({
  String id = 'workspace',
  String? profile,
}) => SavedConnection(
  id: id,
  label: 'Workspace gateway',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'rest-secret',
  dashboardProxied: true,
  desktopGatewayUrl: 'https://desktop.invalid:9443/hermes',
  deploymentToken: 'workspace-token',
  gatewayProfile: profile,
);

/// Only the RPC transport is substituted. Projects membership is parsed by
/// NgProjects -> ProjectsRepository -> ProjectsGatewayClient in production.
class WorkspaceTransport extends NextGenGateway {
  WorkspaceTransport(
    super.connection, {
    required super.dashboard,
    super.restHttpClient,
    this.rpc,
  });
  final Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)?
  rpc;
  final _socket = WsClient('ws://fixture.invalid');
  @override
  void dispose() {
    _socket.close();
    super.dispose();
  }

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) => rpc == null ? super.connected(timeout: timeout) : Future.value(_socket);
  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) => rpc == null
      ? super.call(method, params, timeout: timeout)
      : rpc!(method, params);
}

/// Mounts real NextGen widgets/models with HTTP response bytes as the seam.
/// No refresh, mutation, projection or navigation behavior is implemented here.
class WorkspaceFixture {
  WorkspaceFixture._(this.gateway, this.manager);
  final NextGenGateway gateway;
  final ConnectionManager manager;
  late final NgSessionsModel model;
  final opened = <Session>[];
  final _appKey = UniqueKey();

  static Future<WorkspaceFixture> create(
    WidgetTester tester, {
    required Future<http.Response> Function(http.Request) handle,
    SavedConnection? connection,
    Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? rpc,
  }) async {
    // Remove the previous View as well as its app. A failed real dialog can
    // otherwise leave inherited MediaQuery dependents on the retained View.
    await tester.pumpWidget(
      const ViewCollection(views: []),
      wrapWithView: false,
    );
    final conn = connection ?? workspaceConnection();
    final transportFailures = <String>[];
    addTearDown(() {
      expect(
        transportFailures,
        isEmpty,
        reason: 'HTTP/RPC matcher failures must not be swallowed by the model',
      );
    });
    final client = MockClient((request) async {
      try {
        return await handle(request);
      } on TestFailure catch (error, stack) {
        // Production catches transport exceptions; retain matcher failures so
        // they cannot be mistaken for an ordinary product HTTP error.
        transportFailures.add(
          '${request.method} ${request.url}: $error\n$stack',
        );
        rethrow;
      }
    });
    final gateway = WorkspaceTransport(
      conn,
      dashboard: DashboardClient.fromConnection(conn, httpClient: client),
      restHttpClient: client,
      rpc: rpc == null
          ? null
          : (method, params) async {
              try {
                return await rpc(method, params);
              } on TestFailure catch (error, stack) {
                transportFailures.add('$method: $error\n$stack');
                rethrow;
              }
            },
    );
    final fixture = WorkspaceFixture._(
      gateway,
      ConnectionManager(await SharedPreferences.getInstance()),
    );
    fixture.model = NgSessionsModel(fixture.scope(const SizedBox()));
    tester.view.physicalSize = const Size(700, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      try {
        await tester.pumpWidget(
          const ViewCollection(views: []),
          wrapWithView: false,
        );
        await tester.pump();
      } finally {
        try {
          fixture.model.dispose();
        } finally {
          try {
            gateway.dispose();
          } finally {
            client.close();
            tester.view.reset();
          }
        }
      }
    });
    return fixture;
  }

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

  Widget app(Widget child) => MaterialApp(
    key: _appKey,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
    builder: (_, child) => NgLocalizationScope(child: scope(child!)),
    home: Scaffold(body: child),
  );

  Future<void> mount(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(app(child));
    await workspaceFrames(tester);
  }

  Future<void> sidebar(
    WidgetTester tester, {
    bool crons = false,
    bool docked = true,
    bool refresh = true,
  }) async {
    if (crons) model.browseCrons(true);
    await mount(
      tester,
      NgSessionsSidebar(
        model: model,
        currentSessionId: null,
        onOpen: opened.add,
        onNewChat: () {},
        onDestination: (_) {},
        docked: docked,
      ),
    );
    if (refresh && !crons) unawaited(model.refresh());
    await workspaceFrames(tester);
  }
}

Future<void> _checkDialogControllers(WidgetTester tester) async {
  await tester.idle();
  void listener() {}
  final editors = tester.widgetList<EditableText>(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    ),
  );
  for (final editor in editors) {
    try {
      editor.controller.addListener(listener);
      editor.controller.removeListener(listener);
    } catch (error, stack) {
      // Fail on the real disposed controller while the tree is still intact.
      // Never accept it and continue through unrelated later framework errors.
      await tester.pumpWidget(
        const ViewCollection(views: []),
        wrapWithView: false,
      );
      await tester.pump();
      Error.throwWithStackTrace(error, stack);
    }
  }
}

Future<void> workspaceFrames(WidgetTester tester) async {
  await _checkDialogControllers(tester);
  await tester.pump();
  expect(tester.takeException(), isNull);
  // Advance the 300 ms search debounce and modal animations in real frame
  // steps, including a frame after async work starts a second transition.
  // Bounded pumping also works while a deliberately held request is loading.
  for (var i = 0; i < 5; i++) {
    await _checkDialogControllers(tester);
    await tester.pump(const Duration(milliseconds: 100));
    // Fail on the original product exception before later frames cascade.
    // In particular, do not ignore ngPromptText's disposed-controller error.
    expect(tester.takeException(), isNull);
  }
  await tester.pump();
  expect(tester.takeException(), isNull);
}

String workspaceModelDiagnostics(NgSessionsModel model) =>
    'error=${model.error}; loading=${model.loading}; query=${model.query}; '
    'rows=${model.sessions.map((s) => '${s.id}: ${s.title} '
        '(source=${s.source}, archived=${s.archived})').join(', ')}';

/// Matches production row Materials, excluding shortcuts and sheet headings.
Finder workspaceRows() => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return widget is Material &&
      key is ValueKey<String> &&
      key.value.startsWith('ng-session-');
});

Finder workspaceRowText(String title) =>
    find.descendant(of: workspaceRows(), matching: find.text(title));

Future<void> workspaceMenu(
  WidgetTester tester,
  String title,
  String action,
) async {
  final model = tester
      .widget<NgSessionsSidebar>(find.byType(NgSessionsSidebar))
      .model;
  final diagnostics = workspaceModelDiagnostics(model);
  expect(model.error, isNull, reason: diagnostics);
  expect(
    model.sessions.map((s) => s.title),
    contains(title),
    reason: diagnostics,
  );
  final row = workspaceRowText(title);
  expect(row, findsOneWidget, reason: diagnostics);
  await tester.ensureVisible(row);
  await tester.longPress(row);
  await workspaceFrames(tester);
  final item = find.widgetWithText(ListTile, action);
  expect(item, findsOneWidget, reason: '$action for $title; $diagnostics');
  await tester.ensureVisible(item);
  await tester.tap(item);
  await workspaceFrames(tester);
}

Finder workspaceSearch() => find.byKey(const Key('ng-session-search'));

/// The caller owns completion; teardown releases it even after an assertion
/// fails so an intentionally RED race cannot leak timers into the next case.
Completer<http.Response> workspaceHeld() {
  final held = Completer<http.Response>();
  addTearDown(() {
    if (!held.isCompleted) held.complete(workspacePage([]));
  });
  return held;
}
