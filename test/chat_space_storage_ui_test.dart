import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/chat_space_store.dart';
import 'package:hermes_android/core/services/server_profile_switcher.dart';
import 'package:hermes_android/core/widgets/space_migration_preview.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/ui/projects_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_nav_fixture.dart';

Future<
  ({NgMigrationD4NavFixture fixture, NgMigrationD4ProjectsGateway gateway})
>
_projects(
  WidgetTester tester, {
  required String profile,
  required List<Map<String, Object?>> projects,
  bool failMoves = false,
  bool failCreates = false,
  bool failRenames = false,
  Locale locale = const Locale('en'),
}) async {
  late NgMigrationD4ProjectsGateway gateway;
  final connection = ngNavConnection(id: 'spaces-owner', profile: profile);
  final fixture = await NgMigrationD4NavFixture.create(
    connection: connection,
    gatewayFactory: (connection, dashboard) {
      gateway = NgMigrationD4ProjectsGateway(
        connection,
        dashboard: dashboard,
        projectRows: projects,
        failMoves: failMoves,
        failCreates: failCreates,
        failRenames: failRenames,
      );
      return gateway;
    },
  );
  await tester.pumpWidget(
    fixture.app(
      NgProjectsPage(onOpenSession: (_) {}, onNewProjectChat: (_) {}),
      locale: locale,
      size: const Size(700, 1000),
    ),
  );
  await pumpNgNav(tester, frames: 20);
  return (fixture: fixture, gateway: gateway);
}

String _scope(String profile) =>
    connectionProfileScopeKey('spaces-owner', profile);

const _existingProject = <String, Object?>{
  'id': 'existing-project',
  'slug': 'existing',
  'name': 'Existing',
  'primary_path': '/srv/existing',
  'folders': <Object?>[],
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'failed real migration retains local placement and can retry exactly once',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final store = ChatSpaceStore(prefs, connectionId: _scope('work'));
      final destination = await store.createSpace('Destination');
      await store.assignSession('chat-1', destination.id);
      final mounted = await _projects(
        tester,
        profile: 'work',
        failMoves: true,
        projects: const [
          {
            'id': 'destination-project',
            'slug': 'destination',
            'name': 'Destination',
            'primary_path': '/srv/destination',
            'folders': [],
          },
        ],
      );

      await tester.tap(find.text('Review local spaces'));
      await pumpNgNav(tester);
      expect(find.byType(SpaceMigrationPreview), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SpaceMigrationPreview),
          matching: find.text('Destination'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Migrate'));
      await pumpNgNav(tester);
      expect(find.text('Migration incomplete'), findsOneWidget);
      expect(
        (await store.load()).spaceIdForSession('chat-1'),
        destination.id,
        reason: 'server migration never rewrites or clears the local source',
      );
      expect(
        mounted.gateway.calls
            .where((call) => call.method == 'session.workspace.move')
            .single
            .params,
        {'session_key': 'chat-1', 'cwd': '/srv/destination'},
      );

      mounted.gateway.failMoves = false;
      await tester.tap(find.widgetWithText(FilledButton, 'Migrate'));
      await pumpNgNav(tester);
      expect(find.text('Migration complete'), findsOneWidget);
      expect(
        mounted.gateway.calls.where(
          (call) => call.method == 'session.workspace.move',
        ),
        hasLength(2),
      );
      await prefs.reload();
      expect(
        (await ChatSpaceStore(
          prefs,
          connectionId: _scope('work'),
        ).load()).spaceIdForSession('chat-1'),
        destination.id,
      );
    },
  );

  for (final languageCode in ['en', 'de']) {
    testWidgets(
      'real Projects create refusal has localized feedback and explicit retry ($languageCode)',
      (tester) async {
        final locale = Locale(languageCode);
        final l10n = await AppLocalizations.delegate.load(locale);
        final mounted = await _projects(
          tester,
          profile: 'work',
          locale: locale,
          projects: const [_existingProject],
          failCreates: true,
        );

        await tester.tap(find.byTooltip(l10n.new_project));
        await tester.pump();
        await tester.enterText(
          find.byKey(const Key('project-name')),
          'New name',
        );
        await tester.tap(find.widgetWithText(FilledButton, l10n.create));
        await pumpNgNav(tester);

        expect(tester.takeException(), isNull);
        expect(
          find.text(
            l10n.could_not_the_project(
              l10n.action_create,
              'JsonRpcError(projects.create): create refused',
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('Existing'), findsOneWidget);
        expect(find.text('New name'), findsNothing);
        expect(
          mounted.gateway.calls
              .where((call) => call.method == 'projects.create')
              .single
              .params,
          {'name': 'New name'},
        );

        mounted.gateway.failCreates = false;
        final retryVisible = find.text(l10n.retry).evaluate().length == 1;
        var createCallsAfterRetry = 1;
        var createdNameVisible = false;
        if (retryVisible) {
          await tester.tap(find.text(l10n.retry));
          await pumpNgNav(tester);
          if (find.byKey(const Key('project-name')).evaluate().isNotEmpty) {
            await tester.enterText(
              find.byKey(const Key('project-name')),
              'New name',
            );
            await tester.tap(find.widgetWithText(FilledButton, l10n.create));
            await pumpNgNav(tester);
          }
          createCallsAfterRetry = mounted.gateway.calls
              .where((call) => call.method == 'projects.create')
              .length;
          createdNameVisible = find.text('New name').evaluate().isNotEmpty;
        }
        // A failed assertion must not be obscured by the Snackbar's timer.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
        expect(
          retryVisible,
          isTrue,
          reason: 'a refused create must keep an explicit same-operation retry',
        );
        expect(createCallsAfterRetry, 2);
        expect(createdNameVisible, isTrue);
      },
    );

    testWidgets(
      'real Projects rename refusal rolls back with localized feedback and retry ($languageCode)',
      (tester) async {
        final locale = Locale(languageCode);
        final l10n = await AppLocalizations.delegate.load(locale);
        final mounted = await _projects(
          tester,
          profile: 'work',
          locale: locale,
          projects: const [_existingProject],
          failRenames: true,
        );

        await tester.tap(
          find.byKey(const Key('project-actions-existing-project')),
        );
        await pumpNgNav(tester);
        await tester.tap(find.text(l10n.rename_project));
        await pumpNgNav(tester);
        expect(find.byKey(const Key('rename-project-name')), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('rename-project-name')),
          'New name',
        );
        await tester.tap(find.widgetWithText(FilledButton, l10n.rename));
        await pumpNgNav(tester);

        expect(tester.takeException(), isNull);
        expect(
          find.text(
            l10n.could_not_the_project(
              l10n.action_rename,
              'JsonRpcError(projects.update): rename refused',
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('Existing'), findsOneWidget);
        expect(find.text('New name'), findsNothing);
        expect(
          mounted.gateway.calls
              .where((call) => call.method == 'projects.update')
              .single
              .params,
          {'id': 'existing-project', 'name': 'New name'},
        );

        mounted.gateway.failRenames = false;
        final retryVisible = find.text(l10n.retry).evaluate().length == 1;
        var renameCallsAfterRetry = 1;
        var renamedNameVisible = false;
        if (retryVisible) {
          await tester.tap(find.text(l10n.retry));
          await pumpNgNav(tester);
          if (find
              .byKey(const Key('rename-project-name'))
              .evaluate()
              .isNotEmpty) {
            await tester.enterText(
              find.byKey(const Key('rename-project-name')),
              'New name',
            );
            await tester.tap(find.widgetWithText(FilledButton, l10n.rename));
            await pumpNgNav(tester);
          }
          renameCallsAfterRetry = mounted.gateway.calls
              .where((call) => call.method == 'projects.update')
              .length;
          renamedNameVisible = find.text('New name').evaluate().isNotEmpty;
        }
        // A failed assertion must not be obscured by the Snackbar's timer.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
        expect(
          retryVisible,
          isTrue,
          reason: 'a refused rename must keep an explicit same-operation retry',
        );
        expect(renameCallsAfterRetry, 2);
        expect(renamedNameVisible, isTrue);
      },
    );
  }

  for (final languageCode in ['en', 'de']) {
    testWidgets(
      'migration preview is localized and performs no implicit write ($languageCode)',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final store = ChatSpaceStore(prefs, connectionId: _scope('work'));
        final space = await store.createSpace('Existing local space');
        await store.assignSession('chat-local', space.id);
        final mounted = await _projects(
          tester,
          profile: 'work',
          locale: Locale(languageCode),
          projects: const [
            {
              'id': 'server-project',
              'slug': 'server-project',
              'name': 'Server project',
              'primary_path': '/srv/server-project',
              'folders': [],
            },
          ],
        );
        await tester.tap(
          find.text(
            languageCode == 'de'
                ? 'Lokale Bereiche überprüfen'
                : 'Review local spaces',
          ),
        );
        await pumpNgNav(tester);
        expect(find.byType(SpaceMigrationPreview), findsOneWidget);
        expect(find.text('Existing local space'), findsOneWidget);
        expect(
          find.textContaining(
            languageCode == 'de'
                ? 'Es wurde noch nichts verschoben'
                : 'Nothing has moved yet',
          ),
          findsOneWidget,
        );
        expect(
          mounted.gateway.calls.where(
            (call) =>
                call.method == 'projects.create' ||
                call.method == 'session.workspace.move',
          ),
          isEmpty,
        );
        expect((await store.load()).spaceIdForSession('chat-local'), space.id);
      },
    );
  }

  testWidgets('legacy Spaces stay scoped to immutable connection and profile', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final work = ChatSpaceStore(prefs, connectionId: _scope('work'));
    final personal = ChatSpaceStore(prefs, connectionId: _scope('personal'));
    await work.createSpace('Work only');
    await personal.createSpace('Personal only');

    await _projects(
      tester,
      profile: 'work',
      projects: const [
        {
          'id': 'work-project',
          'slug': 'work-project',
          'name': 'Work project',
          'primary_path': '/srv/work',
          'folders': [],
        },
      ],
    );
    await tester.tap(find.text('Review local spaces'));
    await pumpNgNav(tester);
    expect(find.text('Work only'), findsOneWidget);
    expect(find.text('Personal only'), findsNothing);
  });
}
