// Adverse-order history/receipt contracts against actual NextGen HTTP + WS.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d2_wire_transport.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    mockChatImageRecovery();
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
  });

  testWidgets(
    'review: identical real prompts/replies stay distinct after cold reopen',
    (tester) async {
      final h = await _Harness.open(tester);
      for (var i = 1; i <= 2; i++) {
        await h.send('Repeat exactly', i);
        h.server.finishReceipt(
          'Repeat exactly',
          'Identical answer',
          firstId: 1 + i * 2,
        );
        await h.settled();
      }
      const expected = [
        'Prior prompt',
        'Prior answer',
        'Repeat exactly',
        'Identical answer',
        'Repeat exactly',
        'Identical answer',
      ];
      expect(wireTexts(h.view.chat), expected);
      expect(find.text('Identical answer'), findsNWidgets(2));
      await h.view.close();
      h.view = WireChat(tester, h.server);
      await h.view.mount();
      expect(wireTexts(h.view.chat), expected);
      expect(find.text('Identical answer'), findsNWidgets(2));
      expect(h.server.prompts, hasLength(2));
      expect(h.view.chat.items.whereType<NgUserItem>().map((i) => i.rowId), [
        1,
        3,
        5,
      ]);
    },
  );

  testWidgets(
    'review: lag and HTTP read error preserve real received answer until retry',
    (tester) async {
      final h = await _Harness.open(tester);
      await h.send('Lagging prompt', 1);
      h.server.finishReceipt(
        'Lagging prompt',
        'Received answer',
        firstId: 3,
        publish: false,
      );
      await h.settled();
      const expected = [
        'Prior prompt',
        'Prior answer',
        'Lagging prompt',
        'Received answer',
      ];
      expect(wireTexts(h.view.chat), expected);
      h.server.failHistory = true;
      await h.refresh();
      expect(wireTexts(h.view.chat), expected);
      expect(find.text('Received answer'), findsOneWidget);
      h.server.failHistory = false;
      h.server.rows.addAll(h.server.unpublished);
      await h.refresh();
      expect(wireTexts(h.view.chat), expected);
      expect(h.server.prompts, hasLength(1));
    },
  );

  for (final heldRead in [true, false]) {
    testWidgets(
      heldRead
          ? 'held route Refresh cannot revive a newer alias presentation veto'
          : 'newer alias presentation veto survives the older admission snapshot',
      (tester) async {
        final h = await _Harness.open(tester);
        await h.send('Current prompt', 1);
        h.server.finishReceipt(
          'Current prompt',
          'Saved answer',
          firstId: 3,
          tools: heldRead ? 0 : 65,
        );
        await h.settled();
        final finalRow = Map<String, dynamic>.from(h.server.rows.last);
        _HeldRead? held;
        if (heldRead) {
          h.server.holdNextOffset = 0;
          h.view.chat.resync();
          await widgetUntil(tester, () => h.server.held != null);
          held = h.server.held!;
        }
        // A second real controller attaches to the same durable/runtime owner.
        // Its newer physical observation is a presentation veto, not deletion
        // of the earlier immutable completed receipt.
        h.server.rows[h.server.rows.length - 1] = {
          ...finalRow,
          'partial': true,
        };
        final alias = NgChatController(h.view.gateway, sessionId: 'stored');
        addTearDown(alias.dispose);
        await tester.runAsync(alias.open);
        expect(alias.runtimeId, h.view.chat.runtimeId);
        await wirePump(tester);
        expect(
          wireTexts(alias),
          isNot(contains('Saved answer')),
          reason: 'partial history must not masquerade as a completed reply',
        );
        expect(
          wireTexts(h.view.chat),
          isNot(contains('Saved answer')),
          reason:
              'the shared stored owner must honor its newer alias presentation veto',
        );
        if (held != null) {
          held.release.complete(false);
          final released = held;
          await widgetUntil(tester, () => released.finished.isCompleted);
          await wirePump(tester);
          expect(wireTexts(h.view.chat), isNot(contains('Saved answer')));
          h.server.rows[h.server.rows.length - 1] = finalRow;
          h.server.holdNextOffset = 0;
          h.view.chat.resync();
          await widgetUntil(tester, () => !identical(h.server.held, held));
          final retry = h.server.held!;
          expect(wireTexts(h.view.chat), isNot(contains('Saved answer')));
          retry.release.complete(false);
          await widgetUntil(
            tester,
            () => wireTexts(h.view.chat).contains('Saved answer'),
          );
        }
        expect(h.server.prompts, hasLength(1));
        await h.close();
      },
    );
  }

  for (final oldReadFails in [false, true]) {
    for (final newSettlesBeforeRead in [false, true]) {
      testWidgets(
        'review: new turn fences held context error=$oldReadFails settledBeforeRelease=$newSettlesBeforeRead',
        (tester) async {
          final h = await _Harness.open(tester);
          await h.send('Old prompt', 1);
          h.server.holdNextOffset = ngHistoryPage;
          h.server.finishReceipt(
            'Old prompt',
            'Old answer',
            firstId: 3,
            tools: 65,
          );
          await widgetUntil(tester, () => h.server.held != null);
          final held = h.server.held!;
          expect(h.view.chat.running, isFalse);
          await h.send('New prompt', 2);
          h.server.event('message.start', {}, turnId: 'wire-2');
          h.server.event('message.delta', {
            'text': 'New live partial',
          }, turnId: 'wire-2');
          await widgetUntil(
            tester,
            () => wireTexts(h.view.chat).contains('New live partial'),
          );
          final reply = h.view.chat.items.whereType<NgAssistantItem>().last;
          if (newSettlesBeforeRead) {
            h.server.finishReceipt('New prompt', 'New answer', firstId: 70);
            await h.settled();
          }
          // When the newer turn settled with an explicit persisted_turn before
          // the stale read released, canonical confirmation already replaced
          // its received projection; releasing the held read must preserve the
          // current turn's retained item without clobbering or erroring it.
          final retained = h.view.chat.items.whereType<NgAssistantItem>().last;
          if (newSettlesBeforeRead) {
            expect(retained.text, 'New answer');
            expect(retained.receivedUnconfirmed, isFalse);
          } else {
            expect(retained, same(reply));
          }
          held.release.complete(oldReadFails);
          await widgetUntil(tester, () => held.finished.isCompleted);
          await wirePump(tester);
          expect(h.view.chat.items, contains(same(retained)));
          expect(h.view.chat.error, isNull);
          if (!newSettlesBeforeRead) {
            expect(h.view.chat.running, isTrue);
            expect(reply.text, 'New live partial');
            h.server.finishReceipt('New prompt', 'New answer', firstId: 70);
          }
          await h.settled();
          expect(wireTexts(h.view.chat), [
            'Prior prompt',
            'Prior answer',
            'Old prompt',
            'Old answer',
            'New prompt',
            'New answer',
          ]);
          expect(h.server.prompts, hasLength(2));
          expect(h.view.chat.error, isNull);
          await h.close();
        },
      );
    }
  }

  testWidgets(
    'review: manual Refresh recovers interrupted automatic context without resubmitting',
    (tester) async {
      final h = await _Harness.open(tester);
      await h.send('Old prompt', 1);
      h.server.holdNextOffset = ngHistoryPage;
      h.server.finishReceipt('Old prompt', 'Old answer', firstId: 3, tools: 65);
      await widgetUntil(tester, () => h.server.held != null);
      final held = h.server.held!;
      await h.send('New prompt', 2);
      h.server.event('message.start', {}, turnId: 'wire-2');
      h.server.event('message.delta', {
        'text': 'New live partial',
      }, turnId: 'wire-2');
      await widgetUntil(
        tester,
        () => wireTexts(h.view.chat).contains('New live partial'),
      );
      held.release.complete(true);
      await widgetUntil(tester, () => held.finished.isCompleted);
      h.server.finishReceipt('New prompt', 'New answer', firstId: 70);
      await h.settled();
      await h.refresh();
      await h.loadAll();
      expect(wireTexts(h.view.chat), [
        'Prior prompt',
        'Prior answer',
        'Old prompt',
        'Old answer',
        'New prompt',
        'New answer',
      ]);
      expect(h.server.prompts, hasLength(2));
    },
  );

  testWidgets(
    'review: failed automatic context is bounded and manual Refresh retries',
    (tester) async {
      final h = await _Harness.open(tester);
      await h.send('Long prompt', 1);
      h.server.failContext = true;
      h.server.finishReceipt(
        'Long prompt',
        'Long answer',
        firstId: 3,
        tools: 65,
      );
      await widgetUntil(
        tester,
        () => h.server.reads.any((r) => r.offset == ngHistoryPage),
      );
      await h.settled();
      final afterFailure = h.server.reads.length;
      await tester.pump(const Duration(minutes: 2));
      await wirePump(tester);
      expect(
        h.server.reads.length,
        afterFailure,
        reason: 'automatic context must not spin after an older page error',
      );
      expect(wireTexts(h.view.chat), contains('Long answer'));
      h.server.failContext = false;
      await h.refresh();
      await h.loadAll();
      expect(wireTexts(h.view.chat), [
        'Prior prompt',
        'Prior answer',
        'Long prompt',
        'Long answer',
      ]);
      expect(h.server.reads.where((r) => r.offset > 0), hasLength(2));
      expect(h.server.prompts, hasLength(1));
    },
  );
}

class _Harness {
  _Harness(this.tester, this.server) : view = WireChat(tester, server);
  final WidgetTester tester;
  final _ReviewServer server;
  WireChat view;
  static Future<_Harness> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final h = _Harness(tester, (await tester.runAsync(_ReviewServer.start))!);
    addTearDown(h.close);
    await h.view.mount();
    expect(wireTexts(h.view.chat), ['Prior prompt', 'Prior answer']);
    return h;
  }

  Future<void> send(String text, int count) => view.send(text, count);
  Future<void> settled() async {
    await widgetUntil(tester, () => !view.chat.running);
    await wirePump(tester);
  }

  Future<void> refresh() async {
    final before = server.reads.length;
    // NextGen's public resync is also used by its return-to-foreground path.
    view.chat.resync();
    await widgetUntil(tester, () => server.reads.length > before);
    await wirePump(tester);
  }

  Future<void> loadAll() async {
    for (var i = 0; i < 5 && view.chat.hasOlder; i++) {
      await tester.runAsync(view.chat.loadOlder);
      await wirePump(tester);
    }
    expect(view.chat.hasOlder, isFalse);
  }

  Future<void> close() async {
    await view.close();
    await tester.runAsync(server.close);
  }
}

class _Read {
  _Read(this.offset);
  final int offset;
}

class _HeldRead {
  final release = Completer<bool>();
  final finished = Completer<void>();
}

class _ReviewServer extends BindingServer {
  _ReviewServer(super.server) {
    creates = 1;
    rows.addAll([
      {'id': 1, 'role': 'user', 'content': 'Prior prompt'},
      {
        'id': 2,
        'role': 'assistant',
        'content': 'Prior answer',
        'status': 'completed',
      },
    ]);
  }
  final reads = <_Read>[];
  final unpublished = <Map<String, dynamic>>[];
  bool failHistory = false;
  bool failContext = false;
  int? holdNextOffset;
  _HeldRead? held;
  static Future<_ReviewServer> start() async {
    final f = _ReviewServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    f.server.listen(f.handle);
    return f;
  }

  @override
  Future<void> handle(HttpRequest request) async {
    if (!request.uri.path.endsWith('/messages')) return super.handle(request);
    final offset = int.parse(request.uri.queryParameters['offset'] ?? '0');
    final limit = int.parse(
      request.uri.queryParameters['limit'] ?? '$ngHistoryPage',
    );
    reads.add(_Read(offset));
    final end = (rows.length - offset).clamp(0, rows.length);
    final start = (end - limit).clamp(0, end);
    final captured = rows
        .sublist(start, end)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
    var fail = failHistory || (offset != 0 && failContext);
    _HeldRead? holding;
    if (holdNextOffset == offset) {
      holdNextOffset = null;
      holding = held = _HeldRead();
      fail = await holding.release.future;
    }
    request.response.headers.contentType = ContentType.json;
    request.response.statusCode = fail ? 503 : 200;
    request.response.write(
      jsonEncode(
        fail ? {'error': 'review read unavailable'} : {'data': captured},
      ),
    );
    await request.response.close();
    holding?.finished.complete();
  }

  void finishReceipt(
    String prompt,
    String answer, {
    required int firstId,
    int tools = 0,
    bool publish = true,
  }) {
    final finalId = firstId + tools + 1;
    final committed = <Map<String, dynamic>>[
      {'id': firstId, 'role': 'user', 'content': prompt},
      for (var i = 0; i < tools; i++)
        {
          'id': firstId + 1 + i,
          'role': 'tool',
          'tool_call_id': 'review-$i',
          'tool_name': 'terminal',
          'content': 'Result $i',
        },
      {
        'id': finalId,
        'role': 'assistant',
        'content': answer,
        'status': 'completed',
      },
    ];
    (publish ? rows : unpublished).addAll(committed);
    running = false;
    final turn = 'wire-${prompts.length}';
    event('message.start', {}, turnId: turn);
    event('message.complete', {
      'text': answer,
      'status': 'complete',
      'persisted_turn': {
        'row_ids': committed.map((r) => r['id']).toList(),
        'complete': true,
        'user_row_id': firstId,
        'user_row_ids': [firstId],
        'final_assistant_row_id': finalId,
      },
    }, turnId: turn);
    event('turn.end', {'status': 'completed'}, turnId: turn);
  }

  @override
  Future<void> close() async {
    final h = held;
    if (h != null && !h.release.isCompleted) h.release.complete(true);
    await super.close();
  }
}
