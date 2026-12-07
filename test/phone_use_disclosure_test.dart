import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/phone_use_platform.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/ui/phone_use_settings.dart';

class _RecordingPhone extends PhoneUsePlatform {
  _RecordingPhone(this.current)
    : super(channel: const MethodChannel('test/phone-disclosure'));

  PhoneUseStatus current;
  final saved = <PhoneUseSettings>[];
  final opened = <String>[];
  final requestedPermissions = <String>[];

  @override
  Future<PhoneUseStatus> status() async => current;

  @override
  Future<PhoneUseStatus> saveSettings(PhoneUseSettings settings) async {
    saved.add(settings);
    return current = PhoneUseStatus(
      supported: current.supported,
      settings: settings,
      accessibilityEnabled: current.accessibilityEnabled,
      notificationAccessEnabled: current.notificationAccessEnabled,
      screenshotSupported: current.screenshotSupported,
      permissions: current.permissions,
      sdkInt: current.sdkInt,
      supportedCategories: current.supportedCategories,
    );
  }

  @override
  Future<List<Map<String, Object?>>> audit({int limit = 100}) async => const [];

  @override
  Future<bool> openAccessibilitySettings() async {
    opened.add('accessibility');
    return true;
  }

  @override
  Future<bool> openNotificationAccessSettings() async {
    opened.add('notifications');
    return true;
  }

  @override
  Future<bool> requestPermission(String group) async {
    requestedPermissions.add(group);
    return true;
  }
}

Future<void> _pumpPage(WidgetTester tester, _RecordingPhone phone) async {
  await tester.binding.setSurfaceSize(const Size(800, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PhoneUseSettingsPage(platform: phone),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'accessibility disclosure shown first, Not now does nothing, Agree proceeds once and re-shows after clear',
    (tester) async {
      final phone = _RecordingPhone(
        const PhoneUseStatus(
          supported: true,
          settings: PhoneUseSettings(masterEnabled: true),
        ),
      );
      await _pumpPage(tester, phone);
      expect(phone.requestedPermissions, isEmpty, reason: 'never at startup');
      expect(phone.opened, isEmpty);

      // Tap Accessibility row -> prominent disclosure appears first.
      await tester.tap(find.byKey(const ValueKey('phone-use-a11y')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('phone-use-disclosure-dialog-accessibility')),
        findsOneWidget,
      );
      expect(
        find.textContaining('sent only to the Hermes server you connected'),
        findsOneWidget,
      );
      expect(
        find.textContaining('not shared with third parties by Ares'),
        findsOneWidget,
      );
      expect(phone.opened, isEmpty);

      // Not now does nothing.
      await tester.tap(
        find.byKey(const ValueKey('phone-use-disclosure-decline')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('phone-use-disclosure-dialog-accessibility')),
        findsNothing,
      );
      expect(phone.opened, isEmpty);
      expect(phone.saved, isEmpty);

      // Tap again -> Agree & continue records consent and opens settings.
      await tester.tap(find.byKey(const ValueKey('phone-use-a11y')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('phone-use-disclosure-agree')),
      );
      await tester.pumpAndSettle();
      expect(phone.opened, ['accessibility']);
      expect(phone.saved.last.disclosuresAccepted, {
        PhoneDisclosures.accessibility,
      });

      // Second tap proceeds directly without re-showing the dialog.
      await tester.tap(find.byKey(const ValueKey('phone-use-a11y')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('phone-use-disclosure-dialog-accessibility')),
        findsNothing,
      );
      expect(phone.opened, ['accessibility', 'accessibility']);

      // Clearing consent via Reset disclosures makes the dialog appear again.
      await tester.tap(
        find.byKey(const ValueKey('phone-use-reset-disclosures')),
      );
      await tester.pumpAndSettle();
      expect(phone.saved.last.disclosuresAccepted, isEmpty);

      await tester.tap(find.byKey(const ValueKey('phone-use-a11y')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('phone-use-disclosure-dialog-accessibility')),
        findsOneWidget,
      );
      expect(phone.opened, hasLength(2));
    },
  );

  testWidgets(
    'notification listener disclosure shown before opening notification access settings',
    (tester) async {
      final phone = _RecordingPhone(
        const PhoneUseStatus(
          supported: true,
          settings: PhoneUseSettings(masterEnabled: true),
        ),
      );
      await _pumpPage(tester, phone);

      await tester.tap(find.byKey(const ValueKey('phone-use-notifications')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('phone-use-disclosure-dialog-notifications')),
        findsOneWidget,
      );
      expect(phone.opened, isEmpty);

      await tester.tap(
        find.byKey(const ValueKey('phone-use-disclosure-decline')),
      );
      await tester.pumpAndSettle();
      expect(phone.opened, isEmpty);

      await tester.tap(find.byKey(const ValueKey('phone-use-notifications')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('phone-use-disclosure-agree')),
      );
      await tester.pumpAndSettle();
      expect(phone.opened, ['notifications']);
      expect(phone.saved.last.disclosuresAccepted, {
        PhoneDisclosures.notifications,
      });
    },
  );

  testWidgets(
    'enabling calendar, contacts, or location shows disclosure first and requests runtime permission only after Agree',
    (tester) async {
      final phone = _RecordingPhone(
        const PhoneUseStatus(
          supported: true,
          settings: PhoneUseSettings(masterEnabled: true),
        ),
      );
      await _pumpPage(tester, phone);
      expect(phone.requestedPermissions, isEmpty);

      for (final category in [
        PhoneCategories.calendar,
        PhoneCategories.contacts,
        PhoneCategories.location,
      ]) {
        // Decline -> category stays off, no runtime permission requested.
        await tester.tap(find.byKey(ValueKey('phone-use-cat-$category')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('phone-use-disclosure-dialog-$category')),
          findsOneWidget,
        );
        expect(phone.requestedPermissions, isNot(contains(category)));
        await tester.tap(
          find.byKey(const ValueKey('phone-use-disclosure-decline')),
        );
        await tester.pumpAndSettle();
        expect(phone.current.settings.enabled, isNot(contains(category)));
        expect(phone.requestedPermissions, isNot(contains(category)));

        // Agree -> category enabled, consent saved, runtime permission requested.
        await tester.tap(find.byKey(ValueKey('phone-use-cat-$category')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('phone-use-disclosure-agree')),
        );
        await tester.pumpAndSettle();
        expect(phone.current.settings.enabled, contains(category));
        expect(phone.current.settings.disclosuresAccepted, contains(category));
        expect(phone.requestedPermissions, contains(category));
      }
    },
  );

  testWidgets(
    'settings page hides categories and access rows not supported by platform subset',
    (tester) async {
      final phone = _RecordingPhone(
        const PhoneUseStatus(
          supported: true,
          settings: PhoneUseSettings(masterEnabled: true),
          supportedCategories: {
            PhoneCategories.calendar,
            PhoneCategories.contacts,
            PhoneCategories.clipboard,
          },
        ),
      );
      await _pumpPage(tester, phone);

      expect(
        find.byKey(const ValueKey('phone-use-cat-calendar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('phone-use-cat-contacts')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('phone-use-cat-clipboard')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('phone-use-cat-screen_read')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('phone-use-cat-screen_control')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('phone-use-cat-notifications')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('phone-use-a11y')), findsNothing);
      expect(
        find.byKey(const ValueKey('phone-use-notifications')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('phone-use-calendar')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-use-contacts')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-use-location')), findsNothing);
    },
  );

  test('platform capability seam reports Android (non-parked) only for now', () {
    expect(
      PhoneUsePlatform.supportedCategoriesFor(
        platform: TargetPlatform.android,
        isWeb: false,
        parkedAutomotive: false,
      ),
      equals(PhoneCategories.allSet),
    );
    expect(
      PhoneUsePlatform.supportedCategoriesFor(
        platform: TargetPlatform.android,
        isWeb: false,
        parkedAutomotive: true,
      ),
      isEmpty,
    );
    for (final p in [
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.fuchsia,
    ]) {
      expect(
        PhoneUsePlatform.supportedCategoriesFor(
          platform: p,
          isWeb: false,
          parkedAutomotive: false,
        ),
        isEmpty,
        reason: '$p must report unsupported',
      );
    }
    expect(
      PhoneUsePlatform.supportedCategoriesFor(
        platform: TargetPlatform.android,
        isWeb: true,
        parkedAutomotive: false,
      ),
      isEmpty,
    );
  });
}
