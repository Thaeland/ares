import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/core/widgets/transcript_reader.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d3_recovery_wire.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

// These are required retained-evidence controls, not a test-built inspector.
// NextGen currently has no equivalent; enabled assertions expose that gap.
const _retainedButton = Key('chat-retained-received-output');
const _retainedClose = Key('chat-retained-received-close');
const _inspector = Key('retained-recovery-inspector');
const _oldReply = 'Earlier received reply, lifecycle unconfirmed';
const _latestReply = 'Newest saved reply';

void main() {
  setUp(mockChatImageRecovery);
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    verboseModeEnabled.value = true;
  });

  for (final verbose in [true, false]) {
    testWidgets(
      'fresh saved history is latest; old unknown output stays inspectable (verbose=$verbose)',
      (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
        verboseModeEnabled.value = verbose;
        await _phone(tester);
        final f = await _RetainedFixture.seed(tester);
        final gate = f.holdNextHistory();
        await f.open(tester);
        expect(
          find.byKey(_retainedButton),
          findsNothing,
          reason: 'pending saved history cannot hide received evidence',
        );
        expect(f.chat.replies, contains(_oldReply));
        expect(f.chat.wire.historySnapshots.last.last['id'], 22);
        expect(f.chat.chat.loadingHistory, isTrue);
        gate.release();
        await f.finishOpening(tester);
        expect(f.chat.chat.loadingHistory, isFalse);
        expect(
          f.chat.replies.any((reply) => reply.endsWith(_latestReply)),
          isTrue,
        );
        expect(
          _bubble(_latestReply).hitTestable(),
          findsOneWidget,
          reason: 'Latest selects saved history, not the old received tail',
        );
        expect(
          find.descendant(
            of: find.byKey(recoveryTranscript),
            matching: _bubble(_oldReply),
          ),
          findsNothing,
          reason:
              'unconfirmed received evidence is not canonical saved history',
        );
        expect(tester.takeException(), isNull);
        final position = recoveryPosition(tester);
        final pixels = position.pixels;
        await _openInspector(tester);
        expect(
          _inside(_bubble(_oldReply)),
          verbose ? findsOneWidget : findsNothing,
        );
        _expectReadOnlyInspector();
        expect(
          f.chat.wire.prompts,
          hasLength(1),
          reason: 'inspection never resends',
        );
        await _closeInspector(tester);
        expect(recoveryPosition(tester), same(position));
        expect(position.pixels, pixels);
        expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
        expect(f.chat.chat, same(f.owner));
        expect(f.chat.chat.storedId, 'stored_retained');
      },
    );
  }

  testWidgets(
    'later live prompt, work and reply remain inline after retained recovery',
    (tester) async {
      await _phone(tester);
      final f = await _RetainedFixture.seed(tester);
      await f.open(tester);
      await f.finishOpening(tester);
      expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
      final saved = List<Map<String, dynamic>>.from(f.chat.wire.rows);
      await f.chat.send(tester, 'Current live prompt');
      expect(f.chat.wire.prompts, hasLength(2));
      expect(_bubble('Current live prompt').hitTestable(), findsOneWidget);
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
            .last
            .tools
            .single
            .running,
        isTrue,
      );
      expect(_bubble('Current live reply'), findsOneWidget);
      expect(find.byKey(_retainedButton), findsOneWidget);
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
      final before = f.chat.wire.reads;
      f.chat.wire.rows = saved;
      await _refresh(tester, f);
      expect(f.chat.wire.reads, greaterThan(before));
      expect(find.byKey(_retainedButton), findsOneWidget);
      expect(
        _bubble('Current live reply').hitTestable(),
        findsOneWidget,
        reason: 'stale saved page cannot erase newer successful receipt',
      );
      await _openInspector(tester);
      expect(_inside(_bubble(_oldReply)), findsOneWidget);
      _expectReadOnlyInspector();
      await _closeInspector(tester);
      expect(f.chat.wire.prompts.map((p) => p['text']), [
        'Older prompt',
        'Current live prompt',
      ]);
    },
  );

  testWidgets(
    'recovery inspector tool and reasoning expansion never share scroll storage',
    (tester) async {
      await _phone(tester);
      final f = await _RetainedFixture.seed(tester, withWork: true);
      await f.open(tester);
      await f.finishOpening(tester);
      final mainPosition = recoveryPosition(tester);
      final mainPixels = mainPosition.pixels;
      await _openInspector(tester);
      final inspectorList = _inside(find.byType(ListView));
      expect(inspectorList, findsOneWidget);
      final inspectorPosition = tester
          .widget<ListView>(inspectorList)
          .controller!
          .position;
      expect(inspectorPosition, isNot(same(mainPosition)));
      // Production NextGen disclosures replace Classic ExpansionTile cards.
      // Toggle using their actual visible affordances; assert content and pins,
      // never a substitute presentation widget or controller state setter.
      for (final label in ['Thought', 'Used terminal']) {
        final disclosure = _inside(find.text(label));
        await tester.scrollUntilVisible(
          disclosure,
          -100,
          scrollable: _inside(find.byType(Scrollable)).first,
          maxScrolls: 40,
        );
        await tester.tap(disclosure);
        await recoveryPump(tester);
        await tester.tap(disclosure);
        await recoveryPump(tester);
      }
      final tool = _inside(find.text('terminal'));
      await tester.scrollUntilVisible(
        tool,
        -100,
        scrollable: _inside(find.byType(Scrollable)).first,
        maxScrolls: 40,
      );
      await tester.tap(tool);
      await recoveryPump(tester);
      expect(_inside(find.text('Earlier reasoning')), findsOneWidget);
      expect(_inside(find.text('Earlier result')), findsOneWidget);
      for (var i = 0; i < 5; i++) {
        await tester.drag(inspectorList, const Offset(0, -650));
        await recoveryPump(tester, advance: const Duration(milliseconds: 300));
      }
      tester.widget<ListView>(inspectorList).controller!.jumpTo(0);
      await recoveryPump(tester);
      // Revisit after lazy eviction. Expansion belongs to the inspector visit,
      // not the main transcript's page storage or a recycled row index.
      await tester.scrollUntilVisible(
        _inside(find.text('Thought')),
        -100,
        scrollable: _inside(find.byType(Scrollable)).first,
        maxScrolls: 40,
      );
      expect(_inside(find.text('Earlier reasoning')), findsOneWidget);
      expect(_inside(find.text('Earlier result')), findsOneWidget);
      expect(tester.takeException(), isNull);
      _expectReadOnlyInspector();
      await _closeInspector(tester);
      expect(recoveryPosition(tester), same(mainPosition));
      expect(mainPosition.pixels, mainPixels);
      expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
      expect(f.chat.wire.prompts, hasLength(1));
    },
  );

  for (final failed in [true, false]) {
    testWidgets(
      '${failed ? 'failed' : 'empty'} initial latest read cannot hide received recovery',
      (tester) async {
        final f = await _RetainedFixture.seed(tester);
        f.chat.wire.historyStatus = failed ? 503 : 200;
        if (!failed) f.chat.wire.rows = [];
        await f.open(tester);
        await f.finishOpening(tester);
        expect(find.byKey(_retainedButton), findsNothing);
        expect(_bubble(_oldReply), findsOneWidget);
        expect(
          f.chat.replies,
          contains(_oldReply),
          reason: 'no saved evidence is not permission to erase a receipt',
        );
        final before = f.chat.wire.reads;
        f.chat.wire.historyStatus = 200;
        f.chat.wire.rows = _savedRows();
        await _refresh(tester, f);
        expect(f.chat.wire.reads, greaterThan(before));
        expect(find.byKey(_retainedButton), findsOneWidget);
        expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
        await _openInspector(tester);
        expect(_inside(_bubble(_oldReply)), findsOneWidget);
        _expectReadOnlyInspector();
        await _closeInspector(tester);
        expect(f.chat.wire.prompts, hasLength(1));
      },
    );
  }

  testWidgets(
    'held opening read preserves a reader gesture; Latest explicitly selects saved history',
    (tester) async {
      await _phone(tester);
      final f = await _RetainedFixture.seed(tester, longRecovery: true);
      final gate = f.holdNextHistory();
      await f.open(tester);
      final position = recoveryPosition(tester);
      await tester.drag(find.byKey(recoveryTranscript), const Offset(0, 250));
      await recoveryPump(tester, advance: const Duration(milliseconds: 300));
      expect(
        position.pixels,
        greaterThan(0),
        reason: 'reader actually left Latest',
      );
      final readerPixels = position.pixels;
      gate.release();
      await f.finishOpening(tester);
      expect(f.chat.wire.historySnapshots.last.last['id'], 22);
      expect(
        find.byKey(_retainedButton),
        findsNothing,
        reason:
            'late saved history cannot override the newer received-source gesture',
      );
      expect(recoveryPosition(tester), same(position));
      expect(position.pixels, readerPixels);
      // NextGen's public reader timeline supplies the actual Latest action.
      await _latest(tester);
      expect(find.byKey(_retainedButton), findsOneWidget);
      expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
      await _openInspector(tester);
      expect(_inside(_bubble(_oldReply)), findsOneWidget);
      await _closeInspector(tester);
      expect(f.chat.wire.prompts, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'actual Navigator pop and reopen keep latest saved and retained unknown output',
    (tester) async {
      final f = await _RetainedFixture.seed(tester);
      await tester.pumpWidget(
        f.chat.app(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const Key('open-fixture'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => f.chat.view()),
                  ),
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
        // Shell's actual owner operation, independent of route presentation.
        await tester.runAsync(
          () => f.chat.chat.open().timeout(const Duration(seconds: 3)),
        );
        await tester.tap(find.byKey(const Key('open-fixture')));
        await recoveryPump(tester, advance: const Duration(milliseconds: 300));
        expect(f.chat.chat, same(f.owner));
        expect(f.chat.wire.reads, greaterThan(before));
        expect(_bubble(_latestReply).hitTestable(), findsOneWidget);
        await _openInspector(tester);
        expect(_inside(_bubble(_oldReply)), findsOneWidget);
        _expectReadOnlyInspector();
        await _closeInspector(tester);
        await tester.pageBack();
        await recoveryPump(tester, advance: const Duration(milliseconds: 300));
        expect(find.byType(NgChatView), findsNothing);
        expect(
          find.byKey(const Key('open-fixture')).hitTestable(),
          findsOneWidget,
        );
        expect(
          f.chat.gateway.isDisposed,
          isFalse,
          reason: 'route pop does not dispose the recovery owner',
        );
      }
      expect(f.chat.wire.prompts, hasLength(1));
      expect(f.chat.chat.storedId, 'stored_retained');
    },
  );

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
      expect(
        atWire,
        isNotNull,
        reason:
            'write-ahead receipt must exist before the actual socket accepts prompt.submit',
      );
      final marker = (jsonDecode(atWire!) as List).single as Map;
      expect(marker['stored_id'], 'stored_owner');
      expect(marker['row_floor'], 2);
      expect(marker['local_turn_id'], isNotEmpty);
      expect(marker['scope'], isNotEmpty);
      expect(marker['phase'], anyOf('write_ahead', 'emitted'));
      expect(atWire, isNot(contains('Private recovery prompt')));
      expect(
        atWire,
        isNot(contains(f.chat.runtimeId!)),
        reason:
            'durable receipt names the stored owner, never a socket runtime',
      );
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
      expect(
        after['phase'],
        isNot('settled'),
        reason: 'socket close is not terminal evidence',
      );
    },
  );

  // The missing inspector must not mask the controller's independent no-loss
  // contract. This extra probe reaches the actual REST replacement boundary.
  testWidgets(
    'retained recovery: stale REST refresh preserves a newer successful receipt',
    (tester) async {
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
      });
      await recoveryPump(tester);
      expect(f.chat.replies, contains('Current live reply'));
      final before = f.chat.wire.reads;
      await tester.runAsync(
        () =>
            f.chat.chat.reloadTranscript().timeout(const Duration(seconds: 3)),
      );
      await recoveryPump(tester);
      expect(f.chat.wire.reads, before + 1);
      expect(
        f.chat.replies,
        contains('Current live reply'),
        reason:
            'a stale saved page is not authority to erase received evidence',
      );
      expect(_bubble('Current live reply').hitTestable(), findsOneWidget);
      expect(f.chat.wire.prompts, hasLength(2));
    },
  );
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
      // Receipt completeness is not terminal lifecycle evidence.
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
    expect(
      chat.replies.any((r) => r.startsWith(_oldReply)),
      isTrue,
      reason:
          'fixture must seed a real received reply through a failed reconciliation',
    );
    expect(
      chat.wire.prompts,
      hasLength(1),
      reason: 'unknown outcome must never autoreplay',
    );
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
    // Start IO in the root zone without waiting for a deliberately held page.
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

Future<void> _phone(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(360, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Finder _bubble(String text) => find.text(text, findRichText: true);
Finder _inside(Finder finder) =>
    find.descendant(of: find.byKey(_inspector), matching: finder);

Future<void> _openInspector(WidgetTester tester) async {
  expect(
    find.byKey(_retainedButton),
    findsOneWidget,
    reason: 'saved history must leave unknown received evidence inspectable',
  );
  await tester.tap(find.byKey(_retainedButton));
  await recoveryPump(tester, advance: const Duration(milliseconds: 300));
  expect(find.byKey(_inspector), findsOneWidget);
}

void _expectReadOnlyInspector() {
  for (final key in [const Key('ng-user-edit'), const Key('ng-user-restore')]) {
    expect(
      _inside(find.byKey(key)),
      findsNothing,
      reason: 'retained evidence cannot edit/truncate canonical history',
    );
  }
  expect(
    _inside(find.byTooltip('Retry')),
    findsNothing,
    reason: 'inspection is not replay authority',
  );
}

Future<void> _closeInspector(WidgetTester tester) async {
  expect(find.byKey(_retainedClose), findsOneWidget);
  await tester.tap(find.byKey(_retainedClose));
  await recoveryPump(tester, advance: const Duration(milliseconds: 300));
  expect(find.byKey(_inspector), findsNothing);
}

Future<void> _refresh(WidgetTester tester, _RetainedFixture fixture) async {
  final full = find.byKey(const ValueKey('ng-chat-actions-menu'));
  await tester.tap(
    full.evaluate().isNotEmpty
        ? full
        : find.byKey(const ValueKey('chat-tools-menu')),
  );
  await recoveryPump(tester, advance: const Duration(milliseconds: 300));
  final item = find.byWidgetPredicate(
    (w) => w is PopupMenuItem<String> && w.value == 'refresh',
  );
  expect(
    item.hitTestable(),
    findsOneWidget,
    reason: 'history recovery needs a reachable owner-bound refresh action',
  );
  expect(tester.widget<PopupMenuItem<String>>(item).enabled, isTrue);
  await tester.tap(item);
  await recoveryPump(tester, advance: const Duration(milliseconds: 300));
  expect(fixture.chat.chat, same(fixture.owner));
}

Future<void> _latest(WidgetTester tester) async {
  expect(find.byType(TranscriptReader), findsOneWidget);
  await tester.tap(find.byTooltip('Find in transcript'));
  await recoveryPump(tester);
  await tester.tap(find.byTooltip('Prompt timeline'));
  await recoveryPump(tester, advance: const Duration(milliseconds: 300));
  await tester.tap(find.text('Jump to latest'));
  await recoveryPump(tester, advance: const Duration(milliseconds: 300));
}
