import 'package:http/http.dart' as http;
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'ng_rpc_fixture_socket.dart';

/// Controlled RPC boundary, not a replacement controller or shell. Callers
/// explicitly model production RPC results and inspect exact wire parameters.
class NgD5RpcGateway extends NextGenGateway {
  NgD5RpcGateway(
    super.connection, {
    required DashboardClient dashboard,
    required this.respond,
  }) : super(dashboard: dashboard);

  final Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)
  respond;
  final calls = <(String, Map<String, dynamic>)>[];
  late final _socket = NgRpcFixtureSocket(call);

  @override
  WsClient? get socket => _socket;

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => _socket;

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, Map<String, dynamic>.of(params)));
    return respond(method, params);
  }
}

/// REST bytes still pass through GatewayChatClient/ApiClient. There is no
/// WebSocket on this fixture's REST account; reject unrelated admin RPC reads
/// immediately rather than leaving real connection-wait timers in widget tests.
class NgD5RestGateway extends NextGenGateway {
  NgD5RestGateway(
    super.connection, {
    required http.Client client,
    super.dashboard,
  }) : super(restHttpClient: client);
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => throw StateError('REST fixture has no WebSocket');
}
