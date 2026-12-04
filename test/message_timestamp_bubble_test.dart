import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/chat_message_time.dart';
import 'package:hermes_android/core/services/chat_density_preference.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_b_chat.dart';

Finder footer(bool user) =>
    find.byKey(ValueKey(user ? 'ng-user-time' : 'ng-reply-time'));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    chatDensitySelection.value = ChatDensity.comfortable;
    verboseModeEnabled.value = false;
  });
  tearDown(() {
    chatDensitySelection.value = ChatDensity.comfortable;
    verboseModeEnabled.value = false;
  });

  for (final locale in [const Locale('en'), const Locale('de')]) {
    for (final use24 in [false, true]) {
      for (final source in ['sent', 'received', 'recorded']) {
        testWidgets(
          'NextGen footer respects locale=$locale 24-hour=$use24 provenance=$source',
          (tester) async {
            final at = DateTime.utc(2024, 6, 15, 13, 5);
            final fixture = await NgMigrationBChat.create();
            fixture.chat.debugApplyHistory([
              {
                'role': 'user',
                'content': 'Timed message',
                ChatMessageTime.observedAtKey: at.millisecondsSinceEpoch,
                ChatMessageTime.sourceKey: source == 'recorded'
                    ? 'sent'
                    : source,
                if (source == 'recorded')
                  'timestamp': at.millisecondsSinceEpoch / 1000,
              },
            ]);
            await tester.pumpWidget(fixture.app(locale: locale, use24: use24));
            await tester.pump();
            expect(
              footer(true),
              findsOneWidget,
              reason:
                  'Observed sent/received time is retained without a recorded timestamp.',
            );
            final context = tester.element(footer(true));
            final clock = MaterialLocalizations.of(context).formatTimeOfDay(
              TimeOfDay.fromDateTime(at.toLocal()),
              alwaysUse24HourFormat: use24,
            );
            // NextGen also displays the date for an older message. Keep the
            // locale/clock contract without requiring obsolete footer geometry.
            // intl uses a narrow no-break space before AM/PM where Material
            // uses an ordinary space. This typography is not a clock change.
            expect(
              tester.widget<Text>(footer(true)).data!.replaceAll('\u202f', ' '),
              contains(clock),
            );
            final fullTime =
                '${MaterialLocalizations.of(context).formatFullDate(at.toLocal())} · $clock';
            final l10n = AppLocalizations.of(context)!;
            final provenance = switch (source) {
              'sent' => l10n.message_time_sent(fullTime),
              'received' => l10n.message_time_received(fullTime),
              _ => l10n.message_time_recorded(fullTime),
            };
            expect(
              find.byTooltip(provenance),
              findsOneWidget,
              reason:
                  'A local observation must not masquerade as a server-recorded timestamp.',
            );
            await tester.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }

  for (final verbose in [false, true]) {
    for (final isUser in [false, true]) {
      for (final density in ChatDensity.values) {
        testWidgets(
          'NextGen recorded footer user=$isUser verbose=$verbose $density',
          (tester) async {
            verboseModeEnabled.value = verbose;
            chatDensitySelection.value = density;
            final at = DateTime.utc(2024, 6, 15, 13, 5);
            final fixture = await NgMigrationBChat.create(
              history: [
                {
                  'role': isUser ? 'user' : 'assistant',
                  'content': 'An ordinary message',
                  'timestamp': at.millisecondsSinceEpoch / 1000,
                  'completed': true,
                },
              ],
            );
            await tester.pumpWidget(fixture.app(use24: true));
            await tester.pump();
            expect(footer(isUser), findsOneWidget);
            final context = tester.element(footer(isUser));
            final expected = MaterialLocalizations.of(context).formatTimeOfDay(
              TimeOfDay.fromDateTime(at.toLocal()),
              alwaysUse24HourFormat: true,
            );
            expect(
              tester.widget<Text>(footer(isUser)).data,
              contains(expected),
            );
            final before = tester.widget<Text>(footer(isUser)).data;
            await tester.pump(const Duration(hours: 3));
            expect(tester.widget<Text>(footer(isUser)).data, before);
            await tester.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }

  // Separate malformed rows from unfinished replies: a parser crash must not
  // hide another row's timestamp-suppression/provenance regression.
  for (final (name, value) in <(String, Object?)>[
    ('missing', null),
    ('text', 'yesterday'),
    ('boolean', true),
    ('zero', 0),
    ('negative', -1),
    ('NaN', double.nan),
    ('Infinity', double.infinity),
    ('out-of-range', 1e30),
    ('map', <String, dynamic>{}),
    ('list', <dynamic>[]),
  ]) {
    testWidgets('NextGen invalid timestamp $name is absent without throwing', (
      tester,
    ) async {
      final fixture = await NgMigrationBChat.create(
        history: [
          {'role': 'user', 'content': 'Untimed history', 'timestamp': value},
        ],
      );
      await fixture.pump(tester);
      expect(footer(true), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final flags in [
    <String, dynamic>{},
    {'completed': true, '_gateway_pending_response': true},
    {'completed': true, '_gateway_interim': true},
    {'completed': true, '_chat_response_complete': false},
    {'completed': true, 'partial': true},
  ]) {
    testWidgets('NextGen unfinished timestamp stays absent: $flags', (
      tester,
    ) async {
      final fixture = await NgMigrationBChat.create(
        history: [
          {
            'role': 'assistant',
            'content': 'Not a completed reply',
            'timestamp': 1718456700,
            ...flags,
          },
        ],
      );
      await fixture.pump(tester);
      expect(footer(false), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
