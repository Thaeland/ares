// Controlled transport for the production NextGen subtree of HermesApp.
// NotificationClientFactory remains independent: its missing pre-navigation
// authority read is an enabled assertion, never implemented by this fixture.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Socket extends Fake implements WsClient {}

class NgD1RootGateway extends NextGenGateway {
  NgD1RootGateway(super.connection)
    : super(
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: _http(connection),
        ),
        restHttpClient: _http(connection),
      );
  static http.Client _http(SavedConnection connection) => MockClient((
    request,
  ) async {
    final path = request.url.path;
    if (path.endsWith('/auth/password-login')) {
      return http.Response(
        '{}',
        200,
        headers: {'set-cookie': 'hermes_session_at=fixture-cookie; HttpOnly'},
      );
    }
    if (path == '/' || path == connection.dashboardPrefix) {
      return http.Response(
        'window.__HERMES_SESSION_TOKEN__="fixture-token";',
        200,
      );
    }
    if (path.endsWith('/messages')) {
      return http.Response('{"data":[],"messages":[]}', 200);
    }
    if (path.endsWith('/sessions')) {
      return http.Response('{"sessions":[],"data":[],"has_more":false}', 200);
    }
    if (path.contains('/sessions/')) {
      return http.Response(
        jsonEncode({
          'session': {
            'id': path.split('/').last,
            'title': 'Verified root chat',
            'message_count': 2,
            'source': 'mobile',
          },
        }),
        200,
      );
    }
    return http.Response('{}', 200);
  });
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
    if (method == 'session.resume') {
      return {'session_id': 'runtime', 'running': false, 'open_requests': []};
    }
    if (method == 'session.create') {
      return {'session_id': 'runtime', 'stored_session_id': 'stored'};
    }
    if (method == 'prompt.submit') return {'status': 'started'};
    return {};
  }
}
