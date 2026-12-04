// Fresh NextGen metadata must not inherit an older request's readiness.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d1_browser.dart';
import 'support/ng_migration_d1_browser_flow.dart';

Map<String, dynamic> _tree(String label) => {
  'projects': [
    {
      'id': 'project',
      'label': label,
      'sessionIds': ['filed'],
      'sessionCount': 1,
    },
  ],
};
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final oldTreeFirst in [true, false]) {
    testWidgets(
      'fresh active metadata keeps readiness, Quick IDs and pins: oldTreeFirst=$oldTreeFirst',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final preferences = await SharedPreferences.getInstance();
        final quick = QuickChatStore(
          preferences,
          connectionId: 'active-metadata',
        );
        final expired = DateTime.now().subtract(const Duration(days: 1));
        await quick.record('quick', expiresAt: expired);
        await quick.record('outside-window', expiresAt: expired);
        final oldTree = Completer<Map<String, dynamic>>();
        final freshTree = Completer<Map<String, dynamic>>();
        final oldArchive = Completer<http.Response>();
        var trees = 0;
        addTearDown(() {
          if (!oldTree.isCompleted) oldTree.complete(_tree('Old Project'));
          if (!freshTree.isCompleted) {
            freshTree.complete(_tree('Fresh Project'));
          }
          if (!oldArchive.isCompleted) {
            oldArchive.complete(
              http.Response('{"sessions":[],"total":0}', 200),
            );
          }
        });
        final rows = [
          for (final (id, title) in [
            ('filed', 'Filed chat'),
            ('quick', 'Promoted Quick'),
            ('loose', 'New expired Quick'),
          ])
            {
              'id': id,
              'title': title,
              'source': 'cli',
              'model': 'fixture',
              'message_count': 4,
              'pinned': id == 'filed',
              'started_at': 1,
              'last_active': 2,
            },
        ];
        final browser = await NgD1Browser.create(
          MockClient((request) async {
            if (request.url.path == '/') {
              return http.Response(
                'window.__HERMES_SESSION_TOKEN__="fixture-token";',
                200,
              );
            }
            if (request.url.queryParameters['archived'] == 'only') {
              return oldArchive.future;
            }
            return http.Response(
              jsonEncode({'sessions': rows, 'has_more': false}),
              200,
            );
          }),
          id: 'active-metadata',
          rpc: (method, params) {
            expect(method, 'projects.tree');
            return ++trees == 1 ? oldTree.future : freshTree.future;
          },
        );
        addTearDown(browser.dispose);
        await browser.mount(tester);
        await ngD1Frames(tester);
        expect(browser.model.sessions.map((s) => s.id), contains('filed'));
        expect(
          browser.model.sessions.singleWhere((s) => s.id == 'filed').pinned,
          isTrue,
        );
        final repository = browser.gateway.projects(preferences).repository;
        final oldRead = repository
            .overview(refresh: true)
            .then<Object?>((value) => value, onError: (Object error) => error);
        final archiveRead = browser.gateway.dashboard.getArchivedSessions();
        await quick.promote('quick');
        await quick.record('loose', expiresAt: expired);
        await browser.mount(
          tester,
          page: NgUnassignedPage(onOpenSession: browser.opened.add),
        );
        await ngD1Frames(tester);
        expect(trees, 2);
        expect(find.text('Filed chat'), findsNothing);
        expect(find.text('Promoted Quick'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(find.text('No unassigned chats'), findsNothing);
        if (oldTreeFirst) {
          oldTree.complete(_tree('Old Project'));
          await ngD1Frames(tester);
          expect(find.text('Filed chat'), findsNothing);
          expect(find.text('Promoted Quick'), findsNothing);
          expect(find.byType(LinearProgressIndicator), findsOneWidget);
        }
        freshTree.complete(_tree('Fresh Project'));
        await ngD1Frames(tester);
        expect(find.text('Filed chat'), findsNothing);
        expect(find.text('Promoted Quick'), findsOneWidget);
        expect(find.text('New expired Quick'), findsOneWidget);
        if (!oldTreeFirst) oldTree.complete(_tree('Old Project'));
        oldArchive.complete(http.Response('{"sessions":[],"total":0}', 200));
        await archiveRead;
        await oldRead;
        await ngD1Frames(tester);
        expect(find.text('Filed chat'), findsNothing);
        expect(find.text('Promoted Quick'), findsOneWidget);
        expect(
          (await repository.overview()).projects.single.label,
          'Fresh Project',
        );
        await browser.mount(tester);
        await ngD1Frames(tester);
        expect(find.text('PINNED'), findsOneWidget);
        await browser.mount(
          tester,
          page: NgArchivedPage(onOpenSession: browser.opened.add),
        );
        await ngD1Frames(tester);
        expect(
          find.text('New expired Quick'),
          findsOneWidget,
          reason:
              'expired Quick retention remains visible in the actual archive destination',
        );
        expect(find.text('Promoted Quick'), findsNothing);
        final saved = await quick.load();
        expect(
          saved.expiries.keys,
          unorderedEquals(['quick', 'loose', 'outside-window']),
        );
        expect(saved.promoted, {'quick'});
        expect(saved.archivedAt(DateTime.now()), {'loose', 'outside-window'});
        await tester.pumpWidget(const SizedBox.shrink());
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
