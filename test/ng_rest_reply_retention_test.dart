import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/utils/rest_chat_reply_retention.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> row(
  int id,
  String role,
  String text, [
  Map<String, dynamic> extra = const {},
]) => {'id': id, 'role': role, 'content': text, ...extra};
List<Map<String, dynamic>> get previous => [
  row(1, 'user', 'Prior question'),
  row(2, 'assistant', 'Prior answer', {
    'status': 'completed',
    'model': 'original',
  }),
];
List<NgAssistantItem> answers(NgChatController chat) =>
    chat.items.whereType<NgAssistantItem>().toList();
Iterable<String> text(NgChatController chat) =>
    answers(chat).map((a) => a.text);
Future<void> settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'REST retention refreshes authoritative prefix metadata, not whole-list freezing',
    () async {
      final f = await Fixture.create();
      addTearDown(f.close);
      await f.complete('first', 'Received first');
      final received = answers(f.a).last;
      f.http.rows = [
        previous.first,
        row(2, 'assistant', 'Corrected prior answer', {
          'status': 'completed',
          'model': 'corrected',
        }),
      ];
      await f.a.reloadTranscript();
      expect(
        text(f.a),
        containsAllInOrder(['Corrected prior answer', 'Received first']),
      );
      expect(answers(f.a).first.model, 'corrected');
      expect(answers(f.a).last, same(received));
      expect(f.http.rows.last['content'], 'Corrected prior answer');
    },
  );

  test(
    'REST authoritative exact reply identity hands over and newer history wins',
    () {
      final source = [
        ...previous,
        {
          'id': 4,
          'role': 'assistant',
          'content': 'received',
          '_chat_response_complete': true,
        },
      ];
      final policy = RestChatReplyRetention.admit(previous, historyKnown: true)
        ..complete(source);
      final nonfinal = [
        ...previous,
        row(4, 'assistant', 'partial', {'partial': true}),
      ];
      expect(policy.reconcile(nonfinal).last, same(source.last));
      final canonical = [
        ...previous,
        row(4, 'assistant', 'Canonical revision', {'status': 'completed'}),
        row(5, 'user', 'Genuinely later question'),
        row(6, 'assistant', 'Genuinely later answer', {'status': 'completed'}),
      ];
      expect(policy.reconcile(canonical), same(canonical));
      expect(policy.hasRetainedReply, isFalse);
      final older = previous;
      expect(policy.reconcile(older), same(older));
    },
  );

  test(
    'REST refresh during text-tool-text preserves source identity and late tool status',
    () async {
      final f = await Fixture.create();
      addTearDown(f.close);
      await f.a.send('ordered');
      await settle();
      f.http.token(0, 'Before');
      f.http.tool(0, 'real-tool', 'running');
      f.http.token(0, 'After');
      await settle();
      final segments = answers(f.a).skip(1).toList();
      expect(segments, hasLength(3));
      final tool = segments[1].tools.single;
      expect(tool.id, 'real-tool');
      await f.a.reloadTranscript();
      expect(answers(f.a).skip(1), orderedEquals(segments));
      f.http.tool(0, 'real-tool', 'completed');
      f.http.finish(0);
      await settle();
      expect(tool.running, isFalse);
      expect(tool.failed, isFalse);
      expect(tool.finishedAt, isNotNull);
      await f.a.reloadTranscript();
      expect(answers(f.a).skip(1), orderedEquals(segments));
      expect(segments.map((s) => s.quietVisible), [false, false, true]);
      expect(segments[1].tools.single, same(tool));
      expect(f.http.posts, 1);
    },
  );

  test(
    'REST independent completed replies survive a refused third send without replay',
    () async {
      final f = await Fixture.create();
      addTearDown(f.close);
      await f.complete('first', 'First received');
      await f.complete('second', 'Second received');
      final retained = answers(f.a).skip(1).toList();
      f.http.reject = true;
      await f.a.send('refused');
      await settle();
      expect(f.a.error, contains('Refused later send'));
      f.http.rows = [];
      await f.a.reloadTranscript();
      expect(
        text(f.a),
        containsAllInOrder([
          'Prior answer',
          'First received',
          'Second received',
        ]),
      );
      expect(answers(f.a).skip(1), orderedEquals(retained));
      expect(f.http.posts, 3);
      expect(f.a.running, isFalse);
    },
  );

  test(
    'REST same-text unrelated typed history cannot adopt an unidentified SSE receipt',
    () async {
      final f = await Fixture.create();
      addTearDown(f.close);
      await f.complete('same question', 'Same prose');
      final received = answers(f.a).last;
      f.http.rows = [
        ...previous,
        row(3, 'user', 'Unrelated question'),
        row(4, 'assistant', 'Same prose', {'status': 'completed'}),
      ];
      await f.a.reloadTranscript();
      expect(answers(f.a).last, same(received));
      expect(
        f.a.items.whereType<NgUserItem>().map((u) => u.text),
        contains('same question'),
      );
      expect(
        f.a.items.whereType<NgUserItem>().map((u) => u.text),
        isNot(contains('Unrelated question')),
      );
    },
  );

  test(
    'REST session replacement accepts its new authoritative history and fences a delayed old read',
    () async {
      final f = await Fixture.create();
      addTearDown(f.close);
      await f.complete('first', 'Old received');
      final pending = f.http.holdRead();
      final oldRead = f.a.reloadTranscript();
      await settle();
      f.a.storedId = 'replacement';
      f.http.rows = [
        row(21, 'user', 'New session'),
        row(22, 'assistant', 'New authoritative', {'status': 'completed'}),
      ];
      await f.a.reloadTranscript();
      pending.complete(previous);
      await oldRead;
      expect(text(f.a), ['New authoritative']);
      expect(f.http.posts, 1);
    },
  );

  test(
    'REST A-to-B-to-A replacement revokes old generation even with the same session string',
    () async {
      final f = await Fixture.create();
      addTearDown(f.close);
      await f.a.send('old generation');
      await settle();
      f.http.token(0, 'Old partial');
      await settle();
      final pending = f.http.holdRead();
      final read = f.a.reloadTranscript();
      await settle();
      f.a.storedId = 'b';
      f.a.storedId = 'a';
      final stopped = !f.a.running;
      f.http.rows = [
        row(31, 'user', 'Replacement question'),
        row(32, 'assistant', 'Replacement final', {'status': 'completed'}),
      ];
      await f.a.reloadTranscript();
      pending.complete(previous);
      await read;
      await settle();
      expect(stopped, isTrue);
      expect(text(f.a), ['Replacement final']);
      expect(f.http.cancelled, contains(0));
      expect(f.http.posts, 1);
    },
  );

  test(
    'REST replaced account epoch rejects a delayed history read and stream completion',
    () async {
      final f = await Fixture.create();
      addTearDown(f.close);
      await f.a.send('in flight');
      await settle();
      f.http.token(0, 'Unconfirmed');
      await settle();
      final snapshot = List<NgItem>.of(f.a.items);
      final pending = f.http.holdRead();
      final read = f.a.reloadTranscript();
      await settle();
      ConnectionMutationBarrier.begin([f.gateway.connection.id]).release();
      expect(f.a.draftOwnerCurrent, isFalse);
      pending.complete([
        row(99, 'assistant', 'Wrong account', {'status': 'completed'}),
      ]);
      f.http.finish(0);
      await read;
      await settle();
      expect(f.a.items, orderedEquals(snapshot));
      expect(answers(f.a).last.quietVisible, isFalse);
      expect(text(f.a), isNot(contains('Wrong account')));
    },
  );

  for (final failure in ['error-after-stop', 'EOF', 'cancel']) {
    test(
      'REST $failure cannot confirm partial prose or discard a previous success',
      () async {
        final f = await Fixture.create();
        addTearDown(f.close);
        await f.complete('first', 'Successful earlier');
        final first = answers(f.a).last;
        await f.a.send('uncertain');
        await settle();
        f.http.token(1, 'Partial later');
        await settle();
        if (failure == 'cancel') {
          await f.a.stop();
        } else if (failure == 'EOF') {
          await f.http.streams[1].close();
        } else {
          f.http.frame(
            1,
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\nevent: error\ndata: {"message":"failed after stop"}\n\ndata: [DONE]\n\n',
          );
        }
        await settle();
        expect(answers(f.a).last.quietVisible, isFalse);
        expect(f.a.running, isFalse);
        if (failure != 'cancel') expect(f.a.error, isNotNull);
        await f.a.reloadTranscript();
        expect(answers(f.a).last, same(first));
        expect(text(f.a), isNot(contains('Partial later')));
        expect(f.http.posts, 2);
      },
    );
  }

  test(
    'REST stop and disposal are pane-owned while completed sibling replies retain identity',
    () async {
      final f = await Fixture.create();
      addTearDown(f.close);
      await f.complete('A first', 'A received');
      await f.complete('B first', 'B received', chat: f.b);
      final aReceived = answers(f.a).last;
      final bReceived = answers(f.b).last;
      await f.a.send('A active');
      await f.b.send('B active');
      await settle();
      await f.a.stop();
      expect(f.b.running, isTrue);
      expect(f.http.cancelled, isNot(contains(3)));
      await f.a.reloadTranscript();
      expect(answers(f.a).last, same(aReceived));
      f.disposeA();
      f.http.token(3, 'B next received');
      f.http.finish(3);
      await settle();
      await f.b.reloadTranscript();
      expect(text(f.b), containsAllInOrder(['B received', 'B next received']));
      expect(answers(f.b)[1], same(bReceived));
      expect(f.b.running, isFalse);
      expect(f.http.posts, 4);
    },
  );
}

class Fixture {
  Fixture(this.http, this.gateway, this.a, this.b);
  final Transport http;
  final NextGenGateway gateway;
  final NgChatController a;
  final NgChatController b;
  bool disposedA = false;
  static Future<Fixture> create() async {
    await SharedPreferences.getInstance();
    final transport = Transport();
    final gateway = NextGenGateway(
      SavedConnection(
        id: 'rest-retention',
        label: 'REST',
        host: '127.0.0.1',
        port: 9,
        apiKey: 'test-key',
      ),
      restHttpClient: transport,
    );
    final a = NgChatController(gateway, sessionId: 'a');
    final b = NgChatController(gateway, sessionId: 'b');
    await a.open();
    await b.open();
    return Fixture(transport, gateway, a, b);
  }

  Future<void> complete(
    String prompt,
    String answer, {
    NgChatController? chat,
  }) async {
    final target = chat ?? a;
    await target.send(prompt);
    await settle();
    final index = http.streams.length - 1;
    http.token(index, answer);
    http.finish(index);
    await settle();
    expect(target.running, isFalse);
    expect(answers(target).last.quietVisible, isTrue);
  }

  void disposeA() {
    if (!disposedA) {
      a.dispose();
    }
    disposedA = true;
  }

  Future<void> close() async {
    disposeA();
    b.dispose();
    gateway.dispose();
    await settle();
    for (final stream in http.streams) {
      if (!stream.isClosed) await stream.close();
    }
  }
}

class Transport extends http.BaseClient {
  List<Map<String, dynamic>> rows = previous;
  final streams = <StreamController<List<int>>>[];
  final cancelled = <int>{};
  int posts = 0;
  bool reject = false;
  Completer<List<Map<String, dynamic>>>? held;
  Completer<List<Map<String, dynamic>>> holdRead() => held = Completer();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.headers['Authorization'], 'Bearer test-key');
    if (request.method == 'GET') {
      final pending = held;
      held = null;
      final result = pending == null ? rows : await pending.future;
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'data': result}))),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    expect(request.url.path, '/v1/chat/completions');
    posts++;
    if (reject) {
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"error":{"message":"Refused later send"}}')),
        409,
      );
    }
    final index = streams.length;
    final stream = StreamController<List<int>>(
      onCancel: () => cancelled.add(index),
    );
    streams.add(stream);
    return http.StreamedResponse(
      stream.stream,
      200,
      headers: {'content-type': 'text/event-stream'},
    );
  }

  void frame(int index, String value) => streams[index].add(utf8.encode(value));
  void token(int index, String value) => frame(
    index,
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': value},
        },
      ],
    })}\n\n',
  );
  void tool(int index, String id, String status) => frame(
    index,
    'event: hermes.tool.progress\ndata: ${jsonEncode({'tool_id': id, 'name': 'terminal', 'status': status})}\n\n',
  );
  void finish(int index) => frame(
    index,
    'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
  );
}
