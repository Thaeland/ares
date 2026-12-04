import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/model_settings_controller.dart';
import 'package:hermes_android/nextgen/ui/models_page.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/desktop_gateway_client.dart';
import 'package:hermes_android/core/widgets/auxiliary_models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_test_utils.dart';
import 'support/fallback_config_contract.dart';

class _TrackedClient extends MockClient {
  final void Function() onClose;
  _TrackedClient(super.handler, this.onClose);
  @override
  void close() {
    onClose();
    super.close();
  }
}

const secondary = 'research & development';

// Real TCP fixture follows archived host bf0203a's model route contract:
// GET query.profile; POST body.profile (then query); omitted = launch profile.
// Distinct stores deliberately make an accidentally unscoped read/write visible.
class ProfileModelWire {
  final requests = <Map<String, dynamic>>[];
  final assignments = <String, String>{
    'launch': 'launch-model',
    secondary: 'old',
  };
  late HttpServer server;
  String get baseUrl => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final text = await utf8.decoder.bind(request).join();
      final body = text.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(text) as Map<String, dynamic>;
      final profile =
          body['profile'] ?? request.uri.queryParameters['profile'] ?? 'launch';
      requests.add({
        'method': request.method,
        'path': request.uri.path,
        'query': request.uri.queryParameters,
        'body': body,
        'authorization': request.headers.value(HttpHeaders.authorizationHeader),
      });
      request.response.headers.contentType = ContentType.json;
      if (!assignments.containsKey(profile)) {
        request.response.statusCode = 404;
        request.response.write('{"detail":"Unknown profile"}');
      } else {
        final model = assignments[profile]!;
        final path = request.uri.path;
        Object result;
        if (path.endsWith('/model/set')) {
          assignments[profile as String] = body['model'] as String;
          result = {'ok': true};
        } else if (path.endsWith('/model/auxiliary')) {
          result = {
            'tasks': [
              {
                'task': 'vision',
                'provider': 'openai',
                'model': model,
                'base_url': '',
              },
            ],
          };
        } else if (path.endsWith('/model/info')) {
          result = {'provider': 'openai', 'model': model};
        } else if (path.endsWith('/providers/custom-endpoints')) {
          result = {
            'current': {'provider': 'openai', 'model': model, 'base_url': ''},
            'endpoints': [],
          };
        } else {
          result = {
            'providers': [
              {
                'slug': 'openai',
                'models': [model, 'new-model'],
              },
            ],
          };
        }
        request.response.write(jsonEncode(result));
      }
      await request.response.close();
    });
  }

  Future<void> close() => server.close(force: true);
}

SavedConnection connection({int port = 9119, String? profile = secondary}) =>
    SavedConnection(
      id: 'profile-routing',
      label: 'Profile',
      host: '127.0.0.1',
      port: 8642,
      apiKey: 'synthetic-api-key',
      dashboardPortOverride: port,
      dashboardPrefix: '/proxy',
      dashboardProxied: true,
      gatewayProfile: profile,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real secondary-profile TCP discovery write and fresh-client readback across clients',
    () async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final wire = ProfileModelWire();
      await wire.start();
      final dashboard = DashboardClient(
        host: '127.0.0.1',
        port: wire.server.port,
        pathPrefix: '/proxy',
        proxied: true,
        gatewayProfile: secondary,
      );
      final api = ApiClient(
        baseUrl: wire.baseUrl,
        pathPrefix: '/p/secondary',
        apiKey: 'synthetic-api-key',
        gatewayProfile: secondary,
      );
      final desktop = DesktopGatewayClient.fromConnection(
        connection(port: wire.server.port),
      );
      try {
        expect(
          (await dashboard.getAuxiliaryModels())['tasks'][0]['model'],
          'old',
        );
        expect(
          (await dashboard.getModelOptions())['providers'][0]['models'],
          contains('old'),
        );
        expect((await desktop.getModelInfo())['model'], 'old');
        expect((await dashboard.getMainModelRoute()).hasEndpoint, isFalse);
        expect(
          (await desktop.getModelOptions())['providers'][0]['models'],
          contains('old'),
        );
        expect((await api.getModelInfo())['model'], 'old');
        expect(
          (await api.getModelOptions())['providers'][0]['models'],
          contains('old'),
        );
        await dashboard.setAuxiliaryModel(
          task: 'vision',
          provider: 'openai',
          model: 'new-model',
        );
        final reader = DashboardClient(
          host: '127.0.0.1',
          port: wire.server.port,
          pathPrefix: '/proxy',
          proxied: true,
          gatewayProfile: secondary,
        );
        try {
          expect(
            (await reader.getAuxiliaryModels())['tasks'][0]['model'],
            'new-model',
          );
        } finally {
          reader.close();
        }
        await dashboard.setModel('main', 'openai', 'dashboard-main');
        expect((await dashboard.getModelInfo())['model'], 'dashboard-main');
        await api.setModel('main', 'openai', 'api-main');
        expect((await desktop.getModelInfo())['model'], 'api-main');
        expect(wire.assignments['launch'], 'launch-model');
        for (final request in wire.requests) {
          if (request['method'] == 'GET') {
            expect(request['query'], {'profile': secondary});
          } else {
            expect(request['body']['profile'], secondary);
            expect(request['body'].containsKey('api_key'), isFalse);
            expect(request['body'].containsKey('base_url'), isFalse);
          }
          if ((request['path'] as String).startsWith('/proxy/')) {
            expect(request['authorization'], isNull);
          } else {
            expect(request['path'], startsWith('/p/secondary/api/model/'));
            expect(request['authorization'], 'Bearer synthetic-api-key');
          }
        }
        final auxiliaryWrite = wire.requests.firstWhere(
          (r) => r['body']['scope'] == 'auxiliary',
        );
        expect(auxiliaryWrite['body']['confirm_expensive_model'], isFalse);
      } finally {
        dashboard.close();
        api.close();
        desktop.close();
        await wire.close();
        HttpOverrides.global = overrides;
      }
    },
  );

  test(
    'omitted launch profile stays omitted; unknown profile never retries unscoped',
    () async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final wire = ProfileModelWire();
      await wire.start();
      final launch = DashboardClient(
        host: '127.0.0.1',
        port: wire.server.port,
        proxied: true,
      );
      final unknown = DashboardClient(
        host: '127.0.0.1',
        port: wire.server.port,
        proxied: true,
        gatewayProfile: 'missing',
      );
      final api = ApiClient(baseUrl: wire.baseUrl, apiKey: 'synthetic-api-key');
      try {
        expect((await launch.getModelInfo())['model'], 'launch-model');
        expect((await launch.getMainModelRoute()).model, 'launch-model');
        await launch.getModelOptions();
        await launch.getAuxiliaryModels();
        await launch.setAuxiliaryModel(
          task: 'vision',
          provider: 'auto',
          model: 'launch-updated',
        );
        await api.getModelInfo();
        await api.getModelOptions();
        await api.setModel('main', 'openai', 'launch-api');
        expect(
          wire.requests.every(
            (r) =>
                !r['query'].containsKey('profile') &&
                !r['body'].containsKey('profile'),
          ),
          isTrue,
        );
        final start = wire.requests.length;
        await expectLater(unknown.getModelOptions(), throwsException);
        await expectLater(unknown.getAuxiliaryModels(), throwsException);
        await expectLater(
          unknown.setAuxiliaryModel(
            task: 'vision',
            provider: 'auto',
            model: '',
          ),
          throwsException,
        );
        expect(wire.requests.length - start, 3);
        final metadataStart = wire.requests.length;
        await expectLater(unknown.getMainModelRoute(), throwsException);
        expect(wire.requests.length - metadataStart, 1);
        expect(wire.requests.last['query'], {'profile': 'missing'});
        expect(wire.assignments, {'launch': 'launch-api', secondary: 'old'});
      } finally {
        launch.close();
        unknown.close();
        api.close();
        await wire.close();
        HttpOverrides.global = overrides;
      }
    },
  );

  for (final fail in [false, true]) {
    testWidgets(
      'auxiliary replacement fences held old write (failure=$fail) and readback',
      (tester) async {
        final held = Completer<http.Response>();
        var oldReads = 0;
        DashboardClient client(String profile) => DashboardClient(
          host: 'fixture.invalid',
          proxied: true,
          gatewayProfile: profile,
          httpClient: MockClient((request) async {
            expect(
              request.method == 'POST'
                  ? jsonDecode(request.body)['profile']
                  : request.url.queryParameters['profile'],
              profile,
            );
            if (request.method == 'POST') return held.future;
            if (request.url.path.endsWith('/options')) {
              return http.Response('{"providers":[]}', 200);
            }
            if (profile == 'old') oldReads++;
            return http.Response(
              jsonEncode({
                'tasks': [
                  {
                    'task': 'vision',
                    'provider': 'auto',
                    'model': profile,
                    'base_url': '',
                  },
                ],
              }),
              200,
            );
          }),
        );
        final old = client('old');
        final fresh = client('fresh');
        Widget view(DashboardClient c) =>
            testAppWithL10n(Scaffold(body: AuxiliaryModels(client: c)));
        await tester.pumpWidget(view(old));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pumpWidget(view(fresh));
        await tester.pumpAndSettle();
        held.complete(
          http.Response(fail ? '{}' : '{"ok":true}', fail ? 500 : 200),
        );
        await tester.pumpAndSettle();
        expect(
          oldReads,
          1,
        ); // No successor-client or departed-profile readback.
        expect(find.text('auto / fresh'), findsOneWidget);
        expect(find.text('auto / old'), findsNothing);
        expect(find.text('Auxiliary settings are unavailable.'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        old.close();
        fresh.close();
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }

  for (final phase in ['load', 'write', 'readback']) {
    testWidgets(
      'Settings replacement fences held old $phase and owns no injected client',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final held = Completer<http.Response>();
        var reads = 0;
        var closed = 0;
        final oldTransport = _TrackedClient((request) async {
          if (request.url.path.endsWith('/openapi.json')) {
            expect(request.url.queryParameters, isEmpty);
            return http.Response(jsonEncode(fallbackConfigSchema()), 200);
          }
          if (request.url.path.endsWith('/providers/custom-endpoints')) {
            return http.Response(
              '{"current":{"provider":"openai","model":"old-model","base_url":""},"endpoints":[]}',
              200,
            );
          }
          if (request.url.path.endsWith('/auxiliary')) {
            return http.Response('{"tasks":[]}', 200);
          }
          if (request.url.path.endsWith('/config')) {
            return http.Response('{"fallback_providers":[]}', 200);
          }
          if (request.method == 'POST') {
            if (phase == 'write') return held.future;
            return http.Response('{"ok":true}', 200);
          }
          if (request.url.path.endsWith('/options')) {
            return http.Response(
              '{"providers":[{"slug":"openai","models":["old-model","replacement-model"]}]}',
              200,
            );
          }
          reads++;
          if (phase == 'load' || phase == 'readback' && reads > 1) {
            return held.future;
          }
          return http.Response(
            '{"provider":"openai","model":"old-model"}',
            200,
          );
        }, () => closed++);
        final old = DashboardClient(
          host: 'fixture.invalid',
          proxied: true,
          gatewayProfile: 'old',
          httpClient: oldTransport,
        );
        final fresh = DashboardClient(
          host: 'fixture.invalid',
          proxied: true,
          gatewayProfile: 'fresh',
          httpClient: MockClient(
            (request) async => http.Response(
              request.url.path.endsWith('/openapi.json')
                  ? jsonEncode(fallbackConfigSchema())
                  : request.url.path.endsWith('/auxiliary')
                  ? '{"tasks":[]}'
                  : request.url.path.endsWith('/config')
                  ? '{"fallback_providers":[]}'
                  : request.url.path.endsWith('/providers/custom-endpoints')
                  ? '{"current":{"provider":"openai","model":"fresh-model","base_url":""},"endpoints":[]}'
                  : request.url.path.endsWith('/options')
                  ? '{"providers":[{"slug":"openai","models":["fresh-model"]}]}'
                  : '{"provider":"openai","model":"fresh-model"}',
              200,
            ),
          ),
        );
        final oldController = NgModelSettingsController(old);
        final freshController = NgModelSettingsController(fresh);
        var oldNotifications = 0;
        oldController.addListener(() => oldNotifications++);
        final loading = oldController.load();
        await tester.pump();
        Future<Object?>? writing;
        if (phase != 'load') {
          await loading;
          writing = oldController.setMain('openai', 'replacement-model');
          await tester.pump();
          if (phase == 'readback') expect(reads, 2);
        }
        oldController.dispose();
        final notificationFloor = oldNotifications;
        await freshController.load();
        held.complete(
          http.Response(
            phase == 'write'
                ? '{"ok":true}'
                : '{"provider":"openai","model":"old-model"}',
            200,
          ),
        );
        await loading;
        await writing;
        await tester.pump();
        expect(freshController.main!.model, 'fresh-model');
        expect(oldNotifications, notificationFloor);
        expect(reads, phase == 'readback' ? 2 : 1);
        expect(
          closed,
          0,
          reason: 'the page/controller never owns the supplied transport',
        );
        await tester.pumpWidget(
          testAppWithL10n(
            NgModelsPage(
              connection: connection(profile: 'fresh'),
              client: fresh,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('fresh-model'), findsOneWidget);
        expect(find.text('old-model'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        freshController.dispose();
        old.close();
        fresh.close();
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }

  testWidgets(
    'NextGen model page uses the selected profile gateway client',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final wire = ProfileModelWire();
      await tester.runAsync(wire.start);
      final gateway = NextGenGateway(connection(port: wire.server.port));
      try {
        await tester.pumpWidget(
          testAppWithL10n(
            NgModelsPage(
              connection: gateway.connection,
              client: gateway.dashboard,
            ),
          ),
        );
        for (var i = 0; i < 100 && wire.requests.length < 4; i++) {
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }
        await tester.pump();
        expect(wire.requests, isNotEmpty);
        expect(
          wire.requests
              .where((r) => r['path'] != '/proxy/openapi.json')
              .every((r) => r['query']['profile'] == secondary),
          isTrue,
        );
        expect(
          wire.requests
              .where((r) => r['path'] == '/proxy/openapi.json')
              .every((r) => (r['query'] as Map).isEmpty),
          isTrue,
        );
        expect(wire.assignments['launch'], 'launch-model');
        expect(gateway.dashboard.gatewayProfile, secondary);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        gateway.dispose();
        await tester.runAsync(wire.close);
        HttpOverrides.global = overrides;
      }
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
