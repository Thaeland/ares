import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'ng_rest_reply_retention_test.dart' as rest;

List<Map<String, dynamic>> _window(int first, String label) => [
  for (var turn = 0; turn < 30; turn++) ...[
    rest.row(first + turn * 2, 'user', '$label question $turn'),
    rest.row(first + turn * 2 + 1, 'assistant', '$label answer $turn', {
      'status': 'completed',
    }),
  ],
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'REST held-offset older read rejects ABA ownership despite equal window accounting',
    () async {
      final f = await _fixture();
      addTearDown(f.close);
      final wire = f.http as _OlderTransport;
      wire.rows = _window(101, 'Original');
      await f.a.reloadTranscript();
      expect(f.a.hasOlder, isTrue);
      await f.complete('Original prompt', 'Original received');

      final held = wire.holdOlder();
      final oldRead = f.a.loadOlder();
      await wire.olderStarted!.future.timeout(const Duration(seconds: 5));
      final oldRequest = wire.reads.last;
      expect(oldRequest.path, '/api/sessions/a/messages');
      expect(oldRequest.queryParameters['offset'], '60');
      expect(f.a.loadingOlder, isTrue);

      f.a.storedId = 'b';
      f.a.storedId = 'a';
      wire.rows = _window(201, 'Replacement');
      await f.a.reloadTranscript();
      expect(wire.reads.last.queryParameters['offset'], isNull);
      expect(f.a.hasOlder, isTrue);
      await f.complete('Replacement prompt', 'Replacement received');
      final replacement = List<NgItem>.of(f.a.items);
      final received = rest.answers(f.a).last;

      held.complete([
        rest.row(1, 'user', 'Obsolete old-owner question'),
        rest.row(2, 'assistant', 'Obsolete old-owner answer', {
          'status': 'completed',
        }),
      ]);
      await oldRead;
      expect(
        f.a.items,
        orderedEquals(replacement),
        reason:
            'a stale older page must not prepend into the replacement owner',
      );
      expect(
        f.a.hasOlder,
        isTrue,
        reason: 'stale pagination cannot close paging',
      );
      expect(f.a.loadingOlder, isFalse);
      expect(rest.answers(f.a).last, same(received));
      expect(rest.text(f.a), isNot(contains('Original received')));

      // Matching physical offsets prove both windows still have 60 raw rows
      // and zero paging shift; the old string/count/shift guards cannot help.
      final retry = wire.holdOlder();
      final retryRead = f.a.loadOlder();
      await wire.olderStarted!.future.timeout(const Duration(seconds: 5));
      expect(wire.reads.last.queryParameters['offset'], '60');
      retry.complete([
        rest.row(191, 'user', 'Replacement older question'),
        rest.row(192, 'assistant', 'Replacement older answer', {
          'status': 'completed',
        }),
      ]);
      await retryRead;
      expect(rest.text(f.a).first, 'Replacement older answer');
      expect(rest.answers(f.a).last, same(received));
      expect(f.a.items.skip(2), orderedEquals(replacement));
      expect(f.a.hasOlder, isFalse);
      expect(wire.posts, 2, reason: 'history must never replay either prompt');
    },
  );

  test(
    'REST held-offset older read accepts unchanged owner and preserves received identity',
    () async {
      final f = await _fixture();
      addTearDown(f.close);
      final wire = f.http as _OlderTransport;
      wire.rows = _window(101, 'Current');
      await f.a.reloadTranscript();
      await f.complete('Current prompt', 'Current received');
      final current = List<NgItem>.of(f.a.items);
      final received = rest.answers(f.a).last;
      final held = wire.holdOlder();
      final read = f.a.loadOlder();
      await wire.olderStarted!.future.timeout(const Duration(seconds: 5));
      expect(wire.reads.last.queryParameters['offset'], '60');
      held.complete([
        rest.row(91, 'user', 'Current older question'),
        rest.row(92, 'assistant', 'Current older answer', {
          'status': 'completed',
        }),
      ]);
      await read;
      expect(rest.text(f.a).first, 'Current older answer');
      expect(f.a.items.skip(2), orderedEquals(current));
      expect(rest.answers(f.a).last, same(received));
      expect(f.a.hasOlder, isFalse);
      expect(f.a.loadingOlder, isFalse);
      expect(wire.posts, 1);
    },
  );
}

Future<rest.Fixture> _fixture() async {
  await SharedPreferences.getInstance();
  final wire = _OlderTransport();
  final gateway = NextGenGateway(
    SavedConnection(
      id: 'rest-older-read',
      label: 'REST',
      host: '127.0.0.1',
      port: 9,
      apiKey: 'test-key',
    ),
    restHttpClient: wire,
  );
  final a = NgChatController(gateway, sessionId: 'a');
  final b = NgChatController(gateway, sessionId: 'b');
  await a.open();
  await b.open();
  return rest.Fixture(wire, gateway, a, b);
}

class _OlderTransport extends rest.Transport {
  final reads = <Uri>[];
  Completer<List<Map<String, dynamic>>>? _older;
  Completer<void>? olderStarted;

  Completer<List<Map<String, dynamic>>> holdOlder() {
    expect(_older, isNull);
    olderStarted = Completer();
    return _older = Completer();
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'GET') {
      reads.add(request.url);
      final offset = int.tryParse(
        request.url.queryParameters['offset'] ?? '0',
      )!;
      if (offset > 0 && _older != null) {
        expect(request.headers['Authorization'], 'Bearer test-key');
        expect(request.url.queryParameters['order'], 'latest');
        expect(request.url.queryParameters['limit'], '60');
        final held = _older!;
        _older = null;
        olderStarted!.complete();
        final page = await held.future;
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'data': page}))),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
    }
    return super.send(request);
  }
}
