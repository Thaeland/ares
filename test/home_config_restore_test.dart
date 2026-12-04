import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/config_backup.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/settings/settings_browser.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/brand.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/connect_screen.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/settings_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => root.path;
  @override
  Future<String?> getApplicationSupportPath() async => root.path;
}

class _MemoryCredentials implements CredentialStore {
  final values = <String, String>{};
  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<String?> read(String key) async => values[key];
  @override
  String? readCached(String key) => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

class _Picker extends FilePickerPlatform {
  _Picker(this.bytes);
  final Uint8List bytes;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool cancelUploadOnWindowBlur = true,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect((allowMultiple, withData), (false, true));
    return FilePickerResult([
      PlatformFile(
        name: 'hermes-config.json',
        size: bytes.length,
        bytes: bytes,
      ),
    ]);
  }
}

class _SilentGateway extends NextGenGateway {
  _SilentGateway(super.connection)
    : super(
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: MockClient(
            (_) async => http.Response('{"sessions":[]}', 200),
          ),
        ),
        restHttpClient: MockClient(
          (_) async => http.Response('{"data":[]}', 200),
        ),
      );
  final calls = <(String, Map<String, dynamic>)>[];
  @override
  void start() {}
  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, Map<String, dynamic>.from(params)));
    return {};
  }
}

Future<ConnectionManager> _manager() async => ConnectionManager.create(
  await SharedPreferences.getInstance(),
  credentialStore: _MemoryCredentials(),
);

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
  builder: (_, inner) => NgLocalizationScope(child: inner!),
  home: child,
);

Future<void> _frames(WidgetTester tester, {int count = 12}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

Future<List<_SilentGateway>> _pumpRoot(
  WidgetTester tester,
  ConnectionManager manager, {
  AndroidShareIntentService? shares,
  AndroidLaunchIntentService? launches,
}) async {
  final opened = <_SilentGateway>[];
  await tester.pumpWidget(
    _app(
      NextGenHome(
        connManager: manager,
        shareIntents: shares,
        launchIntents: launches,
        testGatewayFactory: (connection) {
          final gateway = _SilentGateway(connection);
          opened.add(gateway);
          return gateway;
        },
      ),
    ),
  );
  await _frames(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 21));
  });
  return opened;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    final oldPaths = PathProviderPlatform.instance;
    final root = Directory.systemTemp.createTempSync('ng-d4-root-');
    PathProviderPlatform.instance = _Paths(root);
    addTearDown(() {
      PathProviderPlatform.instance = oldPaths;
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    SharedPreferences.setMockInitialValues({});
    NextGenLook.instance.themeMode = ThemeMode.system;
    NextGenLook.instance.accent = NgAccent.blue;
  });

  testWidgets('a device with no connections can still reach restore', (
    tester,
  ) async {
    final manager = await _manager();
    await _pumpRoot(tester, manager);
    expect(manager.getConnections(), isEmpty);
    expect(find.byType(NgConnectScreen), findsOneWidget);
    expect(
      find.byKey(const Key('connect-restore-config-button')),
      findsOneWidget,
    );
  });

  testWidgets('a saved connection opens the NextGen primary surface', (
    tester,
  ) async {
    final manager = await _manager();
    await manager.saveConnection('Miniserver', 'host', 8642, 'key');
    final opened = await _pumpRoot(tester, manager);
    expect(opened.single.connection.label, 'Miniserver');
    expect(find.byType(NgMainPage), findsOneWidget);
    expect(find.byType(NgBrandLanding), findsOneWidget);
    expect(find.byType(NgConnectScreen), findsNothing);
  });

  testWidgets('a cold-start launcher shortcut opens a NextGen chat directly', (
    tester,
  ) async {
    const channel = MethodChannel(AndroidLaunchIntentService.channelName);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => 'quickChat');
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final launches = AndroidLaunchIntentService();
    await launches.initialize();
    addTearDown(launches.dispose);
    final manager = await _manager();
    await manager.saveConnection('Miniserver', 'host', 8642, 'key');
    await _pumpRoot(tester, manager, launches: launches);
    expect(find.byType(NgChatView), findsOneWidget);
    expect(find.byType(NgBrandLanding), findsNothing);
    expect(launches.pendingQuickChat.value, isFalse);
  });

  testWidgets('a cold-start text share is consumed once without sending', (
    tester,
  ) async {
    const channel = MethodChannel(AndroidShareIntentService.channelName);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => 'Summarize https://example.com/shared',
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final shares = AndroidShareIntentService();
    await shares.initialize();
    addTearDown(shares.dispose);
    final manager = await _manager();
    await manager.saveConnection('Miniserver', 'host', 8642, 'key');
    final opened = await _pumpRoot(tester, manager, shares: shares);
    expect(find.text('Summarize https://example.com/shared'), findsOneWidget);
    expect(shares.pendingShare.value, isNull);
    expect(
      opened.single.calls.where((call) => call.$1 == 'prompt.submit'),
      isEmpty,
    );
  });

  testWidgets('a cold-start file share creates an attachment without sending', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('ng-share-');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    final file = File('${directory.path}/report.pdf');
    file.writeAsBytesSync([0x25, 0x50, 0x44, 0x46]);
    const channel = MethodChannel(AndroidShareIntentService.channelName);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => {
            'files': [
              {
                'path': file.path,
                'name': 'report.pdf',
                'mediaType': 'application/pdf',
                'byteLength': file.lengthSync(),
              },
            ],
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final shares = AndroidShareIntentService();
    await shares.initialize();
    addTearDown(shares.dispose);
    final manager = await _manager();
    await manager.saveConnection('Miniserver', 'host', 8642, 'key');
    final opened = await _pumpRoot(tester, manager, shares: shares);
    await _frames(tester);
    expect(find.text('report.pdf'), findsOneWidget);
    expect(shares.pendingShare.value, isNull);
    expect(
      opened.single.calls.where((call) => call.$1 == 'prompt.submit'),
      isEmpty,
    );
  });

  testWidgets('restore remains reachable in NextGen settings', (tester) async {
    final manager = await _manager();
    await manager.saveConnection('Miniserver', 'host', 8642, 'key');
    final connection = (await manager.loadConnectionsWithSecrets()).single;
    final gateway = _SilentGateway(connection);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      gateway.dispose();
    });
    await tester.pumpWidget(
      _app(
        NgScope(
          connManager: manager,
          gateway: gateway,
          connections: [connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: const NgSettingsPage(
            initialCategory: SettingsCategory.security,
            initialTarget: 'backup',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('config_import_button')), findsOneWidget);
  });

  testWidgets('a full encrypted restore reloads the NextGen root live', (
    tester,
  ) async {
    const passphrase = 'correct horse battery staple';
    final restored = SavedConnection(
      id: 'restored-1',
      label: 'Miniserver',
      host: 'carlos-miniserver.ts.net',
      port: 8642,
      apiKey: 'sk-restored',
      useHttps: true,
    );
    final encrypted = await tester.runAsync(
      () => ConfigBackupCodec.encrypt(
        ConfigBackup(
          createdAt: DateTime.utc(2026, 1, 1),
          appVersion: 'test',
          connections: [restored],
          preferences: const {},
        ),
        passphrase: passphrase,
        iterations: 1,
      ),
    );
    final previousPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker(
      Uint8List.fromList(utf8.encode(encrypted!)),
    );
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final manager = await _manager();
    final opened = await _pumpRoot(tester, manager);
    await tester.tap(find.byKey(const Key('connect-restore-config-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('import_mode_merge')), findsOneWidget);
    expect(find.byKey(const Key('import_mode_replace')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('import_passphrase_field')),
      passphrase,
    );
    await tester.tap(find.byKey(const Key('import_confirm_button')));
    await _frames(tester, count: 20);
    expect(opened.single.connection.id, restored.id);
    expect(find.byType(NgMainPage), findsOneWidget);
    final loaded = await manager.loadConnectionsWithSecrets();
    expect(
      (loaded.single.label, loaded.single.apiKey),
      ('Miniserver', 'sk-restored'),
    );
  });

  testWidgets('a new REST connection has no Desktop Gateway URL default', (
    tester,
  ) async {
    final manager = await _manager();
    await tester.pumpWidget(
      _app(
        NgConnectScreen(
          connManager: manager,
          firstRun: true,
          onConnected: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ng-connect-rest-api')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom proxy and dashboard details'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(
      TextField,
      'Desktop Gateway URL (optional)',
    );
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).controller?.text, isEmpty);
  });
}
