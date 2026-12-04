import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/ng_migration_d3_app.dart';
import 'support/ng_migration_d3_binding_wire.dart';
import 'support/ng_migration_d3_floor_wire.dart';

void main() {
  testWidgets(
    'receipt context handoff on sibling route preserves prompt on every retained NextGen subscriber',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      tester.view.physicalSize = const Size(400, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final wire = (await tester.runAsync(_HeldContextServer.start))!;
      wire.creates = 1;
      wire.rows.addAll([
        {'id': 1, 'role': 'user', 'content': 'Prior prompt'},
        {
          'id': 2,
          'role': 'assistant',
          'content': 'Prior answer',
          'status': 'completed',
        },
      ]);
      final connection = wire.connection.copyWith(
        singleLogin: true,
        signInMethod: 'none',
        desktopGatewayUrl: wire.connection.baseUrl,
      );
      final gateway = NextGenGateway(connection)..start();
      final retained = NgChatController(gateway, sessionId: 'stored');
      final sibling = NgChatController(gateway, sessionId: 'stored');
      var disposed = false;
      void dispose() {
        if (disposed) return;
        disposed = true;
        retained.dispose();
        sibling.dispose();
        gateway.dispose();
      }

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        if (!wire.releaseOlder.isCompleted) wire.releaseOlder.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        dispose();
        await tester.runAsync(wire.close);
        await tester.pump(const Duration(seconds: 21));
      });
      Widget screen(NgChatController chat) => NgChatView(
        chat: chat,
        voiceComposerAdapter: FakeVoiceComposerAdapter(),
        voiceRecorder: FakeRecorder(),
      );
      unawaited(retained.open());
      await tester.pumpWidget(
        ngD3App(
          preferences: await SharedPreferences.getInstance(),
          gateway: gateway,
          child: screen(retained),
        ),
      );
      await ngD3Until(tester, () => retained.runtimeId != null);
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'Current prompt',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await ngD3Until(tester, () => wire.prompts.length == 1);
      wire.event('message.start', {}, turnId: 'wire-1');
      wire.event('message.delta', {'text': 'Final answer'}, turnId: 'wire-1');
      await ngD3Until(
        tester,
        () => retained.items.whereType<NgAssistantItem>().any(
          (i) => i.text == 'Final answer',
        ),
      );
      final committed = <Map<String, dynamic>>[
        {'id': 3, 'role': 'user', 'content': 'Current prompt'},
        for (var id = 4; id < 70; id++)
          {
            'id': id,
            'role': 'tool',
            'tool_call_id': 'tool-$id',
            'content': 'Result $id',
          },
        {
          'id': 70,
          'role': 'assistant',
          'content': 'Final answer',
          'status': 'completed',
        },
      ];
      wire.rows.addAll(committed);
      wire.running = false;
      wire.event('message.complete', {
        'text': 'Final answer',
        'status': 'complete',
        'persisted_turn': {
          'complete': true,
          'row_ids': [for (final row in committed) row['id']],
          'user_row_id': 3,
          'final_assistant_row_id': 70,
        },
      }, turnId: 'wire-1');
      wire.event('turn.end', {'status': 'completed'}, turnId: 'wire-1');
      await ngD3Until(tester, () => !retained.running);
      await tester.runAsync(retained.reloadTranscript);
      unawaited(retained.loadOlder());
      await ngD3Until(tester, () => wire.heldOlder.isCompleted);
      final nav = Navigator.of(tester.element(find.byType(NgChatView)));
      unawaited(sibling.open());
      unawaited(
        nav.push<void>(MaterialPageRoute(builder: (_) => screen(sibling))),
      );
      await ngD3Until(
        tester,
        () => sibling.runtimeId != null && !sibling.loadingHistory,
      );
      await tester.runAsync(sibling.loadOlder);
      await ngD3Until(tester, () => !sibling.loadingOlder);
      await tester.pumpAndSettle();
      expect(
        sibling.items.whereType<NgUserItem>().map((u) => u.text),
        contains('Current prompt'),
        reason:
            'Sibling history offsets=${wire.offsets}; hasOlder=${sibling.hasOlder}; historyError=${sibling.historyError}',
      );
      expect(find.text('Current prompt', findRichText: true), findsOneWidget);
      nav.pop();
      // The retained route deliberately still has a held older-page spinner.
      // Finish the transition, not the intentionally unsettled network work.
      await tester.pump(const Duration(milliseconds: 400));
      wire.releaseOlder.complete();
      await ngD3Until(
        tester,
        () => wire.heldOlderReturned && !retained.loadingOlder,
      );
      await tester.pumpAndSettle();
      expect(
        retained.items.whereType<NgUserItem>().map((u) => u.text),
        contains('Current prompt'),
        reason:
            'Handoff must preserve prompt on every still-mounted owner subscriber.',
      );
      expect(find.text('Current prompt', findRichText: true), findsOneWidget);
      expect(wire.prompts, hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      dispose();
      await tester.runAsync(wire.close);
      await tester.pump(const Duration(seconds: 21));
    },
  );
}

class _HeldContextServer extends NgD3BindingServer {
  _HeldContextServer(super.server);
  int historyReads = 0;
  final offsets = <int>[];
  final heldOlder = Completer<void>();
  final releaseOlder = Completer<void>();
  bool heldOlderReturned = false;

  static Future<_HeldContextServer> start() async {
    final fixture = _HeldContextServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fixture.server.listen(fixture.handle);
    return fixture;
  }

  @override
  Future<void> handle(HttpRequest request) async {
    if (!request.uri.path.endsWith('/messages')) return super.handle(request);
    historyReads++;
    final offset = int.parse(request.uri.queryParameters['offset'] ?? '0');
    final limit = int.parse(request.uri.queryParameters['limit'] ?? '50');
    offsets.add(offset);
    final end = (rows.length - offset).clamp(0, rows.length);
    final start = (end - limit).clamp(0, end);
    final body = jsonEncode({'data': rows.sublist(start, end)});
    final held = offset == 60 && !heldOlder.isCompleted;
    if (held) {
      heldOlder.complete();
      await releaseOlder.future;
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(body);
    await request.response.close();
    if (held) heldOlderReturned = true;
  }

  @override
  Future<void> close() async {
    if (!releaseOlder.isCompleted) releaseOlder.complete();
    await super.close();
  }
}
