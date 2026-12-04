// First-run setup and Classic upgrade: NextGen is the sole Ares interface,
// with no Classic/NextGen chooser, and setup opens with the large Ares brand.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_sign_in.dart';
import 'package:hermes_android/main.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/ui/brand.dart';
import 'package:hermes_android/nextgen/ui/connect_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _brand = ValueKey('setup-brand-header');

class _SilentGateway extends NextGenGateway {
  _SilentGateway(super.connection)
    : super(
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
      );

  @override
  void start() {}
}

String _savedConnection() => jsonEncode({
  'id': 'saved-id',
  'label': 'Saved',
  'host': 'example.invalid',
  'port': 8642,
  'use_https': false,
});

Future<void> _launch(
  WidgetTester tester,
  Map<String, Object> initial, {
  Size size = const Size(393, 852),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  SharedPreferences.setMockInitialValues(initial);
  await tester.pumpWidget(
    StartupApp(testNextGenGatewayFactory: _SilentGateway.new),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const shareChannel = MethodChannel(AndroidShareIntentService.channelName);
  const launchChannel = MethodChannel(AndroidLaunchIntentService.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    HermesSignInVault.resetForTesting(MemorySignInSecretStore());
    messenger.setMockMethodCallHandler(shareChannel, (_) async => null);
    messenger.setMockMethodCallHandler(launchChannel, (_) async => null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(shareChannel, null);
    messenger.setMockMethodCallHandler(launchChannel, null);
  });

  testWidgets('fresh install opens NextGen setup with brand and no chooser', (
    tester,
  ) async {
    await _launch(tester, {});
    expect(find.byType(NextGenHome), findsOneWidget);
    expect(find.byType(NgConnectScreen), findsOneWidget);
    expect(find.byKey(const Key('setup-interface-choice')), findsNothing);
    expect(find.byKey(const Key('setup-interface-classic')), findsNothing);

    expect(find.byKey(_brand), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(_brand),
        matching: find.byType(NgBrandLogo),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(_brand),
        matching: find.byType(NgBrandWordmark),
      ),
      findsOneWidget,
    );
    expect(find.text('ARES'), findsOneWidget);
    final brandBottom = tester.getBottomLeft(find.byKey(_brand)).dy;
    expect(
      tester.getTopLeft(find.text('Welcome to Ares')).dy,
      greaterThan(brandBottom),
    );
    expect(
      tester.getSize(find.byType(NgBrandLogo)).width,
      greaterThanOrEqualTo(72),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('upgraded install with nextgen_enabled=false opens NextGen', (
    tester,
  ) async {
    await _launch(tester, {NextGenPreferences.enabledKey: false});
    expect(find.byType(NextGenHome), findsOneWidget);
    expect(find.byType(NgConnectScreen), findsOneWidget);
    expect(find.byKey(const Key('setup-interface-choice')), findsNothing);
    expect(find.byKey(_brand), findsOneWidget);
    expect(find.text('ARES'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('upgraded install with saved gateways opens NextGen directly', (
    tester,
  ) async {
    await _launch(tester, {
      'saved_connections': [_savedConnection()],
      NextGenPreferences.classicLastConnectionKey: 'saved-id',
    });
    expect(find.byType(NextGenHome), findsOneWidget);
    expect(find.byType(NgConnectScreen), findsNothing);
    expect(find.byKey(_brand), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(NextGenPreferences.currentConnectionId(prefs), 'saved-id');
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(320, 568), const Size(568, 320)]) {
    testWidgets(
      'setup fits ${size.width.toInt()}x${size.height.toInt()} at 2x text',
      (tester) async {
        await _launch(tester, {}, size: size, textScale: 2);
        expect(tester.takeException(), isNull);
        final header = tester.getRect(find.byKey(_brand));
        expect(header.left, greaterThanOrEqualTo(0));
        expect(header.right, lessThanOrEqualTo(size.width));
        final logo = tester.getRect(find.byType(NgBrandLogo));
        expect(logo.left, greaterThanOrEqualTo(0));
        expect(logo.right, lessThanOrEqualTo(size.width));
        await tester.scrollUntilVisible(
          find.byKey(const Key('connect-restore-config-button')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('desktop setup shows the larger brand', (tester) async {
    await _launch(tester, {}, size: const Size(1280, 900));
    expect(tester.getSize(find.byType(NgBrandLogo)).width, greaterThan(120));
    expect(tester.takeException(), isNull);
  });
}
