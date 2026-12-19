// First-run restore entry point regression.
//
// A fresh install shows the connect screen, where Settings is unreachable —
// so restoring a configuration backup must be possible from this screen.
// The entry point existed (9348a99d) and was lost in the Classic-UI removal
// refactor; this test pins it back in place.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/config_backup_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/connect_screen.dart';
import 'package:hermes_android/nextgen/ui/first_run.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Credentials implements CredentialStore {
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

Future<NgConnectScreen> _mountFirstRun() async {
  SharedPreferences.setMockInitialValues({});
  final manager = ConnectionManager(
    await SharedPreferences.getInstance(),
    credentialStore: _Credentials(),
  );
  return NgConnectScreen(connManager: manager, onConnected: (_) {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    NextGenLook.instance.themeMode = ThemeMode.system;
    NextGenLook.instance.accent = NgAccent.blue;
    NextGenLook.instance.pureBlack = false;
    NextGenLook.instance.glow = true;
  });

  testWidgets('first-run connect screen offers Restore configuration', (
    tester,
  ) async {
    final screen = await _mountFirstRun();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: screen,
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const Key('connect-restore-config-button')),
      findsOneWidget,
    );
  });

  testWidgets('guided first-run welcome offers Restore configuration', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(
      await SharedPreferences.getInstance(),
      credentialStore: _Credentials(),
    );
    var restored = false;
    String? pickedContents;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: NgFirstRunFlow(
          connManager: manager,
          onConnected: (_) {},
          onRestored: () => restored = true,
          pickBackupFile: () async => 'encrypted-blob',
          importBackup: (contents, passphrase, mode) async {
            pickedContents = contents;
            expect(passphrase, 'my-secret-pass');
            expect(mode, ConfigImportMode.merge);
            return const ConfigImportResult(
              connectionsAdded: 1,
              connectionsUpdated: 0,
              connectionsRemoved: 0,
              preferencesApplied: 2,
              preferencesSkipped: 0,
            );
          },
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('ng-first-run-restore')));
    await tester.pumpAndSettle();

    // ImportOptionsSheet asks for the passphrase, then the import runs.
    await tester.enterText(
      find.byKey(const Key('import_passphrase_field')),
      'my-secret-pass',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import_confirm_button')));
    await tester.pumpAndSettle();

    expect(pickedContents, 'encrypted-blob');
    expect(restored, isTrue);
    expect(tester.takeException(), isNull);
  });
}
