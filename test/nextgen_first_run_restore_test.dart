// First-run restore entry point regression.
//
// A fresh install shows the connect screen, where Settings is unreachable —
// so restoring a configuration backup must be possible from this screen.
// The entry point existed (9348a99d) and was lost in the Classic-UI removal
// refactor; this test pins it back in place.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/config_backup.dart';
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
    // The import summary is the flow's only success feedback.
    expect(find.textContaining('settings restored'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirmed import survives the host screen swapping out', (
    tester,
  ) async {
    // The sheet lives on the root Navigator, so an auto-connect underneath
    // can swap the host screen while the passphrase sheet is still open.
    // The confirmed import is a data-layer duty and must still run.
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(
      await SharedPreferences.getInstance(),
      credentialStore: _Credentials(),
    );
    var restored = false;
    var imported = false;
    Widget app({required bool host}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.light, NextGenLook.instance),
      home: host
          ? NgConnectScreen(
              connManager: manager,
              onConnected: (_) {},
              onRestored: () => restored = true,
              pickBackupFile: () async => 'blob',
              importBackup: (_, __, ___) async {
                imported = true;
                return const ConfigImportResult(
                  connectionsAdded: 1,
                  connectionsUpdated: 0,
                  connectionsRemoved: 0,
                  preferencesApplied: 0,
                  preferencesSkipped: 0,
                );
              },
            )
          : const SizedBox(),
    );
    await tester.pumpWidget(app(host: true));
    await tester.pump();
    await tester.tap(find.byKey(const Key('connect-restore-config-button')));
    await tester.pumpAndSettle();

    // Host screen goes away underneath the still-open sheet.
    await tester.pumpWidget(app(host: false));
    await tester.pump();

    await tester.enterText(
      find.byKey(const Key('import_passphrase_field')),
      'passphrase123',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import_confirm_button')));
    await tester.pumpAndSettle();

    expect(imported, isTrue);
    expect(restored, isTrue);
    expect(tester.takeException(), isNull);
  });

  // Review round 1 pins.

  testWidgets('restore reload fires even if the screen unmounts mid-import', (
    tester,
  ) async {
    // The parent reload is a data-layer duty: if the user completes a
    // connection while the (slow) import is still running and the connect
    // screen unmounts underneath it, onRestored must still fire.
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(
      await SharedPreferences.getInstance(),
      credentialStore: _Credentials(),
    );
    var restored = false;
    final importGate = Completer<ConfigImportResult>();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: NgConnectScreen(
          connManager: manager,
          onConnected: (_) {},
          onRestored: () => restored = true,
          pickBackupFile: () async => 'blob',
          importBackup: (_, _, _) => importGate.future,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('connect-restore-config-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('import_passphrase_field')),
      'passphrase123',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import_confirm_button')));
    await tester.pump(); // sheet closes; import still in flight

    // Host screen goes away while the import runs.
    await tester.pumpWidget(const SizedBox());
    importGate.complete(
      const ConfigImportResult(
        connectionsAdded: 1,
        connectionsUpdated: 0,
        connectionsRemoved: 0,
        preferencesApplied: 0,
        preferencesSkipped: 0,
      ),
    );
    await tester.pump();

    expect(restored, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('double tap does not start two restore flows', (tester) async {
    // The Settings card hides its buttons behind _busy during an import;
    // the first-run entries must not spawn concurrent imports either.
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(
      await SharedPreferences.getInstance(),
      credentialStore: _Credentials(),
    );
    var picks = 0;
    final pickGate = Completer<String?>();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: NgFirstRunFlow(
          connManager: manager,
          onConnected: (_) {},
          pickBackupFile: () {
            picks++;
            return pickGate.future;
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('ng-first-run-restore')));
    await tester.tap(find.byKey(const Key('ng-first-run-restore')));
    await tester.pump();
    pickGate.complete(null);
    await tester.pumpAndSettle();

    expect(picks, 1);
  });

  testWidgets('restore entry is absent once past first run', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(
      await SharedPreferences.getInstance(),
      credentialStore: _Credentials(),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: NgConnectScreen(
          connManager: manager,
          firstRun: false,
          onConnected: (_) {},
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const Key('connect-restore-config-button')),
      findsNothing,
    );
  });

  testWidgets('import failure shows only the sanitized message', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(
      await SharedPreferences.getInstance(),
      credentialStore: _Credentials(),
    );
    var restored = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: NgFirstRunFlow(
          connManager: manager,
          onConnected: (_) {},
          onRestored: () => restored = true,
          pickBackupFile: () async => 'blob',
          importBackup: (_, _, _) async {
            throw const ConfigBackupException('sanitized boom');
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('ng-first-run-restore')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('import_passphrase_field')),
      'passphrase123',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import_confirm_button')));
    await tester.pumpAndSettle();

    expect(find.text('sanitized boom'), findsOneWidget);
    expect(restored, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unexpected import error shows the generic message only', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(
      await SharedPreferences.getInstance(),
      credentialStore: _Credentials(),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: NgFirstRunFlow(
          connManager: manager,
          onConnected: (_) {},
          pickBackupFile: () async => 'blob',
          importBackup: (_, _, _) async {
            throw StateError('raw /home/user/.hermes/secrets leaked');
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('ng-first-run-restore')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('import_passphrase_field')),
      'passphrase123',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import_confirm_button')));
    await tester.pumpAndSettle();

    expect(find.text('The backup could not be restored.'), findsOneWidget);
    expect(find.textContaining('secrets leaked'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dismissing the passphrase sheet cancels without importing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(
      await SharedPreferences.getInstance(),
      credentialStore: _Credentials(),
    );
    var imported = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        home: NgFirstRunFlow(
          connManager: manager,
          onConnected: (_) {},
          pickBackupFile: () async => 'blob',
          importBackup: (_, _, _) async {
            imported = true;
            return const ConfigImportResult(
              connectionsAdded: 0,
              connectionsUpdated: 0,
              connectionsRemoved: 0,
              preferencesApplied: 0,
              preferencesSkipped: 0,
            );
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('ng-first-run-restore')));
    await tester.pumpAndSettle();
    // Tap the modal barrier to dismiss the sheet.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Prove the dismiss actually happened, else this test is vacuous.
    expect(find.byKey(const Key('import_passphrase_field')), findsNothing);
    expect(imported, isFalse);
    expect(tester.takeException(), isNull);
  });
}
