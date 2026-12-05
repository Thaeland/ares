// Fault injection ONLY at the dispatch boundary of physically received requests.
// No connection/resume/submit override. A positive gate still must call the
// original socket response; only the peer's physical frames count as responses.
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';

class NotificationFaultGateway extends NextGenGateway {
  NotificationFaultGateway(super.connection);

  final responseGates = <String, bool Function(Object?)>{};

  @override
  bool acceptServerRequest(GatewayServerRequest request) {
    final gate = responseGates[request.id];
    if (gate == null) return super.acceptServerRequest(request);
    return super.acceptServerRequest(
      GatewayServerRequest.forTesting(
        id: request.id,
        method: request.method,
        params: request.params,
        respond: (result) => gate(result) && request.respond(result),
      ),
    );
  }
}
