import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_wire_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
  });

  test('product controller submits ordinary text through retained WAL owner', () async {
    final server = (await BindingServer.start())..creates = 1;
    final gateway = NextGenGateway(server.connection);
    final chat = NgChatController(gateway, sessionId: 'stored');
    addTearDown(() async {
      chat.dispose();
      gateway.dispose();
      await server.close();
    });
    await chat.open();
    expect(await chat.send('ordinary text'), isTrue);
    final owner = gateway.stockOwner().session.findChat('stored');
    expect(owner, isNotNull);
    expect(owner!.snapshot.wireEmitted, isTrue);
    expect(await gateway.stockOwner().session.pendingStore.load(
      gateway.stockOwner().session.scope,
    ), isNotEmpty);
    expect(server.prompts, hasLength(1));
  });

  test('duplicate product routes cannot bypass shared owner admission', () async {
    final server = (await BindingServer.start())..creates = 1;
    final gateway = NextGenGateway(server.connection);
    final first = NgChatController(gateway, sessionId: 'stored');
    final alias = NgChatController(gateway, sessionId: 'stored');
    addTearDown(() async {
      first.dispose();
      alias.dispose();
      gateway.dispose();
      await server.close();
    });
    await first.open();
    await alias.open();
    expect(await first.send('first'), isTrue);
    expect(await alias.send('must not emit'), isFalse);
    expect(server.prompts, hasLength(1));
    expect(alias.running, isTrue);
  });
}
