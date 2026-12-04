// API-only compatibility and model inventory contracts on real NextGen UI.
// NextGen commits an explicitly chosen provider/model row, not a Classic
// two-stage radio/Apply form; see the reviewed coverage mapping in the report.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_c_chat.dart';

Map<String, dynamic> _provider(
  String slug,
  List<String> models, {
  bool? configured,
  String? source,
}) => {
  'slug': slug,
  'models': models,
  'is_user_defined': ?configured,
  'is_current': ?configured,
  'source': ?source,
};

class _Wire {
  _Wire(this.options);
  final Map<String, dynamic> options;
  final requests = <http.Request>[];
  final writes = <(String, Map<String, dynamic>)>[];
  late final client = MockClient((request) async {
    requests.add(request);
    // This fixture is a real API-server-only account, not an accidentally
    // available dashboard. Record and refuse any dashboard-port fallback.
    if (request.url.port != 8642) {
      return http.Response('No Dashboard on this account', 404);
    }
    expect(request.headers['Authorization'], 'Bearer fixture-key');
    final path = request.url.path;
    if (request.method == 'POST') {
      writes.add((
        path,
        Map<String, dynamic>.from(jsonDecode(request.body) as Map),
      ));
      if (path == '/v1/chat/completions') {
        return http.Response(
          'data: {"choices":[{"delta":{"content":"Done"}}]}\n\ndata: [DONE]\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }
      if (path == '/api/sessions') {
        return http.Response('{"session":{"id":"draft-session"}}', 201);
      }
      return http.Response('{"session_id":"api-session"}', 200);
    }
    if (path.endsWith('/messages')) return http.Response('{"data":[]}', 200);
    if (path == '/api/model/options') {
      return http.Response(jsonEncode(options), 200);
    }
    if (path == '/v1/models') {
      return http.Response('{"data":[{"id":"old-model"}]}', 200);
    }
    if (path.startsWith('/api/sessions/')) {
      return http.Response(
        jsonEncode({
          'session': {
            'id': path.split('/').last,
            'model': options['session_model'] ?? 'old-model',
          },
        }),
        200,
      );
    }
    return http.Response('{}', 404);
  });
}

Future<NgMigrationCChat> _mount(
  WidgetTester tester,
  _Wire wire, {
  bool draft = false,
  String model = 'old-model',
  double textScale = 1,
}) async {
  final connection = SavedConnection(
    id: 'api-only-test',
    label: 'API only',
    host: 'api.fixture',
    port: 8642,
    apiKey: 'fixture-key',
  );
  final gateway = NextGenGateway(
    connection,
    restHttpClient: wire.client,
    dashboard: DashboardClient.fromConnection(
      connection,
      httpClient: wire.client,
    ),
  );
  final fixture = NgMigrationCChat.withGateway(
    gateway,
    sessionId: draft ? null : 'api-session',
  );
  fixture.chat.model = model;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await fixture.chat.open();
  await fixture.pump(tester);
  await _frames(tester);
  return fixture;
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
}

Finder _in(Finder child) =>
    find.descendant(of: find.byType(BottomSheet), matching: child);
Future<void> _open(WidgetTester tester, _Wire wire) async {
  await tester.tap(find.byKey(const ValueKey('ng-model-picker')));
  await _frames(tester);
  expect(
    wire.requests.where((r) => r.url.port != 8642),
    isEmpty,
    reason:
        'API-only model inventory and mutations must never require or probe Dashboard',
  );
  expect(wire.requests.any((r) => r.url.path == '/api/model/options'), isTrue);
}

Map<String, dynamic> _searchOptions() => {
  'model': 'shared-model',
  'provider': 'alpha',
  'providers': [
    _provider('alpha', ['shared-model']),
    _provider('beta', ['shared-model']),
    _provider('nous', ['anthropic/claude-fable-5', 'gpt-5']),
  ],
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'API-server-only model picker applies the exact lock before a completion without Dashboard',
    (tester) async {
      final wire = _Wire({
        'model': 'profile-model',
        'provider': 'nous',
        'providers': [
          _provider('nous', ['old-model', 'new-model']),
        ],
      });
      final fixture = await _mount(tester, wire, model: 'stale-list-model');
      await _open(tester, wire);
      await tester.tap(_in(find.text('new-model')));
      await _frames(tester);
      final lock = wire.writes.singleWhere(
        (w) => w.$1 == '/api/sessions/api-session/model',
      );
      expect(lock.$2, {
        'provider': 'nous',
        'model': 'new-model',
        'require_model_lock': true,
      });
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'Use the selected model',
      );
      await tester.pump();
      await tester.tap(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
      );
      await _frames(tester);
      final completion = wire.writes.singleWhere(
        (w) => w.$1 == '/v1/chat/completions',
      );
      expect(
        wire.writes.indexOf(lock),
        lessThan(wire.writes.indexOf(completion)),
      );
      expect(completion.$2, containsPair('model', 'new-model'));
      expect(completion.$2, containsPair('provider', 'nous'));
      expect(fixture.chat.model, 'new-model');
      expect(
        wire.requests.every(
          (r) => r.url.host == 'api.fixture' && r.url.port == 8642,
        ),
        isTrue,
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'draft selection creates a locked stored session before its first completion',
    (tester) async {
      final wire = _Wire({
        'model': 'old-model',
        'provider': 'nous',
        'providers': [
          _provider('nous', ['old-model', 'new-model']),
        ],
      });
      final fixture = await _mount(tester, wire, draft: true);
      await _open(tester, wire);
      await tester.tap(_in(find.text('new-model')));
      await _frames(tester);
      expect(
        wire.requests.any(
          (r) =>
              r.method == 'GET' && r.url.path == '/api/sessions/draft-session',
        ),
        isFalse,
      );
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'First turn',
      );
      await tester.pump();
      await tester.tap(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
      );
      await _frames(tester);
      final create = wire.writes.singleWhere((w) => w.$1 == '/api/sessions');
      expect(create.$2, containsPair('require_model_lock', true));
      expect(create.$2, containsPair('provider', 'nous'));
      expect(create.$2, containsPair('model', 'new-model'));
      final completion = wire.writes.singleWhere(
        (w) => w.$1 == '/v1/chat/completions',
      );
      expect(
        wire.writes.indexOf(create),
        lessThan(wire.writes.indexOf(completion)),
      );
      expect(completion.$2, containsPair('model', 'new-model'));
      expect(completion.$2, containsPair('provider', 'nous'));
      expect(fixture.chat.storedId, 'draft-session');
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'model search filters names/provider pairs without automatic selection or writes',
    (tester) async {
      final wire = _Wire(_searchOptions());
      await _mount(tester, wire, model: 'shared-model');
      await _open(tester, wire);
      final search = find.byKey(const ValueKey('ng-model-search'));
      await tester.enterText(search, '  FaBlE  ');
      await _frames(tester);
      expect(_in(find.text('anthropic/claude-fable-5')), findsOneWidget);
      expect(_in(find.text('gpt-5')), findsNothing);
      expect(wire.writes, isEmpty);
      await tester.enterText(search, '  BeTa  ');
      await _frames(tester);
      expect(_in(find.text('shared-model')), findsOneWidget);
      expect(_in(find.text('alpha')), findsNothing);
      expect(wire.writes, isEmpty);
      await tester.enterText(search, 'no-such-model');
      await _frames(tester);
      expect(_in(find.text('shared-model')), findsNothing);
      expect(wire.writes, isEmpty);
      await tester.enterText(search, '');
      await _frames(tester);
      expect(_in(find.text('shared-model')), findsNWidgets(2));
      expect(wire.writes, isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'cancelled model search resets when the picker reopens with no mutation',
    (tester) async {
      final wire = _Wire(_searchOptions());
      await _mount(tester, wire);
      await _open(tester, wire);
      await tester.enterText(
        find.byKey(const ValueKey('ng-model-search')),
        'not-a-model',
      );
      await _frames(tester);
      Navigator.of(
        tester.element(find.byKey(const ValueKey('ng-model-search'))),
      ).pop();
      await _frames(tester);
      expect(wire.writes, isEmpty);
      await _open(tester, wire);
      expect(
        tester
                .widget<TextField>(
                  find.byKey(const ValueKey('ng-model-search')),
                )
                .controller
                ?.text ??
            '',
        isEmpty,
      );
      expect(_in(find.text('shared-model')), findsNWidgets(2));
      expect(wire.writes, isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final scenario in [
    (412.0, 860.0, 340.0, 1.0),
    (320.0, 860.0, 340.0, 2.0),
    (860.0, 412.0, 180.0, 1.0),
  ]) {
    final (width, height, keyboard, scale) = scenario;
    testWidgets(
      'model search and explicit choice fit above keyboard at $width x $height scale=$scale',
      (tester) async {
        tester.view.physicalSize = Size(width, height);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final wire = _Wire(_searchOptions());
        await _mount(tester, wire, textScale: scale);
        await _open(tester, wire);
        final search = find.byKey(const ValueKey('ng-model-search'));
        await tester.ensureVisible(search);
        await tester.enterText(search, 'fable');
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await _frames(tester);
        await tester.ensureVisible(search);
        expect(
          tester.getRect(search).bottom,
          lessThanOrEqualTo(height - keyboard),
        );
        final row = _in(find.text('anthropic/claude-fable-5'));
        await tester.ensureVisible(row);
        await _frames(tester);
        expect(
          tester.getRect(row).bottom,
          lessThanOrEqualTo(height - keyboard),
        );
        expect(wire.writes, isEmpty);
        await tester.tap(row);
        await _frames(tester);
        expect(
          wire.writes.single.$2,
          containsPair('model', 'anthropic/claude-fable-5'),
        );
        expect(wire.writes.single.$2, containsPair('provider', 'nous'));
        expect(tester.takeException(), isNull);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'duplicate model ids need an explicit provider/model row choice',
    (tester) async {
      final wire = _Wire(_searchOptions());
      await _mount(tester, wire, model: 'shared-model');
      await _open(tester, wire);
      expect(_in(find.text('shared-model')), findsNWidgets(2));
      expect(wire.writes, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('ng-model-search')),
        'beta',
      );
      await _frames(tester);
      await tester.tap(_in(find.text('shared-model')));
      await _frames(tester);
      expect(wire.writes.single.$2, {
        'provider': 'beta',
        'model': 'shared-model',
        'require_model_lock': true,
      });
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  final inventoryCases =
      <
        ({
          String name,
          String current,
          List<Map<String, dynamic>> providers,
          List<String> present,
          List<String> absent,
        })
      >[
        (
          name: 'configured providers only',
          current: 'chat-llm',
          providers: [
            _provider('nous', ['ghost-model'], configured: false),
            _provider('custom:halogen', [
              'chat-llm',
              'util-model',
            ], configured: true),
          ],
          present: ['chat-llm', 'util-model'],
          absent: ['ghost-model'],
        ),
        (
          name: 'local-runtime and MoA without flags',
          current: 'chat-llm',
          providers: [
            _provider('nous', ['ghost-model'], configured: false),
            _provider(
              'local',
              ['local-model'],
              configured: false,
              source: 'local-runtime',
            ),
            _provider(
              'moa',
              ['moa-model'],
              configured: false,
              source: 'virtual',
            ),
            _provider('custom:halogen', ['chat-llm'], configured: true),
          ],
          present: ['local-model', 'moa-model'],
          absent: ['ghost-model'],
        ),
        (
          name: 'session-pinned hidden provider',
          current: 'ghost-model',
          providers: [
            _provider('nous', ['ghost-model'], configured: false),
            _provider('custom:halogen', ['chat-llm'], configured: true),
          ],
          present: ['ghost-model', 'chat-llm'],
          absent: [],
        ),
        (
          name: 'configured empty provider never falls back to full catalog',
          current: 'ghost-a',
          providers: [
            _provider('custom:empty', [], configured: true),
            _provider('nous', ['ghost-a', 'ghost-b'], configured: false),
          ],
          present: ['ghost-a'],
          absent: ['ghost-b'],
        ),
        (
          name:
              'missing session model cannot leak a phantom hidden-provider row',
          current: 'deleted-model',
          providers: [
            _provider('nous', ['ghost-model'], configured: false),
            _provider('custom:halogen', ['chat-llm'], configured: true),
          ],
          present: ['chat-llm'],
          absent: ['ghost-model'],
        ),
        (
          name: 'configured phantom fallback is never automatically selected',
          current: 'deleted-model',
          providers: [
            _provider('custom:halogen', ['chat-llm'], configured: true),
            _provider('nous', ['ghost-model'], configured: false),
          ],
          present: ['chat-llm'],
          absent: ['ghost-model'],
        ),
        (
          name: 'one remaining provider copy has no ambiguous-provider banner',
          current: 'shared-model',
          providers: [
            _provider('nous', ['shared-model'], configured: false),
            _provider('custom:halogen', ['shared-model'], configured: true),
          ],
          present: ['shared-model'],
          absent: [],
        ),
        (
          name: 'full legacy list when nothing is configured',
          current: 'legacy-model',
          providers: [
            _provider('nous', ['legacy-model'], configured: false),
            _provider('openrouter', ['other-model'], configured: false),
          ],
          present: ['legacy-model', 'other-model'],
          absent: [],
        ),
      ];
  for (final c in inventoryCases) {
    testWidgets(
      'API-only inventory: ${c.name}',
      (tester) async {
        final wire = _Wire({
          'model': c.current,
          'provider': 'custom:halogen',
          'session_model': c.current,
          'providers': c.providers,
        });
        await _mount(tester, wire, model: c.current);
        await _open(tester, wire);
        for (final name in c.present) {
          expect(_in(find.text(name)), findsOneWidget);
        }
        for (final name in c.absent) {
          expect(_in(find.text(name)), findsNothing);
        }
        expect(
          wire.writes,
          isEmpty,
          reason:
              'inventory, a pinned model or fallback must never commit an implicit selection',
        );
        if (c.name.contains('banner')) {
          expect(find.textContaining('multiple providers'), findsNothing);
        }
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
