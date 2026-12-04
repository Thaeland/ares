import 'dart:async';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'support/ng_migration_d1_browser.dart';
import 'support/ng_migration_d1_browser_flow.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_search_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _row(String title) => {
  'id': 'chat-id',
  'title': title,
  'model': 'test-model',
  'source': 'api_server',
  'message_count': 2,
  'preview': 'Original preview',
  'started_at': 1,
  'last_active': 1,
};

SavedConnection _connection() => SavedConnection(
  id: 'rename-navigation',
  label: 'Test connection',
  host: 'fixture',
  port: 8642,
  apiKey: 'test-key',
  gatewayPrefix: '/mobile',
);

Future<void> _rename(WidgetTester tester, String title) async {
  await tester.tap(find.textContaining('Original chat').last);
  await ngD1Frames(tester);
  await tester.enterText(find.byType(TextField).last, title);
  await tester.tap(find.text('Save'));
  await ngD1Frames(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  for (final mode in SessionSearchMode.values) {
    testWidgets(
      'NextGen ${mode.name} list refreshes after open-chat rename and fences old reads',
      (tester) async {
        final connection = _connection();
        final preferences = await SessionSearchPreferences.open();
        final identity = sessionSearchIdentity(connection);
        await preferences.saveMode(connectionIdentity: identity, mode: mode);
        await preferences.saveAiModel(
          connectionIdentity: identity,
          selection: const AiSearchModel(
            provider: 'test-provider',
            model: 'test-small-model',
          ),
        );
        const query = 'chat';
        const renamedTitle = 'Renamed chat from header';
        final serverMode = mode != SessionSearchMode.local;
        var savedTitle = 'Original chat';
        var listRequests = 0;
        var searchRequests = 0;
        var rewriteRequests = 0;
        var holdNextList = false;
        var holdNextSearch = false;
        final oldList = Completer<http.Response>();
        final oldSearch = Completer<http.Response>();
        final writes = <http.Request>[];
        final openedSessions = <Session>[];
        http.Response listResponse(String title) => http.Response(
          jsonEncode({
            'data': [_row(title)],
            'has_more': false,
          }),
          200,
        );
        http.Response searchResponse(String title, String snippet) =>
            http.Response(
              jsonEncode({
                'results': [
                  {
                    ..._row(title),
                    'model': 'search-model',
                    'message_count': 9,
                    'preview': 'Search preview',
                    'snippet': snippet,
                    'role': 'assistant',
                    'pinned': true,
                  },
                ],
              }),
              200,
            );
        http.Client makeClient() => MockClient((request) async {
          if (request.method == 'PATCH') {
            writes.add(request);
            expectSync(request.url.path, '/mobile/api/sessions/chat-id');
            expectSync(jsonDecode(request.body), {'title': renamedTitle});
            savedTitle = renamedTitle;
            return http.Response(
              jsonEncode({
                'session': {'id': 'chat-id', 'title': savedTitle},
              }),
              200,
            );
          }
          if (request.url.path == '/mobile/health') {
            return http.Response('{"status":"ok"}', 200);
          }
          if (request.url.path == '/mobile/api/sessions') {
            if ((request.url.queryParameters['offset'] ?? '0') != '0') {
              return http.Response('{"data":[]}', 200);
            }
            listRequests++;
            if (holdNextList) {
              holdNextList = false;
              return oldList.future;
            }
            return listResponse(savedTitle);
          }
          if (request.url.path == '/') {
            return http.Response(
              'window.__HERMES_SESSION_TOKEN__="fixture-token";',
              200,
            );
          }
          if (request.url.path == '/api/sessions/search') {
            expectSync(
              request.url.queryParameters['q'],
              mode == SessionSearchMode.ai ? 'chat optics' : query,
            );
            searchRequests++;
            if (holdNextSearch) {
              holdNextSearch = false;
              return oldSearch.future;
            }
            return searchResponse(savedTitle, 'Current matching excerpt');
          }
          if (request.url.path == '/mobile/v1/search/rewrite') {
            rewriteRequests++;
            expectSync(jsonDecode(request.body), {
              'query': query,
              'provider': 'test-provider',
              'model': 'test-small-model',
            });
            return http.Response('{"query":"chat optics"}', 200);
          }
          return http.Response('{"data":[]}', 200);
        });
        final browser = await NgD1Browser.create(
          makeClient(),
          connection: connection,
        );
        addTearDown(browser.dispose);
        await browser.mount(tester);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('ng-session-search')),
          query,
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        final refreshList = browser.model.refresh;
        final refreshSearch = browser.model.refresh;
        await tester.tap(find.text('Original chat'));
        await ngD1Frames(tester);
        openedSessions.add(browser.opened.last);
        await ngD1OpenChat(tester, browser, browser.opened.last);
        // Hold snapshots taken before the rename, then finish them last.
        holdNextList = true;
        refreshList();
        Future<void>? pendingSearch;
        if (serverMode) {
          holdNextSearch = true;
          pendingSearch = refreshSearch();
        }
        await tester.pump();
        final listsBeforeReturn = listRequests;
        final searchesBeforeReturn = searchRequests;
        await _rename(tester, renamedTitle);
        expect(writes, hasLength(1));
        await ngD1Pop(tester);
        await tester.pumpAndSettle();
        expect(listRequests, listsBeforeReturn + 1);
        expect(searchRequests, searchesBeforeReturn + (serverMode ? 1 : 0));
        expect(find.text(renamedTitle), findsOneWidget);
        expect(find.text('Original chat'), findsNothing);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('ng-session-search')))
              .controller!
              .text,
          query,
        );

        oldList.complete(listResponse('Original chat'));
        if (serverMode) {
          oldSearch.complete(searchResponse('Original chat', 'Stale excerpt'));
          await pendingSearch;
        }
        await tester.pumpAndSettle();
        expect(find.text(renamedTitle), findsOneWidget);
        expect(find.text('Original chat'), findsNothing);
        expect(find.text('Stale excerpt'), findsNothing);
        expect(
          find.textContaining(serverMode ? 'search-model' : 'test-model'),
          findsOneWidget,
        );
        if (serverMode) {
          expect(find.text('Current matching excerpt'), findsOneWidget);
        }
        expect(
          rewriteRequests,
          mode == SessionSearchMode.ai ? searchRequests : 0,
        );
        await tester.tap(find.text(renamedTitle));
        await ngD1Frames(tester);
        openedSessions.add(browser.opened.last);
        await ngD1OpenChat(tester, browser, browser.opened.last);
        expect(openedSessions.last.title, renamedTitle);
        expect(
          openedSessions.last.model,
          serverMode ? 'search-model' : 'test-model',
        );
        expect(openedSessions.last.messageCount, serverMode ? 9 : 2);
        expect(
          openedSessions.last.preview,
          serverMode ? 'Search preview' : 'Original preview',
        );
        expect(openedSessions.last.pinned, serverMode);
        expect(
          find.descendant(
            of: find.byType(NgChatView),
            matching: find.text(renamedTitle),
          ),
          findsOneWidget,
        );
        await ngD1Pop(tester);
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('ng-session-search')), '');
        await tester.pumpAndSettle();
        expect(find.text(renamedTitle), findsOneWidget);
        expect(find.text('Original preview'), findsOneWidget);
        expect(find.textContaining('test-model'), findsOneWidget);
        expect(writes, hasLength(1));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }

  testWidgets(
    'NextGen API-only row Rename persists across reopening',
    (tester) async {
      var title = 'Original chat';
      final writes = <http.Request>[];
      final browser = await NgD1Browser.create(
        MockClient((request) async {
          expect(request.url.path, startsWith('/mobile/'));
          if (request.method == 'PATCH') {
            writes.add(request);
            expect(request.url.path, '/mobile/api/sessions/chat-id');
            expect(jsonDecode(request.body), {'title': 'Renamed chat'});
            title = 'Renamed chat';
            return http.Response(jsonEncode({'session': _row(title)}), 200);
          }
          return http.Response(
            jsonEncode({
              'data': [_row(title)],
              'has_more': false,
            }),
            200,
          );
        }),
        connection: _connection(),
      );
      addTearDown(browser.dispose);
      await browser.mount(tester);
      await ngD1Frames(tester);
      await ngD1RowAction(tester, title, 'Rename');
      await tester.enterText(find.byType(TextField).last, 'Renamed chat');
      await tester.tap(find.text('Save'));
      await ngD1Frames(tester);
      expect(writes, hasLength(1));
      expect(find.text('Renamed chat'), findsOneWidget);
      expect(browser.model.sessions.single.preview, 'Original preview');
      await tester.pumpWidget(const SizedBox.shrink());
      await browser.mount(tester);
      await ngD1Frames(tester);
      expect(find.text('Renamed chat'), findsOneWidget);
      expect(writes, hasLength(1));
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'retained NextGen browser queues post-rename refresh behind old read',
    (tester) async {
      var title = 'Original chat';
      var hold = false;
      var reads = 0;
      final stale = Completer<http.Response>();
      final writes = <http.Request>[];
      final browser = await NgD1Browser.create(
        MockClient((request) async {
          if (request.method == 'PATCH') {
            writes.add(request);
            title = (jsonDecode(request.body) as Map)['title'] as String;
            return http.Response(jsonEncode({'session': _row(title)}), 200);
          }
          if (request.url.path.endsWith('/messages')) {
            return http.Response('{"data":[]}', 200);
          }
          if (request.url.path.endsWith('/chat-id')) {
            return http.Response(jsonEncode({'session': _row(title)}), 200);
          }
          reads++;
          if (hold) {
            hold = false;
            return stale.future;
          }
          return http.Response(
            jsonEncode({
              'data': [_row(title)],
              'has_more': false,
            }),
            200,
          );
        }),
        connection: _connection(),
      );
      addTearDown(browser.dispose);
      addTearDown(() {
        if (!stale.isCompleted) {
          stale.complete(http.Response('{"data":[]}', 200));
        }
      });
      await browser.mount(tester);
      await ngD1Frames(tester);
      hold = true;
      final oldRead = browser.model.refresh();
      await ngD1Frames(tester);
      await ngD1OpenChat(tester, browser, browser.model.sessions.single);
      await _rename(tester, 'Renamed while load pending');
      expect(writes, hasLength(1));
      await ngD1Pop(tester);
      await ngD1Frames(tester);
      final before = reads;
      stale.complete(
        http.Response(
          jsonEncode({
            'data': [_row('Original chat')],
            'has_more': false,
          }),
          200,
        ),
      );
      await oldRead;
      await ngD1Frames(tester);
      expect(reads, greaterThan(before));
      expect(find.text('Renamed while load pending'), findsOneWidget);
      expect(find.text('Original chat'), findsNothing);
      expect(browser.model.sessions.single.preview, 'Original preview');
      await tester.enterText(
        find.byKey(const Key('ng-session-search')),
        'Original chat',
      );
      await ngD1Frames(tester);
      expect(find.text('Renamed while load pending'), findsNothing);
      await tester.enterText(
        find.byKey(const Key('ng-session-search')),
        'Renamed while load pending',
      );
      await ngD1Frames(tester);
      await tester.tap(find.text('Renamed while load pending'));
      await ngD1Frames(tester);
      expect(browser.opened.last.title, 'Renamed while load pending');
      expect(writes, hasLength(1));
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
