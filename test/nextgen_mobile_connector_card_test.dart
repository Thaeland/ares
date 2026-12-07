import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/mobile_connector_card.dart';
import 'package:hermes_android/nextgen/ui/widgets.dart';
import 'package:http/http.dart' as http;

/// Scripted dashboard: answers the connector's `GET /pair` only, so the card is
/// proven against the real authenticated request path (apiRequest), not a
/// hand-rolled fetch.
class _Dashboard extends DashboardClient {
  _Dashboard(this.status, this.body)
    : super(host: 'example.test', useHttps: true, proxied: true);
  final int status;
  final Object? body;
  final requests = <String>[];

  @override
  Future<http.Response> apiRequest(
    String method,
    String endpoint, {
    Object? body,
    Map<String, String>? queryParameters,
    Duration timeout = const Duration(seconds: 30),
    bool retried = false,
    bool Function()? maySend,
  }) async {
    requests.add('$method $endpoint ${queryParameters ?? {}}');
    return http.Response(
      this.body == null ? '' : jsonEncode(this.body),
      status,
      headers: {'content-type': 'application/json'},
    );
  }
}

Future<_Dashboard> _pump(
  WidgetTester tester,
  int status,
  Object? body, {
  String? profile,
}) async {
  final dash = _Dashboard(status, body);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
      home: Scaffold(
        body: NgMobileConnectorCard(dashboard: dash, profile: profile),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return dash;
}

String _pillText(WidgetTester tester) {
  final pill = tester.widget<NgPill>(
    find.byKey(const ValueKey('ng-mobile-connector-status')),
  );
  return pill.text;
}

void main() {
  testWidgets('reads pairing status through the authenticated dashboard', (
    tester,
  ) async {
    final dash = await _pump(tester, 200, {
      'paired': true,
      'notifications_ready': true,
      'relay_url': 'https://relay.example',
      'source': 'plugin',
    }, profile: 'work');
    expect(dash.requests, [
      'GET plugins/hermes-mobile-app-connector/pair {profile: work}',
    ]);
    expect(_pillText(tester), 'Paired');
    expect(find.textContaining('relay.example'), findsOneWidget);
  });

  testWidgets('installed but unpaired explains the relay requirement', (
    tester,
  ) async {
    await _pump(tester, 200, {'paired': false, 'notifications_ready': false});
    expect(_pillText(tester), 'Not paired');
    expect(find.textContaining('push relay'), findsOneWidget);
  });

  testWidgets('a 404 means the plugin is not installed and shows the command', (
    tester,
  ) async {
    await _pump(tester, 404, null);
    expect(_pillText(tester), 'Not installed');
    expect(
      find.textContaining('hermes plugins install hermes-mobile-app-connector'),
      findsOneWidget,
    );
  });

  testWidgets('links to the plugin page and the announcement are present', (
    tester,
  ) async {
    await _pump(tester, 200, {'paired': false});
    expect(
      find.byKey(const ValueKey('ng-mobile-connector-plugin-link')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('ng-mobile-connector-announcement-link')),
      findsOneWidget,
    );
    expect(
      NgMobileConnectorCard.pluginUrl,
      contains('hermes-official-plugins'),
    );
    expect(tester.takeException(), isNull);
  });
}
