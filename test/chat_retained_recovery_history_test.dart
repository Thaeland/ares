import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d3_recovery_wire.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

const _retainedButton = Key('chat-retained-received-output');
const _retainedClose = Key('chat-retained-received-close');
const _inspector = Key('retained-recovery-inspector');
const _oldReply = 'Earlier received reply, lifecycle unconfirmed';
const _latestReply = 'Newest saved reply';

void main() {
  setUp(mockChatImageRecovery);
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    verboseModeEnabled.value = false;
  });

  for (final verbose in [true, false]) {
    testWidgets(
      'saved and received prose stay inline in receipt order (verbose=$verbose)',
      (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
        verboseModeEnabled.value = verbose;
        await _largeSurface(tester);
        final f = await _RetainedFixture.seed(tester);
        final gate = f.holdNextHistory();
        await f.open(tester);
        expect(f.chat.replies, contains(_oldReply));
        expect(f.chat.wire.historySnapshots.last.last['id'], 22);
        expect(f.chat.chat.loadingHistory, isTrue);
        expect(_bubble(_oldReply), findsOneWidget);
        _expectNoClassicArtifacts();

        gate.release();
        await f.finishOpening(tester);
        expect(f.chat.chat.loadingHistory, isFalse);
        expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
        expect(_bubble(_oldReply).hitTestable(), findsOneWidget);
        expect(
          _proseIndex(f.chat.chat, _oldReply),
          lessThan(_proseIndex(f.chat.chat, _latestReply)),
        );
        expect(f.chat.chat, same(f.owner));
        expect(f.chat.chat.storedId, 'stored_retained');
        expect(f.chat.wire.prompts, hasLength(1));
        _expectNoClassicArtifacts();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'later live prompt, work and reply retain their inline order after a stale refresh',
    (tester) async {
      await _largeSurface(tester);
      final f = await _RetainedFixture.seed(tester);
      await f.open(tester);
      await f.finishOpening(tester);
      final saved = List<Map<String, dynamic>>.from(f.chat.wire.rows);

      await f.chat.send(tester, 'Current live prompt');
      await tester.runAsync(() async {
        f.chat.wire.event('message.start', {}, turnId: 'wire-2');
        f.chat.wire.event('message.delta', {
          'text': 'Current live reply',
        }, turnId: 'wire-2');
        f.chat.wire.event('tool.start', {
          'tool_id': 'new-tool',
          'name': 'terminal',
        }, turnId: 'wire-2');
      });
      await recoveryPump(tester);
      expect(f.chat.chat.running, isTrue);
      expect(
        f.chat.chat.items
            .whereType<NgAssistantItem>()
            .expand((item) => item.tools)
            .singleWhere((tool) => tool.id == 'new-tool')
            .running,
        isTrue,
      );
      expect(_bubble('Current live prompt').hitTestable(), findsOneWidget);
      expect(_bubble('Current live reply'), findsOneWidget);
      expect(find.text('Current result'), findsNothing);

      await tester.runAsync(() async {
        f.chat.wire.event('tool.complete', {
          'tool_id': 'new-tool',
          'name': 'terminal',
          'result': 'Current result',
        }, turnId: 'wire-2');
        f.chat.wire.event('message.complete', {
          'text': 'Current live reply',
          'status': 'completed',
        }, turnId: 'wire-2');
        f.chat.wire.event('turn.end', {
          'status': 'completed',
        }, turnId: 'wire-2');
      });
      await recoveryPump(tester);
      expect(f.chat.chat.running, isFalse);
      expect(_bubble('Current live reply').hitTestable(), findsOneWidget);

      f.chat.wire.rows = saved;
      await _refresh(tester, f);
      expect(_bubble('Current live reply').hitTestable(), findsOneWidget);
      expect(_bubble(_oldReply).hitTestable(), findsOneWidget);
      final ordered = [
        _proseIndex(f.chat.chat, 'Older prompt'),
        _proseIndex(f.chat.chat, _oldReply),
        _proseIndex(f.chat.chat, _latestReply),
        _proseIndex(f.chat.chat, 'Current live prompt'),
        _proseIndex(f.chat.chat, 'Current live reply'),
      ];
      expect(ordered, orderedEquals([...ordered]..sort()));
      expect(f.chat.wire.prompts.map((p) => p['text']), [
        AndroidPromptContext.forModel('Older prompt'),
        AndroidPromptContext.forModel('Current live prompt'),
      ]);
      _expectNoClassicArtifacts();
    },
  );

  testWidgets('retained reasoning and tools use inline collapsed disclosures', (
    tester,
  ) async {
    await _largeSurface(tester);
    final f = await _RetainedFixture.seed(tester, withWork: true);
    await f.open(tester);
    await f.finishOpening(tester);
    final position = recoveryPosition(tester);
    final reasoning = f.chat.chat.items
        .whereType<NgAssistantItem>()
        .singleWhere((item) => item.reasoning == 'Earlier reasoning');
    final toolOwner = f.chat.chat.items
        .whereType<NgAssistantItem>()
        .singleWhere(
          (item) => item.tools.any((tool) => tool.id == 'earlier-tool'),
        );
    expect(find.text('Earlier reasoning'), findsNothing);
    expect(find.text('Earlier result'), findsNothing);

    await _tapItemDisclosure(tester, reasoning, Icons.psychology_outlined);
    expect(find.text('Earlier reasoning'), findsOneWidget);
    await _tapItemDisclosure(tester, toolOwner, Icons.build_outlined);
    final tool = find.ancestor(
      of: find.text('terminal').last,
      matching: find.byType(InkWell),
    );
    await tester.tap(tool.first);
    await recoveryPump(tester);
    expect(find.text('Earlier result'), findsOneWidget);
    expect(recoveryPosition(tester), same(position));
    expect(f.chat.wire.prompts, hasLength(1));
    _expectNoClassicArtifacts();

    await tester.pumpWidget(const SizedBox.shrink());
    await f.chat.mount(tester);
    recoveryPosition(tester).jumpTo(0);
    await recoveryPump(tester);
    expect(find.text('Earlier reasoning'), findsNothing);
    expect(find.text('Earlier result'), findsNothing);
    expect(_bubble(_latestReply), findsOneWidget);
  });

  for (final failed in [true, false]) {
    testWidgets(
      '${failed ? 'failed' : 'empty'} initial read retains received prose until refresh',
      (tester) async {
        await _largeSurface(tester);
        final f = await _RetainedFixture.seed(tester);
        f.chat.wire.historyStatus = failed ? 503 : 200;
        if (!failed) f.chat.wire.rows = [];
        await f.open(tester);
        await f.finishOpening(tester);
        expect(_bubble(_oldReply), findsOneWidget);
        expect(f.chat.replies, contains(_oldReply));
        _expectNoClassicArtifacts();

        f.chat.wire.historyStatus = 200;
        f.chat.wire.rows = _savedRows();
        await _refresh(tester, f);
        expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
        expect(_bubble(_oldReply).hitTestable(), findsOneWidget);
        expect(f.chat.wire.prompts, hasLength(1));
        _expectNoClassicArtifacts();
      },
    );
  }

  testWidgets('Navigator pop and reopen preserve the same inline timeline', (
    tester,
  ) async {
    await _largeSurface(tester);
    final f = await _RetainedFixture.seed(tester);
    await tester.pumpWidget(
      f.chat.app(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('open-fixture'),
                onPressed: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute<void>(builder: (_) => f.chat.view())),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await recoveryPump(tester);
    for (var visit = 0; visit < 2; visit++) {
      final before = f.chat.wire.reads;
      await tester.runAsync(
        () => f.chat.chat.open().timeout(const Duration(seconds: 3)),
      );
      await tester.tap(find.byKey(const Key('open-fixture')));
      await recoveryPump(tester, advance: const Duration(milliseconds: 300));
      expect(f.chat.chat, same(f.owner));
      expect(f.chat.wire.reads, greaterThan(before));
      expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
      expect(_bubble(_oldReply).hitTestable(), findsOneWidget);
      _expectNoClassicArtifacts();
      Navigator.of(tester.element(find.byType(NgChatView))).pop();
      await recoveryPump(tester, advance: const Duration(milliseconds: 300));
      expect(find.byType(NgChatView), findsNothing);
      expect(
        find.byKey(const Key('open-fixture')).hitTestable(),
        findsOneWidget,
      );
      expect(f.chat.gateway.isDisposed, isFalse);
    }
    expect(f.chat.wire.prompts, hasLength(1));
    expect(f.chat.chat.storedId, 'stored_retained');
  });

  testWidgets(
    'retained recovery: durable receipt precedes wire and survives same-owner remount without replay',
    (tester) async {
      final f = await RecoveryChat.create(tester, storedId: 'stored_owner');
      String? atWire;
      f.wire.onPrompt = (_) {
        atWire = f.preferences.getString(
          NormalGatewayPendingStore.preferenceKey,
        );
      };
      await f.send(tester, 'Private recovery prompt');
      expect(atWire, isNotNull);
      final marker = (jsonDecode(atWire!) as List).single as Map;
      expect(marker['stored_id'], 'stored_owner');
      expect(marker['row_floor'], 2);
      expect(marker['local_turn_id'], isNotEmpty);
      expect(marker['scope'], isNotEmpty);
      expect(marker['phase'], anyOf('write_ahead', 'emitted'));
      expect(atWire, isNot(contains('Private recovery prompt')));
      expect(atWire, isNot(contains(f.chat.runtimeId!)));

      await f.drop(tester);
      final owner = f.chat;
      await tester.pumpWidget(const SizedBox.shrink());
      await f.mount(tester);
      expect(f.chat, same(owner));
      expect(f.users, contains('Private recovery prompt'));
      expect(f.wire.prompts, hasLength(1));
      final retained = f.preferences.getString(
        NormalGatewayPendingStore.preferenceKey,
      );
      expect(retained, isNotNull);
      final after = (jsonDecode(retained!) as List).single as Map;
      expect(after['stored_id'], marker['stored_id']);
      expect(after['local_turn_id'], marker['local_turn_id']);
      expect(after['phase'], isNot('settled'));
      await f.close(tester);
      await recoveryPump(tester, advance: const Duration(seconds: 21));
    },
  );

  testWidgets('stale refresh preserves a newer successful receipt', (
    tester,
  ) async {
    await _largeSurface(tester);
    final f = await _RetainedFixture.seed(tester);
    await f.open(tester);
    await f.finishOpening(tester);
    await f.chat.send(tester, 'Current live prompt');
    await tester.runAsync(() async {
      f.chat.wire.event('message.start', {}, turnId: 'wire-2');
      f.chat.wire.event('message.complete', {
        'text': 'Current live reply',
        'status': 'completed',
      }, turnId: 'wire-2');
      f.chat.wire.event('turn.end', {'status': 'completed'}, turnId: 'wire-2');
    });
    await recoveryPump(tester);
    expect(f.chat.replies, contains('Current live reply'));

    final before = f.chat.wire.reads;
    await tester.runAsync(
      () => f.chat.chat.reloadTranscript().timeout(const Duration(seconds: 3)),
    );
    await recoveryPump(tester);
    expect(f.chat.wire.reads, before + 1);
    expect(f.chat.replies, contains('Current live reply'));
    expect(_bubble('Current live reply').hitTestable(), findsOneWidget);
    expect(f.chat.wire.prompts, hasLength(2));
    _expectNoClassicArtifacts();
    await recoveryPump(tester, advance: const Duration(seconds: 5));
  });
}

class _RetainedFixture {
  _RetainedFixture(this.chat) : owner = chat.chat;
  final RecoveryChat chat;
  final NgChatController owner;
  Future<void>? opening;

  static Future<_RetainedFixture> seed(
    WidgetTester tester, {
    bool longRecovery = false,
    bool withWork = false,
  }) async {
    final chat = await RecoveryChat.create(
      tester,
      storedId: 'stored_retained',
      configure: (wire) {
        wire.rows = [];
        wire.acknowledgePrompts = true;
      },
    );
    final fixture = _RetainedFixture(chat);
    await chat.send(
      tester,
      longRecovery
          ? List.filled(30, 'Older prompt\n\n').join().trim()
          : 'Older prompt',
    );
    await tester.runAsync(() async {
      chat.wire.event('message.start', {}, turnId: 'wire-1');
      chat.wire.event('message.delta', {'text': _oldReply}, turnId: 'wire-1');
      if (withWork) {
        chat.wire.event('reasoning.delta', {
          'text': 'Earlier reasoning',
        }, turnId: 'wire-1');
        chat.wire.event('tool.start', {
          'tool_id': 'earlier-tool',
          'name': 'terminal',
        }, turnId: 'wire-1');
        chat.wire.event('tool.complete', {
          'tool_id': 'earlier-tool',
          'name': 'terminal',
          'result': 'Earlier result',
        }, turnId: 'wire-1');
        chat.wire.event('message.delta', {
          'text': List.filled(
            50,
            '\n\nEarlier trailing context after work.',
          ).join(),
        }, turnId: 'wire-1');
      }
      // Completeness is not terminal lifecycle evidence.
      chat.wire.event('message.complete', {
        'status': 'unknown',
      }, turnId: 'wire-1');
    });
    await recoveryPump(tester);
    expect(chat.replies.any((r) => r.startsWith(_oldReply)), isTrue);
    await chat.drop(tester);
    chat.wire.running = false;
    chat.wire.status = 'idle';
    chat.wire.historyStatus = 503;
    await chat.reconnect(tester);
    expect(chat.replies.any((r) => r.startsWith(_oldReply)), isTrue);
    expect(chat.wire.prompts, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await recoveryPump(tester);
    chat.wire.historyStatus = 200;
    chat.wire.rows = _savedRows();
    return fixture;
  }

  RecoveryGate holdNextHistory() {
    final gate = chat.wire.gate();
    chat.wire.historyGates[chat.wire.historyUris.length + 1] = gate;
    return gate;
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      opening = chat.chat.open();
    });
    await chat.mount(tester);
  }

  Future<void> finishOpening(WidgetTester tester) async {
    await tester.runAsync(() => opening!.timeout(const Duration(seconds: 3)));
    await recoveryPump(tester);
    expect(chat.chat, same(owner));
    expect(chat.wire.prompts, hasLength(1));
  }
}

List<Map<String, dynamic>> _savedRows() => [
  {'id': 20, 'role': 'user', 'content': 'Newer saved question'},
  {
    'id': 21,
    'role': 'assistant',
    'content': List.filled(30, 'Saved context.\n\n').join(),
    'finish_reason': 'stop',
  },
  {
    'id': 22,
    'role': 'assistant',
    'content': _latestReply,
    'finish_reason': 'stop',
  },
];

Future<void> _largeSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1000, 2000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Finder _bubble(String text) => find.text(text, findRichText: true);

int _proseIndex(NgChatController chat, String text) {
  final index = chat.items.indexWhere(
    (item) => switch (item) {
      NgUserItem() => item.text.contains(text),
      NgAssistantItem() => item.text.contains(text),
      _ => false,
    },
  );
  expect(index, greaterThanOrEqualTo(0), reason: 'missing prose: $text');
  return index;
}

void _expectNoClassicArtifacts() {
  for (final key in [_retainedButton, _retainedClose, _inspector]) {
    expect(find.byKey(key), findsNothing);
  }
  expect(find.textContaining('Received ·'), findsNothing);
  expect(find.textContaining('could not be confirmed'), findsNothing);
}

Future<void> _tapItemDisclosure(
  WidgetTester tester,
  NgAssistantItem item,
  IconData icon,
) async {
  final disclosure = find.descendant(
    of: find.byKey(ValueKey(item.key)),
    matching: find.byIcon(icon),
  );
  if (disclosure.evaluate().isEmpty) {
    final position = recoveryPosition(tester);
    position.jumpTo(position.maxScrollExtent);
    await recoveryPump(tester);
  }
  for (
    var attempt = 0;
    attempt < 16 && disclosure.evaluate().isEmpty;
    attempt++
  ) {
    final position = recoveryPosition(tester);
    final extent = position.maxScrollExtent;
    position.jumpTo(extent * (15 - attempt) / 16);
    await recoveryPump(tester);
  }
  await tester.ensureVisible(disclosure);
  await tester.tap(disclosure);
  await recoveryPump(tester);
}

Future<void> _refresh(WidgetTester tester, _RetainedFixture fixture) async {
  final before = fixture.chat.wire.reads;
  await tester.runAsync(
    () => fixture.chat.chat.reloadTranscript().timeout(
      const Duration(seconds: 3),
    ),
  );
  await recoveryPump(tester);
  expect(fixture.chat.chat, same(fixture.owner));
  expect(fixture.chat.wire.reads, greaterThan(before));
}
