// Actual REST gateway/controller transport fixture. No alternate chat UI.
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';

class NgMigrationD1ApiGateway extends NextGenGateway {
  NgMigrationD1ApiGateway(this.client, {SavedConnection? connection})
    : super(
        connection ??
            SavedConnection(
              id: 'ng-d1-api',
              label: 'API fixture',
              host: 'api.fixture',
              port: 8642,
              apiKey: 'fixture-key',
            ),
      ) {
    chatClient = GatewayChatClient(client);
  }
  final ApiClient client;
  late final GatewayChatClient chatClient;
  @override
  ApiClient get sessionApi => client;
  @override
  GatewayChatClient get restChat => chatClient;
  @override
  void dispose() {
    client.close();
    super.dispose();
  }
}
