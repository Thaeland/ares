import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d5_chat.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

Map<String, dynamic> _row(int id, String text) => {
  'id': id,
  'role': 'assistant',
  'content': text,
};
http.Response _page(List<Map<String, dynamic>> rows) =>
    http.Response(jsonEncode({'data': rows}), 200);
List<String> _texts(NgChatController c) =>
    c.items.whereType<NgAssistantItem>().map((i) => i.text).toList();

class _Reads {
  final calls = <Uri>[];
  int completed = 0;
  Future<http.Response> Function(http.Request)? answer;
  List<Map<String, dynamic>> rows = [_row(100, 'Old answer')];
  late final client = MockClient((r) async {
    if (!r.url.path.endsWith('/messages')) return _page([]);
    calls.add(r.url);
    try {
      return answer == null ? _page(rows) : await answer!(r);
    } finally {
      completed++;
    }
  });
}

Future<Object?> _reload(NgChatController c) async {
  try {
    await c.reloadTranscript();
    return null;
  } catch (e) {
    return e;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    mockChatImageRecovery();
  });
  // NextGen has no Classic Refresh menu: use its real public reload boundary.
  for (final result in [
    'appended',
    'empty',
    'lower',
    'unidentified',
    'failed',
  ]) {
    for (final oldFails in [false, true]) {
      testWidgets('READ actual NextGen reload $result oldFails=$oldFails', (
        tester,
      ) async {
        final wire = _Reads();
        final f = await NgD5ChatFixture.mount(tester, rest: wire.client);
        await f.chat.reloadTranscript();
        expect(_texts(f.chat), ['Old answer']);
        final held = Completer<http.Response>();
        var requests = 0;
        wire.answer = (_) async {
          requests++;
          if (requests == 1) return held.future;
          if (result == 'failed') return http.Response('offline', 503);
          return _page(switch (result) {
            'empty' => <Map<String, dynamic>>[],
            'lower' => [_row(1, 'Compressed latest')],
            'unidentified' => [
              {'role': 'assistant', 'content': 'No durable ID'},
            ],
            _ => [_row(100, 'Old answer'), _row(103, 'New latest')],
          });
        };
        final old = _reload(f.chat);
        await pumpNgD5(tester);
        expect(requests, 1);
        final fresh = await _reload(f.chat);
        expect(requests, 2);
        final accepted = _texts(f.chat);
        expect(fresh, result == 'failed' ? isNotNull : isNull);
        held.complete(
          oldFails
              ? http.Response('obsolete failure', 503)
              : _page([_row(101, 'Held obsolete snapshot')]),
        );
        await old;
        await pumpNgD5(tester);
        expect(wire.completed, wire.calls.length);
        expect(
          _texts(f.chat),
          result == 'failed' && !oldFails
              ? ['Held obsolete snapshot']
              : accepted,
          reason: 'only an accepted later read supersedes an older success',
        );
        if (result != 'failed') {
          expect(
            find.text('Held obsolete snapshot', findRichText: true),
            findsNothing,
          );
        }
        expect(f.chat.loadingHistory, isFalse);
      });
    }
  }
  for (final oldFails in [false, true]) {
    testWidgets('READ deferred reload supersession oldFails=$oldFails', (
      tester,
    ) async {
      final wire = _Reads();
      final f = await NgD5ChatFixture.mount(tester, rest: wire.client);
      final first = Completer<http.Response>();
      final deferred = Completer<http.Response>();
      var n = 0;
      wire.answer = (_) async {
        n++;
        if (n == 1) return first.future;
        if (n == 2) return deferred.future;
        return _page([_row(103, 'Deferred newer success')]);
      };
      final initial = _reload(f.chat);
      await pumpNgD5(tester);
      expect(n, 1);
      first.complete(_page([_row(100, 'Initial')]));
      await initial;
      final old = _reload(f.chat);
      await pumpNgD5(tester);
      expect(n, 2);
      await _reload(f.chat);
      final latest = _texts(f.chat);
      deferred.complete(
        oldFails
            ? http.Response('old error', 503)
            : _page([_row(101, 'Deferred obsolete snapshot')]),
      );
      await old;
      await pumpNgD5(tester);
      expect(n, 3);
      expect(_texts(f.chat), latest);
    });
    testWidgets(
      'READ physical start accepts older success after newer failure oldFails=$oldFails',
      (tester) async {
        final wire = _Reads();
        final f = await NgD5ChatFixture.mount(tester, rest: wire.client);
        await f.chat.reloadTranscript();
        final held = Completer<http.Response>();
        var n = 0;
        wire.answer = (_) async {
          n++;
          return n == 1 ? held.future : http.Response('later failure', 503);
        };
        final old = _reload(f.chat);
        await pumpNgD5(tester);
        expect(n, 1);
        expect(await _reload(f.chat), isNotNull);
        held.complete(
          oldFails
              ? http.Response('older failure', 503)
              : _page([_row(101, 'Still owned older success')]),
        );
        await old;
        await pumpNgD5(tester);
        expect(_texts(f.chat), [
          oldFails ? 'Old answer' : 'Still owned older success',
        ]);
      },
    );
  }
  for (final boundary in [
    'close',
    'binding',
    'redirect',
    'admission',
    'dispose',
    'account',
    'route-session',
  ]) {
    for (final fails in [false, true]) {
      testWidgets(
        'READ actual held NextGen reload fenced by $boundary fails=$fails',
        (tester) async {
          final wire = _Reads();
          final f = await NgD5ChatFixture.mount(tester, rest: wire.client);
          await f.chat.reloadTranscript();
          final held = Completer<http.Response>();
          var entered = false;
          wire.answer = (_) {
            entered = true;
            return held.future;
          };
          final old = _reload(f.chat);
          await pumpNgD5(tester);
          expect(entered, isTrue);
          switch (boundary) {
            case 'close':
              f.gateway.draftPresentation.close();
            case 'dispose':
              await tester.pumpWidget(const SizedBox.shrink());
              f.disposeChat();
            case 'binding':
              f.chat.storedId = 'bound';
            case 'redirect':
              f.chat.runtimeId = 'replacement-runtime';
              f.chat.storedId = 'redirected';
            case 'admission':
              await f.chat.send('New admission');
            case 'account':
              final lease = ConnectionMutationBarrier.begin([
                f.gateway.connection.id,
              ]);
              lease.release();
            case 'route-session':
              await tester.pumpWidget(const SizedBox.shrink());
              f.disposeChat();
              await NgD5ChatFixture.mount(
                tester,
                id: 'replacement',
                sessionId: 'different',
              );
          }
          held.complete(
            fails
                ? http.Response('departed failure', 503)
                : _page([_row(300, 'Departed read must not appear')]),
          );
          await old;
          await pumpNgD5(tester);
          expect(
            _texts(f.chat),
            isNot(contains('Departed read must not appear')),
          );
          expect(
            find.text('Departed read must not appear', findRichText: true),
            findsNothing,
          );
        },
      );
    }
  }
  for (final fails in [false, true]) {
    testWidgets('READ received SSE history versus retained reload fails=$fails', (
      tester,
    ) async {
      final bytes = StreamController<List<int>>();
      final held = Completer<http.Response>();
      var gets = 0;
      final client = _SseReads(bytes, (_) {
        gets++;
        return held.future;
      });
      final f = await NgD5ChatFixture.mount(tester, rest: client);
      await f.chat.send('REST prompt');
      await pumpNgD5(tester);
      expect(client.posts, 1);
      final old = _reload(f.chat);
      await pumpNgD5(tester);
      expect(gets, 1);
      bytes.add(
        utf8.encode(
          'data: {"choices":[{"delta":{"content":"REST wire reply"}}]}\n\ndata: [DONE]\n\n',
        ),
      );
      await pumpNgD5(tester);
      held.complete(
        fails
            ? http.Response('offline', 503)
            : _page([_row(101, 'Obsolete REST completion')]),
      );
      await old;
      await pumpNgD5(tester);
      expect(_texts(f.chat), contains('REST wire reply'));
      expect(_texts(f.chat), isNot(contains('Obsolete REST completion')));
      expect(f.chat.running, isFalse);
      expect(
        f.chat.items.whereType<NgUserItem>().map((i) => i.text),
        contains('REST prompt'),
      );
      await tester.enterText(find.byKey(ngD5Composer), 'Next REST prompt');
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
            )
            .onPressed,
        isNotNull,
      );
      unawaited(bytes.close());
    });
  }
  testWidgets(
    'READ reentrant accepted callback cannot apply obsolete route window',
    (tester) async {
      final wire = _Reads();
      final f = await NgD5ChatFixture.mount(tester, rest: wire.client);
      var armed = true;
      void redirect() {
        if (armed) {
          armed = false;
          f.chat.debugApplyHistory([_row(200, 'Reentrant newer success')]);
        }
      }

      f.chat.addListener(redirect);
      await _reload(f.chat);
      await pumpNgD5(tester);
      f.chat.removeListener(redirect);
      expect(_texts(f.chat), ['Reentrant newer success']);
      expect(find.text('Old answer', findRichText: true), findsNothing);
    },
  );
  testWidgets(
    'READ cold multi-page batch preserves initial user and older reply',
    (tester) async {
      final wire = _Reads();
      final f = await NgD5ChatFixture.mount(tester, rest: wire.client);
      wire.answer = (request) async {
        final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
        return _page(
          offset == 0
              ? [
                  for (var i = 3; i <= 62; i++)
                    {'id': i, 'role': 'tool', 'content': 'tool context'},
                ]
              : [
                  {'id': 1, 'role': 'user', 'content': 'Older user'},
                  _row(2, 'Older answer'),
                ],
        );
      };
      await f.chat.open();
      await pumpNgD5(tester);
      expect(wire.calls.map((u) => u.queryParameters['offset'] ?? '0'), [
        '0',
        '60',
      ]);
      expect(_texts(f.chat), contains('Older answer'));
      expect(
        f.chat.items.whereType<NgUserItem>().map((i) => i.text),
        contains('Older user'),
      );
    },
  );
  for (final supersede in [false, true]) {
    testWidgets(
      'READ actual older paging preserves cursor supersede=$supersede',
      (tester) async {
        final wire = _Reads();
        final f = await NgD5ChatFixture.mount(tester, rest: wire.client);
        wire.rows = [
          for (var i = 101; i <= 160; i++)
            {
              'id': i,
              'role': i.isOdd ? 'user' : 'assistant',
              'content': 'Page row $i',
            },
        ];
        await f.chat.reloadTranscript();
        expect(f.chat.hasOlder, isTrue);
        final held = Completer<http.Response>();
        wire.answer = (_) => held.future;
        final old = f.chat.loadOlder();
        await pumpNgD5(tester);
        expect(wire.calls.last.queryParameters['offset'], '60');
        if (supersede) {
          f.chat.debugApplyHistory([_row(400, 'Replacement window')]);
        }
        held.complete(_page([_row(100, 'Older answer')]));
        await old;
        await pumpNgD5(tester);
        expect(
          _texts(f.chat),
          supersede ? ['Replacement window'] : contains('Older answer'),
        );
        expect(f.chat.loadingOlder, isFalse);
      },
    );
  }
}

class _SseReads extends http.BaseClient {
  _SseReads(this.bytes, this.readHistory);
  final StreamController<List<int>> bytes;
  final Future<http.Response> Function(http.BaseRequest) readHistory;
  int posts = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) async {
    if (r.method == 'POST') {
      posts++;
      await r.finalize().drain<void>();
      return http.StreamedResponse(
        bytes.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    if (r.url.path.endsWith('/messages')) {
      final response = await readHistory(r);
      return http.StreamedResponse(
        Stream.value(response.bodyBytes),
        response.statusCode,
      );
    }
    return http.StreamedResponse(Stream.value(utf8.encode('{"data":[]}')), 200);
  }
}
