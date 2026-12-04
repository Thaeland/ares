import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';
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
  preview: 'Rich preview',
  startedAt: 10,
  endedAt: 20,
  lastActive: 19,
  pinned: true,
  lineageRootId: 'root',
);

http.Response _saved(String id, bool archived) => http.Response(
  jsonEncode({
    'session': {'id': id, 'archived': archived, 'pinned': false},
  }),
  200,
  headers: {'content-type': 'application/json'},
);

class _ArchiveHttp {
  _ArchiveHttp({this.id = 'listed-tip', this.archived = false});
  final String id;
  bool archived;
  int reads = 0;
  final writes = <http.Request>[];
  Future<http.Response> Function(http.Request)? patch;
  Future<http.Response> Function(int)? read;
  late final client = ApiClient(
    baseUrl: 'https://fixture:8642',
    pathPrefix: '/mobile',
    apiKey: 'test-key',
    httpClient: MockClient((request) async {
      expectSync(request.headers['authorization'], 'Bearer test-key');
      if (request.url.path.endsWith('/messages')) {
        return http.Response('{"data":[]}', 200);
      }
      expectSync(
        request.url.toString(),
        'https://fixture:8642/mobile/api/sessions/${Uri.encodeComponent(id)}',
      );
      if (request.method == 'GET') {
        reads++;
        return read == null ? _saved(id, archived) : read!(reads);
      }
      expectSync(request.method, 'PATCH');
      expectSync(request.headers['content-type'], 'application/json');
      writes.add(request);
      if (patch != null) return patch!(request);
      final payload = jsonDecode(request.body) as Map<String, dynamic>;
      archived = payload['archived'] as bool;
      expectSync(payload, {
        'archived': archived,
        if (archived) 'pinned': false,
      });
      return _saved(id, archived);
    }),
  );
}

class _Fixture {
  _Fixture(this.gateway, this.chat);
  final NgD2ChatGateway gateway;
  final NgChatController chat;
  late NgSessionsModel sessions;
}

Future<_Fixture> _mount(
  WidgetTester tester,
  _ArchiveHttp server, {
  bool draft = false,
  bool open = true,
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? rpc,
}) async {
  final gateway = NgD2ChatGateway(
    connection: ngD2ChatConnection('archive-test'),
    mutations: server.client,
  )..rpc = rpc;
  final chat = NgChatController(
    gateway,
    sessionId: draft ? null : server.id,
    title: _session.title,
  );
  final f = _Fixture(gateway, chat);
  if (open && !draft) await chat.open();
  NgSessionsModel? model;
  await tester.pumpWidget(
    await ngMigrationD2App(
      gateway,
      Builder(
        builder: (context) {
          f.sessions = model ??= (NgSessionsModel(NgScope.of(context))
            ..sessions = [_session]);
          return NgChatView(
            chat: chat,
            sessions: f.sessions,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          );
        },
      ),
    ),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    f.sessions.dispose();
    chat.dispose();
    gateway.dispose();
    server.client.close();
  });
  await pumpD2Chat(tester);
  return f;
}

Finder _menuFinder() => find.byKey(const ValueKey('ng-chat-actions-menu'));
PopupMenuButton<String> _menu(WidgetTester tester) =>
    tester.widget<PopupMenuButton<String>>(_menuFinder());
Future<void> _openMenu(WidgetTester tester) async {
  expect(find.byType(PopupMenuItem<String>), findsNothing);
  await tester.tap(_menuFinder());
  await pumpD2Chat(tester);
}

PopupMenuItem<String> _item(WidgetTester tester, String label) =>
    tester.widget<PopupMenuItem<String>>(
      find.ancestor(
        of: find.text(label),
        matching: find.byType(PopupMenuItem<String>),
      ),
    );
Future<void> _choose(WidgetTester tester, String label) async {
  await _openMenu(tester);
  await tester.tap(find.text(label));
  await pumpD2Chat(tester);
}

Future<void> _dismissMenu(WidgetTester tester, [String? label]) async {
  final child = label == null
      ? find.byType(PopupMenuItem<String>).first
      : find.text(label);
  Navigator.of(tester.element(child)).pop();
  await pumpD2Chat(tester);
  expect(find.byType(PopupMenuItem<String>), findsNothing);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  for (final pendingTurn in [false, true]) {
    testWidgets(
      'cold archive waits for session hydration (running: $pendingTurn)',
      (tester) async {
        final hydration = Completer<Map<String, dynamic>>();
        addTearDown(() {
          if (!hydration.isCompleted) {
            hydration.complete({
              'session_id': 'rt-listed-tip',
              'running': pendingTurn,
            });
          }
        });
        final server = _ArchiveHttp();
        final f = await _mount(
          tester,
          server,
          open: false,
          rpc: (method, params) async =>
              method == 'session.resume' ? hydration.future : {},
        );
        final stale = _menu(tester);
        // Capture an actual menu callback, then finish its popup route before
        // delivering the delayed selection. A second menu tap must be a new
        // interaction, not a tap through an existing modal barrier.
        await _openMenu(tester);
        await _dismissMenu(tester);
        final opening = f.chat.open();
        await pumpD2Chat(tester);
        stale.onSelected!('archive');
        await pumpD2Chat(tester);
        expect(
          server.writes,
          isEmpty,
          reason: 'unknown resumed turn cannot admit archive',
        );
        hydration.complete({
          'session_id': 'rt-listed-tip',
          'running': pendingTurn,
        });
        await opening;
        await pumpD2Chat(tester);
        if (pendingTurn) {
          stale.onSelected!('archive');
          await pumpD2Chat(tester);
          expect(server.writes, isEmpty);
          expect(f.chat.running, isTrue);
        } else {
          await _choose(tester, 'Archive chat');
          expect(server.writes, hasLength(1));
        }
      },
    );
  }

  testWidgets(
    'a persisted unresolved receipt fences cold archive even before a live turn is known',
    (tester) async {
      final marker = NormalGatewayPendingMarker(
        scope: ngD2ReceiptScope(ngD2ChatConnection('archive-test')),
        localSessionId: 'mobile-alias',
        storedSessionId: 'listed-tip',
        turnId: 'persisted-running-turn',
        rowFloor: 2,
        phase: 'emitted',
        createdAt: 1,
        updatedAt: 1,
      );
      SharedPreferences.setMockInitialValues({
        'verbose_mode': false,
        NormalGatewayPendingStore.preferenceKey: jsonEncode([marker.toJson()]),
      });
      expect(
        await NormalGatewayPendingStore().load(marker.scope),
        hasLength(1),
      );
      final server = _ArchiveHttp();
      await _mount(tester, server, open: false);
      _menu(tester).onSelected!('archive');
      await pumpD2Chat(tester);
      expect(
        server.writes,
        isEmpty,
        reason:
            'unreconciled persisted ownership must not be bypassed on upgrade',
      );
    },
  );

  for (final storedId in ['listed-tip', 'durable-id', 'chat/# one']) {
    testWidgets('archive/unarchive verifies exact stored target $storedId', (
      tester,
    ) async {
      final server = _ArchiveHttp(id: storedId);
      final readback = Completer<http.Response>();
      addTearDown(() {
        if (!readback.isCompleted) readback.complete(_saved(server.id, true));
      });
      server.read = (_) => readback.future;
      final f = await _mount(tester, server);
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'Unsent composer draft',
      );
      final stale = _menu(tester);
      await _choose(tester, 'Archive chat');
      expect(server.writes, hasLength(1));
      expect(jsonDecode(server.writes.single.body), {
        'archived': true,
        'pinned': false,
      });
      expect(server.reads, 1);
      expect(
        find.text('Chat archived'),
        findsNothing,
        reason: 'PATCH alone is not confirmation',
      );
      expect(f.sessions.sessions, isNotEmpty);
      stale.onSelected!('archive');
      await pumpD2Chat(tester);
      expect(server.writes, hasLength(1), reason: 'archive is single flight');
      readback.complete(_saved(storedId, true));
      await pumpD2Chat(tester);
      expect(find.text('Chat archived'), findsOneWidget);
      expect(find.text('Unsent composer draft'), findsOneWidget);
      server.read = (_) async => _saved(storedId, server.archived);
      await _choose(tester, 'Unarchive chat');
      expect(server.writes.map((r) => jsonDecode(r.body)), [
        {'archived': true, 'pinned': false},
        {'archived': false},
      ]);
      expect(server.reads, 2);
      await _openMenu(tester);
      expect(_item(tester, 'Archive chat').enabled, isTrue);
    });
  }

  testWidgets(
    'archive readback owns the title and blocks a concurrent rename',
    (tester) async {
      final server = _ArchiveHttp();
      final readback = Completer<http.Response>();
      addTearDown(() {
        if (!readback.isCompleted) readback.complete(_saved(server.id, true));
      });
      server.read = (_) => readback.future;
      await _mount(tester, server);
      final title = tester.widget<GestureDetector>(
        find
            .ancestor(
              of: find.text('Original title'),
              matching: find.byType(GestureDetector),
            )
            .first,
      );
      await _choose(tester, 'Archive chat');
      expect(server.writes, hasLength(1));
      title.onTap!();
      await pumpD2Chat(tester);
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'rename must not compete with an unconfirmed archive',
      );
      expect(server.writes, hasLength(1));
      readback.complete(_saved(server.id, true));
      await pumpD2Chat(tester);
      expect(find.text('Chat archived'), findsOneWidget);
    },
  );

  testWidgets('reopen trusts current server flag instead of stale navigation', (
    tester,
  ) async {
    final server = _ArchiveHttp(archived: true);
    await _mount(tester, server);
    await _openMenu(tester);
    expect(find.text('Unarchive chat'), findsOneWidget);
    expect(
      server.reads,
      1,
      reason: 'current metadata must be read on reopening',
    );
    await _dismissMenu(tester, 'Unarchive chat');
    await _choose(tester, 'Unarchive chat');
    expect(jsonDecode(server.writes.single.body), {'archived': false});
  });

  testWidgets(
    'failed read-back keeps state and a deliberate retry repeats the intent',
    (tester) async {
      final server = _ArchiveHttp();
      server.patch = (_) async {
        if (server.writes.length > 1) server.archived = true;
        return _saved(server.id, true);
      };
      final f = await _mount(tester, server);
      await _choose(tester, 'Archive chat');
      expect(
        find.textContaining('Could not update chat archive:'),
        findsOneWidget,
      );
      expect(f.sessions.sessions, hasLength(1));
      expect(server.reads, 1);
      await _choose(tester, 'Archive chat');
      expect(server.writes, hasLength(2));
      expect(server.reads, 2);
      expect(f.sessions.sessions, isEmpty);
      await _openMenu(tester);
      expect(_item(tester, 'Unarchive chat').enabled, isTrue);
    },
  );

  testWidgets('late pre-write metadata cannot undo a confirmed menu state', (
    tester,
  ) async {
    final server = _ArchiveHttp();
    final oldRead = Completer<http.Response>();
    addTearDown(() {
      if (!oldRead.isCompleted) oldRead.complete(_saved(server.id, false));
    });
    server.read = (count) async =>
        count == 1 ? oldRead.future : _saved(server.id, server.archived);
    await _mount(tester, server);
    expect(
      server.reads,
      1,
      reason: 'the view must start its metadata read on mount',
    );
    await _choose(tester, 'Archive chat');
    oldRead.complete(_saved(server.id, false));
    await pumpD2Chat(tester);
    await _openMenu(tester);
    expect(_item(tester, 'Unarchive chat').enabled, isTrue);
    expect(server.writes, hasLength(1));
  });

  testWidgets(
    'success reconciles the actual sidebar only after confirmed readback',
    (tester) async {
      final server = _ArchiveHttp();
      final readback = Completer<http.Response>();
      addTearDown(() {
        if (!readback.isCompleted) readback.complete(_saved(server.id, true));
      });
      server.read = (_) => readback.future;
      final f = await _mount(tester, server);
      var removals = 0;
      f.sessions.addListener(() {
        if (f.sessions.sessions.isEmpty) removals++;
      });
      await _choose(tester, 'Archive chat');
      expect(f.sessions.sessions.single.id, server.id);
      expect(removals, 0);
      expect(find.text('Chat archived'), findsNothing);
      readback.complete(_saved(server.id, true));
      await pumpD2Chat(tester);
      expect(f.sessions.sessions, isEmpty);
      expect(removals, 1);
      expect(find.text('Chat archived'), findsOneWidget);
    },
  );

  testWidgets('pending archive completion is silent after route disposal', (
    tester,
  ) async {
    final server = _ArchiveHttp();
    final patch = Completer<http.Response>();
    addTearDown(() {
      if (!patch.isCompleted) patch.complete(_saved(server.id, true));
    });
    server.patch = (_) => patch.future;
    final f = await _mount(tester, server);
    await _choose(tester, 'Archive chat');
    expect(server.writes, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    server.archived = true;
    patch.complete(_saved(server.id, true));
    await pumpD2Chat(tester);
    expect(f.sessions.sessions, hasLength(1));
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unsaved local draft cannot archive or issue a PATCH', (
    tester,
  ) async {
    final server = _ArchiveHttp();
    await _mount(tester, server, draft: true);
    final stale = _menu(tester);
    await _openMenu(tester);
    expect(find.text('Archive chat'), findsNothing);
    stale.onSelected!('archive');
    await pumpD2Chat(tester);
    expect(server.writes, isEmpty);
    expect(server.reads, 0);
  });

  testWidgets('rename ownership disables archive before its PATCH starts', (
    tester,
  ) async {
    final server = _ArchiveHttp();
    await _mount(tester, server);
    final menu = _menu(tester);
    await tester.tap(find.text('Original title'));
    menu.onSelected!('archive');
    await pumpD2Chat(tester);
    expect(find.text('Rename chat'), findsOneWidget);
    expect(server.writes, isEmpty);
    await tester.tap(find.text('Cancel'));
    await pumpD2RenameDismissal(tester);
    await _choose(tester, 'Archive chat');
    expect(server.writes, hasLength(1));
  });

  for (final phase in ['sending', 'streaming', 'reattaching']) {
    testWidgets('$phase rejects stale archive callbacks', (tester) async {
      final submit = Completer<Map<String, dynamic>>();
      final resume = Completer<Map<String, dynamic>>();
      addTearDown(() {
        if (!submit.isCompleted) submit.complete({'status': 'started'});
        if (!resume.isCompleted) {
          resume.complete({'session_id': 'rt-listed-tip', 'running': false});
        }
      });
      var reattach = false;
      final server = _ArchiveHttp();
      final f = await _mount(
        tester,
        server,
        rpc: (method, params) async {
          if (method == 'prompt.submit') return submit.future;
          if (method == 'session.resume') {
            return reattach
                ? resume.future
                : {'session_id': 'rt-listed-tip', 'running': false};
          }
          return {};
        },
      );
      final stale = _menu(tester);
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'Fixture prompt only',
      );
      await tapD2ChatSend(tester);
      await pumpD2Chat(tester);
      expect(
        f.gateway.calls.where((c) => c.method == 'prompt.submit'),
        hasLength(1),
      );
      if (phase != 'sending') {
        submit.complete({'status': 'started'});
        f.gateway.event('message.start', 'rt-listed-tip');
        f.gateway.event('message.delta', 'rt-listed-tip', {'text': 'Partial'});
      }
      if (phase == 'reattaching') {
        reattach = true;
        unawaited(f.chat.open());
      }
      await pumpD2Chat(tester);
      stale.onSelected!('archive');
      await pumpD2Chat(tester);
      expect(server.writes, isEmpty);
      if (!submit.isCompleted) submit.complete({'status': 'started'});
      resume.complete({'session_id': 'rt-listed-tip', 'running': false});
      await pumpD2Chat(tester);
    });
  }
}
