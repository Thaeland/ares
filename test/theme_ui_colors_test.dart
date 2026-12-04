import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_b_chat.dart';
import 'support/ng_migration_d3_app.dart';
import 'package:hermes_android/core/theme/hermes_theme.dart';
import 'package:hermes_android/core/widgets/chat_context_header.dart';
import 'package:hermes_android/core/widgets/hermes_components.dart';
import 'package:hermes_android/core/widgets/markdown_code_block.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

Widget _app(ThemeData theme, Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: theme,
  themeAnimationDuration: Duration.zero,
  home: Scaffold(
    body: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [child],
      ),
    ),
  ),
);

List<Color> _codeColors(SelectableText code) {
  final colors = <Color>[];
  void visit(TextSpan span, Color inherited) {
    final color = span.style?.color ?? inherited;
    if (span.text?.isNotEmpty == true) colors.add(color);
    for (final child in span.children ?? const <InlineSpan>[]) {
      if (child is TextSpan) visit(child, color);
    }
  }

  visit(code.textSpan!, code.style!.color!);
  return colors;
}

List<Color> _transcriptCodeColors(WidgetTester tester) {
  final rich = tester
      .widgetList<RichText>(
        find.descendant(
          of: find.byType(MarkdownCodeBlock),
          matching: find.byType(RichText),
        ),
      )
      .singleWhere((w) => w.text.toPlainText().contains('final value'));
  final colors = <Color>[];
  void visit(InlineSpan span, Color? inherited) {
    final ink = span.style?.color ?? inherited;
    if (span is TextSpan) {
      if (span.text?.isNotEmpty == true) {
        expect(ink, isNotNull);
        colors.add(ink!);
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, ink);
      }
    }
  }

  visit(
    rich.text,
    DefaultTextStyle.of(tester.element(find.byWidget(rich))).style.color,
  );
  return colors;
}

void main() {
  for (final palette in HermesPalette.values) {
    for (final brightness in Brightness.values) {
      final label = '${palette.name} ${brightness.name}';
      final theme = hermesTheme(brightness, palette: palette);
      final tokens = theme.extension<HermesTokens>()!;

      testWidgets(
        '$label NextGen prose and inline code keep readable paired tokens',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          await NextGenPreferences.setAccent(
            prefs,
            NextGenPreferences.mapClassicPalette(palette),
          );
          final ngTheme = nextGenTheme(brightness, NextGenLook.instance);
          final colors = ngTheme.extension<NgColors>()!;
          final fixture = await NgMigrationBChat.create(
            history: [
              {
                'id': 1,
                'role': 'user',
                'content': 'User **prose** and `code`.',
              },
              {
                'id': 2,
                'role': 'assistant',
                'content': 'Assistant **prose** and `code`.',
                'finish_reason': 'stop',
              },
            ],
          );
          await tester.pumpWidget(
            ngD3App(
              preferences: prefs,
              gateway: fixture.gateway,
              theme: ngTheme,
              child: NgChatView(chat: fixture.chat),
            ),
          );
          await tester.pumpAndSettle();
          final user = find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.key is ValueKey<String> &&
                (w.key as ValueKey<String>).value.startsWith('ng-user-bubble-'),
          );
          expect(user, findsOneWidget);
          expect(
            (tester.widget<Container>(user).decoration! as BoxDecoration).color,
            colors.userBubble,
          );
          final userMarkdown = tester.widget<MarkdownBody>(
            find.descendant(of: user, matching: find.byType(MarkdownBody)),
          );
          final assistantMarkdown = tester
              .widgetList<MarkdownBody>(find.byType(MarkdownBody))
              .singleWhere((w) => w.data.startsWith('Assistant'));
          for (final (markdown, foreground, background) in [
            (userMarkdown, colors.onUserBubble, colors.userBubble),
            (assistantMarkdown, colors.text, colors.background),
          ]) {
            final sheet = markdown.styleSheet!;
            for (final (name, style) in [
              ('p', sheet.p),
              ('h1', sheet.h1),
              ('h2', sheet.h2),
              ('h3', sheet.h3),
              ('h4', sheet.h4),
              ('h5', sheet.h5),
              ('h6', sheet.h6),
              ('em', sheet.em),
              ('strong', sheet.strong),
              ('del', sheet.del),
              ('blockquote', sheet.blockquote),
              ('checkbox', sheet.checkbox),
              ('listBullet', sheet.listBullet),
              ('tableHead', sheet.tableHead),
              ('tableBody', sheet.tableBody),
            ]) {
              // NextGen leaves inherited Markdown variants unset; resolve the
              // same paragraph ink the renderer inherits, not null as a color.
              final ink = style?.color ?? sheet.p!.color!;
              expect(
                ink,
                foreground,
                reason:
                    '${markdown.data.startsWith('User') ? 'user' : 'assistant'} $name must keep the role-specific paired ink',
              );
              expect(contrastRatio(ink, background), greaterThanOrEqualTo(4.5));
            }
            expect(sheet.code!.color, isNotNull);
            expect(
              contrastRatio(
                sheet.code!.color!,
                sheet.code!.backgroundColor ?? background,
              ),
              greaterThanOrEqualTo(4.5),
            );
            expect(
              contrastRatio(sheet.a!.color!, background),
              greaterThanOrEqualTo(4.5),
            );
          }
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('$label fenced code syntax is theme-derived and readable', (
        tester,
      ) async {
        const source =
            'void main() { // comment\n  final value = 42;\n  print("Hermes");\n}\n';
        await tester.pumpWidget(
          _app(theme, const MarkdownCodeBlock(code: source, language: 'dart')),
        );
        final container = tester.widget<Container>(
          find.byKey(const Key('markdown-code-block')),
        );
        expect((container.decoration! as BoxDecoration).color, tokens.raised);
        final code = tester.widget<SelectableText>(find.byType(SelectableText));
        expect(code.textSpan!.toPlainText(), source);
        final colors = _codeColors(code);
        expect(colors.toSet().length, greaterThanOrEqualTo(3));
        for (final color in colors) {
          expect(
            contrastRatio(color, tokens.raised),
            greaterThanOrEqualTo(4.5),
          );
        }
        final selection = Theme.of(
          tester.element(find.byType(SelectableText)),
        ).textSelectionTheme;
        expect(selection.selectionHandleColor, tokens.accent);
        expect(selection.selectionColor, isNotNull);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        '$label connection state and semantic notices stay readable',
        (tester) async {
          late List<SnackBar> notices;
          await tester.pumpWidget(
            _app(
              theme,
              Builder(
                builder: (context) {
                  notices = [
                    for (final status in HermesStatus.values)
                      hermesStatusSnackBar(
                        context,
                        message: status.name,
                        status: status,
                      ),
                  ];
                  return const Column(
                    children: [
                      ChatContextHeader(
                        model: 'model',
                        reasoningEffort: 'none',
                        connectionLabel: 'Gateway',
                        connectionStatus: ChatConnectionStatus.connected,
                      ),
                      StatusChip(status: HermesStatus.completed),
                      StatusChip(status: HermesStatus.failed),
                      StatusChip(status: HermesStatus.blocked),
                    ],
                  );
                },
              ),
            ),
          );
          expect(
            tester.widget<Icon>(find.byIcon(Icons.circle)).color,
            tokens.success,
          );
          for (final notice in notices) {
            final text = notice.content as Text;
            expect(text.style!.color, foregroundFor(notice.backgroundColor!));
            expect(
              contrastRatio(text.style!.color!, notice.backgroundColor!),
              greaterThanOrEqualTo(4.5),
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'mounted NextGen bubbles and cached code recolour without remount',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fixture = await NgMigrationBChat.create(
        history: [
          {'id': 1, 'role': 'user', 'content': 'A `code` message.'},
          {
            'id': 2,
            'role': 'assistant',
            'content': '```dart\nfinal value = "Hermes";\n```',
            'finish_reason': 'stop',
          },
        ],
      );
      Future<void> show(NgAccent accent) async {
        await NextGenPreferences.setAccent(prefs, accent);
        await tester.pumpWidget(
          ngD3App(
            preferences: prefs,
            gateway: fixture.gateway,
            theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
            child: NgChatView(key: ObjectKey(fixture.chat), chat: fixture.chat),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(NgAccent.blue);
      await tester.tap(find.byTooltip('Wrap lines'));
      await tester.pump();
      final previousState = tester.state(find.byType(MarkdownCodeBlock));
      final previousColors = _transcriptCodeColors(tester);
      await show(NgAccent.pink);
      expect(tester.state(find.byType(MarkdownCodeBlock)), same(previousState));
      expect(find.byTooltip('Scroll horizontally'), findsOneWidget);
      final user = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('ng-user-bubble-'),
      );
      final colors = NgColors.of(tester.element(user));
      expect(
        (tester.widget<Container>(user).decoration! as BoxDecoration).color,
        colors.userBubble,
      );
      expect(_transcriptCodeColors(tester), isNot(previousColors));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unknown fenced languages preserve selectable original text', (
    tester,
  ) async {
    const source = 'unrecognised <source> stays verbatim';
    await tester.pumpWidget(
      _app(
        hermesTheme(Brightness.light, palette: HermesPalette.teal),
        const MarkdownCodeBlock(code: source, language: 'not-a-language'),
      ),
    );
    final code = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(code.textSpan!.toPlainText(), source);
    expect(tester.takeException(), isNull);
  });
}
