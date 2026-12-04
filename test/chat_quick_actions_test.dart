import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/controllers/hands_free_conversation_controller.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/read_aloud.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_hands_free_voice.dart';
import 'support/ng_migration_d2_render_chat.dart';

const _history = <Map<String, dynamic>>[
  {'row_id': 41, 'role': 'user', 'content': 'Explain the result'},
  {'row_id': 42, 'role': 'assistant', 'content': 'A finished answer'},
];

class _PlaybackSpeaker extends FakeVoiceReplySpeaker {
  @override
  Future<HandsFreeSpeechOutcome> speak(
    String text, {
    required bool Function() isCurrent,
  }) {
    held = Completer<HandsFreeSpeechOutcome>();
    return super.speak(text, isCurrent: isCurrent);
  }
}

class _UnavailableSpeaker extends FakeVoiceReplySpeaker {
  @override
  Future<bool> prepare() async => false;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (_) async => 1,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), null);
  });

  testWidgets('unfinished replies have no completed-reply actions', (
    tester,
  ) async {
    final fixture = RenderChat(history: _history);
    fixture.chat.items.whereType<NgAssistantItem>().single.open = true;
    await fixture.pump(tester);
    expect(find.text('A finished answer'), findsOneWidget);
    expect(find.byTooltip(ngL.ng_copy), findsNothing);
    expect(find.byTooltip(ngL.ng_read_aloud), findsNothing);
    expect(find.byTooltip(ngL.ng_retry), findsNothing);
    expect(
      fixture.gateway.calls.where((c) => c.$1 == 'prompt.submit'),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'completed reply offers copy, inline selection, read and regenerate',
    (tester) async {
      final fixture = RenderChat(history: _history);
      await fixture.pump(tester);
      expect(find.byTooltip(ngL.ng_copy), findsOneWidget);
      expect(find.byTooltip(ngL.ng_read_aloud), findsOneWidget);
      expect(find.byTooltip(ngL.ng_retry), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('A finished answer'),
          matching: find.byType(SelectionArea),
        ),
        findsOneWidget,
      );
      expect(
        fixture.gateway.calls.where((c) => c.$1 == 'prompt.submit'),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'running chat withholds regenerate while keeping completed reply copy',
    (tester) async {
      final fixture = RenderChat(history: _history);
      fixture.chat.running = true;
      await fixture.pump(tester);
      expect(find.byTooltip(ngL.ng_retry), findsNothing);
      expect(find.byTooltip(ngL.ng_copy), findsOneWidget);
      expect(find.byTooltip(ngL.ng_read_aloud), findsOneWidget);
      expect(
        fixture.gateway.calls.where((c) => c.$1 == 'prompt.submit'),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('regenerate resolves the durable row and submits exactly once', (
    tester,
  ) async {
    final fixture = RenderChat(history: _history);
    await fixture.pump(tester);
    await tester.tap(find.byTooltip(ngL.ng_retry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final history = fixture.gateway.calls.where(
      (c) => c.$1 == 'session.history',
    );
    expect(history, hasLength(1));
    expect(history.single.$2['session_id'], 'render-runtime');
    final sends = fixture.gateway.calls.where((c) => c.$1 == 'prompt.submit');
    expect(sends, hasLength(1));
    expect(sends.single.$2, containsPair('session_id', 'render-runtime'));
    expect(sends.single.$2, containsPair('text', 'Explain the result'));
    expect(sends.single.$2, containsPair('confirm_truncate', true));
    expect(sends.single.$2, containsPair('truncate_before_row_id', 41));
    expect(sends.single.$2, containsPair('confirm_empty_truncate', true));
    expect(sends.single.$2['submission_id'], isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('only the latest completed reply can regenerate its own prompt', (
    tester,
  ) async {
    final fixture = RenderChat(
      history: [
        ..._history,
        {'row_id': 43, 'role': 'user', 'content': 'Explain the next result'},
        {'row_id': 44, 'role': 'assistant', 'content': 'The next answer'},
      ],
    );
    await fixture.pump(tester);
    expect(find.byTooltip(ngL.ng_copy), findsNWidgets(2));
    expect(find.byTooltip(ngL.ng_retry), findsOneWidget);
    await tester.tap(find.byTooltip(ngL.ng_retry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final sends = fixture.gateway.calls.where((c) => c.$1 == 'prompt.submit');
    expect(sends, hasLength(1));
    expect(sends.single.$2, containsPair('text', 'Explain the next result'));
    expect(sends.single.$2, containsPair('truncate_before_row_id', 43));
    expect(sends.single.$2, containsPair('session_id', 'render-runtime'));
    expect(find.text('A finished answer'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reply text is selectable directly and actions remain usable', (
    tester,
  ) async {
    final selected = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          selected.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final fixture = RenderChat(history: _history);
    await fixture.pump(tester);
    // NextGen replaces the Classic full-action sheet/Select text dialog with
    // direct SelectionArea selection and the completed reply's inline actions.
    await tester.longPress(find.text('A finished answer'));
    await tester.pumpAndSettle();
    final selection = tester.state<SelectionAreaState>(
      find.ancestor(
        of: find.text('A finished answer'),
        matching: find.byType(SelectionArea),
      ),
    );
    final copy = selection.selectableRegion.contextMenuButtonItems.singleWhere(
      (item) => item.type == ContextMenuButtonType.copy,
    );
    expect(copy.onPressed, isNotNull);
    copy.onPressed!();
    await tester.pump();
    expect(selected, hasLength(1));
    expect(selected.single, isNotEmpty);
    expect('A finished answer', contains(selected.single));
    expect(find.byTooltip(ngL.ng_copy), findsOneWidget);
    expect(find.byTooltip(ngL.ng_read_aloud), findsOneWidget);
    expect(find.byTooltip(ngL.ng_retry), findsOneWidget);
    expect(
      fixture.gateway.calls.where((c) => c.$1 == 'prompt.submit'),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('copy writes the exact reply and confirms it to the user', (
    tester,
  ) async {
    final clips = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clips.add((call.arguments as Map)['text']);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final fixture = RenderChat(history: _history);
    await fixture.pump(tester);
    await tester.tap(find.byTooltip(ngL.ng_copy));
    await tester.pump();
    expect(clips, ['A finished answer']);
    expect(find.text(ngL.ng_copied), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('read aloud dispatches this reply and Stop cancels playback', (
    tester,
  ) async {
    final fixture = RenderChat(history: _history);
    final speaker = _PlaybackSpeaker();
    final read = NgReadAloud(speaker: speaker);
    addTearDown(() async => tester.pumpWidget(const SizedBox()));
    await tester.pumpWidget(
      await fixture.app(child: fixture.view(readAloudFactory: () => read)),
    );
    await tester.pump();
    await tester.tap(find.byTooltip(ngL.ng_read_aloud));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(speaker.texts, ['A finished answer']);
    expect(
      read.readingKey,
      fixture.chat.items.whereType<NgAssistantItem>().single.key,
    );
    await tester.tap(find.byTooltip(ngL.ng_stop).first);
    await tester.pump();
    expect(speaker.playing, isFalse);
    expect(read.readingKey, isNull);
    expect(speaker.stops, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'unavailable playback reports failure without speaking or submitting',
    (tester) async {
      final fixture = RenderChat(history: _history);
      final speaker = _UnavailableSpeaker();
      final read = NgReadAloud(speaker: speaker);
      addTearDown(() async => tester.pumpWidget(const SizedBox()));
      await tester.pumpWidget(
        await fixture.app(child: fixture.view(readAloudFactory: () => read)),
      );
      await tester.pump();
      await tester.tap(find.byTooltip(ngL.ng_read_aloud));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(speaker.texts, isEmpty);
      expect(read.readingKey, isNull);
      expect(
        find.text(ngL.read_aloud_is_unavailable_on_this_device),
        findsOneWidget,
      );
      expect(
        fixture.gateway.calls.where((c) => c.$1 == 'prompt.submit'),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
