import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _storedId = 'stored-session';
const _title = 'Canonical conversation';

Session _row({bool archived = false}) => Session(
  id: _storedId,
  title: _title,
  model: 'rich-model',
  source: 'api_server',
  messageCount: 8,
  isActive: false,
  preview: 'Retained rich preview',
  startedAt: 10,
  lastActive: 19,
  endedAt: 20,
  archived: archived,
  lineageRootId: 'lineage-root',
);

Map<String, dynamic> _rowJson({bool archived = false}) => {
  'id': _storedId,
  'title': _title,
  'model': 'rich-model',
  'source': 'api_server',
  'message_count': 8,
  'preview': 'Retained rich preview',
  'started_at': 10,
  'last_active': 19,
  'ended_at': 20,
  'archived': archived,
  '_lineage_root_id': 'lineage-root',
};

class _ArchiveRestServer extends http.BaseClient {
  bool archived = false;
  bool failFirstPatch = false;
  Completer<void>? heldPatch;
  Completer<http.StreamedResponse>? heldList;
  int listReads = 0;
  final requests = <http.BaseRequest>[];
  final patchBodies = <Map<String, dynamic>>[];

  http.StreamedResponse _json(Object body, [int status = 200]) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    expect(request.headers['Authorization'], 'Bearer test-key');
    if (request.url.path == '/api/sessions') {
      listReads++;
      final held = heldList;
      if (held != null) return held.future;
      return _json({
        'data': archived ? [] : [_rowJson()],
        'has_more': false,
      });
    }
    if (request.url.path == '/api/sessions/$_storedId/messages') {
      return _json({
        'data': [
          {'id': 1, 'role': 'user', 'content': 'Fixture question'},
          {'id': 2, 'role': 'assistant', 'content': 'Fixture reply'},
        ],
      });
    }
    expect(request.url.path, '/api/sessions/$_storedId');
    if (request.method == 'GET') {
      return _json({
        'session': {'id': _storedId, 'archived': archived, 'pinned': false},
      });
    }
    expect(request.method, 'PATCH');
    final body =
        jsonDecode(await request.finalize().bytesToString())
            as Map<String, dynamic>;
    patchBodies.add(body);
    if (failFirstPatch && patchBodies.length == 1) {
      return _json({'error': 'Rejected fixture'}, 500);
    }
    final held = heldPatch;
    if (held != null) {
      await held.future;
    }
    archived = body['archived'] as bool;
    return _json({
      'session': {'id': _storedId, 'archived': archived, 'pinned': false},
    });
  }

  http.StreamedResponse staleListResponse() => _json({
    'data': [_rowJson()],
    'has_more': false,
  });
}

class _ChatHarness {
  _ChatHarness(this.gateway, this.chat, this.model, this.scope);
  final NextGenGateway gateway;
  final NgChatController chat;
  final NgSessionsModel model;
  final NgScope scope;

  void dispose() {
    model.dispose();
    chat.dispose();
    gateway.dispose();
  }
}

void _disposeHarness(WidgetTester tester, _ChatHarness harness) {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    harness.dispose();
  });
}

Future<_ChatHarness> _chatHarness(_ArchiveRestServer server) async {
  final prefs = await SharedPreferences.getInstance();
  final connection = SavedConnection(
    id: 'archive-navigation',
    label: 'Fixture',
    host: 'fixture',
    port: 8642,
    apiKey: 'test-key',
    singleLogin: false,
  );
  final gateway = NextGenGateway(connection, restHttpClient: server);
  final scope = NgScope(
    connManager: ConnectionManager(prefs),
    gateway: gateway,
    connections: [connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: const SizedBox.shrink(),
  );
  final model = NgSessionsModel(scope)
    ..sessions = [_row()]
    ..currentId = _storedId;
  final chat = NgChatController(gateway, sessionId: _storedId, title: _title);
  chat.debugApplyHistory([
    {'id': 1, 'role': 'user', 'content': 'Fixture question'},
    {'id': 2, 'role': 'assistant', 'content': 'Fixture reply'},
  ]);
  return _ChatHarness(gateway, chat, model, scope);
}

Widget _app(NgScope scope, Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
  builder: (_, inner) => NgLocalizationScope(child: inner!),
  home: NgScope(
    connManager: scope.connManager,
    gateway: scope.gateway,
    connections: scope.connections,
    switchTo: scope.switchTo,
    addGateway: scope.addGateway,
    signOut: scope.signOut,
    reload: scope.reload,
    signInAgain: scope.signInAgain,
    child: child,
  ),
);

Future<void> _archiveFromChat(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('ng-chat-actions-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Archive chat'));
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  testWidgets('archive failure remains retryable without success feedback', (
    tester,
  ) async {
    final server = _ArchiveRestServer()..failFirstPatch = true;
    final harness = await _chatHarness(server);
    _disposeHarness(tester, harness);
    await tester.pumpWidget(
      _app(
        harness.scope,
        NgChatView(chat: harness.chat, sessions: harness.model),
      ),
    );
    await tester.pumpAndSettle();
    await _archiveFromChat(tester);
    await tester.pumpAndSettle();

    expect(server.patchBodies, [
      {'archived': true, 'pinned': false},
    ]);
    expect(find.text('Chat archived'), findsNothing);
    expect(
      find.textContaining('Could not update chat archive:'),
      findsOneWidget,
    );
    expect(
      find.text('Retry'),
      findsOneWidget,
      reason:
          'a definite archive refusal must retain an actionable retry, not '
          'only transient error text',
    );
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(server.patchBodies, [
      {'archived': true, 'pinned': false},
      {'archived': true, 'pinned': false},
    ]);
    expect(server.archived, isTrue);
    expect(harness.model.sessions.where((s) => s.id == _storedId), isEmpty);
    expect(find.text('Chat archived'), findsOneWidget);
  });

  testWidgets('successful chat archive uses exact REST owner and removes row', (
    tester,
  ) async {
    final server = _ArchiveRestServer();
    final harness = await _chatHarness(server);
    _disposeHarness(tester, harness);
    await tester.pumpWidget(
      _app(
        harness.scope,
        NgChatView(chat: harness.chat, sessions: harness.model),
      ),
    );
    await tester.pumpAndSettle();
    await _archiveFromChat(tester);
    await tester.pumpAndSettle();

    expect(server.patchBodies, [
      {'archived': true, 'pinned': false},
    ]);
    expect(server.archived, isTrue);
    expect(harness.model.sessions.where((s) => s.id == _storedId), isEmpty);
    expect(find.text('Chat archived'), findsOneWidget);
    expect(
      server.requests.where((r) => r.url.path == '/api/sessions/$_storedId'),
      hasLength(2),
      reason: 'archive PATCH is confirmed by an owner-bound read-back',
    );
  });

  testWidgets('late archive after chat disposal updates the parent projection', (
    tester,
  ) async {
    final server = _ArchiveRestServer()..heldPatch = Completer<void>();
    final harness = await _chatHarness(server);
    _disposeHarness(tester, harness);
    addTearDown(() async {
      final held = server.heldPatch!;
      if (!held.isCompleted) {
        server.archived = true;
        held.complete();
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
    });
    await tester.pumpWidget(
      _app(
        harness.scope,
        NgChatView(chat: harness.chat, sessions: harness.model),
      ),
    );
    await tester.pumpAndSettle();
    await _archiveFromChat(tester);
    expect(server.patchBodies, hasLength(1));

    await tester.pumpWidget(
      _app(
        harness.scope,
        NgSessionsSidebar(
          model: harness.model,
          currentSessionId: null,
          onOpen: (_) {},
          onNewChat: () {},
          onDestination: (_) {},
        ),
      ),
    );
    server.archived = true;
    server.heldPatch!.complete();
    await tester.pumpAndSettle();

    expect(
      harness.model.sessions.where((s) => s.id == _storedId),
      isEmpty,
      reason:
          'the parent list must retain mutation ownership after the chat route '
          'is disposed and the confirmed archive arrives late',
    );
    expect(find.text(_title), findsNothing);
    expect(find.text('Chat archived'), findsNothing);
    expect(server.patchBodies, hasLength(1));
  });

  testWidgets('a pending chat archive cannot be duplicated from the sidebar', (
    tester,
  ) async {
    final server = _ArchiveRestServer()..heldPatch = Completer<void>();
    final harness = await _chatHarness(server);
    _disposeHarness(tester, harness);
    addTearDown(() async {
      final held = server.heldPatch!;
      if (!held.isCompleted) {
        server.archived = true;
        held.complete();
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
    });
    await tester.pumpWidget(
      _app(
        harness.scope,
        NgChatView(chat: harness.chat, sessions: harness.model),
      ),
    );
    await tester.pumpAndSettle();
    await _archiveFromChat(tester);
    expect(server.patchBodies, hasLength(1));

    await tester.pumpWidget(
      _app(
        harness.scope,
        NgSessionsSidebar(
          model: harness.model,
          currentSessionId: _storedId,
          onOpen: (_) {},
          onNewChat: () {},
          onDestination: (_) {},
        ),
      ),
    );
    await tester.pump();
    await tester.longPress(find.text(_title));
    await tester.pump(kThemeAnimationDuration);
    await tester.tap(find.widgetWithText(ListTile, 'Archive'));
    for (var i = 0; i < 8; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }

    expect(
      server.patchBodies,
      hasLength(1),
      reason:
          'the parent projection must share the pending canonical mutation '
          'and never issue a second archive PATCH',
    );
    server.archived = true;
    server.heldPatch!.complete();
    await tester.pump();
  });

  testWidgets('confirmed sidebar archive fences an older list response', (
    tester,
  ) async {
    final server = _ArchiveRestServer()
      ..heldList = Completer<http.StreamedResponse>();
    final harness = await _chatHarness(server);
    _disposeHarness(tester, harness);
    addTearDown(() async {
      final held = server.heldList!;
      if (!held.isCompleted) {
        held.complete(server.staleListResponse());
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
    });
    await tester.pumpWidget(
      _app(
        harness.scope,
        NgSessionsSidebar(
          model: harness.model,
          currentSessionId: _storedId,
          onOpen: (_) {},
          onNewChat: () {},
          onDestination: (_) {},
        ),
      ),
    );
    await tester.pump();

    final staleRefresh = harness.model.refresh();
    for (var i = 0; i < 12 && server.listReads == 0; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    expect(server.listReads, 1);
    await tester.longPress(find.text(_title));
    await tester.pump(kThemeAnimationDuration);
    await tester.tap(find.widgetWithText(ListTile, 'Archive'));
    for (
      var i = 0;
      i < 16 && harness.model.sessions.any((s) => s.id == _storedId);
      i++
    ) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    expect(server.patchBodies, [
      {'archived': true, 'pinned': false},
    ]);
    expect(harness.model.sessions.where((s) => s.id == _storedId), isEmpty);

    server.heldList!.complete(server.staleListResponse());
    await staleRefresh;
    await tester.pump();
    expect(
      harness.model.sessions.where((s) => s.id == _storedId),
      isEmpty,
      reason:
          'the older unarchived page must not resurrect the canonically '
          'removed row',
    );
    expect(find.text(_title), findsNothing);
  });

  testWidgets('archived page restores and opens the canonical rich identity', (
    tester,
  ) async {
    final requests = <http.Request>[];
    var archived = true;
    final connection = SavedConnection(
      id: 'archive-dashboard',
      label: 'Dashboard',
      host: 'fixture.invalid',
      port: 9119,
      apiKey: '',
      desktopGatewayUrl: 'http://fixture.invalid:9119',
      dashboardProxied: true,
      deploymentToken: 'owner-token',
      singleLogin: true,
      signInMethod: 'token',
    );
    final dashboard = DashboardClient.fromConnection(
      connection,
      httpClient: MockClient((request) async {
        requests.add(request);
        expect(request.headers['X-Hermes-Session-Token'], 'owner-token');
        if (request.url.path == '/api/sessions' &&
            request.url.queryParameters['archived'] == 'only') {
          return http.Response(
            jsonEncode({
              'sessions': archived ? [_rowJson(archived: true)] : [],
              'total': archived ? 1 : 0,
            }),
            200,
          );
        }
        if (request.url.path == '/api/sessions/$_storedId/mutation-snapshot') {
          expect(request.method, 'GET');
          return http.Response(
            jsonEncode({
              'exists': true,
              'runtime_revision': 7,
              'runtime_generation': 3,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.path, '/api/sessions/$_storedId');
        if (request.method == 'PATCH') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['archived'], isFalse);
          expect(body['expected_revision'], 7);
          expect(body['expected_generation'], 3);
          expect(
            body['request_id'],
            isA<String>().having((id) => id.length, 'length', 36),
          );
          expect(
            body.keys,
            unorderedEquals([
              'archived',
              'request_id',
              'expected_revision',
              'expected_generation',
            ]),
          );
          archived = false;
          return http.Response('{}', 200);
        }
        return http.Response(
          jsonEncode({
            'session': {..._rowJson(), 'archived': archived},
          }),
          200,
        );
      }),
    );
    final gateway = NextGenGateway(connection, dashboard: dashboard);
    final prefs = await SharedPreferences.getInstance();
    final scope = NgScope(
      connManager: ConnectionManager(prefs),
      gateway: gateway,
      connections: [connection],
      switchTo: (_) async {},
      addGateway: () async {},
      signOut: (_) async {},
      reload: () async {},
      signInAgain: () async {},
      child: const SizedBox.shrink(),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      gateway.dispose();
    });
    Session? opened;
    await tester.pumpWidget(
      _app(scope, NgArchivedPage(onOpenSession: (session) => opened = session)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(_title));
    await tester.pump();
    expect(opened?.id, _storedId);
    expect(opened?.title, _title);
    expect(opened?.model, 'rich-model');
    expect(opened?.source, 'api_server');
    expect(opened?.preview, 'Retained rich preview');
    expect(opened?.messageCount, 8);
    expect(opened?.lineageRootId, 'lineage-root');

    await tester.pumpWidget(_app(scope, NgArchivedPage(onOpenSession: (_) {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(archived, isFalse);
    expect(find.text(_title), findsNothing);
    expect(
      requests.where(
        (r) => r.method == 'PATCH' && r.url.path.endsWith('/$_storedId'),
      ),
      hasLength(1),
    );
    expect(
      requests.where(
        (r) =>
            r.method == 'GET' &&
            r.url.path.endsWith('/$_storedId/mutation-snapshot'),
      ),
      hasLength(1),
    );
  });
}
