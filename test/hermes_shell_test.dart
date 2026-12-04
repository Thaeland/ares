import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/nextgen/ui/scheduled_page.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/insights_page.dart';
import 'package:hermes_android/nextgen/ui/capabilities_page.dart';
import 'package:hermes_android/nextgen/ui/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d3_root_fixture.dart';

Future<void> _font() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final file = File(
    '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
  );
  if (!file.existsSync()) return;
  final bytes = file.readAsBytesSync();
  await (FontLoader(
    'Roboto',
  )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

void main() {
  setUpAll(_font);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  rootTestWidgets(
    'root starts in chat landing and destination reads are lazy',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      expect(find.byType(NgMainPage), findsOneWidget);
      expect(f.activeReads, isNotEmpty);
      expect(
        f.requests.where(
          (r) =>
              r.url.path.contains('/cron/') ||
              r.url.path.contains('/analytics/'),
        ),
        isEmpty,
      );
      expect(find.byType(NgScheduledPage), findsNothing);
      await rootDestination(tester, 'Scheduled');
      expect(find.byType(NgScheduledPage), findsOneWidget);
      expect(
        f.requests.where((r) => r.url.path.endsWith('/cron/jobs')),
        hasLength(1),
      );
      expect(
        f.requests.where((r) => r.url.path.contains('/analytics/')),
        isEmpty,
      );
    },
  );
  for (final (label, type) in <(String, Type)>[
    ('Scheduled', NgScheduledPage),
    ('Insights', NgInsightsPage),
    ('Capabilities', NgCapabilitiesPage),
    ('Archived', NgArchivedPage),
    ('More', NgMorePage),
    ('Settings', NgSettingsPage),
  ]) {
    rootTestWidgets(
      '$label opens one real route and returns to the same session model',
      (tester) async {
        final f = await RootFixture.create(tester, wire: true);
        await f.mount(tester);
        final model = f.model(tester);
        final pushes = f.routes.pushes.length;
        await rootDestination(tester, label);
        expect(f.routes.pushes.length, pushes + 1);
        expect(find.byType(type), findsOneWidget);
        await rootBack(tester);
        await rootFrames(tester);
        expect(find.byType(type), findsNothing);
        expect(f.model(tester), same(model));
        // Re-selecting a chat is idempotent: no duplicate route or history read.
        await rootTap(tester, find.text('Roadmap slice'));
        final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
        final reads = f.requests
            .where((r) => r.url.path.endsWith('/messages'))
            .length;
        await rootTap(
          tester,
          find.descendant(
            of: find.byType(NgSessionsSidebar),
            matching: find.text('Roadmap slice'),
          ),
        );
        expect(
          tester.widget<NgChatView>(find.byType(NgChatView)).chat,
          same(chat),
        );
        expect(
          f.requests.where((r) => r.url.path.endsWith('/messages')).length,
          reads,
        );
      },
    );
  }
  for (final width in [360.0, 900.0, 1200.0]) {
    rootTestWidgets('$width root navigation and new chat remain operable', (
      tester,
    ) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester, size: Size(width, 800));
      await rootSidebar(tester);
      expect(
        find.byKey(const Key('ng-session-search')).hitTestable(),
        findsOneWidget,
      );
      final sidebar = tester.widget<NgSessionsSidebar>(
        find.byType(NgSessionsSidebar),
      );
      expect(sidebar.docked, width >= 840);
      await rootDestination(tester, 'More');
      expect(find.byType(NgMorePage), findsOneWidget);
      await rootBack(tester);
      await rootFrames(tester);
      await rootSidebar(tester);
      // NextGen's sidebar New button replaces the shell FAB and cannot cover
      // navigation: perform both operations, not just a button visibility check.
      await rootTap(tester, find.text('New chat'));
      expect(find.byType(NgChatView), findsOneWidget);
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.isNew,
        isTrue,
      );
      expect(f.calls('session.create'), isEmpty);
      expect(f.calls('prompt.submit'), isEmpty);
    });
  }
  rootTestWidgets('light and dark root keep large-text navigation usable', (
    tester,
  ) async {
    final f = await RootFixture.create(tester, wire: true);
    for (final brightness in Brightness.values) {
      await f.mount(
        tester,
        size: const Size(320, 640),
        scale: 1.8,
        brightness: brightness,
      );
      await rootSidebar(tester);
      await rootDestination(tester, 'More');
      expect(find.byType(NgMorePage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });
  rootTestWidgets(
    'all shipped locales expose bounded one-line destination labels at narrow widths',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      for (final locale in AppLocalizations.supportedLocales) {
        final l = await AppLocalizations.delegate.load(locale);
        for (final width in [320.0, 360.0]) {
          await f.mount(
            tester,
            size: Size(width, 720),
            scale: 1.3,
            locale: locale,
          );
          await rootSidebar(tester);
          for (final label in [
            l.ng_scheduled,
            l.ng_insights,
            l.ng_capabilities,
            l.ng_archived,
            l.ng_more,
            l.ng_settings,
          ]) {
            final finder = find
                .descendant(
                  of: find.byType(NgSessionsSidebar),
                  matching: find.text(label),
                )
                .first;
            await tester.ensureVisible(finder);
            final paragraph = tester.renderObject<RenderParagraph>(finder);
            final boxes = paragraph.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: label.length),
            );
            expect(boxes, isNotEmpty, reason: '$locale $width $label');
            expect(boxes.map((b) => b.top.round()).toSet(), hasLength(1));
            expect(
              paragraph.didExceedMaxLines,
              isFalse,
              reason:
                  'Accessible destination names must not truncate: $locale $width $label',
            );
            expect(tester.getRect(finder).right, lessThanOrEqualTo(width));
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      }
    },
  );
  rootTestWidgets(
    'destination labels scale with preference and remain exposed to screen readers',
    (tester) async {
      final semantics = tester.ensureSemantics();
      addTearDown(semantics.dispose);
      final f = await RootFixture.create(tester, wire: true);
      final heights = <double>[];
      for (final scale in [1.0, 1.3, 1.8]) {
        await f.mount(tester, size: const Size(360, 720), scale: scale);
        await rootSidebar(tester);
        final label = find.descendant(
          of: find.byType(NgSessionsSidebar),
          matching: find.text('Scheduled'),
        );
        heights.add(tester.getSize(label).height);
        for (final text in [
          'Scheduled',
          'Insights',
          'Capabilities',
          'Archived',
          'More',
          'Settings',
        ]) {
          expect(find.bySemanticsLabel(RegExp(text)), findsWidgets);
        }
        await tester.pumpWidget(const SizedBox());
      }
      expect(heights[1], greaterThan(heights[0]));
      expect(heights[2], greaterThanOrEqualTo(heights[1]));
    },
  );
  for (final count in [0, 3, 250]) {
    rootTestWidgets(
      'actual pending requests drive attention count $count without phantom zero badge',
      (tester) async {
        final f = await RootFixture.create(tester, wire: true);
        f.rows = List.generate(count, (i) => rootRow('s$i', 'Blocked $i'));
        await f.mount(tester);
        for (var i = 0; i < count; i++) {
          f.request('r$i', 'approval', {
            'session_id': 's$i',
            'command': 'private-$i',
          });
        }
        await rootFrames(tester);
        expect(f.gateway.needsYou.length, count);
        if (count == 0) {
          expect(find.widgetWithText(ChoiceChip, 'Needs you'), findsOneWidget);
          expect(find.text('0'), findsNothing);
        } else {
          final chip = find.widgetWithText(ChoiceChip, 'Needs you · $count');
          await rootTap(tester, chip);
          expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
          expect(find.text('Blocked 0'), findsWidgets);
          expect(find.text('private-0'), findsNothing);
        }
        expect(tester.takeException(), isNull);
        expect(f.answers, isEmpty);
      },
    );
  }
}
