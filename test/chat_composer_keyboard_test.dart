import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_render_chat.dart';

const _field = ValueKey('ng-composer-field');
const _twoPhotos = AndroidSharePayload(
  files: [
    AndroidSharedFile(
      path: '/native/photo-0.png',
      name: 'photo-0.png',
      mediaType: 'image/png',
      byteLength: 100,
    ),
    AndroidSharedFile(
      path: '/native/photo-1.png',
      name: 'photo-1.png',
      mediaType: 'image/png',
      byteLength: 100,
    ),
  ],
);

Future<D6RenderChat> _pumpChat(
  WidgetTester tester,
  double textScale, {
  bool withAttachments = true,
}) async {
  SharedPreferences.setMockInitialValues({'verbose_mode': true});
  final fixture = await D6RenderChat.create();
  addTearDown(fixture.dispose);
  await fixture.pump(
    tester,
    textScale: textScale,
    initialSharedPayload: withAttachments ? _twoPhotos : null,
  );
  return fixture;
}

void _expectVisibleCaret(WidgetTester tester, double keyboardTop) {
  final editor = tester.state<EditableTextState>(
    find.descendant(
      of: find.byKey(_field),
      matching: find.byType(EditableText),
    ),
  );
  final render = editor.renderEditable;
  final caret = render.getLocalRectForCaret(
    editor.widget.controller.selection.extent,
  );
  expect(caret.top, greaterThanOrEqualTo(-2));
  expect(caret.bottom, lessThanOrEqualTo(render.size.height + 2));
  expect(
    render.localToGlobal(caret.bottomRight).dy,
    lessThanOrEqualTo(keyboardTop),
  );
}

void _expectComposerAbove(WidgetTester tester, double keyboardTop) {
  for (final finder in [
    find.byKey(_field),
    find.byTooltip('Attach'),
    find.byTooltip('Dictate'),
    find.byTooltip('Send'),
  ]) {
    expect(finder.hitTestable(), findsOneWidget);
    expect(tester.getRect(finder).bottom, lessThanOrEqualTo(keyboardTop));
  }
}

void main() {
  for (final scenario in [
    (412.0, 740.0, 340.0, 1.0),
    (412.0, 860.0, 340.0, 1.8),
    (320.0, 860.0, 340.0, 2.0),
    (860.0, 412.0, 180.0, 1.0),
  ]) {
    final (width, height, keyboardHeight, textScale) = scenario;
    testWidgets('NextGen two photos and multiline text remain usable above IME '
        'at $width x $height, scale $textScale', (tester) async {
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pumpChat(tester, textScale);

      expect(find.widgetWithText(InputChip, 'photo-0.png'), findsOneWidget);
      expect(find.widgetWithText(InputChip, 'photo-1.png'), findsOneWidget);
      final text = List.generate(
        13,
        (index) => 'Caption line ${index + 1}',
      ).join('\n');
      await tester.enterText(find.byKey(_field), text);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      _expectVisibleCaret(tester, height);

      tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight);
      await tester.showKeyboard(find.byKey(_field));
      await tester.enterText(find.byKey(_field), '$text\nLast line');
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      final keyboardTop = height - keyboardHeight;
      _expectVisibleCaret(tester, keyboardTop);
      _expectComposerAbove(tester, keyboardTop);
      expect(find.widgetWithText(InputChip, 'photo-0.png'), findsOneWidget);
      expect(find.widgetWithText(InputChip, 'photo-1.png'), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.viewInsets = const FakeViewPadding();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      _expectVisibleCaret(tester, height);
    });
  }

  testWidgets('NextGen attachment chips retain keyboard-accessible reordering', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpChat(tester, 1);

    final first = find.widgetWithText(InputChip, 'photo-0.png');
    final second = find.widgetWithText(InputChip, 'photo-1.png');
    expect(tester.getTopLeft(first).dx, lessThan(tester.getTopLeft(second).dx));

    // Product RED: the removed Classic draft tiles exposed move-up/down
    // controls. NextGen currently renders delete-only InputChips, so keyboard
    // users cannot change upload order. Keep the operational reorder contract.
    final moveUp = find.descendant(
      of: second,
      matching: find.byIcon(Icons.arrow_upward),
    );
    expect(moveUp, findsOneWidget);
    await tester.tap(moveUp);
    await tester.pump();
    expect(tester.getTopLeft(second).dx, lessThan(tester.getTopLeft(first).dx));
  });

  testWidgets('NextGen runtime notices leave the composer above the IME', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(860, 412);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _pumpChat(tester, 1);

    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await tester.enterText(
      find.byKey(_field),
      List.generate(13, (index) => 'Caption line ${index + 1}').join('\n'),
    );
    fixture.gateway.debugEmit(
      StreamEvent(
        type: 'notice',
        data: const {
          'message': 'A gateway notice that must not cover the composer.',
        },
        sessionId: fixture.chat.runtimeId,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      fixture.chat.items.whereType<NgNoticeItem>().single.text,
      'A gateway notice that must not cover the composer.',
    );
    expect(
      find.textContaining('A gateway notice that must not cover the composer.'),
      findsOneWidget,
    );
    _expectComposerAbove(tester, 232);
    expect(tester.takeException(), isNull);
  });

  testWidgets('NextGen tiny IME viewport yields transcript space to controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(860, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpChat(tester, 1, withAttachments: false);

    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.showKeyboard(find.byKey(_field));
    await tester.pump(const Duration(milliseconds: 100));

    _expectComposerAbove(tester, 160);
    expect(tester.takeException(), isNull);
  });
}
