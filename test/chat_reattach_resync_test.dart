// Original case IDs retained. Every close is a physical WS close: production
// WsClient rejects pending prompt.submit before NextGenGateway reconnects.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d3_recovery_wire.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

void main() {
  setUp(mockChatImageRecovery);
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    verboseModeEnabled.value = true;
  });

  testWidgets(
    'production close ordering: submit fails at close, reconnect resyncs '
    'by stored session id and lands the detached reply',
    (tester) async {
      final f = await RecoveryChat.create(tester, storedId: 'stored_sess_9f3a');
      final originalOwner = f.chat;
      final originalRuntime = f.chat.runtimeId;
      final initialEnsures = f.wire.resumes;
      expect(f.wire.reads, 1);
      await f.send(tester, 'Long running task');
      expect(f.chat.items.whereType<NgUserItem>().last.pending, isTrue);
      await f.drop(tester);
      // The promise has rejected at close, with NO reconnect/history yet.
      expect(f.wire.reads, 1);
      expect(
        f.composer(tester),
        isEmpty,
        reason: 'wire acceptance must not restore a duplicate prompt',
      );
      expect(f.users, contains('Long running task'));
      expect(
        tester.widget<TextField>(find.byKey(recoveryComposer)).enabled,
        isNot(false),
      );
      await tester.enterText(
        find.byKey(recoveryComposer),
        'Draft during reconnect',
      );
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Send',
              ),
            )
            .onPressed,
        isNull,
        reason: 'uncertain accepted prompt must fence a second admission',
      );
      f.wire.completeHistory();
      f.wire.running = false;
      f.wire.status = 'completed';
      await f.reconnect(tester);
      expect(f.chat, same(originalOwner));
      expect(f.chat.runtimeId, isNot(originalRuntime));
      expect(f.wire.resumes, greaterThan(initialEnsures));
      expect(f.wire.reads, 2);
      expect(
        f.wire.historyUris.every(
          (u) => u.path.contains('/stored_sess_9f3a/messages'),
        ),
        isTrue,
      );
      expect(f.replies, contains(recoveryAnswer));
      expect(find.text(recoveryAnswer), findsOneWidget);
      expect(f.composer(tester), 'Draft during reconnect');
      await _settled(tester, f);
      expect(f.wire.prompts, hasLength(1));
    },
  );

  testWidgets('reattach history recovery does not wait for Project metadata', (
    tester,
  ) async {
    final f = await RecoveryChat.create(
      tester,
      storedId: 'stored_sess_latency',
    );
    await f.send(tester, 'Recover before metadata');
    await f.drop(tester);
    f.wire.completeHistory(prompt: 'Recover before metadata');
    f.wire.running = false;
    final historyGate = f.wire.gate();
    f.wire.historyGates[2] = historyGate;
    final metadataGate = f.wire.gate();
    f.wire.metadataGate = metadataGate;
    await f.reconnect(tester);
    final projects = f.gateway.projects(f.preferences);
    // Same owner/socket, actual projects.list request; no fake metadata loader.
    late Future<void> metadata;
    await tester.runAsync(() async {
      metadata = projects.load();
    });
    await recoveryUntil(
      tester,
      () => f.wire.calls('projects.list').isNotEmpty,
      'Project request entered',
    );
    historyGate.release();
    await recoveryPump(tester);
    expect(metadataGate.released, isFalse);
    expect(f.replies, contains(recoveryAnswer));
    expect(find.text(recoveryAnswer), findsOneWidget);
    expect(f.wire.reads, 2);
    metadataGate.release();
    await tester.runAsync(() => metadata.timeout(const Duration(seconds: 3)));
    await recoveryPump(tester);
    expect(
      projects.repository.current.projects.single.name,
      'Metadata arrived later',
    );
    expect(
      find.text('Metadata arrived later'),
      findsOneWidget,
      reason:
          'late metadata still updates the actual chat project presentation',
    );
    expect(f.wire.prompts, hasLength(1));
  });

  testWidgets(
    'resync retries while the detached turn settles and never clears the '
    'transcript on 404',
    (tester) async {
      final f = await RecoveryChat.create(
        tester,
        storedId: 'stored_sess_retry',
      );
      await f.send(tester, 'Slow settling turn');
      await f.drop(tester);
      f.wire.historyStatus = 404;
      await f.reconnect(tester);
      expect(f.wire.reads, 2);
      expect(
        f.replies,
        contains('Earlier answer'),
        reason: '404 is not an empty transcript',
      );
      expect(f.users, contains('Slow settling turn'));
      expect(f.composer(tester), isEmpty);
      f.wire.historyStatus = 200;
      f.wire.completeHistory(prompt: 'Slow settling turn');
      f.wire.running = false;
      await recoveryPump(tester, advance: const Duration(seconds: 1));
      await recoveryPump(tester, advance: const Duration(seconds: 2));
      expect(
        f.wire.reads,
        greaterThan(2),
        reason:
            'recovery must retry an unreadable stored row without user action',
      );
      expect(f.replies, contains(recoveryAnswer));
      expect(find.text(recoveryAnswer), findsOneWidget);
      expect(f.wire.prompts, hasLength(1));
      await _settled(tester, f);
    },
  );

  testWidgets(
    'duplicate connected callbacks stay single-flight and disconnect pauses '
    'the pending retry',
    (tester) async {
      final f = await RecoveryChat.create(
        tester,
        storedId: 'stored_sess_connection',
        duplicateReconnects: true,
      );
      await f.send(tester, 'Long running task');
      await f.drop(tester);
      f.wire.rows.add({
        'id': 3,
        'role': 'user',
        'content': 'Long running task',
      });
      f.wire.running = false; // Idle is NOT terminal completion evidence.
      await f.reconnect(tester);
      // The fixture delivers each real reconnected transport notification
      // twice; both subscribers run the actual controller recovery method.
      await recoveryPump(tester);
      expect(f.wire.reads, 2);
      await f.drop(tester);
      await recoveryPump(tester, advance: const Duration(minutes: 1));
      expect(f.wire.reads, 2, reason: 'offline retry must stay paused');
      f.wire.completeHistory();
      f.wire.status = 'completed';
      await f.reconnect(tester);
      await recoveryPump(tester);
      expect(
        f.wire.reads,
        3,
        reason: 'one immediate recovery read, no duplicate fan-out',
      );
      expect(f.replies, contains(recoveryAnswer));
      expect(find.text(recoveryAnswer), findsOneWidget);
      expect(f.wire.prompts, hasLength(1));
    },
  );

  testWidgets(
    'resync survives the old 27.5s deadline, pauses in background, and '
    'resumes immediately for the terminal assistant row',
    (tester) async {
      final f = await RecoveryChat.create(
        tester,
        storedId: 'stored_sess_longturn',
      );
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      await f.send(tester, 'Long running task');
      await f.drop(tester);
      f.wire.rows.add({
        'id': 3,
        'role': 'user',
        'content': 'Long running task',
      });
      f.wire.running = false;
      await f.reconnect(tester);
      expect(f.wire.reads, 2);
      for (final delay in [500, 1000, 2000, 4000, 8000]) {
        await recoveryPump(tester, advance: Duration(milliseconds: delay));
      }
      expect(
        f.wire.reads,
        7,
        reason:
            'bounded exponential retries must outlive the old attempt budget',
      );
      expect(f.replies, isNot(contains(recoveryAnswer)));
      await recoveryPump(tester, advance: const Duration(seconds: 12));
      expect(
        f.wire.reads,
        7,
        reason: 'next backoff is 16 seconds, not a tight polling loop',
      );
      await f.drop(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      f.wire.completeHistory();
      await recoveryPump(tester, advance: const Duration(minutes: 1));
      expect(f.wire.reads, 7);
      final ensures = f.wire.resumes;
      f.wire.ticketGate?.release();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // No manual resync/retry here: resume must restart recovery itself.
      await recoveryPump(tester);
      expect(f.wire.resumes, greaterThan(ensures));
      expect(f.wire.reads, 8, reason: 'foreground resumes immediately');
      expect(find.text(recoveryAnswer), findsOneWidget);
      await _settled(tester, f);
      expect(f.wire.prompts, hasLength(1));
    },
  );

  testWidgets(
    'durable row IDs detect completion when the capped 500-row window '
    'rolls over without growing',
    (tester) async {
      final f = await RecoveryChat.create(
        tester,
        storedId: 'stored_sess_capped',
        configure: (wire) {
          wire.rows = List.generate(500, (index) {
            final id = index + 1;
            return {
              'id': id,
              'role': id.isEven ? 'assistant' : 'user',
              'content': 'History row $id',
            };
          });
        },
      );
      // NextGen pages 60 rows. Load the same original 500-row baseline through
      // its public pager, so a 500-row reattach cannot rely on count growth.
      for (var page = 0; page < 9 && f.chat.hasOlder; page++) {
        await tester.runAsync(
          () => f.chat.loadOlder().timeout(const Duration(seconds: 3)),
        );
      }
      expect(f.chat.items, hasLength(500));
      final initialReads = f.wire.reads;
      await f.send(tester, 'Long running task');
      await f.drop(tester);
      f.wire.rows = [
        ...f.wire.rows.skip(1),
        {'id': 501, 'role': 'user', 'content': 'Long running task'},
      ];
      f.wire.running = false;
      await f.reconnect(tester);
      expect(f.wire.reads, initialReads + 1);
      expect(f.replies, isNot(contains(recoveryAnswer)));
      f.wire.rows = [
        ...f.wire.rows.skip(1),
        {'id': 502, 'role': 'assistant', 'content': recoveryAnswer},
      ];
      expect(f.wire.rows, hasLength(500));
      await recoveryPump(tester, advance: const Duration(milliseconds: 500));
      expect(f.wire.reads, initialReads + 2);
      expect(f.replies, contains(recoveryAnswer));
      expect(find.text(recoveryAnswer), findsOneWidget);
      await _settled(tester, f);
      expect(f.wire.prompts, hasLength(1));
    },
  );

  testWidgets('watermark accepts an agent-role reply as terminal (not just '
      'assistant-role)', (tester) async {
    final f = await RecoveryChat.create(
      tester,
      storedId: 'stored_sess_agentrole',
    );
    await f.send(tester, 'Long running task');
    await f.drop(tester);
    f.wire.rows.add({'id': 3, 'role': 'user', 'content': 'Long running task'});
    f.wire.running = false;
    await f.reconnect(tester);
    f.wire.completeHistory(role: 'agent');
    await recoveryPump(tester, advance: const Duration(milliseconds: 500));
    await recoveryPump(tester, advance: const Duration(seconds: 4));
    expect(
      f.replies,
      contains(recoveryAnswer),
      reason: 'agent row must normalize into an actual assistant item',
    );
    expect(find.text(recoveryAnswer), findsOneWidget);
    expect(f.wire.reads, inInclusiveRange(3, 5));
    await _settled(tester, f);
    expect(f.wire.prompts, hasLength(1));
  });

  testWidgets('watermark rejects a tool-call intermediate reply; resync keeps '
      'waiting for the final row', (tester) async {
    final f = await RecoveryChat.create(
      tester,
      storedId: 'stored_sess_toolcall',
    );
    await f.send(tester, 'Long running task');
    await f.drop(tester);
    f.wire.completeHistory(toolCalls: true);
    f.wire.running = false;
    await f.reconnect(tester);
    await recoveryPump(tester, advance: const Duration(milliseconds: 500));
    await recoveryPump(tester, advance: const Duration(seconds: 1));
    await recoveryPump(tester, advance: const Duration(seconds: 4));
    expect(
      f.wire.reads,
      greaterThan(3),
      reason:
          'tool calls do not prove a terminal reply even when runtime is idle',
    );
    // Same durable ID, now final: a content/status transition also counts.
    f.wire.completeHistory();
    await recoveryPump(tester, advance: const Duration(seconds: 30));
    expect(f.replies, contains(recoveryAnswer));
    expect(find.text(recoveryAnswer), findsOneWidget);
    await _settled(tester, f);
    expect(f.wire.prompts, hasLength(1));
  });

  testWidgets(
    'submit failure with no resync landed still restores the composer',
    (tester) async {
      final f = await RecoveryChat.create(
        tester,
        configure: (wire) => wire.rejectPrompts = true,
      );
      await f.send(tester, 'Plain failure');
      await recoveryPump(tester);
      expect(f.chat.running, isFalse);
      expect(
        f.composer(tester),
        'Plain failure',
        reason: 'definitive pre-admission refusal must retain editable intent',
      );
      expect(f.wire.reads, 1);
      expect(f.wire.prompts, hasLength(1));
      expect(
        f.wire.pendingPrompts,
        isEmpty,
        reason: 'server refused admission',
      );
    },
  );

  testWidgets(
    'retained terminal failure stops polling and re-enables sending',
    (tester) async {
      final f = await RecoveryChat.create(tester);
      await f.send(tester, 'Detached failure');
      await f.drop(tester);
      f.wire.rows.add({'id': 3, 'role': 'user', 'content': 'Detached failure'});
      f.wire.running = false;
      await f.reconnect(tester);
      expect(f.wire.reads, 2);
      await tester.enterText(
        find.byKey(recoveryComposer),
        'A new prompt after failure',
      );
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Send',
              ),
            )
            .onPressed,
        isNull,
        reason: 'unknown lifecycle must still fence sends',
      );
      expect(
        tester
            .widget<NgPill>(find.byKey(const ValueKey('ng-model-picker')))
            .onTap,
        isNull,
        reason: 'model mutation must not race authoritative history recovery',
      );
      await _expectRefreshDisabled(tester);
      f.wire.retainedError = 'Provider unavailable';
      await tester.runAsync(() async {
        f.wire.event('turn.error', {
          'status': 'error',
          'message': 'Provider unavailable',
        }, turnId: 'failure-turn');
      });
      await recoveryPump(tester);
      expect(f.chat.running, isFalse);
      expect(f.chat.error, contains('Provider unavailable'));
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Send',
              ),
            )
            .onPressed,
        isNotNull,
      );
      await _settled(tester, f);
      f.wire.acknowledgePrompts = true;
      await tester.tap(find.byTooltip('Send').last);
      await recoveryUntil(
        tester,
        () => f.wire.prompts.length == 2,
        'terminal failure permits a deliberate fresh send',
      );
      expect(f.wire.prompts.last['text'], 'A new prompt after failure');
    },
  );

  testWidgets(
    'a stale recovery flight hands the single-flight slot to a newer turn',
    (tester) async {
      final f = await RecoveryChat.create(tester);
      await f.send(tester, 'Generation A');
      await tester.runAsync(() async {
        f.wire.event('message.start', {}, turnId: 'generation-0');
      });
      await recoveryPump(tester);
      await f.drop(tester);
      final oldRead = f.wire.gate();
      f.wire.historyGates[2] = oldRead;
      f.wire.rows.add({'id': 3, 'role': 'user', 'content': 'Generation A'});
      f.wire.running = false;
      await f.reconnect(tester);
      expect(f.wire.reads, 2);
      await tester.runAsync(() async {
        f.wire.event('turn.error', {
          'status': 'error',
          'message': 'Generation A failed',
        }, turnId: 'generation-0');
      });
      await recoveryPump(tester);
      await f.send(tester, 'Generation B');
      expect(f.wire.prompts, hasLength(2));
      await f.drop(tester);
      f.wire.rows = [
        ...f.wire.rows,
        {'id': 4, 'role': 'user', 'content': 'Generation B'},
        {'id': 5, 'role': 'assistant', 'content': recoveryAnswer},
      ];
      f.wire.running = false;
      await f.reconnect(tester);
      oldRead.release();
      await recoveryPump(tester);
      await recoveryPump(tester, advance: const Duration(milliseconds: 500));
      expect(
        f.wire.reads,
        4,
        reason:
            'B must acquire recovery after A unwinds, including the failed-A pre-submit baseline refresh',
      );
      expect(f.users, contains('Generation B'));
      expect(
        f.replies,
        contains(recoveryAnswer),
        reason: 'held A snapshot must never overwrite B',
      );
      expect(find.text(recoveryAnswer), findsOneWidget);
      expect(
        f.chat.error,
        isNot('Generation A failed'),
        reason: 'A terminal cannot settle B',
      );
      await _settled(tester, f);
      expect(f.wire.prompts.map((p) => p['text']), [
        'Generation A',
        'Generation B',
      ]);
    },
  );

  testWidgets(
    'disconnect before the prompt wire-send boundary never arms recovery',
    (tester) async {
      final f = await RecoveryChat.create(tester, fresh: true);
      f.wire.createGate = f.wire.gate();
      await tester.enterText(find.byKey(recoveryComposer), 'Binding phase');
      await tester.pump();
      await tester.tap(find.byTooltip('Send').last);
      await recoveryUntil(
        tester,
        () => f.wire.calls('session.create').isNotEmpty,
        'binding request entered before prompt',
      );
      await f.drop(tester);
      expect(f.wire.prompts, isEmpty);
      expect(f.chat.running, isFalse);
      expect(find.textContaining('will reattach automatically'), findsNothing);
      f.wire.createGate!.release();
      await f.reconnect(tester);
      await recoveryPump(tester, advance: const Duration(seconds: 3));
      expect(
        f.wire.reads,
        0,
        reason: 'no admitted prompt means no recovery history loop',
      );
      expect(f.wire.prompts, isEmpty);
      expect(
        f.wire.calls('session.create'),
        hasLength(1),
        reason: 'uncertain create cannot be replayed',
      );
      expect(f.composer(tester), 'Binding phase');
    },
  );

  testWidgets('reconnect with no turn in flight does not trigger a resync', (
    tester,
  ) async {
    final f = await RecoveryChat.create(tester);
    final before = f.wire.reads;
    await f.drop(tester);
    await f.reconnect(tester);
    expect(f.chat.running, isFalse);
    expect(f.wire.prompts, isEmpty);
    expect(find.textContaining('will reattach automatically'), findsNothing);
    // Socket subscription rebinding is needed in NextGen; a recovery/history
    // read with no uncertain turn is still the original forbidden side effect.
    expect(f.wire.reads, before);
    expect(f.replies, ['Earlier answer']);
  });
  testWidgets(
    'fresh NextGen stored identity recovers its first lost acknowledgement without replay',
    (tester) async {
      final f = await RecoveryChat.create(
        tester,
        fresh: true,
        storedId: 'stored_sess_created',
      );
      expect(f.wire.reads, 0);
      await f.send(tester, 'Long running task');
      expect(f.wire.calls('session.create'), hasLength(1));
      expect(f.chat.storedId, 'stored_sess_created');
      expect(f.chat.runtimeId, isNot(f.chat.storedId));
      await f.drop(tester);
      expect(f.composer(tester), isEmpty);
      f.wire.completeHistory();
      f.wire.running = false;
      f.wire.status = 'completed';
      await f.reconnect(tester);
      expect(
        f.wire.historyUris,
        isNotEmpty,
        reason:
            'the first reconnect after create must fetch detached history too',
      );
      expect(
        f.wire.historyUris.every(
          (uri) => uri.path == '/api/sessions/stored_sess_created/messages',
        ),
        isTrue,
      );
      expect(f.replies, contains(recoveryAnswer));
      expect(find.text(recoveryAnswer), findsOneWidget);
      expect(f.wire.prompts, hasLength(1));
      expect(f.wire.calls('session.create'), hasLength(1));
      await _settled(tester, f);
    },
  );
}

Future<void> _settled(WidgetTester tester, RecoveryChat fixture) async {
  final reads = fixture.wire.reads;
  await recoveryPump(tester, advance: const Duration(minutes: 1));
  expect(
    fixture.wire.reads,
    reads,
    reason: 'terminal evidence must cancel recovery polling',
  );
}

Future<void> _expectRefreshDisabled(WidgetTester tester) async {
  final menu = find.byKey(const ValueKey('ng-chat-actions-menu'));
  final compactMenu = find.byKey(const ValueKey('chat-tools-menu'));
  await tester.tap(menu.evaluate().isNotEmpty ? menu : compactMenu);
  await recoveryPump(tester, advance: const Duration(milliseconds: 300));
  // NextGen currently has no refresh action: keep the operational requirement
  // enabled, rather than pretending a missing control is a disabled control.
  final refresh = find.byWidgetPredicate(
    (w) => w is PopupMenuItem<String> && w.value == 'refresh',
  );
  expect(
    refresh,
    findsOneWidget,
    reason: 'owner-bound history refresh must remain reachable',
  );
  expect(tester.widget<PopupMenuItem<String>>(refresh).enabled, isFalse);
  await tester.tapAt(Offset.zero);
  await recoveryPump(tester, advance: const Duration(milliseconds: 300));
}
