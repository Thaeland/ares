import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/session_search_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_workspace_browser.dart';

Map<String, dynamic> _row(String title) => {
  ...workspaceRow('chat-id', title, source: 'api_server'),
  'model': 'list-model',
  'preview': 'List preview',
};
Map<String, dynamic> _hit(String title, String snippet) => {
  ..._row(title),
  'model': 'search-model',
  'message_count': 9,
  'preview': 'Search preview',
  'snippet': snippet,
  'role': 'assistant',
  'pinned': true,
  '_lineage_root_id': 'lineage-root',
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final mode in [SessionSearchMode.server, SessionSearchMode.ai]) {
    for (final richMetadata in [false, true]) {
      testWidgets(
        'NextGen ${mode.name} rename ${richMetadata ? 'preserves rich hit metadata' : 'fences delayed titles and accepts later external edits'}',
        (tester) async {
          final connection = SavedConnection(
            id: 'search-rename-${mode.name}',
            label: 'Search connection',
            host: 'fixture',
            port: 8642,
            apiKey: 'test-key',
            gatewayPrefix: '/mobile',
            desktopGatewayUrl: 'https://desktop.invalid:9443/dashboard',
            dashboardProxied: true,
            deploymentToken: 'search-token',
          );
          final prefs = await SessionSearchPreferences.open();
          final identity = sessionSearchIdentity(connection);
          await prefs.saveMode(connectionIdentity: identity, mode: mode);
          await prefs.saveAiModel(
            connectionIdentity: identity,
            selection: const AiSearchModel(
              provider: 'test-provider',
              model: 'test-small-model',
            ),
          );
          const query = 'find telescope discussions';
          const rewritten = 'telescope optics';
          var title = 'Original title';
          var searches = 0;
          var rewrites = 0;
          var writes = 0;
          final delayed = workspaceHeld();
          final fixture = await WorkspaceFixture.create(
            tester,
            connection: connection,
            handle: (request) async {
              if (request.url.path == '/mobile/v1/search/rewrite') {
                rewrites++;
                expectSync(request.headers['authorization'], 'Bearer test-key');
                expectSync(jsonDecode(request.body), {
                  'query': query,
                  'provider': 'test-provider',
                  'model': 'test-small-model',
                });
                return workspaceJson({'query': rewritten});
              }
              expectSync(request.url.host, 'desktop.invalid');
              expectSync(
                request.headers['x-hermes-session-token'],
                'search-token',
              );
              expectSync(request.headers['authorization'], isNull);
              if (request.url.path.endsWith('/sessions/search')) {
                searches++;
                expectSync(request.url.path, '/dashboard/api/sessions/search');
                expectSync(
                  request.url.queryParameters['q'],
                  mode == SessionSearchMode.ai ? rewritten : query,
                );
                if (searches == 2) return delayed.future;
                return workspaceJson({
                  'results': [
                    _hit(title, 'Initial matching excerpt'),
                    {
                      ..._hit('Unrelated hit', 'Other excerpt'),
                      'id': 'other-id',
                    },
                  ],
                });
              }
              if (request.url.path.endsWith('/mutation-snapshot')) {
                expectSync(
                  request.url.path,
                  '/dashboard/api/sessions/chat-id/mutation-snapshot',
                );
                return workspaceJson({'detail': 'Not Found'}, 404);
              }
              if (request.method == 'PATCH') {
                writes++;
                expectSync(request.url.path, '/dashboard/api/sessions/chat-id');
                expectSync(jsonDecode(request.body), {
                  'title': 'Requested title',
                });
                title = 'Authoritative saved title';
                return workspaceJson({
                  'session': {'id': 'chat-id', 'title': title},
                });
              }
              if (request.url.path.endsWith('/sessions/chat-id')) {
                return workspaceJson({
                  'session': {'id': 'chat-id', 'title': title},
                });
              }
              if (request.url.path.endsWith('/config')) {
                return workspaceJson({});
              }
              expectSync(request.url.path, '/dashboard/api/sessions');
              return workspacePage([_row(title)]);
            },
          );
          await fixture.sidebar(tester);
          await tester.enterText(workspaceSearch(), query);
          await workspaceFrames(tester);
          expect(searches, 1);
          expect(find.text('Original title'), findsOneWidget);
          expect(find.text('Initial matching excerpt'), findsOneWidget);
          await workspaceMenu(tester, 'Original title', 'Rename');
          final input = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          );
          await tester.enterText(input, 'Requested title');
          final pending = fixture.model.refresh();
          await workspaceFrames(tester);
          expect(searches, 2);
          await tester.tap(find.widgetWithText(FilledButton, 'Save'));
          await workspaceFrames(tester);
          expect(writes, 1);
          expect(find.byType(AlertDialog), findsNothing);
          expect(find.text('Authoritative saved title'), findsOneWidget);
          expect(find.text('Requested title'), findsNothing);
          expect(find.text('Original title'), findsNothing);
          expect(find.text('Initial matching excerpt'), findsOneWidget);
          expect(find.text('Unrelated hit'), findsOneWidget);
          if (richMetadata) {
            final saved = fixture.model.sessions.singleWhere(
              (s) => s.id == 'chat-id',
            );
            expect(saved.model, 'search-model');
            expect(saved.messageCount, 9);
            expect(saved.preview, 'Search preview');
            expect(saved.pinned, isTrue);
            expect(saved.lineageRootId, 'lineage-root');
          }
          final publishedTitles = <String>[];
          final publishedExcerpts = <String?>[];
          fixture.model.addListener(() {
            final row = fixture.model.sessions
                .where((s) => s.id == 'chat-id')
                .firstOrNull;
            if (row != null) publishedTitles.add(row.title);
            publishedExcerpts.add(fixture.model.excerpts['chat-id']);
          });
          delayed.complete(
            workspaceJson({
              'results': [
                _hit('Original title', 'Delayed matching excerpt'),
                {..._hit('Unrelated hit', 'Other excerpt'), 'id': 'other-id'},
              ],
            }),
          );
          await workspaceFrames(tester);
          await pending;
          expect(publishedTitles, isNot(contains('Original title')));
          expect(publishedExcerpts, contains('Delayed matching excerpt'));
          expect(find.text('Other excerpt'), findsOneWidget);
          expect(fixture.model.query, query);
          expect(fixture.model.searchAccess.mode, mode);
          expect(
            find.byTooltip(
              mode == SessionSearchMode.ai
                  ? 'Search mode: AI + full-text'
                  : 'Search mode: Full-text (gateway)',
            ),
            findsOneWidget,
          );
          expect(
            tester.widget<TextField>(workspaceSearch()).controller!.text,
            query,
          );
          expect(rewrites, mode == SessionSearchMode.ai ? searches : 0);
          if (mode == SessionSearchMode.ai) {
            expect(fixture.model.rewrittenQuery, rewritten);
            expect(find.byKey(const Key('ng-ai-searched-for')), findsOneWidget);
          }
          title = 'Newer title from another device';
          final before = searches;
          await fixture.model.refresh();
          await workspaceFrames(tester);
          expect(searches, before + 1);
          expect(find.text(title), findsOneWidget);
          expect(find.text('Authoritative saved title'), findsNothing);
          expect(writes, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
