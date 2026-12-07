import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tailnet_native.dart';
import 'package:hermes_android/core/services/tailnet_node.dart';
import 'package:hermes_android/core/services/tailnet_runtime.dart';
import 'package:hermes_android/core/services/tailnet_settings.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/connect_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _MemoryStore implements CredentialStore {
  final values = <String, String>{};

  @override
  String? readCached(String key) => values[key];
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

final class _Backend implements TailnetNodeBackend {
  int starts = 0;
  int closes = 0;
  Completer<TailnetNativeStartResult>? startGate;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<TailnetNativeStartResult> start({
    required String stateDirectory,
    required String authKey,
    required TailnetConnectionSettings settings,
  }) {
    starts++;
    final gate = startGate;
    if (gate != null) return gate.future;
    return Future.value(_startResult);
  }

  @override
  Future<TailnetNodeStatus> status() async =>
      const TailnetNodeStatus(state: 'running');
  @override
  Future<void> close() async => closes++;
  @override
  Future<void> logout() async {}
}

const _startResult = TailnetNativeStartResult(
  status: TailnetNodeStatus(
    state: 'running',
    tailscaleIps: <String>['100.64.0.2'],
  ),
  proxyHost: '127.0.0.1',
  proxyPort: 1080,
  proxyUsername: 'ares',
  proxyPassword: 'proxy-secret',
);

final class _SilentGateway extends NextGenGateway {
  _SilentGateway(super.connection);

  @override
  void start() {}
}

const _connectionId = 'conn-tailnet';
final _tailnetKey =
    'connection_tailnet_v1.${base64Url.encode(utf8.encode(_connectionId)).replaceAll('=', '')}';

String _savedConnection() => jsonEncode(<String, Object>{
  'id': _connectionId,
  'label': 'Home',
  'host': '10.0.0.5',
  'port': 9119,
  'use_https': false,
  'single_login': true,
  'desktop_gateway_url': 'http://10.0.0.5:9119',
  'sign_in_method': 'none',
  'tailnet_enabled': true,
});

String _storedSettings({bool enabled = true}) => jsonEncode(<String, Object>{
  'settings': <String, Object>{
    'enabled': enabled,
    'control_url': '',
    'hostname': 'ares-android',
    'ephemeral': true,
  },
  'auth_key': 'tskey-test-secret',
});

Future<void> _frames(WidgetTester tester, [int count = 12]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TailnetRuntime runtime;
  late _Backend backend;
  late _MemoryStore store;
  late ConnectionManager manager;

  setUp(() async {
    runtime = TailnetRuntime.instance;
    runtime.resetForTesting();
    backend = _Backend();
    store = _MemoryStore();
    store.values[_tailnetKey] = _storedSettings();
    SharedPreferences.setMockInitialValues(<String, Object>{
      'saved_connections': <String>[_savedConnection()],
      NextGenPreferences.currentConnectionKey: _connectionId,
    });
    final prefs = await SharedPreferences.getInstance();
    manager = ConnectionManager(
      prefs,
      credentialStore: store,
      nativePushSupported: false,
    );
    await manager.initialize();
    NextGenLook.instance.themeMode = ThemeMode.dark;
  });

  tearDown(() {
    runtime.resetForTesting();
  });

  Future<void> configureRuntime({bool available = true}) async {
    await runtime.configureForTesting(
      TailnetNodeService(
        backend: backend,
        settingsStore: TailnetSettingsStore(store),
        stateDirectory: '/no-backup/tailscale',
      ),
      available: available,
    );
  }

  Future<List<String>> pumpHome(WidgetTester tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        home: NextGenHome(
          connManager: manager,
          testGatewayFactory: (connection) {
            opened.add(connection.id);
            return _SilentGateway(connection);
          },
        ),
      ),
    );
    await _frames(tester);
    return opened;
  }

  test('native probing never registers a node before the UI mounts', () async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{
      _tailnetKey: _storedSettings(),
    });
    final connection = manager.getConnections().single;

    await runtime.initialize(
      <SavedConnection>[connection],
      selectedConnectionId: connection.id,
      backend: backend,
      stateDirectory: '/no-backup/tailscale',
      platformSupported: true,
    );

    expect(runtime.nativeSupportPresent, isTrue);
    expect(backend.starts, 0);
  });

  testWidgets('saved opt-in with unavailable native support can be disabled', (
    tester,
  ) async {
    await configureRuntime(available: false);
    final opened = await pumpHome(tester);

    expect(find.byKey(const ValueKey('ng-tailnet-recovery')), findsOneWidget);
    expect(opened, isEmpty);
    final toggle = find.byKey(const Key('connection_tailnet_toggle'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await _frames(tester, 24);

    expect(manager.getConnections().single.tailnetEnabled, isFalse);
    expect(opened, <String>[_connectionId]);
    expect(find.byType(NgConnectScreen), findsNothing);
    expect(find.byKey(const ValueKey('ng-tailnet-recovery')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabling during registration fences the late native result', (
    tester,
  ) async {
    backend.startGate = Completer<TailnetNativeStartResult>();
    await configureRuntime();
    final opened = await pumpHome(tester);

    expect(backend.starts, 1);
    expect(find.byKey(const ValueKey('ng-tailnet-recovery')), findsOneWidget);
    final toggle = find.byKey(const Key('connection_tailnet_toggle'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await _frames(tester, 24);

    expect(manager.getConnections().single.tailnetEnabled, isFalse);
    expect(opened, <String>[_connectionId]);

    backend.startGate!.complete(_startResult);
    await _frames(tester, 24);

    expect(backend.closes, greaterThanOrEqualTo(1));
    expect(runtime.service!.activeConnectionId, isNull);
    expect(opened, <String>[_connectionId]);
    expect(find.byKey(const ValueKey('ng-tailnet-recovery')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
