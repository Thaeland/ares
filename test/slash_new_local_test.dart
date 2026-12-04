import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d5_root.dart';
import 'support/ng_migration_d5_rpc.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

NgChatController _chat(WidgetTester tester) =>
    tester.widget<NgChatView>(find.byType(NgChatView)).chat;

Future<void> _command(WidgetTester tester, String line) async {
  await tester.enterText(find.byKey(const Key('ng-composer-field')), line);
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await pumpNgD5(tester);
}

class _Fixture {
  final rpc = <(String, Map<String, dynamic>)>[];
  final writes = <http.Request>[];
  late NextGenGateway gateway;

  Future<void> mount(
    WidgetTester tester, {
    bool rest = false,
    bool stored = true,
  }) async {
    final connection = SavedConnection(
      id: 'slash-new',
      label: 'Fixture',
      host: 'fixture.invalid',
      port: rest ? 8642 : 9119,
      apiKey: 'fixture-key',
      singleLogin: !rest,
      dashboardProxied: !rest,
      signInMethod: 'none',
      desktopGatewayUrl: rest ? null : 'http://fixture.invalid:9119',
    );
    final client = MockClient((request) async {
      if (request.method != 'GET') writes.add(request);
      final path = request.url.path;
      return http.Response(
        jsonEncode(
          path.endsWith('/messages')
              ? {'data': <Object>[]}
              : path.contains('model')
              ? {'model': 'fixture-model'}
              : {
                  (rest ? 'data' : 'sessions'): [
                    {
                      'id': 'slash-new-session',
                      'title': 'Original',
                      'model': 'fixture-model',
                      'message_count': 0,
                      'source': 'desktop',
                    },
                  ],
                  'has_more': false,
                },
        ),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    gateway = rest
        ? NgD5RestGateway(connection, client: client)
        : NgD5RpcGateway(
            connection,
            dashboard: DashboardClient.fromConnection(
              connection,
              httpClient: client,
            ),
            respond: (method, params) async {
              rpc.add((method, Map<String, dynamic>.of(params)));
              return switch (method) {
                'session.resume' => {
                  'session_id': 'runtime-original',
                  'running': false,
                  'info': {'model': 'fixture-model'},
                },
                'slash.list' => {
                  'pairs': [
                    ['/new', 'New chat'],
                    ['/reset', 'New chat'],
                    ['/status', 'Status'],
                  ],
                  'canon': {'/reset': '/new'},
                },
                'slash.exec' => {'type': 'text', 'text': 'command ran'},
                _ => {},
              };
            },
          );
    if (stored) {
      HermesDeepLinkService.shared.handleRawLink(
        'hermes://session/slash-new-session',
      );
    }
    await mountNgD5Root(tester, gateway);
    await pumpNgD5(tester);
  }

  void expectNoDispatch() {
    expect(
      rpc.where(
        (c) => {
          'slash.exec',
          'command.dispatch',
          'prompt.submit',
          'session.create',
        }.contains(c.$1),
      ),
      isEmpty,
    );
    expect(writes, isEmpty, reason: 'a local command never leaks as prose');
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    mockChatImageRecovery();
    HermesDeepLinkService.shared.resetForTesting();
  });
  tearDown(() => HermesDeepLinkService.shared.resetForTesting());

  for (final rest in [false, true]) {
    for (final command in ['/new', '/reset', '//new', '/NEW', '/new ']) {
      testWidgets('NextGen ${rest ? "REST unsupported" : "RPC"}: $command '
          'opens a fresh draft locally', (tester) async {
        final fixture = _Fixture();
        await fixture.mount(tester, rest: rest);
        final original = _chat(tester);
        expect(original.storedId, 'slash-new-session');
        await _command(tester, command);
        fixture.expectNoDispatch();
        final fresh = _chat(tester);
        expect(fresh, isNot(same(original)));
        expect(fresh.isNew, isTrue);
        expect(fresh.storedId, isNull);
        expect(
          find.byType(NgChatView),
          findsOneWidget,
          reason:
              'NextGen replaces the active root rather than stacking Classic routes',
        );
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('ng-composer-field')))
              .controller!
              .text,
          isEmpty,
        );
      });
    }
  }

  testWidgets('a fresh NextGen draft preserves the parent model', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.mount(tester);
    expect(_chat(tester).model, 'fixture-model');
    await _command(tester, '/new');
    fixture.expectNoDispatch();
    expect(_chat(tester).model, 'fixture-model');
  });

  testWidgets('/new with a title names the fresh NextGen draft', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.mount(tester);
    await _command(tester, '/new My next chat');
    fixture.expectNoDispatch();
    expect(_chat(tester).isNew, isTrue);
    expect(_chat(tester).title, 'My next chat');
  });

  testWidgets('a fresh NextGen draft inherits its project working directory', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.mount(tester, stored: false);
    expect(_chat(tester).startIn('/srv/imagery'), isTrue);
    await tester.pump();
    await _command(tester, '/new');
    fixture.expectNoDispatch();
    expect(_chat(tester).workingDirectory, '/srv/imagery');
  });

  testWidgets('new/resume leaves the original gateway event owner intact', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.mount(tester);
    final original = _chat(tester);
    await _command(tester, '/new');
    HermesDeepLinkService.shared.handleRawLink(
      'hermes://session/slash-new-session',
    );
    await pumpNgD5(tester);
    final returned = _chat(tester);
    expect(returned.storedId, original.storedId);
    fixture.gateway.debugEmit(
      StreamEvent(
        type: 'message.start',
        sessionId: returned.runtimeId,
        data: const {},
      ),
    );
    fixture.gateway.debugEmit(
      StreamEvent(
        type: 'message.delta',
        sessionId: returned.runtimeId,
        data: const {'text': 'Returned owner reply'},
      ),
    );
    fixture.gateway.debugEmit(
      StreamEvent(
        type: 'message.complete',
        sessionId: returned.runtimeId,
        data: const {'status': 'complete'},
      ),
    );
    await pumpNgD5(tester);
    expect(find.text('Returned owner reply'), findsOneWidget);
    fixture.expectNoDispatch();
  });

  testWidgets('gateway-owned /status still runs through slash.exec once', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.mount(tester);
    final original = _chat(tester);
    await _command(tester, '/status');
    final exec = fixture.rpc.where((c) => c.$1 == 'slash.exec').toList();
    expect(exec, hasLength(1));
    expect(exec.single.$2, {
      'session_id': 'runtime-original',
      'command': 'status',
    });
    expect(fixture.rpc.where((c) => c.$1 == 'prompt.submit'), isEmpty);
    expect(fixture.writes, isEmpty);
    expect(_chat(tester), same(original));
  });
}
