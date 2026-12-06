import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/fifo_shared_preferences.dart';
import 'support/ng_migration_d4_draft_chat.dart';

const _sessionId = 'draft-session';
const _fieldKey = ValueKey('ng-composer-field');

class _DraftServer extends http.BaseClient {
  _DraftServer({this.rejectSend = false, this.failRefresh = false});

  final bool rejectSend;
  final bool failRefresh;
  int messageReads = 0;
  final requests = <http.BaseRequest>[];
  final postBodies = <Map<String, dynamic>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    expect(request.headers['Authorization'], 'Bearer fixture-key');
    if (request.method == 'GET') {
      messageReads++;
      if (failRefresh && messageReads > 1) {
        throw http.ClientException('history refresh failed', request.url);
      }
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"data":[]}')),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    expect(request.url.path, '/v1/chat/completions');
    expect(request.headers['X-Hermes-Session-Id'], _sessionId);
    postBodies.add(
      jsonDecode(await request.finalize().bytesToString())
          as Map<String, dynamic>,
    );
    if (rejectSend) {
      throw http.ClientException('connection refused', request.url);
    }
    return http.StreamedResponse(
      Stream.value(
        utf8.encode(
          'data: {"choices":[{"delta":{"content":"accepted reply"}}]}\n\n'
          'data: [DONE]\n\n',
        ),
      ),
      200,
      headers: {'content-type': 'text/event-stream'},
    );
  }
}

Finder get _composer => find.byKey(_fieldKey);

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int frames = 24,
}) async {
  for (var i = 0; i < frames && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  expect(done(), isTrue, reason: 'bounded wait did not observe the REST call');
}

void _expectSinglePrompt(_DraftServer server, String text) {
  expect(
    server.requests.where((request) => request.method == 'POST'),
    hasLength(1),
  );
  expect(server.postBodies, hasLength(1));
  final body = server.postBodies.single;
  expect(body['stream'], isTrue);
  final message = Map<String, dynamic>.from(
    (body['messages'] as List).last as Map,
  );
  message['content'] = AndroidPromptContext.userText(message['content']);
  expect(message, {'role': 'user', 'content': text});
}

Future<NgMigrationD4DraftChat> _mount(
  WidgetTester tester, {
  required _DraftServer server,
  String? initialText,
  String host = 'draft.fixture',
}) async {
  final fixture = await NgMigrationD4DraftChat.create(
    client: server,
    connection: ngMigrationD4RestConnection(host: host),
    sessionId: _sessionId,
    initialText: initialText,
  );
  await fixture.mount(tester);
  addTearDown(() async {
    await fixture.unmount(tester);
    fixture.dispose();
  });
  return fixture;
}

Future<void> _seedDraft(WidgetTester tester, String text) async {
  final fixture = await NgMigrationD4DraftChat.create(
    client: _DraftServer(),
    sessionId: _sessionId,
  );
  await fixture.mount(tester);
  await tester.enterText(_composer, text);
  await tester.pump(const Duration(milliseconds: 350));
  await fixture.unmount(tester);
  fixture.dispose();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
  });

  testWidgets('leaving a NextGen chat keeps its composer draft', (
    tester,
  ) async {
    final first = await NgMigrationD4DraftChat.create(
      client: _DraftServer(),
      sessionId: _sessionId,
    );
    await first.mount(tester);
    await tester.enterText(_composer, 'half typed');
    await tester.pump(const Duration(milliseconds: 350));
    await first.unmount(tester);
    first.dispose();

    final reopened = await NgMigrationD4DraftChat.create(
      client: _DraftServer(),
      sessionId: _sessionId,
    );
    addTearDown(() async {
      await reopened.unmount(tester);
      reopened.dispose();
    });
    await reopened.mount(tester);

    expect(tester.widget<TextField>(_composer).controller!.text, 'half typed');
  });

  testWidgets('a share prefill preserves and follows a stored draft', (
    tester,
  ) async {
    await _seedDraft(tester, 'stale draft');
    final server = _DraftServer();

    await _mount(tester, server: server, initialText: 'shared text');

    expect(
      tester.widget<TextField>(_composer).controller!.text,
      'stale draft\n\nshared text',
    );
    expect(server.requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('a definite NextGen REST rejection restores the draft', (
    tester,
  ) async {
    final server = _DraftServer(rejectSend: true);
    await _mount(tester, server: server);
    await tester.enterText(_composer, 'resend me');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _pumpUntil(tester, () => server.postBodies.isNotEmpty);
    await tester.pump(const Duration(milliseconds: 350));
    await pumpNgMigrationD4(tester, frames: 16);

    _expectSinglePrompt(server, 'resend me');
    final observed = {
      'visible': tester.widget<TextField>(_composer).controller!.text,
      'durable': await ComposerDraftStore.read(
        connectionId: ngMigrationD4RestConnection().id,
        sessionId: _sessionId,
      ),
    };
    expect(observed, {'visible': 'resend me', 'durable': 'resend me'});
  });

  testWidgets('endpoint edits retain the source draft without leaking it', (
    tester,
  ) async {
    await _seedDraft(tester, 'survives endpoint edit');

    await _mount(tester, server: _DraftServer(), host: 'edited-draft.fixture');

    expect(tester.widget<TextField>(_composer).controller!.text, isEmpty);
    expect(
      await ComposerDraftStore.read(
        connectionId: ngMigrationD4RestConnection().id,
        sessionId: _sessionId,
      ),
      'survives endpoint edit',
      reason:
          'changing the endpoint changes the immutable account binding, but '
          'must not erase the old owner\'s durable draft',
    );
  });

  for (final send in [false, true]) {
    testWidgets(
      'delayed NextGen restore cannot resurrect a newer clear (send=$send)',
      (tester) async {
        await _seedDraft(tester, 'stale stored draft');
        final original = SharedPreferencesStorePlatform.instance;
        final platform = FifoPreferences(await original.getAll())
          ..holdRead = true
          ..watchedKey = draftPreferenceKey(
            _sessionId,
            connection: ngMigrationD4RestConnection().id,
          );
        SharedPreferencesStorePlatform.instance = platform;
        addTearDown(() async {
          if (!platform.releaseRead.isCompleted) {
            platform.releaseRead.complete();
          }
          await platform.tail;
          SharedPreferencesStorePlatform.instance = original;
        });

        final server = _DraftServer();
        final fixture = await NgMigrationD4DraftChat.create(
          client: server,
          sessionId: _sessionId,
        );
        addTearDown(() async {
          await fixture.unmount(tester);
          fixture.dispose();
        });
        // Do not await pumpAndSettle: the physical restore is intentionally held.
        await fixture.mount(tester);
        await tester.pump();
        expect(platform.readEntered.isCompleted, isTrue);

        await tester.enterText(_composer, 'new local edit');
        if (send) {
          await tester.pump();
          await tester.tap(find.byTooltip('Send'));
          await _pumpUntil(tester, () => server.postBodies.isNotEmpty);
        } else {
          await tester.enterText(_composer, '');
        }
        platform.releaseRead.complete();
        await pumpNgMigrationD4(tester, frames: 20);

        expect(tester.widget<TextField>(_composer).controller!.text, isEmpty);
        expect(find.text('stale stored draft'), findsNothing);
        if (send) {
          _expectSinglePrompt(server, 'new local edit');
        } else {
          expect(server.postBodies, isEmpty);
        }
      },
    );
  }

  testWidgets('accepted REST prompt stays cleared when a later refresh fails', (
    tester,
  ) async {
    final server = _DraftServer(failRefresh: true);
    final fixture = await _mount(tester, server: server);

    await tester.enterText(_composer, 'accepted prompt');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _pumpUntil(tester, () => server.postBodies.isNotEmpty);
    await pumpNgMigrationD4(tester, frames: 16);
    await tester.pump(const Duration(milliseconds: 350));
    await fixture.chat.open();
    await pumpNgMigrationD4(tester);

    expect(tester.widget<TextField>(_composer).controller!.text, isEmpty);
    expect(find.text('accepted prompt'), findsOneWidget);
    expect(find.text('accepted reply'), findsOneWidget);
    expect(
      await ComposerDraftStore.read(
        connectionId: ngMigrationD4RestConnection().id,
        sessionId: _sessionId,
      ),
      isNull,
    );
    expect(server.messageReads, 2);
    _expectSinglePrompt(server, 'accepted prompt');
  });
}
