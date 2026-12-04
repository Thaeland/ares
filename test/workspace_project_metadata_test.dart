import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:convert';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/services/projects_gateway_client.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'support/ng_migration_d5_rpc.dart';
import 'package:hermes_android/core/services/projects_repository.dart';
import 'package:hermes_android/core/widgets/hermes_components.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _filed = Session(
  id: 'cwd-filed',
  title: 'Filed chat',
  model: 'hermes-agent',
  source: 'cli',
  messageCount: 4,
  isActive: false,
  preview: 'Filed preview',
  startedAt: 1750000000,
);
const _loose = Session(
  id: 'unfiled',
  title: 'Loose chat',
  model: 'hermes-agent',
  source: 'cli',
  messageCount: 2,
  isActive: false,
  preview: 'Loose preview',
  startedAt: 1750000001,
);
const _newChat = Session(
  id: 'new-chat',
  title: 'Newly discovered chat',
  model: 'hermes-agent',
  source: 'cli',
  messageCount: 2,
  isActive: false,
  preview: '',
  startedAt: 1750000002,
);

Map<String, dynamic> _ok(Map<String, dynamic> result) => {
  'jsonrpc': '2.0',
  'id': 1,
  'result': result,
};
Map<String, dynamic> _unsupported(String method) => {
  'jsonrpc': '2.0',
  'id': 1,
  'error': {'code': -32601, 'message': 'Unknown method: $method'},
};
Map<String, dynamic> _tree({bool empty = false}) => _ok({
  'projects': [
    if (!empty) ...[
      {
        'id': 'project',
        'label': 'Cwd project',
        'path': '/srv/project',
        'sessionCount': 1,
        'sessionIds': [_filed.id],
        // Ownership must not depend on the preview window.
        'previewSessions': <Object>[],
      },
      {
        'id': '__no_project__',
        'label': 'Home',
        'isNoProject': true,
        'sessionIds': [_loose.id],
      },
    ],
  ],
  'scoped_session_ids': empty ? <String>[] : [_filed.id, _loose.id],
});

class _Gateway {
  final calls = <String>[];
  bool listUnsupported = false;
  Future<Map<String, dynamic>> Function() readTree = () async => _tree();

  int get treeCalls => calls.where((m) => m == 'projects.tree').length;

  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params,
  ) async {
    calls.add(method);
    switch (method) {
      case 'projects.list':
        if (listUnsupported) return _unsupported(method);
        return _ok({
          'projects': [
            {
              'id': 'project',
              'name': 'Cwd project',
              'slug': 'project',
              'primary_path': '/srv/project',
            },
          ],
        });
      case 'projects.tree':
        return readTree();
      default:
        throw StateError('Unexpected RPC $method');
    }
  }
}

Finder _text(String text) => find.descendant(
  of: find.byType(NgUnassignedPage).evaluate().isNotEmpty
      ? find.byType(NgUnassignedPage)
      : find.byType(NgSessionsSidebar),
  matching: find.text(text),
);
Finder _row(String title) =>
    find.ancestor(of: _text(title), matching: find.byType(InkWell));

void main() {
  late _Gateway gateway;
  late NgD5RpcGateway owner;
  late ProjectsRepository repository;
  late List<Session> sessions;
  late SharedPreferences prefs;
  NgSessionsModel? model;
  late NgScope scope;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    gateway = _Gateway();
    sessions = [_filed, _loose];
    final connection = SavedConnection(
      id: 'project-metadata',
      label: 'Test',
      host: 'fixture.invalid',
      port: 9119,
      apiKey: 'fixture-key',
      singleLogin: true,
      signInMethod: 'none',
      dashboardProxied: true,
      desktopGatewayUrl: 'http://fixture.invalid:9119',
    );
    owner = NgD5RpcGateway(
      connection,
      dashboard: DashboardClient.fromConnection(
        connection,
        httpClient: MockClient(
          (request) async => http.Response(
            jsonEncode(
              request.url.path.endsWith('/api/sessions')
                  ? {
                      'sessions': [
                        for (final s in sessions)
                          {
                            'id': s.id,
                            'title': s.title,
                            'model': s.model,
                            'source': s.source,
                            'message_count': s.messageCount,
                            'started_at': s.startedAt,
                          },
                      ],
                      'has_more': false,
                    }
                  : <String, dynamic>{},
            ),
            200,
          ),
        ),
      ),
      respond: (method, params) async {
        final response = await gateway.call(method, params);
        if (response['error'] case final Map error) {
          throw JsonRpcError.fromGateway(
            method,
            error,
            fallbackMessage: 'unsupported',
          );
        }
        return Map<String, dynamic>.from(response['result'] as Map);
      },
    );
    repository = owner.projects(prefs).repository;
    model = null;
  });
  tearDown(() async {
    model?.dispose();
    owner.dispose();
    await repository.close();
  });

  Future<void> mount(WidgetTester tester, {bool settle = true}) async {
    tester.view.physicalSize = const Size(600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await repository.refresh();
    scope = NgScope(
      connManager: ConnectionManager(prefs),
      gateway: owner,
      connections: [owner.connection],
      switchTo: (_) async {},
      addGateway: () async {},
      signOut: (_) async {},
      reload: () async {},
      signInAgain: () async {},
      child: const SizedBox.shrink(),
    );
    model = NgSessionsModel(scope);
    await model!.refresh();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(
          child: NgScope(
            connManager: scope.connManager,
            gateway: owner,
            connections: [owner.connection],
            switchTo: (_) async {},
            addGateway: () async {},
            signOut: (_) async {},
            reload: () async {},
            signInAgain: () async {},
            child: child!,
          ),
        ),
        home: Scaffold(
          body: NgSessionsSidebar(
            model: model!,
            currentSessionId: null,
            onOpen: (_) {},
            onNewChat: () {},
            onDestination: (_) {},
            docked: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> unassigned(WidgetTester tester) async {
    if (find.byType(NgUnassignedPage).evaluate().isEmpty) {
      unawaited(
        Navigator.of(tester.element(find.byType(NgSessionsSidebar))).push(
          MaterialPageRoute<void>(
            builder: (_) => NgUnassignedPage(onOpenSession: (_) {}),
          ),
        ),
      );
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> all(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(NgUnassignedPage))).pop();
    await model!.refresh();
    await tester.pumpAndSettle();
  }

  void expectUnknown() {
    expect(_text(_filed.title), findsNothing);
    expect(_text(_loose.title), findsNothing);
    expect(find.byKey(const Key('ng-unassigned-error')), findsOneWidget);
    expect(
      find.byKey(const Key('ng-unassigned-refresh')).hitTestable(),
      findsOneWidget,
    );
    expect(_text('No unassigned chats'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  }

  testWidgets(
    'supported tree files chats and excludes the synthetic Home owner',
    (tester) async {
      await mount(tester);
      expect(_text(_filed.title), findsOneWidget);
      expect(_text(_loose.title), findsOneWidget);
      expect(
        find.descendant(of: _row(_filed.title), matching: _text('Cwd project')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _row(_loose.title), matching: _text('Unassigned')),
        findsOneWidget,
      );
      await unassigned(tester);
      expect(_text(_filed.title), findsNothing);
      expect(_text(_loose.title), findsOneWidget);
      expect(find.byKey(const Key('ng-unassigned-error')), findsNothing);
    },
  );

  testWidgets('a confirmed empty tree really does make every chat Unassigned', (
    tester,
  ) async {
    gateway.readTree = () async => _tree(empty: true);
    await mount(tester);
    await unassigned(tester);
    expect(_text(_filed.title), findsOneWidget);
    expect(_text(_loose.title), findsOneWidget);
    expect(find.byKey(const Key('ng-unassigned-error')), findsNothing);
  });

  for (final familyUnsupported in [false, true]) {
    testWidgets(
      'unsupported ${familyUnsupported ? 'Projects family' : 'tree sibling'} leaves membership unknown',
      (tester) async {
        gateway.listUnsupported = familyUnsupported;
        gateway.readTree = () async => _unsupported('projects.tree');
        await mount(tester);
        await unassigned(tester);
        expectUnknown();
        await all(tester);
        // All remains usable without inventing Unassigned labels on its rows.
        expect(_text(_filed.title), findsOneWidget);
        expect(_text(_loose.title), findsOneWidget);
        expect(
          find.descendant(
            of: _row(_filed.title),
            matching: _text('Unassigned'),
          ),
          findsNothing,
        );
        expect(
          repository.current.support,
          familyUnsupported
              ? ProjectsSupport.unsupported
              : ProjectsSupport.native,
        );
        if (!familyUnsupported) {
          expect(repository.current.projects.single.name, 'Cwd project');
          expect(repository.client.cachedSupport, isTrue);
        }
        await unassigned(tester);
        expectUnknown();
        await expectLater(
          repository.overview(refresh: true),
          throwsA(isA<ProjectsUnsupportedException>()),
        );
        expect(gateway.treeCalls, familyUnsupported ? 0 : 1);
      },
    );
  }

  testWidgets(
    'tree transport error is unknown and Retry recovers classification',
    (tester) async {
      gateway.readTree = () async => throw StateError('offline');
      await mount(tester);
      expect(_text(_filed.title), findsOneWidget);
      await unassigned(tester);
      expectUnknown();
      gateway.readTree = () async => _tree();
      await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
      await tester.pumpAndSettle();
      expect(_text(_filed.title), findsNothing);
      expect(_text(_loose.title), findsOneWidget);
      expect(find.byKey(const Key('ng-unassigned-error')), findsNothing);
    },
  );

  testWidgets(
    'a failed refresh cannot classify new chats from a cached empty tree',
    (tester) async {
      gateway.readTree = () async => _tree(empty: true);
      await mount(tester);
      await unassigned(tester);
      expect(_text(_filed.title), findsOneWidget);
      sessions = [...sessions, _newChat];
      gateway.readTree = () async => throw StateError('offline');
      await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ng-unassigned-error')), findsOneWidget);
      expect(_text(_newChat.title), findsNothing);
      expect(find.byType(EmptyState), findsNothing);
      await all(tester);
      expect(_text(_newChat.title), findsOneWidget);
      expect(
        find.descendant(
          of: _row(_newChat.title),
          matching: _text('Unassigned'),
        ),
        findsNothing,
      );
    },
  );

  for (final staleResult in [
    'empty success',
    'unsupported',
    'transport error',
  ]) {
    testWidgets(
      'stale $staleResult cannot replace newer supported membership',
      (tester) async {
        final old = Completer<Map<String, dynamic>>();
        gateway.readTree = () => old.future;
        addTearDown(() {
          if (!old.isCompleted) old.complete(_tree(empty: true));
        });
        await mount(tester, settle: false);
        await unassigned(tester);
        await unassigned(tester);
        expect(gateway.treeCalls, 1);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(find.byType(EmptyState), findsNothing);
        gateway.readTree = () async => _tree();
        final fresh = await repository.overview(refresh: true);
        expect(fresh.ownerLabelOf(_filed.id), 'Cwd project');
        switch (staleResult) {
          case 'empty success':
            old.complete(_tree(empty: true));
          case 'unsupported':
            old.complete(_unsupported('projects.tree'));
          case 'transport error':
            old.completeError(StateError('old transport failed'));
        }
        await tester.pumpAndSettle();
        expect(_text(_filed.title), findsNothing);
        expect(_text(_loose.title), findsOneWidget);
        expect(find.byKey(const Key('ng-unassigned-error')), findsNothing);
        expect(
          (await repository.overview()).ownerLabelOf(_filed.id),
          'Cwd project',
        );
      },
    );
  }

  for (final cachedEmpty in [false, true]) {
    testWidgets(
      'superseded tree without an accepted replacement stays unknown (old empty cache=$cachedEmpty)',
      (tester) async {
        if (cachedEmpty) {
          gateway.readTree = () async => _tree(empty: true);
          await repository.overview();
        }
        final old = Completer<Map<String, dynamic>>();
        final fresh = Completer<Map<String, dynamic>>();
        gateway.readTree = () => old.future;
        addTearDown(() {
          if (!old.isCompleted) old.complete(_tree(empty: true));
          if (!fresh.isCompleted) fresh.complete(_tree());
        });
        await mount(tester, settle: false);
        await unassigned(tester);
        gateway.readTree = () => fresh.future;
        final newRead = repository.overview(refresh: true);
        await unassigned(tester);
        old.complete(_tree(empty: true));
        await tester.pumpAndSettle();
        expectUnknown();
        fresh.complete(_tree());
        await newRead;
        gateway.readTree = () async => _tree();
        await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
        await tester.pumpAndSettle();
        expect(_text(_filed.title), findsNothing);
        expect(_text(_loose.title), findsOneWidget);
        expect(find.byKey(const Key('ng-unassigned-error')), findsNothing);
      },
    );
  }

  test(
    'a closed repository cannot serve an old empty cache as known',
    () async {
      gateway.readTree = () async => _tree(empty: true);
      await repository.overview();
      await repository.close();
      await expectLater(repository.overview(), throwsStateError);
      expect(gateway.treeCalls, 1);
    },
  );

  test(
    'an empty response arriving after close cannot confirm membership',
    () async {
      final held = Completer<Map<String, dynamic>>();
      gateway.readTree = () => held.future;
      final read = repository.overview();
      final rejected = expectLater(read, throwsStateError);
      await repository.close();
      held.complete(_tree(empty: true));
      await rejected;
      await expectLater(repository.overview(), throwsStateError);
      expect(gateway.treeCalls, 1);
    },
  );

  testWidgets('an old empty success cannot undo a newer unsupported verdict', (
    tester,
  ) async {
    final old = Completer<Map<String, dynamic>>();
    gateway.readTree = () => old.future;
    addTearDown(() {
      if (!old.isCompleted) old.complete(_tree(empty: true));
    });
    await mount(tester, settle: false);
    await unassigned(tester);
    gateway.readTree = () async => _unsupported('projects.tree');
    await expectLater(
      repository.overview(refresh: true),
      throwsA(isA<ProjectsUnsupportedException>()),
    );
    await unassigned(tester);
    old.complete(_tree(empty: true));
    await tester.pumpAndSettle();
    expectUnknown();
    expect(repository.current.support, ProjectsSupport.native);
    expect(repository.current.projects.single.name, 'Cwd project');
  });
}
