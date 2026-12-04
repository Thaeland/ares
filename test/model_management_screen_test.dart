import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/client_certificate.dart';
import 'package:hermes_android/nextgen/data/model_settings_controller.dart';
import 'package:hermes_android/nextgen/ui/models_page.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'support/ng_migration_d3_app.dart';
import 'package:hermes_android/core/screens/settings_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/widgets/auxiliary_models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_test_utils.dart';
import 'support/fallback_config_contract.dart';

final connection = SavedConnection(
  id: 'models',
  label: 'Research',
  host: 'example.test',
  port: 8642,
  apiKey: 'synthetic',
  gatewayProfile: 'research & development',
  dashboardPrefix: '/proxy',
  dashboardProxied: true,
);

class ModelFixture {
  final requests = <http.Request>[];
  final writes = <Map<String, dynamic>>[];
  bool accepted = true;
  bool persist = true;
  bool fail = false;
  String endpoint = '';
  String? endpointAfterWrite;
  int routeStatus = 200;
  Map<String, dynamic>? routeOverride;
  List<Map<String, dynamic>> extraProviders = [];
  int closes = 0;
  Completer<http.Response>? heldWrite;
  Map<String, dynamic> main = {'provider': 'openai', 'model': 'old-model'};
  List<Map<String, dynamic>> tasks = [
    for (final id in [
      'vision',
      'compression',
      'web_extract',
      'session_search',
      'skills',
      'flush_memories',
      'future_custom_task',
    ])
      {
        'task': id,
        'label': id,
        'provider': 'auto',
        'model': '',
        'base_url': '',
      },
    {
      'task': 'custom_route',
      'provider': 'custom',
      'model': 'private-model',
      'base_url': 'https://private.example/v1',
    },
  ];
  late final DashboardClient client = DashboardClient.fromConnection(
    connection,
    httpClient: MockClient((request) async {
      requests.add(request);
      if (fail) throw Exception('offline');
      final path = request.url.path;
      if (path.endsWith('/openapi.json')) {
        expect(request.url.queryParameters, isEmpty);
        return http.Response(jsonEncode(fallbackConfigSchema()), 200);
      }
      if (path.endsWith('/config')) {
        return http.Response('{"fallback_providers":[]}', 200);
      }
      if (path.endsWith('/providers/custom-endpoints')) {
        return http.Response(
          jsonEncode(
            routeOverride ??
                {
                  'current': {...main, 'base_url': endpoint},
                  'endpoints': [],
                },
          ),
          routeStatus,
        );
      }
      if (path.endsWith('/set')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        writes.add(body);
        if (heldWrite != null) return heldWrite!.future;
        if (accepted && persist) {
          if (body['scope'] == 'main') {
            main = {'provider': body['provider'], 'model': body['model']};
            endpoint = endpointAfterWrite ?? endpoint;
          } else {
            tasks = [
              for (final task in tasks)
                if (task['task'] == body['task'])
                  {
                    ...task,
                    'provider': body['provider'],
                    'model': body['model'],
                  }
                else
                  task,
            ];
          }
        }
        return http.Response(jsonEncode({'ok': accepted}), 200);
      }
      return http.Response(
        jsonEncode(
          path.endsWith('/info')
              ? main
              : path.endsWith('/auxiliary')
              ? {'tasks': tasks}
              : {
                  'providers': [
                    ...extraProviders,
                    {
                      'slug': 'openai',
                      'models': ['old-model', 'new-model'],
                    },
                    {
                      'slug': 'other',
                      'models': ['other-model'],
                    },
                  ],
                },
        ),
        200,
      );
    }),
  );
}

Future<NgModelSettingsController> loaded(ModelFixture fixture) async {
  final c = NgModelSettingsController(fixture.client);
  addTearDown(c.dispose);
  addTearDown(fixture.client.close);
  await c.load();
  return c;
}

Future<void> mount(
  WidgetTester tester,
  ModelFixture f, {
  double scale = 1,
}) async {
  SharedPreferences.setMockInitialValues({});
  final gateway = NextGenGateway(connection, dashboard: f.client);
  addTearDown(gateway.dispose);
  await tester.pumpWidget(
    ngD3App(
      preferences: await SharedPreferences.getInstance(),
      gateway: gateway,
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: NgModelsPage(connection: connection, client: f.client),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final backend =
      (jsonDecode(
                File('test/fixtures/main_model_routes.json').readAsStringSync(),
              )
              as Map<String, dynamic>)['scenarios']
          as Map<String, dynamic>;
  for (final slug in [
    'openrouter',
    'openai-api',
    'anthropic',
    'nous',
    'openai-codex',
    'deepseek',
  ]) {
    test(
      'backend canonical $slug stays editable before and after save',
      () async {
        final snapshots = backend[slug] as Map<String, dynamic>;
        var saved = false;
        final writes = <Map<String, dynamic>>[];
        final reads = <String>[];
        final client = DashboardClient.fromConnection(
          connection,
          httpClient: MockClient((request) async {
            final path = request.url.path;
            if (path.endsWith('/openapi.json')) {
              expect(request.url.queryParameters, isEmpty);
              return http.Response(jsonEncode(fallbackConfigSchema()), 200);
            }
            expect(
              request.url.queryParameters['profile'],
              request.method == 'GET' ? connection.gatewayProfile : null,
            );
            if (path.endsWith('/set')) {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              writes.add(body);
              expect(body, {
                'scope': 'main',
                'provider': slug,
                'model': 'new-model',
                'profile': connection.gatewayProfile,
              });
              saved = true;
              return http.Response('{"ok":true}', 200);
            }
            final snapshot =
                snapshots[saved ? 'after' : 'before'] as Map<String, dynamic>;
            final Object payload;
            if (path.endsWith('/info')) {
              reads.add(saved ? 'after-info' : 'before-info');
              payload = snapshot['info']!;
            } else if (path.endsWith('/custom-endpoints')) {
              reads.add(saved ? 'after-route' : 'before-route');
              payload = snapshot['route']!;
            } else if (path.endsWith('/auxiliary')) {
              payload = {'tasks': []};
            } else if (path.endsWith('/config')) {
              payload = {'fallback_providers': []};
            } else {
              payload = {
                'providers': [
                  {
                    'slug': slug,
                    'is_user_defined': false,
                    'models': ['old-model', 'new-model'],
                  },
                ],
              };
            }
            return http.Response(jsonEncode(payload), 200);
          }),
        );
        addTearDown(client.close);
        final c = NgModelSettingsController(client);
        addTearDown(c.dispose);
        await c.load();
        expect(c.canChangeMain, isTrue);
        expect(await c.setMain(slug, 'new-model'), isA<NgModelSaved>());
        expect(writes, hasLength(1));
        expect(
          reads,
          containsAll([
            'before-info',
            'before-route',
            'after-info',
            'after-route',
          ]),
        );
        expect(c.canChangeMain, isTrue);
        await c.load();
        expect(c.canChangeMain, isTrue);
      },
    );
  }
  for (final key in ['override', 'unknown', 'custom', 'named']) {
    testWidgets(
      'backend $key route remains read-only and private endpoint absent',
      (tester) async {
        final snapshot = backend[key] as Map<String, dynamic>;
        final f = ModelFixture()
          ..main = Map<String, dynamic>.from(snapshot['info'] as Map)
          ..routeOverride = Map<String, dynamic>.from(snapshot['route'] as Map);
        final c = await loaded(f);
        expect(c.canChangeMain, isFalse);
        expect(
          await c.setMain('other', 'other-model'),
          isA<NgModelSaveFailed>(),
        );
        await mount(tester, f);
        expect(
          find.byKey(const ValueKey('ng-models-change-default')),
          findsNothing,
        );
        expect(find.textContaining('private.example'), findsNothing);
        expect(f.writes, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final scenario in [
    'builtin endpoint override',
    'named endpoint',
    'metadata unavailable',
    'metadata malformed',
    'metadata mismatched',
  ]) {
    test('actual info without base_url protects $scenario', () async {
      final f = ModelFixture();
      if (scenario == 'builtin endpoint override') {
        f.endpoint = 'https://private.example/v1';
      } else if (scenario == 'named endpoint') {
        f.main = {'provider': 'research-server', 'model': 'private-model'};
        f.routeOverride = {
          'current': {...f.main, 'base_url': ''},
          'endpoints': [
            {
              'id': 'research-server',
              'is_current': true,
              'base_url': 'https://private.example/v1',
              'api_key_preview': '<redacted>',
            },
          ],
        };
      } else if (scenario == 'metadata unavailable') {
        f.routeStatus = 404;
      } else if (scenario == 'metadata malformed') {
        f.routeOverride = {
          'current': {...f.main},
          'endpoints': [],
        };
      } else {
        f.routeOverride = {
          'current': {
            'provider': 'openai',
            'model': 'different',
            'base_url': '',
          },
          'endpoints': [],
        };
      }
      final c = await loaded(f);
      expect(f.main.containsKey('base_url'), isFalse);
      expect(c.canChangeMain, isFalse);
      expect(await c.setMain('other', 'other-model'), isA<NgModelSaveFailed>());
      expect(f.writes, isEmpty);
      if (scenario.startsWith('metadata')) {
        expect(c.canEditAux, isTrue);
        f.routeStatus = 200;
        f.routeOverride = null;
        await c.load();
        expect(c.canChangeMain, isTrue);
      }
    });
  }
  test(
    'api_url and user-defined catalogue rows cannot be assigned in either scope',
    () async {
      final f = ModelFixture()
        ..extraProviders = [
          {
            'slug': 'private-server',
            'models': ['secret-model'],
            'api_url': 'https://private.example/v1',
            'is_user_defined': true,
          },
          {
            'slug': 'legacy-server',
            'models': ['legacy-model'],
            'api_url': 'https://private.example/v1',
          },
          {
            'slug': 'named-server',
            'models': ['named-model'],
            'is_user_defined': true,
          },
        ];
      final c = await loaded(f);
      for (final pair in [
        ('private-server', 'secret-model'),
        ('legacy-server', 'legacy-model'),
        ('named-server', 'named-model'),
      ]) {
        expect(
          c.catalog!.assignable.map((p) => p.slug),
          isNot(contains(pair.$1)),
        );
        expect(await c.setMain(pair.$1, pair.$2), isA<NgModelSaveFailed>());
        expect(
          await c.setAux('vision', pair.$1, pair.$2),
          isA<NgModelSaveFailed>(),
        );
      }
      expect(f.writes, isEmpty);
    },
  );
  test(
    'readback endpoint override cannot report successful standard assignment',
    () async {
      final f = ModelFixture()
        ..endpointAfterWrite = 'https://private.example/v1';
      final c = await loaded(f);
      expect(await c.setMain('other', 'other-model'), isA<NgModelSaveFailed>());
      expect(c.canChangeMain, isFalse);
      expect(f.writes, hasLength(1));
    },
  );
  test('auxiliary save locks main and refresh through readback', () async {
    final f = ModelFixture()..heldWrite = Completer<http.Response>();
    final c = await loaded(f);
    final save = c.setAux('vision', 'auto', '');
    expect(c.saving, isTrue);
    expect(c.canChangeMain, isFalse);
    final reads = f.requests.length;
    await c.load();
    expect(f.requests.length, reads);
    f.heldWrite!.complete(http.Response('{"ok":true}', 200));
    expect(await save, isA<NgModelSaved>());
    expect(c.saving, isFalse);
    expect(c.canChangeMain, isTrue);
    expect(f.writes.single['scope'], 'auxiliary');
  });
  test('discovery failure retries without assignment writes', () async {
    final f = ModelFixture()..fail = true;
    final c = await loaded(f);
    expect(c.mainFailed, isTrue);
    expect(c.catalogFailed, isTrue);
    f.fail = false;
    await c.load();
    expect(c.main!.model, 'old-model');
    expect(c.main!.provider, 'openai');
    expect(c.canChangeMain, isTrue);
    expect(f.writes, isEmpty);
  });
  for (final outcome in ['saved', 'rejected', 'mismatch']) {
    test(
      'main changed provider/model $outcome requires exact readback',
      () async {
        final f = ModelFixture()
          ..accepted = outcome != 'rejected'
          ..persist = outcome != 'mismatch';
        final c = await loaded(f);
        final result = await c.setMain('other', 'other-model');
        expect(result is NgModelSaved, outcome == 'saved');
        expect(f.writes.single, {
          'scope': 'main',
          'provider': 'other',
          'model': 'other-model',
          'profile': 'research & development',
        });
        for (final request in f.requests.where((r) => r.method == 'GET')) {
          if (request.url.path == '/proxy/openapi.json') {
            expect(request.url.queryParameters, isEmpty);
          } else {
            expect(request.url.path, startsWith('/proxy/api/'));
            expect(
              request.url.queryParameters['profile'],
              'research & development',
            );
          }
        }
        expect(
          f.main,
          outcome == 'saved'
              ? {'provider': 'other', 'model': 'other-model'}
              : {'provider': 'openai', 'model': 'old-model'},
        );
      },
    );
  }
  test(
    'all server auxiliary tasks including unknown IDs editable but custom endpoints protected',
    () async {
      final f = ModelFixture();
      final c = await loaded(f);
      expect(c.auxTasks!.map((t) => t.task), f.tasks.map((t) => t['task']));
      expect(
        await c.setAux('future_custom_task', 'other', 'other-model'),
        isA<NgModelSaved>(),
      );
      expect(f.writes.single, {
        'scope': 'auxiliary',
        'task': 'future_custom_task',
        'provider': 'other',
        'model': 'other-model',
        'confirm_expensive_model': false,
        'profile': 'research & development',
      });
      expect(
        f.tasks.singleWhere((t) => t['task'] == 'future_custom_task')['model'],
        'other-model',
      );
      expect(
        await c.setAux('custom_route', 'other', 'other-model'),
        isA<NgModelSaveFailed>(),
      );
      expect(f.writes, hasLength(1));
    },
  );
  testWidgets(
    'compact large text unknown current main and helper tasks stay usable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = ModelFixture()
        ..main = {
          'provider': 'retired-provider',
          'model': 'unlisted-model-with-a-very-long-name',
        };
      await mount(tester, f, scale: 1.6);
      expect(
        find.textContaining('unlisted-model-with-a-very-long-name'),
        findsWidgets,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('ng-aux-future_custom_task')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('ng-aux-future_custom_task')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ng-aux-future_custom_task')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(f.writes, isEmpty);
    },
  );
  test('custom main endpoint is preserved read-only', () async {
    final f = ModelFixture()
      ..main = {'provider': 'custom', 'model': 'private-model'}
      ..endpoint = 'https://private.example/v1';
    final c = await loaded(f);
    expect(c.canChangeMain, isFalse);
    expect(c.main!.model, 'private-model');
    expect(await c.setMain('other', 'other-model'), isA<NgModelSaveFailed>());
    expect(f.writes, isEmpty);
  });
  test(
    'disposal fences held main write without closing injected client',
    () async {
      final f = ModelFixture()..heldWrite = Completer<http.Response>();
      final c = NgModelSettingsController(f.client);
      addTearDown(f.client.close);
      await c.load();
      final save = c.setMain('other', 'other-model');
      final reads = f.requests
          .where((r) => r.url.path.endsWith('/info'))
          .length;
      c.dispose();
      f.heldWrite!.complete(http.Response('{"ok":true}', 200));
      expect(await save, isA<NgModelSaveFailed>());
      expect(
        f.requests.where((r) => r.url.path.endsWith('/info')),
        hasLength(reads),
      );
      expect(await f.client.getModelInfo(), isNotEmpty);
    },
  );
  test('missing mTLS identity is safely retryable and disposable', () async {
    final missing = connection.copyWith(
      clientCertificate: const ClientCertificateConfig(
        label: 'Missing test identity',
        certificatePemPath: '/nonexistent-model-test/cert.pem',
        privateKeyPemPath: '/nonexistent-model-test/key.pem',
      ),
    );
    late DashboardClient client;
    expect(
      () {
        client = DashboardClient.fromConnection(missing);
      },
      returnsNormally,
      reason:
          'Missing identity must reach retryable model UI, not throw at construction.',
    );
    addTearDown(client.close);
    final c = NgModelSettingsController(client);
    addTearDown(c.dispose);
    for (var i = 0; i < 2; i++) {
      await c.load();
      expect(c.mainFailed, isTrue);
      expect(c.canChangeMain, isFalse);
    }
  });
  testWidgets('Settings does not build editors or perform model discovery', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final f = ModelFixture();
    addTearDown(f.client.close);
    await tester.pumpWidget(
      testAppWithL10n(
        SettingsScreen(
          connectionManager: ConnectionManager(
            await SharedPreferences.getInstance(),
          ),
          connection: connection,
          dashboardClient: f.client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = find
        .descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    for (var i = 0; i < 12; i++) {
      expect(find.byType(AuxiliaryModels), findsNothing);
      expect(find.byType(NgModelsPage), findsNothing);
      await tester.drag(scroll, const Offset(0, -350));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(f.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
