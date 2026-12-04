import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'support/fake_voice_composer_adapter.dart';
import 'support/ng_migration_d5_chat.dart';
import 'support/ng_migration_d5_rpc.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

Future<void> _send(WidgetTester t, String text, {String? choice}) async {
  await t.enterText(find.byKey(ngD5Composer), text);
  await t.pump();
  await t.tap(find.byTooltip('Send'));
  await pumpNgD5(t);
  await t.pump(const Duration(milliseconds: 400));
  if (choice != null) {
    await t.tap(
      find.byIcon(
        choice == 'steer' ? Icons.alt_route : Icons.stop_circle_outlined,
      ),
    );
    await pumpNgD5(t);
    await t.pump(const Duration(milliseconds: 400));
  }
}

void _event(NgD5ChatFixture f, String type, Map<String, dynamic> data) =>
    f.gateway.debugEmit(
      StreamEvent(
        type: type,
        data: data,
        sessionId: 'runtime',
        turnId: 'wire-turn',
      ),
    );
List<NgUserItem> _users(NgD5ChatFixture f) =>
    f.chat.items.whereType<NgUserItem>().toList();
Future<NgD5ChatFixture> _prepare(
  WidgetTester t,
  Completer<Map<String, dynamic>> ack,
) async {
  addTearDown(() {
    if (!ack.isCompleted) ack.complete({'status': 'rejected'});
  });
  final f = await NgD5ChatFixture.mount(
    t,
    id: 'mid-turn',
    rpc: (m, p) async {
      if (m == 'session.steer') return ack.future;
      return ngD5RpcReply(m, p);
    },
  );
  await _send(t, 'Original task');
  _event(f, 'message.start', {});
  await pumpNgD5(t);
  return f;
}

Iterable<(String, Map<String, dynamic>)> _calls(
  NgD5ChatFixture f,
  String method,
) => (f.gateway as NgD5RpcGateway).calls.where((c) => c.$1 == method);
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    mockChatImageRecovery();
  });
  for (final stopFirst in [false, true]) {
    testWidgets(
      'settlement before steering ACK retains draft Stop=$stopFirst',
      (tester) async {
        final ack = Completer<Map<String, dynamic>>();
        final f = await _prepare(tester, ack);
        await _send(tester, 'Keep this guidance', choice: 'steer');
        expect(_calls(f, 'session.steer'), hasLength(1));
        if (stopFirst) {
          await f.chat.stop();
          await pumpNgD5(tester);
        }
        _event(f, 'turn.end', {'status': 'completed'});
        await pumpNgD5(tester);
        expect(f.chat.running, isFalse);
        ack.complete({'status': 'queued'});
        await pumpNgD5(tester);
        expect(ngD5Draft(tester), 'Keep this guidance');
        expect(_calls(f, 'prompt.submit'), hasLength(1));
        expect(_calls(f, 'session.steer').single.$2, {
          'session_id': 'runtime',
          'text': 'Keep this guidance',
        });
        expect(_users(f).map((i) => i.text), ['Original task']);
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpNgD5(tester);
        expect(
          await ComposerDraftStore.read(
            connectionId: 'mid-turn',
            sessionId: 'stored',
          ),
          'Keep this guidance',
        );
      },
    );
  }
  testWidgets(
    'terminal receipt keeps uncertain guidance when settlement storage fails before ACK',
    (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      final storage = _PendingWriteFault();
      SharedPreferencesStorePlatform.instance = storage;
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      final ack = Completer<Map<String, dynamic>>();
      final f = await _prepare(tester, ack);
      await _send(tester, 'Keep uncertain guidance', choice: 'steer');
      storage.failSettlement = true;
      _event(f, 'turn.end', {'status': 'completed'});
      await pumpNgD5(tester);
      ack.complete({'status': 'queued'});
      await pumpNgD5(tester);
      expect(
        storage.failures,
        1,
        reason:
            'durable settlement must not be silently omitted by the replacement owner',
      );
      expect(ngD5Draft(tester), 'Keep uncertain guidance');
      expect(_calls(f, 'prompt.submit'), hasLength(1));
    },
  );
  for (final flag in [
    'response_previewed',
    'response_reused',
    'response_transformed',
  ]) {
    testWidgets(
      'guidance preserves same-turn $flag completion and later activity',
      (tester) async {
        final ack = Completer<Map<String, dynamic>>();
        final f = await _prepare(tester, ack);
        _event(f, 'message.delta', {'text': 'Previewed answer'});
        _event(f, 'message.interim', {
          'text': 'Previewed answer',
          'already_streamed': true,
        });
        _event(f, 'tool.start', {'tool': 'read_file', 'tool_id': 't1'});
        _event(f, 'message.delta', {'text': 'Later commentary'});
        _event(f, 'message.interim', {
          'text': 'Later commentary',
          'already_streamed': true,
        });
        _event(f, 'reasoning.delta', {'text': 'Before guidance'});
        await pumpNgD5(tester);
        await _send(tester, 'Keep the preview', choice: 'steer');
        ack.complete({'status': 'queued'});
        await pumpNgD5(tester);
        _event(f, 'tool.start', {'tool': 'read_file', 'tool_id': 't2'});
        _event(f, 'reasoning.delta', {'text': 'After guidance'});
        _event(f, 'message.complete', {'text': 'Previewed answer', flag: true});
        await pumpNgD5(tester);
        final replies = f.chat.items.whereType<NgAssistantItem>().toList();
        expect(
          replies.where((i) => i.text == 'Previewed answer'),
          hasLength(1),
        );
        expect(
          replies.expand((i) => i.tools).map((t) => t.id),
          containsAllInOrder(['t1', 't2']),
        );
        expect(
          replies.map((i) => i.reasoning).join(),
          contains('Before guidance'),
        );
        expect(
          replies.map((i) => i.reasoning).join(),
          contains('After guidance'),
        );
        expect(replies.map((i) => i.text).join(), contains('Later commentary'));
        _event(f, 'reasoning.delta', {'text': 'Still working'});
        _event(f, 'tool.start', {'tool': 'read_file', 'tool_id': 't3'});
        await pumpNgD5(tester);
        expect(
          f.chat.items
              .whereType<NgAssistantItem>()
              .expand((i) => i.tools)
              .last
              .id,
          't3',
        );
        expect(_calls(f, 'prompt.submit'), hasLength(1));
        expect(_calls(f, 'session.steer'), hasLength(1));
      },
    );
  }
  testWidgets(
    'Send and Stop remain independent and accessible while guidance is pending',
    (tester) async {
      final ack = Completer<Map<String, dynamic>>();
      final f = await _prepare(tester, ack);
      await tester.enterText(
        find.byKey(ngD5Composer),
        'Focus on authentication',
      );
      await tester.pump();
      expect(find.byTooltip('Send').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Stop').hitTestable(), findsOneWidget);
      final send = tester.getRect(find.byTooltip('Send'));
      final stop = tester.getRect(find.byTooltip('Stop'));
      expect(send.overlaps(stop), isFalse);
      expect(send.width, greaterThanOrEqualTo(48));
      expect(stop.width, greaterThanOrEqualTo(48));
      await _send(tester, 'Focus on authentication', choice: 'steer');
      expect(
        tester.widget<TextField>(find.byKey(ngD5Composer)).readOnly,
        isFalse,
      );
      expect(_calls(f, 'prompt.submit'), hasLength(1));
      ack.complete({'status': 'queued'});
      await pumpNgD5(tester);
      expect(f.chat.running, isTrue);
      expect(_users(f).map((i) => i.text), [
        'Original task',
        'Focus on authentication',
      ]);
    },
  );
  for (final replacement in ['New draft', '', 'Steer this']) {
    testWidgets(
      'held steering ACK preserves newer edit ${jsonEncode(replacement)}',
      (tester) async {
        final ack = Completer<Map<String, dynamic>>();
        final f = await _prepare(tester, ack);
        await _send(tester, 'Steer this', choice: 'steer');
        await tester.enterText(find.byKey(ngD5Composer), 'Intervening edit');
        await tester.enterText(find.byKey(ngD5Composer), replacement);
        ack.complete({'status': 'queued'});
        await pumpNgD5(tester);
        expect(ngD5Draft(tester), replacement);
        expect(_calls(f, 'prompt.submit'), hasLength(1));
        expect(_calls(f, 'session.steer'), hasLength(1));
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpNgD5(tester);
        expect(
          await ComposerDraftStore.read(
            connectionId: 'mid-turn',
            sessionId: 'stored',
          ),
          replacement.isEmpty ? anyOf('', isNull) : replacement,
        );
      },
    );
  }
  for (final outcome in ['rejected', 'unsupported', 'unknown']) {
    testWidgets(
      '$outcome steering keeps draft and never falls back to prompt.submit',
      (tester) async {
        final ack = Completer<Map<String, dynamic>>();
        final f = await _prepare(tester, ack);
        await _send(tester, 'Keep this instruction', choice: 'steer');
        if (outcome == 'rejected') {
          ack.complete({'status': 'rejected'});
        } else {
          ack.completeError(
            JsonRpcError(
              'session.steer',
              outcome,
              code: outcome == 'unsupported' ? -32601 : null,
            ),
          );
        }
        await pumpNgD5(tester);
        expect(_calls(f, 'session.steer'), hasLength(1));
        expect(_calls(f, 'prompt.submit'), hasLength(1));
        expect(ngD5Draft(tester), 'Keep this instruction');
        expect(_users(f).map((i) => i.text), ['Original task']);
        expect(f.chat.running, isTrue);
        await tester.pump(const Duration(seconds: 2));
        expect(_calls(f, 'session.steer'), hasLength(1));
      },
    );
  }
  testWidgets(
    'empty guidance and pre-wire preparation cannot admit a second prompt',
    (tester) async {
      final submit = Completer<Map<String, dynamic>>();
      final f = await NgD5ChatFixture.mount(
        tester,
        rpc: (m, p) async {
          if (m == 'prompt.submit') return submit.future;
          return ngD5RpcReply(m, p);
        },
      );
      await _send(tester, 'Original task');
      await tester.enterText(find.byKey(ngD5Composer), '  \n  ');
      await tester.pump();
      submit.complete({'ok': true});
      await pumpNgD5(tester);
      expect(_calls(f, 'prompt.submit'), hasLength(1));
      expect(_calls(f, 'session.steer'), isEmpty);
    },
  );
  testWidgets('departed route cannot clear replacement draft on late ACK', (
    tester,
  ) async {
    final ack = Completer<Map<String, dynamic>>();
    final f = await _prepare(tester, ack);
    await _send(tester, 'First route guidance', choice: 'steer');
    await tester.pumpWidget(const SizedBox.shrink());
    await mountNgD5Widget(
      tester,
      f.gateway,
      NgChatView(
        chat: f.chat,
        voiceComposerAdapter: FakeVoiceComposerAdapter(),
      ),
    );
    await tester.enterText(find.byKey(ngD5Composer), 'Replacement draft');
    ack.complete({'status': 'queued'});
    await pumpNgD5(tester);
    expect(ngD5Draft(tester), 'Replacement draft');
    expect(_calls(f, 'prompt.submit'), hasLength(1));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'both 48px controls and multiline editor fit 320px keyboard viewport at 200%',
    (tester) async {
      tester.view.physicalSize = const Size(320, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final ack = Completer<Map<String, dynamic>>();
      await _prepare(tester, ack);
      tester.view.viewInsets = const FakeViewPadding(bottom: 340);
      await tester.enterText(
        find.byKey(ngD5Composer),
        'New direction\nSecond line',
      );
      await pumpNgD5(tester);
      for (final label in ['Send', 'Stop']) {
        final rect = tester.getRect(find.byTooltip(label));
        expect(rect.size, const Size(48, 48));
        expect(rect.bottom, lessThanOrEqualTo(520));
        expect(find.byTooltip(label).hitTestable(), findsOneWidget);
      }
      expect(tester.getSize(find.byKey(ngD5Composer)).width, greaterThan(80));
      expect(tester.takeException(), isNull);
    },
  );
  for (final priorSource in ['saved', 'received']) {
    for (final stopAndSend in [false, true]) {
      testWidgets(
        'cancelling empty SSE keeps $priorSource final StopAndSend=$stopAndSend',
        (tester) async {
          final client = _RestStreams();
          final f = await NgD5ChatFixture.mount(tester, rest: client);
          if (priorSource == 'saved') {
            client.historyRows = [
              {'id': 1, 'role': 'user', 'content': 'Prior question'},
              {
                'id': 2,
                'role': 'assistant',
                'content': 'Prior successful final',
                'status': 'completed',
              },
            ];
            await f.chat.reloadTranscript();
          } else {
            await _send(tester, 'Original task');
            client.delta(0, 'Prior successful final');
            client.finish(0);
            await pumpNgD5(tester);
          }
          final prior = f.chat.items.whereType<NgAssistantItem>().singleWhere(
            (i) => i.text == 'Prior successful final',
          );
          final before = (prior.text, prior.open, prior.reasoning, prior.time);
          await _send(tester, 'Cancelled task');
          final cancelled = client.prompts.length - 1;
          final future = stopAndSend
              ? f.chat.stopAndSend('Replacement task')
              : f.chat.stop();
          await pumpNgD5(tester);
          await future;
          expect(client.cancelled, contains(cancelled));
          expect(client.prompts, hasLength(cancelled + (stopAndSend ? 2 : 1)));
          final after = f.chat.items.whereType<NgAssistantItem>().singleWhere(
            (i) => i.text == 'Prior successful final',
          );
          expect((after.text, after.open, after.reasoning, after.time), before);
          if (stopAndSend) {
            client.delta(cancelled + 1, 'Replacement final');
            client.finish(cancelled + 1);
            await pumpNgD5(tester);
            expect(
              f.chat.items.whereType<NgAssistantItem>().map((i) => i.text),
              contains('Prior successful final'),
            );
          }
        },
      );
    }
  }
  testWidgets(
    'REST Stop and send cancels old stream before exactly one new prompt',
    (tester) async {
      final client = _RestStreams();
      final f = await NgD5ChatFixture.mount(tester, rest: client);
      await _send(tester, 'Original task');
      client.delta(0, 'Partial response');
      await pumpNgD5(tester);
      final future = f.chat.stopAndSend('New direction');
      await pumpNgD5(tester);
      await future;
      expect(client.order, ['submit:0', 'cancel:0', 'submit:1']);
      expect(client.prompts, hasLength(2));
      final messages = client.prompts.last['messages'] as List;
      final wire = AndroidPromptContext.forModel('New direction');
      expect(messages.last, {'role': 'user', 'content': wire});
      expect(messages.where((r) => r['content'] == wire), hasLength(1));
      await tester.enterText(find.byKey(ngD5Composer), 'Keep next draft');
      client.delta(1, 'New reply');
      client.finish(1);
      await pumpNgD5(tester);
      expect(ngD5Draft(tester), 'Keep next draft');
      expect(f.chat.running, isFalse);
    },
  );
}

class _PendingWriteFault extends InMemorySharedPreferencesStore {
  _PendingWriteFault() : super.empty();
  bool failSettlement = false;
  int failures = 0;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (failSettlement &&
        key == 'flutter.${NormalGatewayPendingStore.preferenceKey}' &&
        value is String &&
        (jsonDecode(value) as List).whereType<Map>().any(
          (m) => m['phase'] == 'settled',
        )) {
      failSettlement = false;
      failures++;
      throw StateError('Synthetic settlement storage outage');
    }
    return super.setValue(type, key, value);
  }
}

class _RestStreams extends http.BaseClient {
  List<Map<String, dynamic>> historyRows = [];
  int historyReads = 0;
  final streams = <StreamController<List<int>>>[];
  final prompts = <Map<String, dynamic>>[];
  final cancelled = <int>[];
  final order = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'POST' &&
        request.url.path.endsWith('/v1/chat/completions')) {
      final body = await request.finalize().bytesToString();
      final index = streams.length;
      prompts.add(jsonDecode(body) as Map<String, dynamic>);
      order.add('submit:$index');
      final stream = StreamController<List<int>>(
        onCancel: () {
          cancelled.add(index);
          order.add('cancel:$index');
        },
      );
      streams.add(stream);
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    final messages = request.url.path.endsWith('/messages');
    if (messages) historyReads++;
    return http.StreamedResponse(
      Stream.value(
        utf8.encode(jsonEncode({'data': messages ? historyRows : []})),
      ),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  void delta(int index, String text) => streams[index].add(
    utf8.encode(
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'content': text},
          },
        ],
      })}\n\n',
    ),
  );
  void finish(int index) {
    streams[index].add(utf8.encode('data: [DONE]\n\n'));
    unawaited(streams[index].close());
  }
}
