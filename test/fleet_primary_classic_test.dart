import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/brand.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

void main() {
  testWidgets('NextGen primary launch leaves last-used routing unchanged', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final manager = ConnectionManager(
      prefs,
      credentialStore: _MemoryCredentials(),
      nativePushSupported: false,
    );
    await manager.saveConnection('Primary A', 'a.invalid', 8642, '');
    await manager.saveConnection('Last B', 'b.invalid', 8642, '');
    final all = manager.getConnections();
    final primary = all.singleWhere((c) => c.label == 'Primary A');
    final lastUsed = all.singleWhere((c) => c.label == 'Last B');
    await NextGenPreferences.setCurrentConnectionId(prefs, lastUsed.id);
    final principal = primary.toMap()..remove('fleet_reconnect');
    await prefs.setString(
      'ares.fleet.primary.v1',
      sha256.convert(utf8.encode(jsonEncode(principal))).toString(),
    );
    final opened = <String>[];
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 21));
    });

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(child: child!),
        home: NextGenHome(
          connManager: manager,
          testGatewayFactory: (connection) {
            opened.add(connection.id);
            return _SilentGateway(connection);
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(opened, [primary.id]);
    expect(find.byType(NgMainPage), findsOneWidget);
    expect(find.byType(NgBrandLanding), findsOneWidget);
    expect(
      NextGenPreferences.currentConnectionId(prefs),
      lastUsed.id,
      reason:
          'automatic fleet routing opens the primary without replacing the '
          'person\'s explicit last-used NextGen connection',
    );
    expect(tester.takeException(), isNull);
  });
}
