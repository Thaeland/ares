import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_recorder.dart';
import 'support/ng_migration_d2_chat.dart';
import 'support/ng_migration_d2_chat_chat.dart';

const _session = Session(
  id: 'listed-tip',
  title: 'Original title',
  model: 'test-model',
  source: 'api_server',
  messageCount: 2,
  isActive: false,
  preview: 'Keep this preview',
  startedAt: 10,
  endedAt: 20,
  lastActive: 19,
  pinned: true,
  lineageRootId: 'root',
  archived: true,
);

ApiClient _client(Future<http.Response> Function(http.Request) handler) =>
    ApiClient(
      baseUrl: 'https://fixture:8642',
      pathPrefix: '/profile/mobile',
      apiKey: 'test-key',
      httpClient: MockClient(handler),
    );

http.Response _saved(String id, String title) => http.Response(
  jsonEncode({
    'object': 'hermes.session',
    'session': {'id': id, 'title': title},
  }),
  200,
  headers: {'content-type': 'application/json'},
);

Future<NgChatController> _mountChat(
  WidgetTester tester,
  ApiClient client, {
  String? storedId,
  Session session = _session,
}) async {
  final gateway = NgMigrationD2ApiGateway(
    SavedConnection(
      id: 'rename-test',
      label: 'Test',
      host: 'fixture',
      port: 8642,
      apiKey: 'test-key',
    ),
    client,
  );
  final chat = NgChatController(
    gateway,
    sessionId: storedId ?? session.id,
    title: session.title,
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    chat.dispose();
    gateway.dispose();
    client.close();
  });
  await chat.open();
  await mountD2Chat(tester, chat, recorder: FakeRecorder());
  return chat;
}

Finder _title() => find.descendant(
  of: find.byType(AppBar),
  matching: find.text('Original title'),
);
Finder _name() => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextField),
);
Future<void> _openRename(WidgetTester tester) async {
  await tester.tap(_title());
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  test('withTitle changes only the title, retaining all session metadata', () {
    final renamed = _session.withTitle('New title');
    expect(renamed.title, 'New title');
    expect(renamed.id, _session.id);
    expect(renamed.model, _session.model);
    expect(renamed.source, _session.source);
    expect(renamed.messageCount, _session.messageCount);
    expect(renamed.isActive, _session.isActive);
    expect(renamed.preview, _session.preview);
    expect(renamed.startedAt, _session.startedAt);
    expect(renamed.endedAt, _session.endedAt);
    expect(renamed.lastActive, _session.lastActive);
    expect(renamed.pinned, _session.pinned);
    expect(renamed.lineageRootId, _session.lineageRootId);
    expect(renamed.archived, _session.archived);
    expect(renamed.isLocalDraft, _session.isLocalDraft);
  });

  test(
    'rename PATCH uses Bearer auth, prefix, encoded ID and title only',
    () async {
      final client = _client((request) async {
        expectSync(request.method, 'PATCH');
        expectSync(
          request.url.toString(),
          'https://fixture:8642/profile/mobile/api/sessions/chat%2F%23%20one',
        );
        expectSync(request.headers['authorization'], 'Bearer test-key');
        expectSync(jsonDecode(request.body), {'title': 'A new title'});
        return _saved('chat/# one', 'Server-normalised title');
      });
      addTearDown(client.close);
      expect(
        await client.renameSession(
          sessionId: 'chat/# one',
          title: '  A new title  ',
        ),
        'Server-normalised title',
      );
    },
  );

  test('rename rejects blank names before any request', () async {
    var requests = 0;
    final client = _client((_) async {
      requests++;
      return _saved('id', '');
    });
    addTearDown(client.close);
    await expectLater(
      client.renameSession(sessionId: 'id', title: '   '),
      throwsArgumentError,
    );
    expect(requests, 0);
  });

  for (final status in [400, 401, 404, 405, 500]) {
    test('rename surfaces HTTP $status without pretending it saved', () async {
      final client = _client(
        (_) async => http.Response('Rejected title', status),
      );
      addTearDown(client.close);
      await expectLater(
        client.renameSession(sessionId: 'id', title: 'Changed'),
        throwsA(
          predicate((error) => error.toString().contains('HTTP $status')),
        ),
      );
    });
  }

  for (final body in [
    '{}',
    '{"session":{"id":"other","title":"Wrong session"}}',
    '{"session":{"id":"id"}}',
  ]) {
    test('rename rejects an invalid acknowledgement: $body', () async {
      final client = _client((_) async => http.Response(body, 200));
      addTearDown(client.close);
      await expectLater(
        client.renameSession(sessionId: 'id', title: 'Changed'),
        throwsFormatException,
      );
    });
  }

  for (final storedId in <String?>[null, 'durable-id']) {
    testWidgets('open chat renames the stored identity ($storedId)', (
      tester,
    ) async {
      final writes = <http.Request>[];
      final client = _client((request) async {
        if (request.method == 'PATCH') {
          writes.add(request);
          return _saved(storedId ?? _session.id, 'Confirmed title');
        }
        return http.Response('{"data":[]}', 200);
      });
      await _mountChat(tester, client, storedId: storedId);
      await tester.enterText(find.byType(TextField), 'Unsent composer draft');
      await _openRename(tester);
      expect(find.text('Rename chat'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Original title'), findsOneWidget);
      await tester.enterText(_name(), '  New name  ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpD2RenameDismissal(tester);
      expect(writes, hasLength(1));
      expect(writes.single.url.pathSegments.last, storedId ?? _session.id);
      expect(jsonDecode(writes.single.body), {'title': 'New name'});
      expect(find.text('Confirmed title'), findsOneWidget);
      expect(find.text('Unsent composer draft'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('cancel, blank and unchanged names never write', (tester) async {
    var writes = 0;
    final client = _client((request) async {
      if (request.method == 'PATCH') writes++;
      return http.Response('{"data":[]}', 200);
    });
    await _mountChat(tester, client);
    await _openRename(tester);
    await tester.enterText(_name(), 'Discarded');
    await tester.tap(find.text('Cancel'));
    await pumpD2RenameDismissal(tester);
    await _openRename(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpD2RenameDismissal(tester);
    await _openRename(tester);
    await tester.enterText(_name(), '   ');
    await tester.pump();
    // Blank submission must never mutate the server.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpD2RenameDismissal(tester);
    expect(writes, 0);
    expect(find.text('Original title'), findsOneWidget);
  });

  testWidgets(
    'failed rename keeps the old title and surfaces the server error',
    (tester) async {
      final client = _client(
        (request) async => request.method == 'PATCH'
            ? http.Response('Title already exists', 400)
            : http.Response('{"data":[]}', 200),
      );
      await _mountChat(tester, client);
      await _openRename(tester);
      await tester.enterText(_name(), 'Duplicate name');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpD2RenameDismissal(tester);
      expect(find.text('Original title'), findsOneWidget);
      expect(find.textContaining("Couldn't rename:"), findsOneWidget);
      expect(find.textContaining('Title already exists'), findsOneWidget);
    },
  );

  testWidgets('pending rename is single-flight and safe after route disposal', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    addTearDown(() {
      if (!response.isCompleted) {
        response.complete(_saved(_session.id, 'New title'));
      }
    });
    var writes = 0;
    final client = _client((request) async {
      if (request.method == 'PATCH') {
        writes++;
        return response.future;
      }
      return http.Response('{"data":[]}', 200);
    });
    await _mountChat(tester, client);
    await _openRename(tester);
    await tester.enterText(_name(), 'New title');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpD2RenameDismissal(tester);
    expect(writes, 1);
    // A stale title tap must not start a second rename while the save owns it.
    await tester.tap(_title());
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    response.complete(_saved(_session.id, 'New title'));
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(tester.takeException(), isNull);
  });

  // Independent probes keep downstream contracts runnable even when the real
  // dialog's exit lifecycle fails. They supplement all original UI/API checks.
  testWidgets('blank rename is disabled and keyboard submission stays open', (
    tester,
  ) async {
    var writes = 0;
    final client = _client((request) async {
      if (request.method == 'PATCH') writes++;
      return http.Response('{"data":[]}', 200);
    });
    await _mountChat(tester, client);
    await _openRename(tester);
    await tester.enterText(_name(), '   ');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNull,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpD2RenameDismissal(tester);
    expect(find.text('Rename chat'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await pumpD2RenameDismissal(tester);
    expect(writes, 0);
    expect(find.text('Original title'), findsOneWidget);
  });

  testWidgets('real controller unchanged rename never writes', (tester) async {
    final writes = <http.Request>[];
    final client = _client((request) async {
      if (request.method == 'PATCH') {
        writes.add(request);
        return _saved(_session.id, 'Original title');
      }
      return http.Response('{"data":[]}', 200);
    });
    final chat = await _mountChat(tester, client);
    await chat.rename('  Original title  ');
    await pumpD2Chat(tester);
    expect(writes, isEmpty);
    expect(chat.title, 'Original title');
    expect(find.text('Original title'), findsOneWidget);
  });

  testWidgets('real controller rename has one pending wire mutation', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    final writes = <http.Request>[];
    final client = _client((request) async {
      if (request.method == 'PATCH') {
        writes.add(request);
        expectSync(request.url.pathSegments.last, _session.id);
        expectSync(request.headers['authorization'], 'Bearer test-key');
        return response.future;
      }
      return http.Response('{"data":[]}', 200);
    });
    final chat = await _mountChat(tester, client);
    await tester.enterText(find.byType(TextField), 'Unsent composer draft');
    final first = chat.rename('New title');
    Future<void>? second;
    try {
      await pumpD2Chat(tester);
      expect(writes, hasLength(1));
      expect(jsonDecode(writes.single.body), {'title': 'New title'});
      expect(chat.title, 'Original title');
      second = chat.rename('Competing title');
      await pumpD2Chat(tester);
      expect(writes, hasLength(1), reason: 'pending rename owns the mutation');
    } finally {
      response.complete(_saved(_session.id, 'Confirmed title'));
      await first;
      if (second != null) await second;
    }
    await pumpD2Chat(tester);
    expect(chat.title, 'Confirmed title');
    expect(find.text('Confirmed title'), findsOneWidget);
    expect(find.text('Unsent composer draft'), findsOneWidget);
    expect(writes, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('real controller rename completes safely after route disposal', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    final writes = <http.Request>[];
    final client = _client((request) async {
      if (request.method == 'PATCH') {
        writes.add(request);
        return response.future;
      }
      return http.Response('{"data":[]}', 200);
    });
    final chat = await _mountChat(tester, client);
    final saving = chat.rename('New title');
    try {
      await pumpD2Chat(tester);
      expect(writes, hasLength(1));
      expect(jsonDecode(writes.single.body), {'title': 'New title'});
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      response.complete(_saved(_session.id, 'New title'));
      await saving;
    }
    await pumpD2Chat(tester);
    expect(writes, hasLength(1));
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
