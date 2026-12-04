// Classic composer: a typed slash command is highlighted and tapping it shows
// its catalogue description. Uses only the screen's public test seams and
// keys, so the same file runs (red) against a build without the feature.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/slash_exec.dart';
import 'support/ng_migration_c_chat.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pump_chat_updates.dart';

const _composerKey = Key('ng-composer-field');
const _infoKey = ValueKey('slash-command-info');
const _dropdownKey = Key('ng-slash-suggestions');

Map<String, Object?> _wireCatalog() => {
  'pairs': [
    ['/help', 'Show help'],
    ['/title', 'Set the chat title (usage: /title <name>)'],
    ['/status', 'Show the session status'],
    ['/new', 'Start a new session'],
  ],
  'canon': {'/help': '/help', '/title': '/title', '/reset': '/new'},
  'commands': {
    '/title': {'argument_mode': 'text'},
  },
  'plugin_commands': {'deploy': 'Deploy the current build'},
};

class _Socket extends Fake implements WsClient {}

class _Gateway extends NextGenGateway {
  _Gateway({this.supported = true, Future<Map<String, dynamic>>? catalog})
    : _catalog = catalog ?? Future.value(_wireCatalog()),
      super(
        SavedConnection(
          id: 'slash-hl',
          label: 'Slash highlight',
          host: 'slash.invalid',
          port: 9,
          apiKey: '',
          singleLogin: true,
          signInMethod: 'none',
          desktopGatewayUrl: 'http://slash.invalid:9',
        ),
      ) {
    if (!supported) ngMarkSlashExecUnsupported(this);
  }
  final bool supported;
  final Future<Map<String, dynamic>> _catalog;
  final commands = <String>[];
  var catalogLoads = 0;
  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 30),
  }) async => _Socket();
  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (method == 'commands.catalog') {
      catalogLoads++;
      return _catalog;
    }
    if (method == 'slash.exec') {
      commands.add(params['command'] as String);
      return {'kind': 'exec', 'output': 'ok'};
    }
    return {};
  }
}

Future<void> _pump(WidgetTester tester, _Gateway gateway) async {
  final fixture = NgMigrationCChat.withGateway(
    gateway,
    sessionId: 'slash-chat',
  );
  fixture.chat.runtimeId = 'slash-runtime';
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });
  await fixture.pump(tester);
  await pumpChatUpdates(tester);
}

EditableTextState _editable(WidgetTester tester) => tester.state(
  find.descendant(
    of: find.byKey(_composerKey),
    matching: find.byType(EditableText),
  ),
);

Color _accent(WidgetTester tester) =>
    NgColors.of(tester.element(find.byKey(_composerKey))).accentText;

/// The painted span's leaves as (text, merged style).
List<(String, TextStyle)> _leaves(WidgetTester tester) {
  final out = <(String, TextStyle)>[];
  void walk(InlineSpan node, TextStyle inherited) {
    final style = inherited.merge(node.style);
    if (node is TextSpan) {
      if (node.text?.isNotEmpty ?? false) out.add((node.text!, style));
      for (final child in node.children ?? const <InlineSpan>[]) {
        walk(child, style);
      }
    }
  }

  walk(_editable(tester).renderEditable.text!, const TextStyle());
  return out;
}

String _highlighted(WidgetTester tester) {
  final accent = _accent(tester);
  return _leaves(tester)
      .where(
        (leaf) =>
            leaf.$2.color == accent && leaf.$2.fontWeight == FontWeight.w500,
      )
      .map((leaf) => leaf.$1)
      .join();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(_composerKey), text);
  await tester.pump();
  await tester.pump();
}

/// Taps the middle of the characters [start, end) of the draft, as a fresh
/// single tap (past the double-tap window of any previous tap).
Future<void> _tapText(
  WidgetTester tester,
  int start,
  int end, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
}) async {
  await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
  final editable = _editable(tester).renderEditable;
  final box = editable
      .getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: end))
      .first;
  await tester.tapAt(editable.localToGlobal(box.toRect().center), kind: kind);
  await tester.pump();
  await tester.pump();
}

Rect _editableRect(WidgetTester tester) {
  final editable = _editable(tester).renderEditable;
  return editable.localToGlobal(Offset.zero) & editable.size;
}

/// Every composer control the card must leave uncovered, by name.
Map<String, Rect> _controlRects(WidgetTester tester) {
  final finders = <String, Finder>{
    'attach': find.byTooltip('Attach'),
    'model': find.text('Default model'),
    'composer tools': find.byKey(const ValueKey('ng-composer-extras')),
    'voice input': find.byTooltip('Dictate'),
    'hands-free start': find.byKey(const Key('hands-free-start')),
    'hands-free stop': find.byKey(const Key('hands-free-quick-stop')),
    'spoken replies': find.byWidgetPredicate(
      (widget) =>
          widget is Tooltip &&
          (widget.message == 'Spoken replies off' ||
              widget.message == 'Spoken replies on'),
    ),
    'send': find.byWidgetPredicate(
      (w) => w is IconButton && w.tooltip == 'Send',
    ),
    'stop': find.byKey(const Key('chat-stop-response')),
  };
  return {
    for (final entry in finders.entries)
      if (entry.value.evaluate().isNotEmpty)
        entry.key: tester.getRect(entry.value.first),
  };
}

String _draft(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(_composerKey)).controller!.text;

void main() {
  setUp(mockChatImageRecovery);
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
  });

  testWidgets(
    'a typed command is highlighted as soon as it is typed',
    (tester) async {
      await _pump(tester, _Gateway());
      await _type(tester, '/title My chat');
      expect(_highlighted(tester), '/title');
      expect(
        _draft(tester),
        '/title My chat',
        reason: 'the value is unchanged',
      );

      await _type(tester, '/deploy now');
      expect(_highlighted(tester), '/deploy', reason: 'plugin command');
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'unknown names, paths and mid-sentence slashes stay plain',
    (tester) async {
      await _pump(tester, _Gateway());
      for (final text in ['/nope x', '/usr/bin/env', 'please /help me']) {
        await _type(tester, text);
        expect(_highlighted(tester), isEmpty, reason: text);
        expect(_draft(tester), text);
      }
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets('tapping the token shows its description without stealing '
      'focus or the keyboard', (tester) async {
    await _pump(tester, _Gateway());
    await _type(tester, '/title My chat');
    expect(find.byKey(_dropdownKey), findsNothing);
    final focus = FocusManager.instance.primaryFocus;

    await _tapText(tester, 1, 5);

    expect(find.byKey(_infoKey), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(_infoKey), matching: find.text('/title')),
      findsOneWidget,
    );
    expect(
      find.text('Set the chat title (usage: /title <name>)'),
      findsOneWidget,
    );
    expect(FocusManager.instance.primaryFocus, focus);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(_draft(tester), '/title My chat');
  }, timeout: const Timeout(Duration(seconds: 45)));

  testWidgets(
    'tapping outside the token shows nothing',
    (tester) async {
      await _pump(tester, _Gateway());
      await _type(tester, '/title My chat');
      await _tapText(tester, 8, 12);
      expect(find.byKey(_infoKey), findsNothing);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'a tap elsewhere, typing, Esc and send each dismiss it',
    (tester) async {
      final gateway = _Gateway();
      await _pump(tester, gateway);
      await _type(tester, '/title My chat');

      // Tap elsewhere (the transcript).
      await _tapText(tester, 1, 5);
      expect(find.byKey(_infoKey), findsOneWidget);
      await tester.tapAt(const Offset(200, 150));
      await tester.pump();
      expect(find.byKey(_infoKey), findsNothing);

      // Typing.
      await _tapText(tester, 1, 5);
      expect(find.byKey(_infoKey), findsOneWidget);
      await _type(tester, '/title My chats');
      expect(find.byKey(_infoKey), findsNothing);

      // Esc keeps the draft.
      await _tapText(tester, 1, 5);
      expect(find.byKey(_infoKey), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(_infoKey), findsNothing);
      expect(_draft(tester), '/title My chats');

      // Tapping the token again toggles it closed.
      await _tapText(tester, 1, 5);
      expect(find.byKey(_infoKey), findsOneWidget);
      await _tapText(tester, 1, 5);
      expect(find.byKey(_infoKey), findsNothing);

      // Send: the command text goes out unchanged.
      await _tapText(tester, 1, 5);
      expect(find.byKey(_infoKey), findsOneWidget);
      await tester.tap(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
      );
      await tester.pump();
      await pumpChatUpdates(tester);
      expect(find.byKey(_infoKey), findsNothing);
      expect(gateway.commands, ['/title My chats']);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'focus loss and the timeout dismiss it',
    (tester) async {
      await _pump(tester, _Gateway());
      await _type(tester, '/title My chat');
      await _tapText(tester, 1, 5);
      expect(find.byKey(_infoKey), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(find.byKey(_infoKey), findsNothing);

      await _tapText(tester, 1, 5);
      expect(find.byKey(_infoKey), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
      expect(find.byKey(_infoKey), findsNothing);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'moving the caret into the token from the keyboard shows it',
    (tester) async {
      await _pump(tester, _Gateway());
      await _type(tester, '/title My chat');
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '/title My chat',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(_infoKey), findsOneWidget);
      expect(
        find.text('Set the chat title (usage: /title <name>)'),
        findsOneWidget,
      );

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '/title My chat',
          selection: TextSelection.collapsed(offset: 10),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(_infoKey),
        findsNothing,
        reason: 'caret left the token',
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'no card while the command dropdown is open',
    (tester) async {
      await _pump(tester, _Gateway());
      await _type(tester, '/help');
      expect(find.byKey(_dropdownKey), findsOneWidget);
      expect(_highlighted(tester), '/help');
      await _tapText(tester, 1, 4);
      expect(find.byKey(_infoKey), findsNothing);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'before the catalogue loads, the send fallback set decides',
    (tester) async {
      final catalog = Completer<Map<String, dynamic>>();
      await _pump(tester, _Gateway(catalog: catalog.future));
      // `/help` is in the reviewed fallback set the send path uses; the plugin
      // `/deploy` is only known once the catalogue answers.
      await _type(tester, '/help me');
      expect(_highlighted(tester), '/help');
      await _tapText(tester, 1, 4);
      expect(find.byKey(_infoKey), findsOneWidget);
      expect(find.text('No description available.'), findsOneWidget);

      await _type(tester, '/deploy now');
      expect(_highlighted(tester), isEmpty);

      catalog.complete(_wireCatalog());
      await tester.pump();
      await tester.pump();
      expect(_highlighted(tester), '/deploy');
      await _tapText(tester, 1, 6);
      expect(find.text('Deploy the current build'), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'without the slash gateway only the app-owned /new is styled',
    (tester) async {
      await _pump(tester, _Gateway(supported: false));
      await _type(tester, '/help me');
      expect(_highlighted(tester), isEmpty);
      await _type(tester, '/new Trip plans');
      expect(_highlighted(tester), '/new');
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  group('card placement', () {
    for (final (label, size, platform, kind) in [
      (
        'phone 412x760',
        const Size(412, 760),
        TargetPlatform.android,
        PointerDeviceKind.touch,
      ),
      (
        'windows 1280x800',
        const Size(1280, 800),
        TargetPlatform.windows,
        PointerDeviceKind.mouse,
      ),
      (
        'macOS 1280x800',
        const Size(1280, 800),
        TargetPlatform.macOS,
        PointerDeviceKind.mouse,
      ),
    ]) {
      for (final draft in [
        '/title Trip planning',
        '/title Trip planning\nsecond line\nthird line',
      ]) {
        final lines = '\n'.allMatches(draft).length + 1;
        testWidgets('$label, $lines-line draft: the small card clears the '
            'field and every composer control', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          debugDefaultTargetPlatformOverride = platform;
          try {
            await _pump(tester, _Gateway());
            await _type(tester, draft);
            await _tapText(tester, 1, 5, kind: kind);
            expect(find.byKey(_infoKey), findsOneWidget);

            final card = tester.getRect(find.byKey(_infoKey));
            expect(card.width, lessThanOrEqualTo(280));
            expect(card.left, greaterThanOrEqualTo(0));
            expect(card.right, lessThanOrEqualTo(size.width));
            final field = _editableRect(tester);
            expect(card.overlaps(field), isFalse, reason: '$card vs $field');
            final controls = _controlRects(tester);
            for (final name in ['attach', 'voice input']) {
              expect(controls, contains(name));
            }
            expect(
              controls.containsKey('send') || controls.containsKey('stop'),
              isTrue,
            );
            for (final MapEntry(key: name, value: rect) in controls.entries) {
              expect(
                card.overlaps(rect),
                isFalse,
                reason: '$name $rect vs $card',
              );
            }
            // Above the whole input container, a small gap away.
            final bar = tester.getRect(
              find
                  .ancestor(
                    of: find.byKey(_composerKey),
                    matching: find.byType(Container),
                  )
                  .first,
            );
            expect(card.bottom, lessThanOrEqualTo(bar.top));
            expect(bar.top - card.bottom, lessThanOrEqualTo(12));
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        }, timeout: const Timeout(Duration(seconds: 45)));
      }
    }
  });
}
