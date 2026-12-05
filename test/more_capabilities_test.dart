import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/nextgen/data/more_capabilities.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

NextGenGateway gateway(
  String id,
  Future<http.Response> Function(http.Request) respond, {
  String? profile,
  bool rest = false,
}) {
  final connection = SavedConnection(
    id: id,
    label: id,
    host: 'fixture.invalid',
    port: 8642,
    apiKey: 'more-key',
    dashboardProxied: !rest,
    gatewayProfile: profile,
    desktopGatewayUrl: rest ? null : 'https://fixture.invalid:8642',
  );
  final g = NextGenGateway(
    connection,
    dashboard: DashboardClient.fromConnection(
      connection,
      httpClient: MockClient(respond),
    ),
  );
  addTearDown(() {
    if (!g.isDisposed) g.dispose();
  });
  return g;
}

http.Response catalog(List<Object> providers) =>
    http.Response(jsonEncode({'providers': providers}), 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'discovery is lazy, scoped, single-flight and caches only real success',
    () async {
      final held = Completer<http.Response>();
      final requests = <http.Request>[];
      final g = gateway('lazy', (r) async {
        requests.add(r);
        return held.future;
      }, profile: 'research');
      final state = MoreCapabilities.forGateway(g);
      expect(requests, isEmpty);
      final first = state.load();
      expect(state.load(), same(first));
      held.complete(
        catalog([
          {'slug': 'openai-codex'},
          {'id': 'deepseek'},
        ]),
      );
      await first;
      expect(requests, hasLength(1));
      expect(requests.single.url.path, endsWith('/api/model/options'));
      expect(requests.single.url.queryParameters['profile'], 'research');
      expect(state.providers, {'openai-codex', 'deepseek'});
      expect(state.error, isNull);
      expect(state.loading, isFalse);
      await state.load();
      expect(requests, hasLength(1));
    },
  );

  test(
    'failure remains unknown and explicit retry fetches real catalog',
    () async {
      var reads = 0;
      final state = MoreCapabilities.forGateway(
        gateway('retry', (_) async {
          if (++reads == 1) {
            return http.Response('{"error":"held outage"}', 503);
          }
          return catalog([]);
        }),
      );
      await state.load();
      expect(reads, 1);
      expect(state.providers, isNull);
      expect(state.error, isNotEmpty);
      expect(state.loading, isFalse);
      await state.load();
      expect(reads, 2);
      expect(state.providers, isEmpty);
      expect(state.error, isNull);
    },
  );

  test('malformed success is not an empty supported inventory', () async {
    final state = MoreCapabilities.forGateway(
      gateway('malformed', (_) async => http.Response('{}', 200)),
    );
    await state.load();
    expect(state.providers, isNull);
    expect(state.error, contains('Missing provider catalog'));
  });

  for (final fail in [false, true]) {
    test(
      'revoked account cannot publish held ${fail ? 'error' : 'success'} or notify',
      () async {
        final held = Completer<http.Response>();
        final state = MoreCapabilities.forGateway(
          gateway('revoked-$fail', (_) => held.future),
        );
        var notifications = 0;
        state.addListener(() => notifications++);
        final pending = state.load();
        final lease = ConnectionMutationBarrier.begin([
          state.gateway.connection.id,
        ]);
        lease.release();
        held.complete(
          fail
              ? http.Response('{}', 503)
              : catalog([
                  {'slug': 'openai'},
                ]),
        );
        await pending;
        expect(state.providers, isNull);
        expect(state.error, isNull);
        expect(notifications, 0);
      },
    );
  }

  test(
    'disposed owner ignores held catalog while replacement profile owns its result',
    () async {
      final held = Completer<http.Response>();
      final oldGateway = gateway(
        'replacement',
        (_) => held.future,
        profile: 'old',
      );
      final old = MoreCapabilities.forGateway(oldGateway);
      final pending = old.load();
      // Dispose explicitly and avoid a second disposal from the fixture.
      oldGateway.dispose();
      final next = MoreCapabilities.forGateway(
        gateway(
          'replacement-new',
          (_) async => catalog([
            {'slug': 'deepseek'},
          ]),
          profile: 'next',
        ),
      );
      await next.load();
      held.complete(
        catalog([
          {'slug': 'openai'},
        ]),
      );
      await pending;
      expect(old.providers, isNull);
      expect(old.error, isNull);
      expect(next.providers, {'deepseek'});
    },
  );

  test('REST-only owner never probes a dashboard fallback', () async {
    var reads = 0;
    final state = MoreCapabilities.forGateway(
      gateway('rest', (_) async {
        reads++;
        return catalog([]);
      }, rest: true),
    );
    await state.load();
    expect(state.dashboardAvailable, isFalse);
    expect(reads, 0);
    expect(state.providers, isNull);
    expect(state.error, isNull);
  });
}
