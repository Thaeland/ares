import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d3_root_fixture.dart';

const _label =
    'Emulator-R4-Quality-Assurance-Connection-with-a-very-long-name-for-small-phone-accessibility-testing-234';
void _inside(Rect outer, Rect inner) {
  expect(inner.left, greaterThanOrEqualTo(outer.left));
  expect(inner.right, lessThanOrEqualTo(outer.right));
  expect(inner.top, greaterThanOrEqualTo(outer.top));
  expect(inner.bottom, lessThanOrEqualTo(outer.bottom));
}

void main() {
  setUpAll(() async {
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
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  rootTestWidgets(
    '320dp 2x root retains owner, usable search, filters, new chat and navigation',
    (tester) async {
      final f = await RootFixture.create(tester, rest: true, label: _label);
      f.rows = [
        rootRow('one', 'Searchable chat'),
        rootRow('two', 'Another chat'),
      ];
      await f.mount(
        tester,
        size: const Size(320, 640),
        scale: 2,
        padding: const EdgeInsets.symmetric(vertical: 24),
      );
      await rootSidebar(tester);
      const usable = Rect.fromLTRB(0, 24, 320, 616);
      final search = find.byKey(const Key('ng-session-search'));
      _inside(usable, tester.getRect(search));
      final title = find.text(_label);
      final paragraph = tester.renderObject<RenderParagraph>(title);
      expect(paragraph.size.width, greaterThan(40));
      expect(
        paragraph.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 3),
        ),
        isNotEmpty,
      );
      _inside(usable, tester.getRect(title));
      for (final label in ['All', 'Running', 'Needs you', 'Crons']) {
        final chip = find.widgetWithText(ChoiceChip, label);
        await rootTap(tester, chip);
        expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
        _inside(usable, tester.getRect(chip));
        expect(tester.takeException(), isNull);
      }
      await rootTap(tester, find.widgetWithText(ChoiceChip, 'All'));
      await tester.enterText(search, 'Searchable');
      await rootFrames(tester);
      expect(f.model(tester).query, 'Searchable');
      expect(find.text('Searchable chat'), findsWidgets);
      expect(find.text('Another chat'), findsNothing);
      final newChat = find.descendant(
        of: find.byType(NgSessionsSidebar),
        matching: find.text('New chat'),
      );
      _inside(usable, tester.getRect(newChat));
      expect(tester.getRect(newChat).overlaps(tester.getRect(search)), isFalse);
      await rootTap(tester, newChat);
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.isNew, isTrue);
      expect(chat.workingDirectory, isNull);
      expect(f.requests.where((r) => r.method == 'POST'), isEmpty);
      await rootDestination(tester, 'Scheduled');
      expect(
        f.requests.where((r) => r.url.path.endsWith('/cron/jobs')),
        hasLength(1),
      );
      expect(find.byKey(const Key('ng-composer-field')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  rootTestWidgets(
    '320dp 2x preserves access to cron upcoming and archived run-history search',
    (tester) async {
      final f = await RootFixture.create(
        tester,
        respond: (r) async {
          final job = {
            'id': 'daily',
            'name': 'Daily task',
            'enabled': true,
            'schedule': '0 9 * * *',
          };
          if (r.url.path.endsWith('/cron/jobs')) return rootJson([job]);
          if (r.url.path.endsWith('/cron/jobs/daily')) return rootJson(job);
          if (r.url.path.endsWith('/runs')) return rootJson({'runs': []});
          return null;
        },
      );
      await f.mount(tester, size: const Size(320, 640), scale: 2);
      await rootDestination(tester, 'Scheduled');
      await rootTap(tester, find.text('Daily task'));
      // Missing on actual NextGen job detail: keep the history/filter operation
      // and downstream query contract enabled, rather than testing a stand-in.
      await rootTap(tester, find.widgetWithText(ChoiceChip, 'Archived'));
      final search = find.byType(TextField);
      expect(search.hitTestable(), findsOneWidget);
      await tester.enterText(search, 'failed backup');
      await rootFrames(tester);
      expect(f.archiveReads, isNotEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
