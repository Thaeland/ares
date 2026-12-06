import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/chat_space_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
import 'package:hermes_android/core/services/server_profile_switcher.dart';
import 'package:hermes_android/core/services/ws_client.dart' show JsonRpcError;
import 'package:hermes_android/core/widgets/project_detail_screen.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/projects_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_render_chat.dart';

Map<String, dynamic> _project(String id, String name) => {
  'id': id,
  'slug': name.toLowerCase().replaceAll(' ', '-'),
  'name': name,
  'archived': false,
  'created_at': 1,
  'folders': [
    {
      'path': '/srv/${name.toLowerCase().replaceAll(' ', '-')}',
      'label': name,
      'is_primary': true,
      'added_at': 1,
    },
  ],
};

class _ProjectsRpc {
  _ProjectsRpc({List<Map<String, dynamic>> projects = const []})
    : projects = List<Map<String, dynamic>>.from(projects);

  List<Map<String, dynamic>> projects;
  bool unsupported = false;
  final calls = <({String method, Map<String, dynamic> params})>[];

  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params,
  ) async {
    calls.add((method: method, params: Map<String, dynamic>.from(params)));
    if (unsupported && method == 'projects.list') {
      throw JsonRpcError(method, 'unknown method', code: -32601);
    }
    switch (method) {
      case 'projects.list':
        return {'projects': projects, 'active_id': null};
      case 'projects.tree':
        return {
          'projects': [
            for (final project in projects)
              {
                'id': project['id'],
                'label': project['name'],
                'sessionCount': 0,
                'lastActive': 1,
                'previewSessions': const [],
                'repos': const [],
              },
          ],
          'active_id': null,
          'scoped_session_ids': const [],
        };
      case 'projects.project_sessions':
        return {
          'project': {
            'id': params['project_id'],
            'name': projects.singleWhere(
              (p) => p['id'] == params['project_id'],
            )['name'],
            'repos': const [],
            'unassignedSessions': const [],
          },
        };
      case 'projects.create':
        final created = _project(
          'p${projects.length + 1}',
          params['name'] as String,
        );
        if (params['description'] case final String description) {
          created['description'] = description;
        }
        projects = [...projects, created];
        return {'project': created};
      case 'projects.update':
        projects = [
          for (final project in projects)
            if (project['id'] == params['id'])
              {...project, 'name': params['name']}
            else
              project,
        ];
        return {
          'project': projects.singleWhere((p) => p['id'] == params['id']),
        };
      default:
        return const <String, dynamic>{};
    }
  }
}

class _OwnedSessionsApi extends DashboardApiClient {
  _OwnedSessionsApi(super.dashboard, this.sessions) : super.withDashboard();

  final List<Session> sessions;
  final calls = <({int limit, int offset})>[];

  @override
  Future<SessionListPage> getSessionsPage({
    int limit = 50,
    int offset = 0,
    String? title,
    String? excludeSources,
    bool Function()? maySendSearch,
    Duration timeout = ApiClient.requestTimeout,
  }) async {
    calls.add((limit: limit, offset: offset));
    return SessionListPage(sessions: sessions, hasMore: false);
  }
}

const _assigned = Session(
  id: 'one',
  title: 'Assigned chat',
  model: 'test',
  source: 'api',
  messageCount: 1,
  isActive: false,
  preview: '',
  startedAt: 1,
);

const _unassigned = Session(
  id: 'two',
  title: 'Unassigned chat',
  model: 'test',
  source: 'api',
  messageCount: 1,
  isActive: false,
  preview: '',
  startedAt: 2,
);

Future<D6RenderGateway> _pumpProjects(
  WidgetTester tester,
  _ProjectsRpc rpc, {
  List<Session> sessions = const [],
  ValueChanged<Session>? onOpenSession,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final gateway = D6RenderGateway(onCall: rpc.call);
  gateway.api = _OwnedSessionsApi(gateway.dashboard, sessions);
  addTearDown(() {
    if (!gateway.isDisposed) gateway.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.light, NextGenLook.instance),
      home: NgScope(
        connManager: ConnectionManager(prefs),
        gateway: gateway,
        connections: [gateway.connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: NgProjectsPage(
          onOpenSession: onOpenSession ?? (_) {},
          onNewProjectChat: (_) {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return gateway;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'NextGen compatibility mode retains named local-space counts; Unassigned remains required',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final connection = d6RenderConnection();
      final store = ChatSpaceStore(
        prefs,
        connectionId: connectionProfileScopeKey(
          connection.id,
          connection.gatewayProfile,
        ),
      );
      final android = await store.createSpace('Hermes Android');
      await store.assignSession('one', android.id);
      final rpc = _ProjectsRpc()..unsupported = true;

      await _pumpProjects(
        tester,
        rpc,
        sessions: const [_assigned, _unassigned],
      );

      expect(find.text('Compatibility mode'), findsOneWidget);
      expect(find.text('Hermes Android'), findsOneWidget);
      expect(find.textContaining('1 chat'), findsNWidgets(2));
      expect(
        rpc.calls.where((call) => call.method.startsWith('projects.')),
        hasLength(1),
        reason: 'read-only compatibility must not mutate local Spaces',
      );
      // Product RED: Classic exposed all three counts directly. The actual
      // compatibility subtree only reports named local-space assignments;
      // it has neither the all-chat population nor an Unassigned browser.
      expect(
        (
          allChats: find.text('All chats').evaluate().length,
          unassigned: find.text('Unassigned').evaluate().length,
          allCount: find.text('2 chats').evaluate().length,
          oneCounts: find.textContaining('1 chat').evaluate().length,
        ),
        (allChats: 1, unassigned: 1, allCount: 1, oneCounts: 2),
      );
    },
  );

  testWidgets(
    'NextGen compatibility Unassigned browses and opens its exact owned session',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final connection = d6RenderConnection();
      final store = ChatSpaceStore(
        prefs,
        connectionId: connectionProfileScopeKey(
          connection.id,
          connection.gatewayProfile,
        ),
      );
      final android = await store.createSpace('Hermes Android');
      await store.assignSession(_assigned.id, android.id);
      final rpc = _ProjectsRpc()..unsupported = true;
      Session? opened;

      await _pumpProjects(
        tester,
        rpc,
        sessions: const [_assigned, _unassigned],
        onOpenSession: (session) => opened = session,
      );

      final unassigned = find.text('Unassigned');
      if (unassigned.evaluate().isNotEmpty) {
        await tester.tap(unassigned);
        await tester.pumpAndSettle();
      }
      final ownedRow = find.text(_unassigned.title);
      if (ownedRow.evaluate().isNotEmpty) {
        await tester.tap(ownedRow);
        await tester.pumpAndSettle();
      }
      expect(
        (
          unassignedLabels: unassigned.evaluate().length,
          ownedRows: ownedRow.evaluate().length,
          openedId: opened?.id,
        ),
        (unassignedLabels: 1, ownedRows: 1, openedId: _unassigned.id),
      );
    },
  );

  testWidgets(
    'NextGen compatibility named local group browses its exact owned session',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final connection = d6RenderConnection();
      final store = ChatSpaceStore(
        prefs,
        connectionId: connectionProfileScopeKey(
          connection.id,
          connection.gatewayProfile,
        ),
      );
      final android = await store.createSpace('Hermes Android');
      await store.assignSession(_assigned.id, android.id);
      final rpc = _ProjectsRpc()..unsupported = true;
      Session? opened;

      await _pumpProjects(
        tester,
        rpc,
        sessions: const [_assigned, _unassigned],
        onOpenSession: (session) => opened = session,
      );

      final group = find.text('Hermes Android');
      await tester.tap(group);
      await tester.pumpAndSettle();
      final ownedRow = find.text(_assigned.title);
      if (ownedRow.evaluate().isNotEmpty) {
        await tester.tap(ownedRow);
        await tester.pumpAndSettle();
      }
      expect(
        (ownedRows: ownedRow.evaluate().length, openedId: opened?.id),
        (ownedRows: 1, openedId: _assigned.id),
      );
    },
  );

  testWidgets(
    'NextGen compatibility preserves local group create and rename mutations',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final connection = d6RenderConnection();
      final store = ChatSpaceStore(
        prefs,
        connectionId: connectionProfileScopeKey(
          connection.id,
          connection.gatewayProfile,
        ),
      );
      final android = await store.createSpace('Android');
      final rpc = _ProjectsRpc()..unsupported = true;
      await _pumpProjects(tester, rpc);

      final create = find.byKey(const Key('create-space'));
      if (create.evaluate().isNotEmpty) {
        await tester.tap(create);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('space-name')),
          'ScriptHive',
        );
        await tester.tap(find.text('Create'));
        await tester.pumpAndSettle();
      }
      final rename = find.byKey(Key('space-menu-${android.id}'));
      if (rename.evaluate().isNotEmpty) {
        await tester.tap(rename);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('rename-space-name')),
          'Hermes Android',
        );
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
      }
      final names = (await store.load()).spaces.map((space) => space.name);
      expect(names, unorderedEquals(['Hermes Android', 'ScriptHive']));
      expect(
        rpc.calls.where((call) => call.method != 'projects.list'),
        isEmpty,
        reason: 'local compatibility mutations must stay device-owned',
      );
    },
  );

  testWidgets('selecting a server Project drills into that exact owner', (
    tester,
  ) async {
    final rpc = _ProjectsRpc(projects: [_project('p1', 'Hermes Android')]);
    await _pumpProjects(tester, rpc);

    await tester.tap(find.text('Hermes Android'));
    await tester.pumpAndSettle();

    expect(find.byType(ProjectDetailScreen), findsOneWidget);
    expect(
      rpc.calls
          .where((call) => call.method == 'projects.project_sessions')
          .map((call) => call.params),
      anyElement(equals({'project_id': 'p1'})),
    );
  });

  testWidgets('the add action creates a server-owned Project', (tester) async {
    final rpc = _ProjectsRpc();
    await _pumpProjects(tester, rpc);

    await tester.tap(find.byTooltip('New project'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('project-name')), 'ScriptHive');
    await tester.enterText(find.byKey(const Key('project-idea')), 'Ship it');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(rpc.projects.single['name'], 'ScriptHive');
    expect(
      rpc.calls.singleWhere((call) => call.method == 'projects.create').params,
      {'name': 'ScriptHive', 'description': 'Ship it'},
    );
  });

  testWidgets('the Project actions rename the exact server record', (
    tester,
  ) async {
    final rpc = _ProjectsRpc(projects: [_project('p1', 'Android')]);
    await _pumpProjects(tester, rpc);

    await tester.tap(find.byKey(const Key('project-actions-p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename project'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('rename-project-name')),
      'Hermes Android',
    );
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    expect(rpc.projects.single['name'], 'Hermes Android');
    expect(
      rpc.calls.singleWhere((call) => call.method == 'projects.update').params,
      {'id': 'p1', 'name': 'Hermes Android'},
    );
  });
}
