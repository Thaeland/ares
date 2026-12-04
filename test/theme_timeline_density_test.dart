import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/gateway_insight.dart';
import 'package:hermes_android/core/services/chat_density_preference.dart';
import 'package:hermes_android/core/theme/hermes_theme.dart';
import 'package:hermes_android/core/widgets/gateway_insight_card.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_render_chat.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    chatDensitySelection.value = ChatDensity.comfortable;
  });
  tearDown(() => chatDensitySelection.value = ChatDensity.comfortable);

  for (final palette in HermesPalette.values) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '${palette.name} ${brightness.name} preserves NextGen density, contrast and honest task outcomes',
        (tester) async {
          tester.view.physicalSize = const Size(1000, 1800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final look = NextGenLook.instance;
          final previousAccent = look.accent;
          addTearDown(() => look.accent = previousAccent);
          // Every old palette still participates through its actual upgrade
          // mapping, including aliases that share a NextGen accent.
          look.accent = NextGenPreferences.mapClassicPalette(palette);
          final theme = nextGenTheme(brightness, look);
          final tokens = theme.extension<HermesTokens>()!;
          final colors = theme.extension<NgColors>()!;
          final statuses = [
            ('completed', Icons.check_circle_outline, tokens.success),
            ('failed', Icons.error_outline, tokens.danger),
            ('interrupted', Icons.pause_circle_outline, tokens.warning),
            ('cancelled', Icons.cancel_outlined, tokens.muted),
            ('unknown', Icons.help_outline, tokens.muted),
          ];
          final fixture = RenderChat(
            history: [
              {'role': 'user', 'content': 'Readable **question** with `code`.'},
              {
                'role': 'assistant',
                'content': 'Readable **answer** with `code`.',
              },
            ],
          );
          addTearDown(() async => tester.pumpWidget(const SizedBox()));
          await tester.pumpWidget(
            await fixture.app(
              brightness: brightness,
              child: Column(
                children: [
                  Expanded(child: fixture.view()),
                  SizedBox(
                    height: 550,
                    child: SingleChildScrollView(
                      child: GatewaySubagentCard(
                        activities: [
                          for (final (status, _, _) in statuses)
                            GatewaySubagentActivity(
                              id: status,
                              goal: 'Task $status',
                              phase: GatewaySubagentPhase.completed,
                              status: status,
                            ),
                          const GatewaySubagentActivity(
                            id: 'running',
                            goal: 'Task running',
                            phase: GatewaySubagentPhase.running,
                            status: 'running',
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          EdgeInsets? comfortable;
          double? comfortableExtent;
          for (final density in ChatDensity.values) {
            await ChatDensityStore(
              await SharedPreferences.getInstance(),
            ).save(density);
            await tester.pump();
            final container = tester.widget<Container>(fixture.userBubble);
            expect(
              (container.decoration! as BoxDecoration).color,
              colors.userBubble,
            );
            final insets = container.padding! as EdgeInsets;
            final userMarkdown = tester.widget<MarkdownBody>(
              find.descendant(
                of: fixture.userBubble,
                matching: find.byType(MarkdownBody),
              ),
            );
            final assistantMarkdown = tester.widget<MarkdownBody>(
              find.byWidgetPredicate(
                (w) =>
                    w is MarkdownBody &&
                    w.data == 'Readable **answer** with `code`.',
              ),
            );
            expect(userMarkdown.styleSheet!.p!.color, colors.onUserBubble);
            expect(assistantMarkdown.styleSheet!.p!.color, colors.text);
            expect(
              contrastRatio(colors.onUserBubble, colors.userBubble),
              greaterThanOrEqualTo(4.5),
            );
            expect(
              contrastRatio(colors.text, colors.background),
              greaterThanOrEqualTo(4.5),
            );
            // The assistant is an unfilled transcript block in NextGen. Keep
            // the content and density contract without reintroducing a bubble.
            final extent =
                tester.getBottomRight(find.byWidget(assistantMarkdown)).dy -
                tester.getTopLeft(fixture.userBubble).dy;
            if (density == ChatDensity.comfortable) {
              comfortable = insets;
              comfortableExtent = extent;
            } else {
              expect(insets.horizontal, lessThan(comfortable!.horizontal));
              expect(insets.vertical, lessThan(comfortable.vertical));
              expect(extent, lessThan(comfortableExtent!));
            }
          }

          expect(
            find.byKey(const ValueKey('delegated-task-running')),
            findsNothing,
          );
          final header = find
              .descendant(
                of: find.byType(GatewaySubagentCard),
                matching: find.byType(ListTile),
              )
              .first;
          await tester.ensureVisible(header);
          await tester.tap(header);
          await tester.pump(const Duration(milliseconds: 300));
          for (final (status, icon, colour) in statuses) {
            final row = tester.widget<ListTile>(
              find.byKey(ValueKey('delegated-task-$status')),
            );
            final leading = row.leading! as Icon;
            expect(leading.icon, icon);
            expect(leading.color, colour);
            expect(leading.semanticLabel, isNotEmpty);
            expect(
              contrastRatio(colour, tokens.raised),
              greaterThanOrEqualTo(4.5),
            );
          }
          final running = tester.widget<ListTile>(
            find.byKey(const ValueKey('delegated-task-running')),
          );
          final spinner = tester.widget<CircularProgressIndicator>(
            find.descendant(
              of: find.byWidget(running.leading!),
              matching: find.byType(CircularProgressIndicator),
            ),
          );
          expect(spinner.color, tokens.running);
          final strings = AppLocalizations.of(
            tester.element(find.byType(GatewaySubagentCard)),
          )!;
          expect(find.text(strings.delegated_tasks_active(1)), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
