import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/markdown_code_block.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_render_chat.dart';

Finder _userBubble() => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith('ng-user-bubble-'),
);

Future<void> _invokeUserCopy(WidgetTester tester) async {
  final detector = find.ancestor(
    of: _userBubble(),
    matching: find.byWidgetPredicate(
      (widget) => widget is GestureDetector && widget.onLongPress != null,
    ),
  );
  expect(detector, findsOneWidget);
  final onLongPress = tester.widget<GestureDetector>(detector).onLongPress;
  expect(onLongPress, isNotNull);
  onLongPress!();
  await tester.pump();
}

Future<D6RenderChat> _pumpTranscript(
  WidgetTester tester,
  List<Map<String, dynamic>> history, {
  Brightness brightness = Brightness.light,
  double textScale = 1,
}) async {
  final fixture = await D6RenderChat.create(history: history);
  addTearDown(fixture.dispose);
  await fixture.pump(tester, brightness: brightness, textScale: textScale);
  return fixture;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> clipboardWrites;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clipboardWrites = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardWrites.add(
          (call.arguments as Map<Object?, Object?>)['text'] as String,
        );
      }
      if (call.method == 'Clipboard.getData') {
        return {'text': clipboardWrites.isEmpty ? null : clipboardWrites.last};
      }
      return null;
    });
  });

  tearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );

  test(
    'NextGen user bubble foreground passes WCAG AA in every accent and brightness',
    () {
      for (final accent in NgAccent.values) {
        for (final brightness in Brightness.values) {
          final colors = NgColors.build(brightness, accent, false, false);
          expect(
            _contrastRatio(colors.onUserBubble, colors.userBubble),
            greaterThanOrEqualTo(4.5),
            reason: '${accent.name} $brightness',
          );
        }
      }
    },
  );

  testWidgets('NextGen assistant Copy preserves original Markdown', (
    tester,
  ) async {
    const message = 'Use `Hermes` from a **remote gateway**.';
    await _pumpTranscript(tester, const [
      {'id': 1, 'role': 'assistant', 'content': message},
    ]);

    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();

    expect(clipboardWrites, [message]);
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('NextGen reply is one inline selectable region', (tester) async {
    const message = 'First sentence. Second sentence. Third sentence.';
    await _pumpTranscript(tester, const [
      {'id': 1, 'role': 'assistant', 'content': message},
    ]);

    expect(find.byType(SelectionArea), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SelectionArea),
        matching: find.text(message, findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byTooltip('Copy'), findsOneWidget);
  });

  testWidgets('NextGen user Markdown stays readable in dark mode', (
    tester,
  ) async {
    await _pumpTranscript(tester, const [
      {'id': 1, 'role': 'user', 'content': 'Dark mode message.'},
    ], brightness: Brightness.dark);

    final markdown = tester.widget<MarkdownBody>(
      find.descendant(of: _userBubble(), matching: find.byType(MarkdownBody)),
    );
    final colors = NgColors.build(
      Brightness.dark,
      NextGenLook.instance.accent,
      false,
      false,
    );
    expect(markdown.styleSheet?.p?.color, colors.onUserBubble);
    expect(
      _contrastRatio(colors.onUserBubble, colors.userBubble),
      greaterThanOrEqualTo(4.5),
    );
  });

  testWidgets(
    'NextGen selection drag spans the whole multi-block assistant reply',
    (tester) async {
      const firstParagraph = 'First paragraph opens the reply.';
      const lastParagraph = 'Final paragraph closes the reply.';
      const message =
          '$firstParagraph\n\nSecond paragraph continues it.\n\n'
          '```\nfirst code line\nsecond code line\n```\n\n$lastParagraph';
      await _pumpTranscript(tester, const [
        {'id': 1, 'role': 'assistant', 'content': message},
      ]);

      final first = _paragraph(tester, firstParagraph);
      final last = _paragraph(tester, lastParagraph);
      final gesture = await tester.startGesture(_textPosition(first, 2));
      addTearDown(gesture.removePointer);
      await tester.pump(kLongPressTimeout);
      await gesture.moveTo(_textPosition(last, lastParagraph.length - 2));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(first.selections, isNotEmpty);
      expect(first.selections.first.end, firstParagraph.length);
      expect(last.selections, isNotEmpty);
      expect(last.selections.first.isCollapsed, isFalse);
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
    }),
  );

  testWidgets('NextGen assistant exposes functional read aloud', (
    tester,
  ) async {
    final fixture = await _pumpTranscript(tester, const [
      {'id': 1, 'role': 'assistant', 'content': 'Răspuns Hermes.'},
    ]);

    final read = find.ancestor(
      of: find.byTooltip('Read aloud'),
      matching: find.byType(IconButton),
    );
    expect(read, findsOneWidget);
    final onPressed = tester.widget<IconButton>(read).onPressed;
    expect(onPressed, isNotNull);
    onPressed!();
    await tester.runAsync(
      () => fixture.speaker.started.future.timeout(const Duration(seconds: 2)),
    );
    await tester.pump();

    expect(fixture.speaker.spoken, ['Răspuns Hermes.']);
  });

  testWidgets('NextGen user message copies exactly and has no read aloud', (
    tester,
  ) async {
    const message = 'Mesaj utilizator.';
    await _pumpTranscript(tester, const [
      {'id': 1, 'role': 'user', 'content': message},
    ]);

    expect(find.byTooltip('Read aloud'), findsNothing);
    await _invokeUserCopy(tester);
    expect(clipboardWrites, [message]);
  });

  testWidgets(
    'NextGen message actions wrap and retain 48px semantics at font scale 200%',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      addTearDown(semantics.dispose);

      for (final width in [320.0, 360.0]) {
        tester.view.physicalSize = Size(width, 640);
        await _pumpTranscript(tester, const [
          {'id': 1, 'role': 'user', 'content': 'Question'},
          {'id': 2, 'role': 'assistant', 'content': 'A compact action layout.'},
        ], textScale: 2);

        for (final label in const [
          'Copy',
          'Read aloud',
          'Report AI output',
          'Retry',
          'Edit and resend',
        ]) {
          final anchor = switch (label) {
            'Retry' ||
            'Edit and resend' => find.text(label, skipOffstage: false),
            _ => find.byTooltip(label, skipOffstage: false),
          };
          expect(anchor, findsOneWidget);
          await tester.ensureVisible(anchor);
          await tester.pump(const Duration(milliseconds: 300));
          final action = switch (label) {
            'Retry' || 'Edit and resend' => find.ancestor(
              of: anchor,
              matching: find.byType(TextButton),
            ),
            _ => find.ancestor(of: anchor, matching: find.byType(IconButton)),
          };
          expect(action, findsOneWidget);
          expect(
            find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}(?:\\n|\$)')),
            findsOneWidget,
          );
          expect(tester.getRect(action).height, greaterThanOrEqualTo(48));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets('NextGen role hierarchy is operational, not sender labels', (
    tester,
  ) async {
    const question = 'Question';
    const answer = 'Answer';
    await _pumpTranscript(tester, const [
      {'id': 1, 'role': 'user', 'content': question},
      {'id': 2, 'role': 'assistant', 'content': answer},
    ]);

    final transcript = tester.getRect(
      find.byKey(const ValueKey('ng-transcript')),
    );
    final user = tester.getRect(_userBubble());
    final assistant = tester.getRect(find.text(answer, findRichText: true));
    expect(user.center.dx, greaterThan(transcript.center.dx));
    expect(assistant.center.dx, lessThan(user.center.dx));

    await _invokeUserCopy(tester);
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    expect(clipboardWrites, [question, answer]);
  });

  testWidgets('NextGen messages stay within a tablet transcript column', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1704, 1136);
    addTearDown(tester.view.reset);
    final long = List.filled(
      30,
      'Long tablet message content must wrap inside the chat column.',
    ).join(' ');
    await _pumpTranscript(tester, [
      {'id': 1, 'role': 'user', 'content': long},
      {'id': 2, 'role': 'assistant', 'content': long},
    ]);

    final transcript = tester.getRect(
      find.byKey(const ValueKey('ng-transcript')),
    );
    final user = tester.getRect(_userBubble());
    expect(user.left, greaterThanOrEqualTo(transcript.left));
    expect(user.right, lessThanOrEqualTo(transcript.right));
    for (final markdown in tester.widgetList<MarkdownBody>(
      find.byType(MarkdownBody),
    )) {
      final rect = tester.getRect(find.byWidget(markdown));
      expect(rect.left, greaterThanOrEqualTo(transcript.left));
      expect(rect.right, lessThanOrEqualTo(transcript.right));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('NextGen fenced code has language copy and wrap controls', (
    tester,
  ) async {
    await _pumpTranscript(tester, const [
      {
        'id': 1,
        'role': 'assistant',
        'content': '```dart\nvoid main() => print("Hermes");\n```',
      },
    ]);

    expect(find.byKey(const Key('markdown-code-block')), findsOneWidget);
    expect(find.text('dart'), findsOneWidget);
    expect(find.text('Copy code'), findsOneWidget);
    expect(find.byTooltip('Wrap lines'), findsOneWidget);

    await tester.tap(find.byKey(const Key('markdown-code-block-copy')));
    await tester.pump();
    expect(clipboardWrites, ['void main() => print("Hermes");\n']);

    await tester.tap(find.byTooltip('Wrap lines'));
    await tester.pump();
    expect(find.byTooltip('Scroll horizontally'), findsOneWidget);
    expect(find.byType(MarkdownCodeBlock), findsOneWidget);
  });
}

RenderParagraph _paragraph(WidgetTester tester, String text) {
  return tester.renderObject<RenderParagraph>(
    find.descendant(
      of: find.byType(SelectionArea),
      matching: find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText() == text,
      ),
    ),
  );
}

Offset _textPosition(RenderParagraph paragraph, int offset) {
  const caret = Rect.fromLTWH(0.0, 0.0, 2.0, 20.0);
  final localOffset =
      paragraph.getOffsetForCaret(TextPosition(offset: offset), caret) +
      Offset(0.0, paragraph.preferredLineHeight);
  return paragraph.localToGlobal(localOffset) + const Offset(0.0, -2.0);
}

double _contrastRatio(Color first, Color second) {
  final light = _relativeLuminance(first);
  final dark = _relativeLuminance(second);
  final lighter = light > dark ? light : dark;
  final darker = light > dark ? dark : light;
  return (lighter + 0.05) / (darker + 0.05);
}

double _relativeLuminance(Color color) {
  double linearize(double channel) {
    return channel <= 0.04045
        ? channel / 12.92
        : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * linearize(color.r) +
      0.7152 * linearize(color.g) +
      0.0722 * linearize(color.b);
}
