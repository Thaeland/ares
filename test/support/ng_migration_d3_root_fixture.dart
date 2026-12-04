import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/insights_page.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'ng_migration_d3_app.dart';

Map<String, dynamic> rootRow(
  String id,
  String title, {
  String source = 'gateway',
  bool archived = false,
  bool pinned = false,
}) => {
  'id': id,
  'title': title,
  'source': source,
  'archived': archived,
  'pinned': pinned,
  'message_count': 2,
  'started_at': 1787918400,
  'last_active': 1787918500,
  'model': 'fixture-model',
};
http.Response rootJson(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);
http.Response rootPage(List<Map<String, dynamic>> rows, {int? total}) =>
    rootJson({
      'sessions': rows,
      'total': total ?? rows.length,
      'has_more': total != null && total > rows.length,
    });

/// Real root, gateway, REST adapters and optional physical stock WebSocket.
/// Only the server boundary is controlled. No replacement UI or controller.
class RootRouteLog extends NavigatorObserver {
  final List<Route<dynamic>> pushes = [];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushes.add(route);
  }
}

class RootFixture {
  static final _active = <RootFixture>[];
  bool _closed = false;
  Future<void> close(WidgetTester tester) async {
    if (_closed) return;
    _closed = true;
    _active.remove(this);
    await tester.pumpWidget(const SizedBox.shrink());
    await rootFrames(tester);
    gateway.dispose();
    await rootFrames(tester);
    await tester.runAsync(() async {
      await socket?.close();
      await _server?.close(force: true);
    });
    client.close();
    // A disposed REST-only projects wait still owns its connected() timeout.
    // Drain it before widget binding verifies pending fake timers.
    await tester.pump(const Duration(seconds: 21));
    await rootFrames(tester);
  }

  final routes = RootRouteLog();
  final List<http.Request> requests = [];
  final List<Map<String, dynamic>> rpc = [];
  final List<Map<String, dynamic>> answers = [];
  List<Map<String, dynamic>> rows = [rootRow('s1', 'Roadmap slice')];
  List<Map<String, dynamic>> archived = [];
  List<Map<String, dynamic>> projects = [];
  Map<String, dynamic>? tree;
  Future<http.Response?> Function(http.Request)? respond;
  Future<Map<String, dynamic>?> Function(String, Map<String, dynamic>)? onRpc;
  late final SharedPreferences prefs;
  late final SavedConnection connection;
  late final NextGenGateway gateway;
  late final http.Client client;
  HttpServer? _server;
  WebSocket? socket;
  int _created = 0;

  static Future<RootFixture> create(
    WidgetTester tester, {
    bool wire = false,
    bool rest = false,
    String id = 'root-migration',
    String label = 'Miniserver',
    String? profile,
    String host = '127.0.0.1',
    String? desktopGatewayUrl,
    Future<http.Response?> Function(http.Request)? respond,
  }) async {
    final f = RootFixture()..respond = respond;
    f.prefs = await SharedPreferences.getInstance();
    // The real root owns LocalVoiceRecorder. Supply its filesystem boundary,
    // not a replacement chat/controller, and drain restore before removing it.
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('ng-d3-root-'),
    ))!;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const images = MethodChannel('plugins.flutter.io/image_picker');
    messenger.setMockMethodCallHandler(paths, (call) async {
      if (call.method == 'getApplicationSupportDirectory' ||
          call.method == 'getTemporaryDirectory') {
        return directory.path;
      }
      throw MissingPluginException('Unexpected path method: ${call.method}');
    });
    messenger.setMockMethodCallHandler(images, (_) async => null);
    addTearDown(() async {
      await rootFrames(tester);
      messenger.setMockMethodCallHandler(paths, null);
      messenger.setMockMethodCallHandler(images, null);
      await tester.runAsync(() => directory.delete(recursive: true));
    });
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    await tester.runAsync(() async {
      f._server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      f._server!.listen(f._accept);
    });
    f.connection = SavedConnection(
      id: id,
      label: label,
      host: host,
      desktopGatewayUrl: desktopGatewayUrl,
      port: f._server?.port ?? 8642,
      apiKey: 'root-key',
      dashboardProxied: !rest,
      dashboardPortOverride: f._server?.port ?? 8642,
      gatewayProfile: profile,
    );
    f.client = MockClient((r) async {
      f.requests.add(r);
      return await f.respond?.call(r) ?? f.defaultResponse(r);
    });
    f.gateway = NextGenGateway(
      f.connection,
      dashboard: DashboardClient.fromConnection(
        f.connection,
        httpClient: f.client,
      ),
      restHttpClient: f.client,
    );
    _active.add(f);
    addTearDown(() => f.close(tester));
    if (wire) {
      await tester.runAsync(() async {
        f.gateway.start();
        await f.gateway.connected().timeout(const Duration(seconds: 10));
      });
    }
    return f;
  }

  http.Response defaultResponse(http.Request r) {
    final path = r.url.path;
    if (path.endsWith('/auth/ws-ticket')) {
      return rootJson({'ticket': 'fixture-ticket'});
    }
    if (path.endsWith('/sessions')) {
      final all = r.url.queryParameters['archived'] == 'only' ? archived : rows;
      final offset = int.tryParse(r.url.queryParameters['offset'] ?? '') ?? 0;
      final limit = int.tryParse(r.url.queryParameters['limit'] ?? '') ?? 100;
      final page = all.skip(offset).take(limit).toList();
      return rootJson({
        if (connection.dashboardProxied) 'sessions': page else 'data': page,
        'total': all.length,
        'has_more': offset + page.length < all.length,
      });
    }
    if (path.endsWith('/messages')) {
      return rootJson({'messages': [], 'data': [], 'total': 0});
    }
    if (path.endsWith('/cron/jobs')) return rootJson([]);
    if (path.endsWith('/model/options')) return rootJson({'providers': []});
    if (path.endsWith('/models')) {
      return rootJson({
        'models': ['fixture-model'],
      });
    }
    if (path.endsWith('/model')) return rootJson({'model': 'fixture-model'});
    if (path.endsWith('/health')) return rootJson({'status': 'ok'});
    if (path.endsWith('/config')) return rootJson({'config': {}});
    return rootJson({});
  }

  Future<void> _accept(HttpRequest request) async {
    if (request.uri.path != '/api/ws') {
      final r = http.Request(
        request.method,
        Uri.parse('http://127.0.0.1:${_server!.port}${request.uri}'),
      );
      request.headers.forEach(
        (name, values) => r.headers[name] = values.join(','),
      );
      r.body = await utf8.decoder.bind(request).join();
      requests.add(r);
      final response = await respond?.call(r) ?? defaultResponse(r);
      request.response.statusCode = response.statusCode;
      response.headers.forEach(request.response.headers.set);
      request.response.add(response.bodyBytes);
      await request.response.close();
      return;
    }
    final ws = socket = await WebSocketTransformer.upgrade(request);
    event('gateway.ready', {});
    ws.listen((raw) async {
      final frame = Map<String, dynamic>.from(jsonDecode(raw as String) as Map);
      final method = frame['method'] as String?;
      if (method == null) {
        answers.add(frame);
        return;
      }
      rpc.add(frame);
      final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
      Map<String, dynamic>? result = await onRpc?.call(method, params);
      result ??= switch (method) {
        'projects.list' => {'projects': projects, 'active_id': null},
        'projects.tree' => tree ?? {'projects': [], 'scoped_session_ids': []},
        'projects.delete' => _deleteProject(params),
        'session.create' => {
          'session_id': 'runtime-${++_created}',
          'stored_session_id': 'created-$_created',
          'message_count': 0,
          'messages': [],
        },
        'session.resume' => {
          'session_id': 'runtime-${params['session_id']}',
          'stored_session_id': params['session_id'],
          'running': false,
          'status': 'idle',
        },
        'config.get' => {'config': {}},
        _ => {'ok': true},
      };
      if (ws.readyState == WebSocket.open) {
        ws.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      }
    });
  }

  Map<String, dynamic> _deleteProject(Map<String, dynamic> params) {
    projects.removeWhere((p) => p['id'] == params['id']);
    return {'projects': projects, 'active_id': null};
  }

  void event(String type, Map<String, dynamic> payload, {String? sessionId}) =>
      socket!.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': type,
            'session_id': ?sessionId,
            'payload': payload,
          },
        }),
      );
  void request(String id, String method, Map<String, dynamic> params) =>
      socket!.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'method': method,
          'params': params,
        }),
      );
  List<http.Request> get activeReads => requests
      .where(
        (r) =>
            r.url.path.endsWith('/sessions') &&
            r.url.queryParameters['archived'] != 'only',
      )
      .toList();
  List<http.Request> get archiveReads => requests
      .where((r) => r.url.queryParameters['archived'] == 'only')
      .toList();
  List<Map<String, dynamic>> calls(String method) =>
      rpc.where((r) => r['method'] == method).toList();

  Future<void> mount(
    WidgetTester tester, {
    Widget? child,
    Size size = const Size(1100, 900),
    double scale = 1,
    Locale? locale,
    EdgeInsets padding = EdgeInsets.zero,
    Brightness brightness = Brightness.light,
    AndroidShareIntentService? share,
    AndroidLaunchIntentService? launch,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app =
        ngD3App(
              preferences: prefs,
              gateway: gateway,
              brightness: brightness,
              child:
                  child ??
                  NgMainPage(shareIntents: share, launchIntents: launch),
            )
            as MaterialApp;
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        navigatorObservers: [routes],
        localizationsDelegates: app.localizationsDelegates,
        supportedLocales: app.supportedLocales,
        theme: app.theme!.copyWith(
          textTheme: app.theme!.textTheme.apply(fontFamily: 'Roboto'),
        ),
        home: app.home,
        builder: (context, navigator) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            padding: padding,
            viewPadding: padding,
          ),
          child: app.builder!(context, navigator),
        ),
      ),
    );
    await rootFrames(tester);
  }

  NgSessionsModel model(WidgetTester tester) => tester
      .widget<NgSessionsSidebar>(
        find.byType(NgSessionsSidebar, skipOffstage: false),
      )
      .model;
}

Future<void> rootFrames(WidgetTester tester, [int count = 30]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
}

Future<void> rootOperationalActivity(WidgetTester tester) async {
  HermesDeepLinkService.shared.pendingLink.value = const HermesDeepLink.open(
    '/activity',
  );
  await rootFrames(tester);
  expect(
    find.byType(NgInsightsPage),
    findsNothing,
    reason:
        'Usage analytics is not the operational Activity route; row, polling and completeness contracts remain required.',
  );
}

Future<void> rootBack(WidgetTester tester) async {
  final back = find.byType(BackButton).hitTestable();
  expect(
    back,
    findsWidgets,
    reason: 'Current route must offer real back navigation',
  );
  await tester.tap(back.last);
  await rootFrames(tester);
}

Future<void> rootSidebar(WidgetTester tester) async {
  if (find
      .byKey(const Key('ng-session-search'))
      .hitTestable()
      .evaluate()
      .isEmpty) {
    await tester.tap(find.byKey(const ValueKey('ng-sidebar-button')));
    await rootFrames(tester);
  }
}

Future<void> rootTap(WidgetTester tester, Finder target) async {
  expect(
    target,
    findsWidgets,
    reason: 'Required operation is absent on the actual NextGen surface',
  );
  await tester.ensureVisible(target.first);
  await tester.tap(target.first);
  await rootFrames(tester);
}

Future<void> rootDestination(WidgetTester tester, String label) async {
  await rootSidebar(tester);
  await rootTap(
    tester,
    find.descendant(
      of: find.byType(NgSessionsSidebar),
      matching: find.text(label),
    ),
  );
}

/// Close fixture owners before testWidgets checks pending timer invariants.
void rootTestWidgets(
  String description,
  Future<void> Function(WidgetTester) body, {
  TestVariant<Object?>? variant,
}) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      for (final fixture in List<RootFixture>.from(RootFixture._active)) {
        await fixture.close(tester);
      }
    }
  }, variant: variant ?? const DefaultTestVariant());
}

Map<String, dynamic> rootProject(String id, String name, {String? cwd}) => {
  'id': id,
  'slug': id,
  'name': name,
  'archived': false,
  'created_at': 1750000000,
  'primary_path': ?cwd,
  'folders': [],
};

/// Waits for physical socket work without leaving Flutter's fake clock blocked.
Future<T> rootAwait<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  future.then<void>(
    (_) {
      done = true;
    },
    onError: (Object error, StackTrace stack) {
      done = true;
    },
  );
  for (var i = 0; i < 250 && !done; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(done, isTrue, reason: 'Physical NextGen operation did not settle');
  return future;
}
