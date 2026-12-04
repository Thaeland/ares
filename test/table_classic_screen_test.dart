import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/controllers/delegated_task_controller.dart';
import 'package:hermes_android/core/render/rich_transcript.dart';
import 'package:hermes_android/core/widgets/delegated_task_timeline.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

import 'delegated_task_history_test.dart' show FakeHistory, task;
import 'support/ng_migration_b_chat.dart';

const demoTable = '''Project comparison

| Project | Integration / sync | Practical assessment |
| --- | --- | --- |
| **Cedar** | **CSV import possible.** Includes records and notes. | **High priority.** A reliable migration path. |
| **Maple** | Use `project_id` and [documentation](https://example.com). | Review the exported data before importing. |
''';

void main() {
  for (final pane in [320.0, 390.0, 640.0, 768.0, 1440.0]) {
    testWidgets(
      'NextGen screen table escapes transcript cap inside pane $pane',
      (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': false});
        tester.view.physicalSize = const Size(1440, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = await NgMigrationBChat.create(
          history: [
            {'role': 'user', 'content': 'Compare these demo projects'},
            {'role': 'assistant', 'content': demoTable, 'completed': true},
          ],
        );
        await fixture.pump(tester, width: pane);
        await tester.pumpAndSettle();
        expect(find.byType(ResizableMarkdownTable), findsOneWidget);
        final viewport = tester.getRect(
          find.byKey(const Key('table-horizontal-scroll')),
        );
        expect(viewport.width, greaterThanOrEqualTo(pane - 72));
        expect(viewport.left, greaterThanOrEqualTo(0));
        expect(viewport.right, lessThanOrEqualTo(pane));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('delegated table uses shared grid and retains selectable cells', (
    tester,
  ) async {
    final history = FakeHistory()
      ..data = [
        {'id': 1, 'role': 'assistant', 'content': demoTable},
      ];
    final controller = DelegatedTaskController(task: task, history: history);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: DelegatedTaskTimeline(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ResizableMarkdownTable), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byType(ResizableMarkdownTable),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
