import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/l10n/l10n.dart';
import 'package:hermes_android/core/services/config_backup.dart';
import 'package:hermes_android/core/services/config_backup_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/theme_preference.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/connect_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemCreds implements CredentialStore {
  final Map<String, String> _v = {};
  @override
  String? readCached(String key) => _v[key];
  @override
  Future<String?> read(String key) async => _v[key];
  @override
  Future<void> write(String key, String value) async => _v[key] = value;
  @override
  Future<void> delete(String key) async => _v.remove(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NextGenLook.instance.themeMode = ThemeMode.system;
    NextGenLook.instance.accent = NgAccent.blue;
    NextGenLook.instance.pureBlack = false;
    NextGenLook.instance.glow = true;
  });

  test('ConfigBackupService exports and imports NextGen appearance and preferences', () async {
    SharedPreferences.setMockInitialValues({
      NextGenPreferences.themeModeKey: 'dark',
      NextGenPreferences.accentKey: 'teal',
      NextGenPreferences.pureBlackKey: true,
      NextGenPreferences.glowKey: false,
      NextGenPreferences.reopenKey: false,
      NextGenPreferences.starredModelsKey: ['openai/gpt-5'],
    });
    final srcPrefs = await SharedPreferences.getInstance();
    final srcManager = await ConnectionManager.create(
      srcPrefs,
      credentialStore: _MemCreds(),
    );
    final srcService = ConfigBackupService(
      connectionManager: srcManager,
      preferences: srcPrefs,
    );

    final backup = await srcService.export(appVersion: '5.0.0');
    expect(backup.preferences[NextGenPreferences.themeModeKey], 'dark');
    expect(backup.preferences[NextGenPreferences.accentKey], 'teal');
    expect(backup.preferences[NextGenPreferences.pureBlackKey], true);
    expect(backup.preferences[NextGenPreferences.glowKey], false);
    expect(backup.preferences[NextGenPreferences.reopenKey], false);
    expect(
      backup.preferences[NextGenPreferences.starredModelsKey],
      ['openai/gpt-5'],
    );

    // Import onto a clean device and verify in-memory NextGenLook refreshes live.
    SharedPreferences.setMockInitialValues({});
    final dstPrefs = await SharedPreferences.getInstance();
    final dstManager = await ConnectionManager.create(
      dstPrefs,
      credentialStore: _MemCreds(),
    );
    final dstService = ConfigBackupService(
      connectionManager: dstManager,
      preferences: dstPrefs,
    );

    await dstService.import(backup, mode: ConfigImportMode.replace);

    expect(NextGenLook.instance.themeMode, ThemeMode.dark);
    expect(NextGenLook.instance.accent, NgAccent.teal);
    expect(NextGenLook.instance.pureBlack, isTrue);
    expect(NextGenLook.instance.glow, isFalse);
    expect(NextGenPreferences.reopenLastChat(dstPrefs), isFalse);
    expect(NextGenPreferences.starredModels(dstPrefs), ['openai/gpt-5']);
  });

  test('Importing a Classic-only backup migrates Classic theme into NextGenLook', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final manager = await ConnectionManager.create(
      prefs,
      credentialStore: _MemCreds(),
    );
    final service = ConfigBackupService(
      connectionManager: manager,
      preferences: prefs,
    );

    final classicBackup = ConfigBackup(
      createdAt: DateTime.utc(2026, 1, 1),
      appVersion: '4.0.0',
      connections: const [],
      preferences: {
        ThemePreferenceStore.modeKey: 'dark',
        ThemePreferenceStore.paletteKey: 'purple',
      },
    );

    await service.import(classicBackup, mode: ConfigImportMode.merge);

    expect(NextGenLook.instance.themeMode, ThemeMode.dark);
    expect(NextGenLook.instance.accent, NgAccent.violet);
    expect(prefs.getString(NextGenPreferences.themeModeKey), 'dark');
    expect(prefs.getString(NextGenPreferences.accentKey), 'violet');
  });

  testWidgets(
    'NgConnectScreen first-run provides Restore configuration and Appearance actions',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final manager = ConnectionManager(prefs);
      var restored = false;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: preferredSupportedLocales(),
          theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
          builder: (_, inner) => NgLocalizationScope(child: inner!),
          home: NgConnectScreen(
            connManager: manager,
            firstRun: true,
            onConnected: (_) {},
            onRestored: () => restored = true,
            pickBackupFile: () async => 'encrypted-blob',
            importBackup: (contents, passphrase, mode) async =>
                const ConfigImportResult(
                  connectionsAdded: 1,
                  connectionsUpdated: 0,
                  connectionsRemoved: 0,
                  preferencesApplied: 2,
                  preferencesSkipped: 0,
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Appearance button opens theme sheet and updates NextGenLook live.
      final appearanceBtn = find.byKey(const Key('connect-appearance-button'));
      expect(appearanceBtn, findsOneWidget);
      await tester.tap(appearanceBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(NextGenLook.instance.themeMode, ThemeMode.dark);
      Navigator.of(tester.element(find.text('Dark'))).pop();
      await tester.pumpAndSettle();

      // Restore configuration triggers picker + ImportOptionsSheet + onRestored.
      final restoreBtn = find.byKey(const Key('connect-restore-config-button'));
      await tester.ensureVisible(restoreBtn);
      await tester.tap(restoreBtn);
      await tester.pumpAndSettle();

      // Enter passphrase in ImportOptionsSheet and confirm import.
      final fields = find.byType(TextField);
      await tester.enterText(fields.last, 'my-secret-pass');
      await tester.pumpAndSettle();
      final restoreConfirm = find.byType(FilledButton).last;
      await tester.ensureVisible(restoreConfirm);
      await tester.tap(restoreConfirm);
      await tester.pumpAndSettle();

      expect(restored, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
