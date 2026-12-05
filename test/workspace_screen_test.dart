// Root migration: real NextGen navigation/controllers plus REST and WS I/O.
// Missing Classic operations remain enabled below and in root-migration.md.
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/core/services/chat_space_store.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/core/services/server_profile_switcher.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/screens/assets_screen.dart';
import 'package:hermes_android/core/screens/files_screen.dart';
import 'package:hermes_android/core/screens/nous_portal_screen.dart';
import 'package:hermes_android/core/widgets/project_detail_screen.dart';
import 'package:hermes_android/core/widgets/projects_pane.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/models_page.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/projects_page.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d3_root_fixture.dart';
import 'support/markdown_file_fixture.dart';

Future<void> _projects(WidgetTester tester) async {
  await rootDestination(tester, 'More');
  await rootTap(tester, find.text('Projects'));
}

Future<void> _menu(WidgetTester tester, String text) async {
  final finder = find.text(text);
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      250,
      scrollable: find.byType(Scrollable).last,
    );
  }
  await tester.ensureVisible(finder.first);
  await tester.pump();
  await rootTap(tester, finder);
}

Future<void> _new(WidgetTester tester) async {
  await rootSidebar(tester);
  await rootTap(
    tester,
    find.descendant(
      of: find.byType(NgSessionsSidebar),
      matching: find.text('New chat'),
    ),
  );
}

Map<String, dynamic> _tree({int count = 1}) => {
  'projects': [
    {
      'id': '__no_project__',
      'label': 'Home',
      'isNoProject': true,
      'sessionCount': 1,
      'sessionIds': ['s_home'],
      'previewSessions': [],
    },
    {
      'id': 'p1',
      'label': 'Hermes Android',
      'isNoProject': false,
      'sessionCount': count,
      'sessionIds': ['s_filed'],
      'previewSessions': [],
    },
  ],
  'scoped_session_ids': ['s_home', 's_filed'],
  'active_id': null,
};
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  rootTestWidgets(
    'root keeps one IME resize owner through repeated keyboard hides',
    (tester) async {
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester, size: const Size(400, 800));
      for (final inset in [280.0, 0.0, 340.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await rootFrames(tester);
        final scaffold = find
            .descendant(
              of: find.byType(NgMainPage),
              matching: find.byType(Scaffold),
            )
            .first;
        expect(tester.getRect(scaffold).bottom, 800);
        expect(tester.takeException(), isNull);
      }
    },
  );
  rootTestWidgets(
    'More provider discovery remains lazy single-flight and retryable',
    (tester) async {
      final held = Completer<http.Response>();
      addTearDown(() {
        if (!held.isCompleted) held.complete(rootJson({}, 503));
      });
      var reads = 0;
      final f = await RootFixture.create(
        tester,
        respond: (r) async {
          if (!r.url.path.endsWith('/model/options')) return null;
          if (++reads == 1) return held.future;
          return rootJson({
            'providers': [
              {'slug': 'openrouter'},
              {'slug': 'openai'},
              {'slug': 'unsupported'},
            ],
          });
        },
      );
      await f.mount(tester);
      expect(reads, 0);
      await rootDestination(tester, 'More');
      expect(
        reads,
        1,
        reason:
            'NgMorePage hard-codes providers and performs no capability discovery.',
      );
      await rootBack(tester);
      await rootFrames(tester);
      await rootDestination(tester, 'More');
      expect(reads, 1);
      held.complete(rootJson({}, 503));
      await rootFrames(tester);
      await rootBack(tester);
      await rootFrames(tester);
      await rootDestination(tester, 'More');
      expect(reads, 2);
      expect(find.text('unsupported'), findsNothing);
      await _menu(tester, 'Nous Portal');
      expect(find.byType(NousPortalScreen), findsOneWidget);
    },
  );
  rootTestWidgets('Projects exposes retained local-space migration review', (
    tester,
  ) async {
    final f = await RootFixture.create(tester, wire: true);
    await ChatSpaceStore(
      f.prefs,
      connectionId: connectionProfileScopeKey(
        f.connection.id,
        f.gateway.profile,
      ),
    ).createSpace('Hermes Android');
    f.projects = [rootProject('p1', 'Hermes Android')];
    await f.mount(tester);
    await _projects(tester);
    expect(find.text('Review local spaces'), findsOneWidget);
    await rootTap(tester, find.text('Review local spaces'));
    expect(f.calls('projects.list'), isNotEmpty);
    expect(f.calls('projects.create'), isEmpty);
    expect(f.calls('session.workspace.move'), isEmpty);
  });
  rootTestWidgets(
    'root session browser opens exactly one real owner with exact REST credentials',
    (tester) async {
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester);
      expect(find.byType(NgSessionsSidebar), findsOneWidget);
      final model = f.model(tester);
      expect(model.sessions.single.id, 's1');
      await rootTap(
        tester,
        find.descendant(
          of: find.byType(NgSessionsSidebar),
          matching: find.text('Roadmap slice'),
        ),
      );
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.gateway, same(f.gateway));
      expect(chat.storedId, 's1');
      final history = f.requests
          .where((r) => r.url.path.endsWith('/sessions/s1/messages'))
          .toList();
      expect(history, hasLength(1));
      expect(history.single.headers['authorization'], 'Bearer root-key');
      expect(find.byType(NgChatView), findsOneWidget);
      await rootTap(
        tester,
        find.descendant(
          of: find.byType(NgSessionsSidebar),
          matching: find.text('Roadmap slice'),
        ),
      );
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat,
        same(chat),
      );
      expect(f.model(tester), same(model));
    },
  );
  rootTestWidgets(
    'browser filter, search and model survive a covering destination',
    (tester) async {
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester);
      final model = f.model(tester);
      await rootTap(tester, find.widgetWithText(ChoiceChip, 'Running'));
      await tester.enterText(
        find.byKey(const Key('ng-session-search')),
        'Roadmap',
      );
      await rootFrames(tester);
      await rootDestination(tester, 'Scheduled');
      await rootBack(tester);
      await rootFrames(tester);
      expect(f.model(tester), same(model));
      expect(model.query, 'Roadmap');
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Running'))
            .selected,
        isTrue,
      );
    },
  );
  rootTestWidgets(
    'chat row preserves server project label and owner instead of inventing membership',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.projects = [rootProject('p1', 'Hermes Android')];
      f.tree = _tree();
      f.rows = [rootRow('s_filed', 'In project')];
      await f.mount(tester);
      final overview = f.gateway
          .projects(f.prefs)
          .repository
          .overview(refresh: true);
      await rootFrames(tester);
      await rootAwait(tester, overview);
      await rootFrames(tester);
      final row = find
          .ancestor(
            of: find.text('In project').first,
            matching: find.byType(Material),
          )
          .first;
      expect(
        find.descendant(of: row, matching: find.text('Hermes Android')),
        findsOneWidget,
        reason: 'NgSessionsSidebar does not render project membership labels.',
      );
      await rootTap(tester, find.text('In project'));
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
        's_filed',
      );
    },
  );
  rootTestWidgets(
    'held project overview never blocks session history or owner orientation',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      final gate = Completer<Map<String, dynamic>>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete({'projects': []});
      });
      f.onRpc = (method, _) async =>
          method == 'projects.tree' ? gate.future : null;
      await f.mount(tester);
      final overview = f.gateway
          .projects(f.prefs)
          .repository
          .overview(refresh: true);
      await rootFrames(tester);
      expect(find.text('Miniserver'), findsOneWidget);
      await rootTap(tester, find.text('Roadmap slice'));
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
        's1',
      );
      expect(
        f.requests.where((r) => r.url.path.endsWith('/sessions/s1/messages')),
        isNotEmpty,
      );
      gate.complete({'projects': []});
      await rootAwait(tester, overview);
    },
  );
  rootTestWidgets(
    'Projects opens real detail, deletes only confirmed project and refreshes list',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.projects = [
        rootProject('p1', 'Delete me'),
        rootProject('p2', 'Keep me'),
      ];
      await f.mount(tester);
      await _projects(tester);
      expect(find.byType(ProjectsPane), findsOneWidget);
      await rootTap(tester, find.text('Delete me'));
      expect(find.byType(ProjectDetailScreen), findsOneWidget);
      expect(find.text('Delete me'), findsWidgets);
      await rootTap(tester, find.byTooltip('Project actions'));
      await rootTap(tester, find.text('Delete project'));
      expect(f.calls('projects.delete'), isEmpty);
      await rootTap(tester, find.widgetWithText(TextButton, 'Delete'));
      expect(f.calls('projects.delete').single['params']['id'], 'p1');
      expect(find.byType(ProjectDetailScreen), findsNothing);
      expect(find.text('Delete me'), findsNothing);
      expect(find.text('Keep me'), findsOneWidget);
    },
  );
  rootTestWidgets('returning from project detail refreshes server chat count', (
    tester,
  ) async {
    final f = await RootFixture.create(tester, wire: true);
    f.projects = [rootProject('p1', 'Hermes Android', cwd: '/srv/p1')];
    f.tree = _tree(count: 0);
    await f.mount(tester);
    await _projects(tester);
    expect(find.text('0 chats'), findsOneWidget);
    await rootTap(tester, find.text('Hermes Android'));
    f.tree = _tree(count: 4);
    await rootTap(tester, find.byType(BackButton).last);
    expect(find.text('4 chats'), findsOneWidget);
    expect(f.calls('projects.tree').length, greaterThan(1));
  });
  rootTestWidgets(
    'project detail plus creates cwd-bound chat and no assignment writes on binding',
    (tester) async {
      final f = await RootFixture.create(
        tester,
        wire: true,
        profile: 'research',
      );
      f.projects = [
        rootProject(
          'p1',
          'Hermes Android',
          cwd: '/srv/projects/hermes-android',
        ),
      ];
      await f.mount(tester);
      await _projects(tester);
      await rootTap(tester, find.text('Hermes Android'));
      await rootTap(tester, find.byKey(kProjectNewChatButtonKey));
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.gateway, same(f.gateway));
      expect(chat.gateway.profile, 'research');
      expect(chat.workingDirectory, '/srv/projects/hermes-android');
      final sending = chat.send('Work in the project');
      await rootFrames(tester);
      await rootAwait(tester, sending);
      final create = f.calls('session.create').single['params'] as Map;
      expect(create['cwd'], '/srv/projects/hermes-android');
      expect(create['cwd_explicit'], isTrue);
      expect(create['profile'], 'research');
      expect(
        f
            .calls('projects.list')
            .every((r) => r['params']['profile'] == 'research'),
        isTrue,
      );
      expect(
        f.calls('prompt.submit').single['params']['session_id'],
        chat.runtimeId,
      );
      expect(chat.storedId, 'created-1');
      f.event('session.title', {
        'title': 'Bound title',
      }, sessionId: chat.runtimeId);
      f.event('session.title', {
        'title': 'Other title',
      }, sessionId: 'unrelated');
      await rootFrames(tester);
      expect(f.calls('session.workspace.move'), isEmpty);
      expect(f.calls('projects.assign'), isEmpty);
    },
  );
  rootTestWidgets(
    'folderless project cannot create an unfiled chat and explains refusal',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.projects = [rootProject('p1', 'Folderless')];
      await f.mount(tester);
      await _projects(tester);
      await rootTap(tester, find.text('Folderless'));
      await rootTap(tester, find.byKey(kProjectNewChatButtonKey));
      expect(find.byType(ProjectDetailScreen), findsOneWidget);
      expect(find.byType(NgChatView), findsNothing);
      expect(find.textContaining('no folder'), findsOneWidget);
      expect(f.calls('session.create'), isEmpty);
      expect(f.calls('prompt.submit'), isEmpty);
    },
  );
  rootTestWidgets(
    'project session callback owns navigation and never mounts a second chat',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.projects = [rootProject('p1', 'Hermes Android', cwd: '/srv/p1')];
      final opened = <String>[];
      await f.mount(
        tester,
        child: NgProjectsPage(
          onOpenSession: (s) => opened.add(s.id),
          onNewProjectChat: (p) => opened.add(p.id),
        ),
      );
      await rootTap(tester, find.text('Hermes Android'));
      await rootTap(tester, find.byKey(kProjectNewChatButtonKey));
      expect(opened, ['p1']);
      expect(find.byType(NgChatView), findsNothing);
      expect(f.calls('session.create'), isEmpty);
    },
  );
  rootTestWidgets(
    'REST-only Projects explains unsupported gateway without hanging forever',
    (tester) async {
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester);
      await _projects(tester);
      await tester.pump(const Duration(seconds: 9));
      await rootFrames(tester);
      expect(find.textContaining('Desktop Gateway'), findsWidgets);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(f.calls('projects.list'), isEmpty);
    },
  );
  rootTestWidgets(
    'root cached chat retains recovery owner and request while visiting More',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      await rootTap(tester, find.text('Roadmap slice'));
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      f.request('r1', 'approval', {
        'session_id': chat.runtimeId,
        'command': 'private command',
      });
      await rootFrames(tester);
      await rootDestination(tester, 'More');
      await rootBack(tester);
      await rootFrames(tester);
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat,
        same(chat),
      );
      expect(chat.gateway, same(f.gateway));
      expect(chat.request?.request.id, 'r1');
      expect(f.calls('session.resume'), hasLength(1));
      expect(f.answers, isEmpty);
    },
  );
  rootTestWidgets(
    'returning to chats refreshes the current history authority',
    (tester) async {
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester, size: const Size(400, 800));
      await rootSidebar(tester);
      await rootTap(tester, find.text('Roadmap slice'));
      final reads = f.activeReads.length;
      f.rows = [rootRow('s1', 'Renamed elsewhere')];
      await rootSidebar(tester);
      expect(f.activeReads.length, greaterThan(reads));
      expect(find.text('Renamed elsewhere'), findsOneWidget);
    },
  );
  rootTestWidgets(
    'failed session read remains retryable by actual refresh and never claims empty',
    (tester) async {
      var failRead = true;
      final f = await RootFixture.create(
        tester,
        rest: true,
        respond: (r) async => failRead && r.url.path.endsWith('/sessions')
            ? rootJson({}, 503)
            : null,
      );
      await f.mount(tester);
      final model = f.model(tester);
      expect(model.error, isNotNull);
      expect(find.text('No chats yet'), findsNothing);
      final reads = f.activeReads.length;
      failRead = false;
      final refresh = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator).first)
          .onRefresh();
      await rootFrames(tester);
      await refresh;
      expect(f.activeReads.length, reads + 1);
      expect(model.error, isNull);
      expect(model.sessions.single.id, 's1');
      expect(find.text('Roadmap slice'), findsWidgets);
    },
  );
  rootTestWidgets(
    'global search focuses the actual sidebar and filters session results',
    (tester) async {
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester);
      final search = find.byKey(const Key('ng-session-search'));
      await tester.tap(search);
      await tester.enterText(search, 'Roadmap');
      await rootFrames(tester);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(f.model(tester).query, 'Roadmap');
      expect(find.text('Roadmap slice'), findsWidgets);
    },
  );
  rootTestWidgets(
    'More routes model management with selected profile and returns',
    (tester) async {
      final f = await RootFixture.create(tester, profile: 'selected-profile');
      await f.mount(tester);
      await rootDestination(tester, 'More');
      await _menu(tester, 'Model management');
      expect(find.byType(NgModelsPage), findsOneWidget);
      expect(
        tester
            .widget<NgModelsPage>(find.byType(NgModelsPage))
            .connection
            .gatewayProfile,
        'selected-profile',
      );
      final modelReads = f.requests
          .where((r) => r.url.path.contains('/model'))
          .toList();
      expect(modelReads, isNotEmpty);
      expect(
        modelReads.every(
          (r) => r.url.queryParameters['profile'] == 'selected-profile',
        ),
        isTrue,
      );
      await rootBack(tester);
      await rootFrames(tester);
      expect(find.byType(NgMorePage), findsOneWidget);
    },
  );
  for (final homeBucket in [false, true]) {
    rootTestWidgets(
      'Unassigned native route excludes real project claims (Home bucket: $homeBucket)',
      (tester) async {
        final f = await RootFixture.create(tester, wire: true);
        f.tree = homeBucket
            ? _tree()
            : {'projects': [], 'scoped_session_ids': []};
        f.rows = [
          rootRow('s_home', 'Unfiled chat'),
          if (homeBucket) rootRow('s_filed', 'Filed chat'),
        ];
        await f.mount(tester);
        await rootDestination(tester, 'More');
        await rootTap(tester, find.byKey(const Key('ng-more-unassigned')));
        expect(find.byType(NgUnassignedPage), findsOneWidget);
        expect(find.text('Unfiled chat'), findsOneWidget);
        expect(find.text('Filed chat'), findsNothing);
        expect(f.calls('projects.tree'), isNotEmpty);
        await rootTap(tester, find.text('Unfiled chat'));
        expect(
          tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
          's_home',
        );
        expect(
          f.calls('session.resume').last['params']['session_id'],
          's_home',
        );
      },
    );
  }
  for (final entry in ['More > Files', 'More > Assets', 'project folder']) {
    rootTestWidgets(
      'NextGen $entry opens exact Markdown bytes and safe preview',
      (tester) async {
        final backend = MarkdownDashboardFixture();
        final f = await RootFixture.create(
          tester,
          wire: true,
          respond: (r) async {
            if (r.url.path.contains('/fs/') ||
                r.url.path.endsWith('/messages') ||
                r.url.path.endsWith('/sessions')) {
              return backend.respond(r);
            }
            return null;
          },
        );
        f.projects = [
          rootProject(
            'p1',
            'Field project',
            cwd: MarkdownDashboardFixture.directory,
          ),
        ];
        await f.mount(tester, size: markdownViewport);
        final project = entry == 'project folder',
            assets = entry == 'More > Assets';
        if (project) {
          await _projects(tester);
          await rootTap(tester, find.text('Field project'));
        } else {
          await rootDestination(tester, 'More');
        }
        await _menu(tester, assets ? 'Assets' : 'Files');
        if (project) {
          await rootTap(tester, find.text(MarkdownDashboardFixture.directory));
        }
        await rootTap(tester, find.text(MarkdownDashboardFixture.filename));
        await waitForMarkdownDownload(tester);
        await rootFrames(tester);
        await verifyMarkdownPreview(tester);
        expect(
          backend.requests.where((u) => u.path.endsWith('/fs/default-cwd')),
          hasLength(project || assets ? 0 : 1),
        );
        expect(f.calls('prompt.submit'), isEmpty);
      },
      variant: markdownPlatforms,
    );
  }
  rootTestWidgets(
    'More native Files issues a default-directory read without opening a chat',
    (tester) async {
      final backend = MarkdownDashboardFixture();
      final f = await RootFixture.create(
        tester,
        wire: true,
        respond: (r) async =>
            r.url.path.contains('/fs/') ? backend.respond(r) : null,
      );
      await f.mount(tester);
      await rootDestination(tester, 'More');
      await _menu(tester, 'Files');
      expect(find.byType(FilesScreen), findsOneWidget);
      expect(
        backend.requests.where((u) => u.path.endsWith('/fs/default-cwd')),
        hasLength(1),
      );
      expect(find.text(MarkdownDashboardFixture.filename), findsOneWidget);
      expect(f.calls('session.create'), isEmpty);
    },
  );
  rootTestWidgets(
    'Assets opens exact source chat and remains reachable after returning',
    (tester) async {
      final f = await RootFixture.create(
        tester,
        wire: true,
        respond: (r) async {
          if (r.url.path.endsWith('/sessions')) {
            return rootPage([rootRow('asset-source', 'Asset source')]);
          }
          if (r.url.path.endsWith('/messages')) {
            return rootJson({
              'messages': [
                {
                  'id': 1,
                  'role': 'assistant',
                  'content': 'MEDIA:/out/chart.png',
                  'timestamp': 10,
                },
              ],
              'data': [
                {
                  'id': 1,
                  'role': 'assistant',
                  'content': 'MEDIA:/out/chart.png',
                  'timestamp': 10,
                },
              ],
              'total': 1,
            });
          }
          return null;
        },
      );
      await f.mount(tester);
      await rootDestination(tester, 'More');
      await _menu(tester, 'Assets');
      expect(find.byType(AssetsScreen), findsOneWidget);
      expect(find.text('chart.png'), findsOneWidget);
      await rootTap(tester, find.text('Open chat: Asset source'));
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
        'asset-source',
      );
      expect(
        f.calls('session.resume').single['params']['session_id'],
        'asset-source',
      );
      await rootDestination(tester, 'More');
      await _menu(tester, 'Assets');
      expect(find.text('chart.png'), findsOneWidget);
      expect(
        f.requests.where((r) => r.url.path.endsWith('/fs/download')),
        isEmpty,
      );
    },
  );
  rootTestWidgets(
    'dashboard fallback invokes exact configured authority once',
    (tester) async {
      final f = await RootFixture.create(tester);
      final opened = <String>[];
      await f.mount(
        tester,
        child: NgMorePage(
          onOpenSession: (_) {},
          onOpenDashboard: (url) async => opened.add(url),
        ),
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('ng-more-open-dashboard')),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      await rootTap(tester, find.byKey(const Key('ng-more-open-dashboard')));
      expect(opened, [f.gateway.dashboard.baseUrl]);
      expect(f.requests.where((r) => r.method != 'GET'), isEmpty);
    },
  );
  rootTestWidgets(
    'unmounting Projects does not close the gateway-owned repository',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.projects = [rootProject('p1', 'Hermes Android')];
      await f.mount(tester);
      await _projects(tester);
      final repository = f.gateway.projects(f.prefs).repository;
      await tester.pumpWidget(const SizedBox());
      await rootFrames(tester);
      final before = f.calls('projects.list').length;
      final refreshed = repository.refresh();
      await rootFrames(tester);
      await rootAwait(tester, refreshed);
      expect(f.calls('projects.list').length, before + 1);
      expect(repository.current.projects.single.id, 'p1');
      expect(tester.takeException(), isNull);
    },
  );
  rootTestWidgets(
    'new root chat creates distinct sessions only on explicit send',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      final ids = <String>[];
      for (var i = 0; i < 2; i++) {
        await _new(tester);
        final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
        expect(chat.workingDirectory, isNull);
        final sending = chat.send('Prompt $i');
        await rootFrames(tester);
        await rootAwait(tester, sending);
        ids.add(chat.storedId!);
      }
      expect(ids.toSet(), hasLength(2));
      expect(f.calls('session.create'), hasLength(2));
      // Native composition frames the actual wire text; captures remain raw.
      expect(f.calls('prompt.submit').map((r) => r['params']['text']), [
        AndroidPromptContext.forModel('Prompt 0'),
        AndroidPromptContext.forModel('Prompt 1'),
      ]);
      expect(f.calls('session.workspace.move'), isEmpty);
    },
  );
  rootTestWidgets(
    'launcher Quick Chat opens a fresh composer without a picker or automatic send',
    (tester) async {
      final launch = AndroidLaunchIntentService();
      addTearDown(launch.dispose);
      launch.pendingQuickChat.value = true;
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester, launch: launch);
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.isNew, isTrue);
      expect(chat.workingDirectory, isNull);
      expect(launch.pendingQuickChat.value, isFalse);
      expect(f.requests.where((r) => r.method == 'POST'), isEmpty);
    },
  );
  for (final projectCount in [0, 1, 2]) {
    rootTestWidgets(
      'global New retains Quick and Project choices with $projectCount projects',
      (tester) async {
        final f = await RootFixture.create(tester, wire: true);
        f.projects = List.generate(
          projectCount,
          (i) => rootProject('p$i', 'Project $i', cwd: '/srv/p$i'),
        );
        await f.mount(tester);
        await _new(tester);
        // NgMainPage._newChat currently bypasses the validated choice sheet.
        // Retain selection/disabled reason and resulting cwd, not just visibility.
        final projectOption = find.widgetWithText(ListTile, 'Project chat');
        expect(projectOption, findsOneWidget);
        if (projectCount == 0) {
          expect(tester.widget<ListTile>(projectOption).enabled, isFalse);
          expect(find.textContaining('project'), findsWidgets);
          await rootTap(tester, find.text('Quick chat'));
          expect(
            tester
                .widget<NgChatView>(find.byType(NgChatView))
                .chat
                .workingDirectory,
            isNull,
          );
        } else {
          await rootTap(tester, projectOption);
          if (projectCount > 1) await rootTap(tester, find.text('Project 1'));
          final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
          expect(chat.workingDirectory, '/srv/p${projectCount - 1}');
          expect(f.calls('session.workspace.move'), isEmpty);
        }
      },
    );
  }
  rootTestWidgets('dismissing New choice sheet creates and submits nothing', (
    tester,
  ) async {
    final f = await RootFixture.create(tester, wire: true);
    await f.mount(tester);
    await _new(tester);
    final choice = find.text('Quick chat');
    expect(choice, findsOneWidget);
    Navigator.of(tester.element(choice)).pop();
    await rootFrames(tester);
    expect(f.calls('session.create'), isEmpty);
    expect(f.calls('prompt.submit'), isEmpty);
  });
  rootTestWidgets(
    'global New refuses a folderless project instead of silently opening unassigned',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.projects = [rootProject('p1', 'Folderless')];
      await f.mount(tester);
      await _new(tester);
      await rootTap(tester, find.text('Project chat'));
      expect(find.textContaining('no folder'), findsOneWidget);
      expect(f.calls('session.create'), isEmpty);
      expect(f.calls('prompt.submit'), isEmpty);
    },
  );
  rootTestWidgets(
    'shared text requires review then applies Summarize without sending',
    (tester) async {
      final share = AndroidShareIntentService();
      addTearDown(share.dispose);
      share.pendingShare.value = const AndroidSharePayload(
        text: 'https://example.com/story',
      );
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(tester, share: share);
      expect(
        find.text('Share to Hermes'),
        findsOneWidget,
        reason:
            'NgMainPage._onExternalAction currently opens a raw prefill without the review sheet.',
      );
      await rootTap(tester, find.text('Summarize'));
      await rootTap(tester, find.text('Continue'));
      final composer = tester.widget<TextField>(
        find.byKey(const Key('ng-composer-field')),
      );
      expect(composer.controller!.text, contains('Summarize this content'));
      expect(composer.controller!.text, contains('https://example.com/story'));
      expect(f.requests.where((r) => r.method == 'POST'), isEmpty);
    },
  );
  rootTestWidgets(
    'shared text can be reviewed directly into a selected Project',
    (tester) async {
      final share = AndroidShareIntentService();
      addTearDown(share.dispose);
      share.pendingShare.value = const AndroidSharePayload(
        text: 'Project source material',
      );
      final f = await RootFixture.create(tester, wire: true);
      f.projects = [rootProject('p1', 'Hermes Android', cwd: '/srv/p1')];
      await f.mount(tester, share: share);
      await rootTap(tester, find.text('Project chat'));
      await rootTap(tester, find.text('Continue'));
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.workingDirectory, '/srv/p1');
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('ng-composer-field')))
            .controller!
            .text,
        contains('Project source material'),
      );
      expect(f.calls('prompt.submit'), isEmpty);
      expect(f.calls('session.workspace.move'), isEmpty);
    },
  );
  rootTestWidgets(
    'shared file requires safe-area confirmation before becoming composer attachment',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('ng-root-share-'),
      ))!;
      addTearDown(() => tester.runAsync(() => dir.delete(recursive: true)));
      final file = File('${dir.path}/report.txt');
      await tester.runAsync(() => file.writeAsString('Shared report'));
      final share = AndroidShareIntentService();
      addTearDown(share.dispose);
      share.pendingShare.value = AndroidSharePayload(
        files: [
          AndroidSharedFile(
            path: file.path,
            name: 'report.txt',
            mediaType: 'text/plain',
            byteLength: 13,
          ),
        ],
      );
      final f = await RootFixture.create(tester, rest: true);
      await f.mount(
        tester,
        share: share,
        padding: const EdgeInsets.only(top: 44),
      );
      expect(find.text('1 attachment'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Share to Hermes')).dy,
        greaterThanOrEqualTo(44),
      );
      await rootTap(tester, find.text('Continue'));
      expect(find.text('report.txt'), findsWidgets);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('ng-composer-field')))
            .controller!
            .text,
        'Review the attached content.',
      );
      expect(f.requests.where((r) => r.method == 'POST'), isEmpty);
    },
  );
  for (final deleted in [false, true]) {
    rootTestWidgets(
      'Activity opens only an existing owner; deleted chat=$deleted',
      (tester) async {
        final f = await RootFixture.create(tester, wire: true);
        if (deleted) f.rows = [];
        await f.mount(tester);
        f.request('attention', 'approval', {
          'session_id': 's1',
          'command': 'private command',
        });
        await rootFrames(tester);
        final reads = f.activeReads.length;
        await rootOperationalActivity(tester);
        expect(find.text('private command'), findsNothing);
        await rootTap(
          tester,
          find.text(deleted ? 'Untitled chat' : 'Roadmap slice'),
        );
        if (deleted) {
          expect(find.byType(NgChatView), findsNothing);
          expect(f.calls('session.resume'), isEmpty);
        } else {
          expect(
            tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
            's1',
          );
        }
        expect(f.activeReads.length, reads);
      },
    );
  }
  rootTestWidgets(
    'actionable Inbox excludes running/completed work and opens blocked owner',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.rows = [
        rootRow('blocked', 'Approve deployment'),
        rootRow('failed', 'Repair failed turn'),
        rootRow('running', 'Still running'),
      ];
      await f.mount(tester);
      await rootTap(tester, find.text('Repair failed turn'));
      final failed = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      final failSend = failed.send('Fail this task');
      await rootFrames(tester);
      await rootAwait(tester, failSend);
      f.event('turn.error', {
        'message': 'Task failed',
      }, sessionId: failed.runtimeId);
      await rootFrames(tester);
      expect(failed.lastTurnFailed, isTrue);
      await rootTap(
        tester,
        find.descendant(
          of: find.byType(NgSessionsSidebar),
          matching: find.text('Still running'),
        ),
      );
      final running = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      final runSend = running.send('Keep running');
      await rootFrames(tester);
      await rootAwait(tester, runSend);
      expect(running.running, isTrue);
      f.request('blocked-r', 'approval', {
        'session_id': 'blocked',
        'command': 'private command',
      });
      await rootFrames(tester);
      await rootTap(tester, find.byTooltip('Open inbox (2)'));
      expect(find.text('Repair failed turn'), findsOneWidget);
      expect(find.text('Still running'), findsNothing);
      await rootTap(tester, find.text('Approve deployment'));
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
        'blocked',
      );
      expect(f.answers, isEmpty);
    },
  );
  rootTestWidgets(
    'More refuses dashboard-only operations without a reachable host',
    (tester) async {
      final f = await RootFixture.create(
        tester,
        host: '   ',
        desktopGatewayUrl: 'https://host:8642',
      );
      final opened = <String>[];
      await f.mount(
        tester,
        child: NgMorePage(
          onOpenSession: (_) {},
          onOpenDashboard: (url) async => opened.add(url),
        ),
      );
      await _menu(tester, 'Cron editor');
      expect(opened, isEmpty);
      expect(f.requests.where((r) => r.url.path.contains('/cron/')), isEmpty);
      expect(
        find.textContaining('Needs a reachable Hermes dashboard'),
        findsWidgets,
      );
    },
  );
  rootTestWidgets(
    'hidden root attention updates without list reads then clears on authoritative cancellation',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      final model = f.model(tester);
      await rootDestination(tester, 'More');
      final reads = f.activeReads.length;
      f.request('hidden-request', 'approval', {
        'session_id': 's1',
        'command': 'private command',
      });
      await rootFrames(tester);
      expect(f.gateway.needsYou, {'s1'});
      expect(f.activeReads.length, reads);
      await rootBack(tester);
      await rootFrames(tester);
      expect(model.topAttention, NgChatAttention.waiting);
      await rootTap(tester, find.widgetWithText(ChoiceChip, 'Needs you · 1'));
      expect(find.text('Roadmap slice'), findsOneWidget);
      expect(find.text('private command'), findsNothing);
      f.event('request.cancel', {
        'request_id': 'hidden-request',
        'reason': 'resolved',
      });
      await rootFrames(tester);
      expect(f.gateway.needsYou, isEmpty);
      expect(model.topAttention, isNot(NgChatAttention.waiting));
      expect(f.activeReads.length, reads);
      expect(f.answers, isEmpty);
    },
  );
  rootTestWidgets(
    'running work retains real turn state across root navigation',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester);
      await rootTap(tester, find.text('Roadmap slice'));
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      final send = chat.send('Do work');
      await rootFrames(tester);
      await rootAwait(tester, send);
      expect(chat.running, isTrue);
      expect(f.gateway.hasRunningChat, isTrue);
      await rootDestination(tester, 'More');
      expect(f.gateway.hasRunningChat, isTrue);
      expect(f.calls('prompt.submit'), hasLength(1));
      await rootBack(tester);
      await rootFrames(tester);
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat,
        same(chat),
      );
      f.event('turn.end', {}, sessionId: chat.runtimeId);
      await rootFrames(tester);
      expect(chat.running, isFalse);
      expect(f.gateway.hasRunningChat, isFalse);
      expect(f.calls('prompt.submit'), hasLength(1));
    },
  );
  rootTestWidgets(
    'Projects navigation retains gateway repository and refreshed state across visits',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.projects = [rootProject('p1', 'Hermes Android')];
      await f.mount(tester);
      await _projects(tester);
      final repository = f.gateway.projects(f.prefs).repository;
      expect(find.text('Hermes Android'), findsOneWidget);
      await rootBack(tester);
      await rootFrames(tester);
      await rootBack(tester);
      await rootFrames(tester);
      await _projects(tester);
      expect(f.gateway.projects(f.prefs).repository, same(repository));
      expect(find.text('Hermes Android'), findsOneWidget);
    },
  );
  rootTestWidgets(
    'More Cron editor performs its real job read and Settings is reachable after return',
    (tester) async {
      final f = await RootFixture.create(tester);
      await f.mount(tester);
      await rootDestination(tester, 'More');
      await _menu(tester, 'Cron editor');
      expect(
        f.requests.where((r) => r.url.path.endsWith('/cron/jobs')),
        isNotEmpty,
      );
      expect(find.byKey(const Key('ng-composer-field')), findsNothing);
      await rootBack(tester);
      await rootFrames(tester);
      await rootBack(tester);
      await rootFrames(tester);
      await rootDestination(tester, 'Settings');
      expect(find.text('Settings'), findsWidgets);
      expect(find.byKey(const Key('ng-composer-field')), findsNothing);
    },
  );

  rootTestWidgets(
    'Unassigned query survives Scheduled covering it and still opens exact chat',
    (tester) async {
      final f = await RootFixture.create(tester, wire: true);
      f.rows = [rootRow('one', 'Keep query'), rootRow('two', 'Other chat')];
      await f.mount(tester);
      await rootDestination(tester, 'More');
      await rootTap(tester, find.byKey(const Key('ng-more-unassigned')));
      await tester.enterText(
        find.byKey(const Key('ng-unassigned-search')),
        'Keep',
      );
      await rootFrames(tester);
      HermesDeepLinkService.shared.pendingLink.value =
          const HermesDeepLink.open('/scheduled');
      await rootFrames(tester);
      await rootBack(tester);
      await rootFrames(tester);
      expect(find.byType(NgUnassignedPage), findsOneWidget);
      expect(
        tester
                .widget<TextField>(
                  find.byKey(const Key('ng-unassigned-search')),
                )
                .controller
                ?.text ??
            tester
                .widget<EditableText>(find.byType(EditableText))
                .controller
                .text,
        'Keep',
      );
      expect(find.text('Other chat'), findsNothing);
      await rootTap(tester, find.text('Keep query'));
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat.storedId,
        'one',
      );
    },
  );
  rootTestWidgets(
    'launcher Quick Chat retains its lifecycle record after real session binding',
    (tester) async {
      final launch = AndroidLaunchIntentService();
      addTearDown(launch.dispose);
      launch.pendingQuickChat.value = true;
      final f = await RootFixture.create(tester, wire: true);
      await f.mount(tester, launch: launch);
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(f.calls('prompt.submit'), isEmpty);
      await rootAwait(tester, chat.send('Quick task'));
      final state = await QuickChatStore(
        f.prefs,
        connectionId: f.connection.id,
      ).load();
      expect(
        state.isQuick(chat.storedId!),
        isTrue,
        reason:
            'NgMainPage external Quick action loses the old QuickChatStore lifecycle.',
      );
      expect(state.expiresAtFor(chat.storedId!), isNotNull);
      expect(f.calls('prompt.submit'), hasLength(1));
    },
  );
}
