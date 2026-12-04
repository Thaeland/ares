import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_wire_chat.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': true}));

  testWidgets(
    'NextGen REST chat remains usable while bounded history hydration is pending',
    (tester) async {
      final client = _LargeRestClient()..holdNextHistory();
      final h = await _mountWhileOpening(tester, client);
      await _until(tester, () => client.historyRequests == 1);
      expect(client.historyUris.single.queryParameters, {
        'limit': '60',
        'order': 'latest',
      });
      expect(
        tester.widget<TextField>(find.byKey(ngD4Composer)).enabled ?? true,
        isTrue,
      );
      expect(find.byTooltip('Attach'), findsOneWidget);

      await tester.enterText(find.byKey(ngD4Composer), 'Prompt while loading');
      await tester.pump();
      await tester.tap(ngD4SendButton());
      await _until(tester, () => client.prompts.length == 1);
      client.finishPost(0, 'Fresh reply');
      await pumpNgD4(tester);
      expect(_texts(h.chat), ['Prompt while loading', 'Fresh reply']);

      client.releaseHistory([
        {'id': 1, 'role': 'assistant', 'content': 'Existing transcript row'},
      ]);
      await h.opening;
      await pumpNgD4(tester);

      // A late opening page is older authority. It may add its saved row but
      // must not erase the accepted live turn that completed meanwhile.
      expect(_texts(h.chat), [
        'Existing transcript row',
        'Prompt while loading',
        'Fresh reply',
      ]);
      expect(client.prompts, ['Prompt while loading']);
    },
  );

  testWidgets(
    'failed NextGen REST send restores pending history and original draft',
    (tester) async {
      final client = _LargeRestClient()..holdNextHistory();
      final h = await _mountWhileOpening(tester, client);
      await _until(tester, () => client.historyRequests == 1);
      await tester.enterText(find.byKey(ngD4Composer), 'Keep this draft');
      await tester.pump();
      await tester.tap(ngD4SendButton());
      await _until(tester, () => client.prompts.length == 1);
      client.releaseHistory([
        {'id': 1, 'role': 'assistant', 'content': 'Existing transcript row'},
      ]);
      await h.opening;
      client.failPost(0, 'submit rejected');
      await pumpNgD4(tester);

      expect(client.prompts, ['Keep this draft']);
      expect(h.chat.running, isFalse);
      expect(find.text('Existing transcript row'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(ngD4Composer)).controller!.text,
        'Keep this draft',
      );
    },
  );

  testWidgets(
    'a newer NextGen turn prevents an older deferred reload from replacing it',
    (tester) async {
      final client = _LargeRestClient(
        initialHistory: const [
          {'id': 1, 'role': 'assistant', 'content': 'Existing transcript row'},
        ],
      );
      final h = await _mountOpened(tester, client);

      await _send(tester, 'First turn');
      await _until(tester, () => client.prompts.length == 1);
      client.finishPost(0, 'First reply');
      await pumpNgD4(tester);

      client.holdNextHistory();
      final deferred = h.chat.reloadTranscript();
      await _until(tester, () => client.historyRequests == 2);
      await _send(tester, 'Second turn');
      await _until(tester, () => client.prompts.length == 2);
      client.finishPost(1, 'Second reply');
      await pumpNgD4(tester);

      client.releaseHistory([
        {'id': 1, 'role': 'assistant', 'content': 'Existing transcript row'},
        {'id': 2, 'role': 'user', 'content': 'First turn'},
        {'id': 3, 'role': 'assistant', 'content': 'First reply'},
        {'id': 4, 'role': 'assistant', 'content': 'Pre-second-turn snapshot'},
      ]);
      await deferred;
      await pumpNgD4(tester);

      expect(_texts(h.chat), [
        'Existing transcript row',
        'First turn',
        'First reply',
        'Second turn',
        'Second reply',
      ]);
      expect(find.text('Pre-second-turn snapshot'), findsNothing);
      expect(client.prompts, ['First turn', 'Second turn']);
    },
  );

  testWidgets('stopping a NextGen REST turn releases its deferred reload', (
    tester,
  ) async {
    final client = _LargeRestClient(
      initialHistory: const [
        {'id': 1, 'role': 'assistant', 'content': 'Existing transcript row'},
      ],
    );
    final h = await _mountOpened(tester, client);
    await _send(tester, 'Stop this turn');
    await _until(tester, () => client.prompts.length == 1);
    client.holdNextHistory();
    final refresh = h.chat.reloadTranscript();
    await _until(tester, () => client.historyRequests == 2);

    await tester.tap(ngD4StopButton());
    await pumpNgD4(tester);
    client.releaseHistory([
      {'id': 1, 'role': 'assistant', 'content': 'Existing transcript row'},
    ]);
    await refresh;
    await pumpNgD4(tester);

    expect(h.chat.running, isFalse);
    expect(ngD4StopButton(), findsNothing);
    expect(find.text('Existing transcript row'), findsOneWidget);
    expect(client.prompts, ['Stop this turn']);
    expect(client.cancelled, 1);
  });
}

final _connection = SavedConnection(
  id: 'large-session-fixture',
  label: 'Large session fixture',
  host: 'large-session.fixture',
  port: 8642,
  apiKey: 'fixture-key',
);

class _OpeningHarness extends NgD4ChatHarness {
  _OpeningHarness({
    required super.gateway,
    required super.chat,
    required this.opening,
  });
  final Future<void> opening;
}

Future<_OpeningHarness> _mountWhileOpening(
  WidgetTester tester,
  _LargeRestClient client,
) async {
  final gateway = NextGenGateway(_connection, restHttpClient: client);
  final chat = NgChatController(
    gateway,
    sessionId: 'stored-large-session',
    title: 'Large chat',
  );
  final opening = chat.open();
  final h = _OpeningHarness(gateway: gateway, chat: chat, opening: opening);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await client.closeFixture();
    h.dispose();
    await tester.pump();
  });
  await h.remount(tester);
  return h;
}

Future<_OpeningHarness> _mountOpened(
  WidgetTester tester,
  _LargeRestClient client,
) async {
  final h = await _mountWhileOpening(tester, client);
  await h.opening;
  await pumpNgD4(tester);
  return h;
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(ngD4Composer), text);
  await tester.pump();
  await tester.tap(ngD4SendButton());
  await pumpNgD4(tester);
}

List<String> _texts(NgChatController chat) => [
  for (final item in chat.items)
    if (item is NgUserItem)
      item.text
    else if (item is NgAssistantItem)
      item.text,
];

Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 80 && !done(); i++) {
    await pumpNgD4(tester, frames: 1);
  }
  await tester.pump();
  expect(done(), isTrue);
}

class _LargeRestClient extends http.BaseClient {
  _LargeRestClient({this.initialHistory = const []});

  final List<Map<String, dynamic>> initialHistory;
  final historyUris = <Uri>[];
  final prompts = <String>[];
  final posts = <StreamController<List<int>>>[];
  Completer<List<Map<String, dynamic>>>? _heldHistory;
  int historyRequests = 0;
  int cancelled = 0;

  void holdNextHistory() {
    _heldHistory = Completer<List<Map<String, dynamic>>>();
  }

  void releaseHistory(List<Map<String, dynamic>> rows) {
    final held = _heldHistory;
    if (held != null && !held.isCompleted) held.complete(rows);
    _heldHistory = null;
  }

  void finishPost(int index, String text) {
    posts[index]
      ..add(
        utf8.encode(
          'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': text},
              },
            ],
          })}\n\ndata: [DONE]\n\n',
        ),
      )
      ..close();
  }

  void failPost(int index, String message) {
    posts[index]
      ..addError(http.ClientException(message))
      ..close();
  }

  Future<void> closeFixture() async {
    for (final post in posts) {
      if (!post.isClosed) {
        post
          ..add(utf8.encode('data: [DONE]\n\n'))
          ..close();
      }
    }
    releaseHistory(initialHistory);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.headers['Authorization'], 'Bearer fixture-key');
    if (request.method == 'GET' && request.url.path.endsWith('/messages')) {
      historyRequests++;
      historyUris.add(request.url);
      final held = _heldHistory;
      final rows = held == null ? initialHistory : await held.future;
      return _json({'data': rows});
    }
    if (request.method == 'POST' &&
        request.url.path == '/v1/chat/completions') {
      final body = jsonDecode(await request.finalize().bytesToString()) as Map;
      final messages = body['messages'] as List;
      prompts.add((messages.last as Map)['content'] as String);
      late final StreamController<List<int>> stream;
      stream = StreamController<List<int>>(
        onCancel: () {
          cancelled++;
          if (!stream.isClosed) stream.close();
        },
      );
      posts.add(stream);
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    return _json({'data': const []});
  }

  http.StreamedResponse _json(Map<String, dynamic> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        200,
        headers: {'content-type': 'application/json'},
      );
}
