import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Actual root owns navigation/new/resume. Only gateway transport is supplied.
Future<void> mountNgD5Root(WidgetTester tester, NextGenGateway gateway) async {
  mockNgD5PrivatePaths(tester);
  final prefs = await SharedPreferences.getInstance();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    gateway.dispose();
    // Disposed project loads may finish one failed connection wait and unwind
    // into another. Drain their bounded timeouts; never wait on active UI idle.
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 21));
    }
  });
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.light, NextGenLook.instance),
      builder: (_, child) => NgLocalizationScope(
        child: NgScope(
          connManager: ConnectionManager(prefs),
          gateway: gateway,
          connections: [gateway.connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: child!,
        ),
      ),
      home: const NgMainPage(coldStart: false),
    ),
  );
  await tester.pumpAndSettle();
}

/// Private native-recorder paths for roots whose child view is not injectable.
void mockNgD5PrivatePaths(WidgetTester tester) {
  final privateFiles = Directory(
    Platform.environment['TMPDIR']!,
  ).createTempSync('ng-d5-root-');
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    paths,
    (_) async => privateFiles.path,
  );
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    if (privateFiles.existsSync()) privateFiles.deleteSync(recursive: true);
  });
}

/// Follow the engine's legal background/foreground transition sequence.
void resumeNgD5Root(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}
