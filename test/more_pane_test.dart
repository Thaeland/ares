import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/provider_screen.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/l10n_test_utils.dart';
import 'support/ng_migration_d5_chat.dart';
import 'support/ng_migration_d5_rpc.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/ng_migration_d5_root.dart';

// Logical destination identities survive the replacement of MoreEntry: each
// must still select its real owning page, not a test-side catalog or shim.
final _destinations = <(String, String Function(AppLocalizations), String)>[
  ('gateway-fleet', (l) => l.ng_release_more_gateway_fleet, 'FleetScreen'),
  ('files', (l) => l.files, 'FilesScreen'),
  ('projects-root', (l) => l.projects_root_title, 'ProjectsRootScreen'),
  ('assets', (l) => l.assets, 'AssetsScreen'),
  ('unassigned', (l) => l.unassigned, 'NgUnassignedPage'),
  (
    'parallel-workspace',
    (l) => l.ng_release_more_parallel_workspace,
    'NgParallelWorkspacePage',
  ),
  ('workspace-profiles', (l) => l.ng_profiles, 'WorkspaceProfilesScreen'),
  ('workspace-workers', (l) => l.workspace_workers, 'WorkspaceWorkersScreen'),
  ('kanban', (l) => l.ng_more_kanban, 'KanbanBoardScreen'),
  ('bots', (l) => l.ng_more_bots, 'BotsScreen'),
  ('model', (l) => l.ng_model_management, 'NgModelsPage'),
  ('cron', (l) => l.ng_cron_editor, 'CronScreen'),
  ('skills', (l) => l.ng_skills_library, 'SkillsScreen'),
  ('capability-admin', (l) => l.ng_capabilities, 'CapabilityAdminScreen'),
  (
    'browser-vault',
    (l) => l.ng_release_more_browser_vault,
    'BrowserVaultScreen',
  ),
  ('agent-policy', (l) => l.ng_release_more_agent_policy, 'AgentPolicyScreen'),
  ('memory', (l) => l.ng_memory, 'MemoryScreen'),
  ('host-operations', (l) => l.host, 'HostOperationsScreen'),
  ('schedule-desk', (l) => l.ng_release_more_schedules, 'ScheduleDeskScreen'),
  ('memory-graph', (l) => l.ng_release_more_memory_graph, 'MemoryGraphScreen'),
  ('provider-sign-in', (l) => l.ng_provider_sign_in, 'ProviderOAuthScreen'),
  ('nous-portal', (l) => l.ng_nous_portal, 'NousPortalScreen'),
  (
    'provider-admin',
    (l) => l.ng_release_more_providers_routes,
    'ModelAdminScreen',
  ),
  ('nous-billing', (l) => l.ng_release_more_credits_plans, 'ModelAdminScreen'),
  ('openrouter', (_) => 'OpenRouter', 'OpenRouterScreen'),
  ('openai', (_) => 'OpenAI', 'ProviderScreen'),
  ('anthropic', (_) => 'Claude (Anthropic)', 'ProviderScreen'),
  ('deepseek', (_) => 'DeepSeek', 'ProviderScreen'),
];
Future<NgD5RpcGateway> _mount(
  WidgetTester tester, {
  Locale? locale,
  bool rest = false,
  Brightness brightness = Brightness.dark,
  Future<http.Response> Function(http.Request)? respond,
}) async {
  final connection = ngD5Connection(
    'ng-d5-more',
    rpc: !rest,
  ).copyWith(dashboardProxied: !rest);
  final g = NgD5RpcGateway(
    connection,
    dashboard: DashboardClient.fromConnection(
      connection,
      httpClient: MockClient(
        respond ??
            (_) async => http.Response(
              '{"data":[],"sessions":[],"profiles":[],"projects":[],"jobs":[],"items":[]}',
              200,
            ),
      ),
    ),
    respond: (m, p) async => ngD5RpcReply(m, p),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    g.dispose();
    await pumpNgD5(tester);
  });
  await mountNgD5Widget(
    tester,
    g,
    NgMorePage(onOpenSession: (_) {}),
    locale: locale,
    brightness: brightness,
  );
  return g;
}

Finder _row(String title) =>
    find.byWidgetPredicate((w) => w is NgRow && w.title == title);
Future<void> _reveal(WidgetTester tester, Finder row) async {
  for (var i = 0; i < 20; i++) {
    if (row.evaluate().isNotEmpty) {
      await tester.ensureVisible(row.first);
      await tester.pump();
      return;
    }
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await tester.pump();
  }
  expect(
    row,
    findsWidgets,
    reason: 'the real More list must expose this destination',
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'catalog failure is visible and explicitly retryable without hiding account usage',
    (tester) async {
      var reads = 0;
      final g = await _mount(
        tester,
        respond: (r) async {
          if (!r.url.path.endsWith('/model/options')) {
            return http.Response('{}', 200);
          }
          reads++;
          return reads == 1
              ? http.Response('{"error":"catalog outage"}', 503)
              : http.Response(
                  '{"providers":[{"slug":"openai-codex"},{"slug":"unsupported"}]}',
                  200,
                );
        },
      );
      await pumpNgD5(tester);
      final status = find.byKey(const Key('ng-more-provider-discovery'));
      await _reveal(tester, status);
      expect(tester.widget<NgRow>(status).subtitle, 'HTTP 503');
      expect(reads, 1);
      await tester.tap(find.byKey(const Key('ng-more-provider-retry')));
      await pumpNgD5(tester);
      expect(reads, 2);
      expect(tester.widget<NgRow>(status).subtitle, 'OpenAI');
      expect(find.byKey(const Key('ng-more-provider-retry')), findsNothing);
      expect(find.text('unsupported'), findsNothing);
      final row = _row('OpenAI');
      await _reveal(tester, row);
      await tester.tap(row);
      await pumpNgD5(tester);
      final page = tester.widget<ProviderScreen>(find.byType(ProviderScreen));
      expect(page.providerId, 'openai');
      expect(page.title, 'OpenAI');
      expect(page.connection, same(g.connection));
    },
  );
  testWidgets(
    'More A-B-A replacement rejects retained navigation and old discovery errors',
    (tester) async {
      final held = Completer<http.Response>();
      final a = await _mount(tester, respond: (_) => held.future);
      final state = tester.state(find.byType(NgMorePage));
      final row = _row('OpenAI');
      await _reveal(tester, row);
      final retained = tester.widget<NgRow>(row).onTap!;
      await _mount(
        tester,
        respond: (_) async =>
            http.Response('{"providers":[{"slug":"deepseek"}]}', 200),
      );
      expect(tester.state(find.byType(NgMorePage)), same(state));
      held.complete(http.Response('{}', 503));
      await pumpNgD5(tester);
      final status = find.byKey(const Key('ng-more-provider-discovery'));
      await _reveal(tester, status);
      expect(tester.widget<NgRow>(status).subtitle, 'DeepSeek');
      await mountNgD5Widget(tester, a, NgMorePage(onOpenSession: (_) {}));
      expect(tester.state(find.byType(NgMorePage)), same(state));
      retained();
      await pumpNgD5(tester);
      expect(find.byType(ProviderScreen), findsNothing);
      await _reveal(tester, row);
      await tester.tap(row);
      await pumpNgD5(tester);
      expect(
        tester.widget<ProviderScreen>(find.byType(ProviderScreen)).connection,
        same(a.connection),
      );
    },
  );
  testWidgets('retained More action cannot navigate after account revocation', (
    tester,
  ) async {
    final g = await _mount(tester);
    final row = _row('OpenAI');
    await _reveal(tester, row);
    final retained = tester.widget<NgRow>(row).onTap!;
    final lease = ConnectionMutationBarrier.begin([g.connection.id]);
    lease.release();
    retained();
    await pumpNgD5(tester);
    expect(find.byType(ProviderScreen), findsNothing);
    expect(find.byType(NgMorePage), findsOneWidget);
  });
  test('destination identities stay unique and complete', () {
    expect(
      _destinations.map((e) => e.$1).toSet(),
      hasLength(_destinations.length),
    );
    expect(
      _destinations.map((e) => e.$1),
      unorderedEquals([
        'gateway-fleet',
        'files',
        'projects-root',
        'assets',
        'unassigned',
        'parallel-workspace',
        'workspace-profiles',
        'workspace-workers',
        'kanban',
        'bots',
        'model',
        'cron',
        'skills',
        'capability-admin',
        'browser-vault',
        'agent-policy',
        'memory',
        'host-operations',
        'schedule-desk',
        'memory-graph',
        'provider-sign-in',
        'nous-portal',
        'provider-admin',
        'nous-billing',
        'openrouter',
        'openai',
        'anthropic',
        'deepseek',
      ]),
    );
    // Settings and Dashboard remain obligations on real NextGen entry points;
    // Settings moved to the root sidebar, not a disabled More placeholder.
  });
  for (final destination in _destinations) {
    testWidgets('${destination.$1} selects its real destination exactly once', (
      tester,
    ) async {
      final l = await loadTestL10n();
      await _mount(tester);
      final title = destination.$2(l);
      if (destination.$1 == 'unassigned') {
        await tester.tap(find.byKey(const Key('ng-more-unassigned')));
      } else {
        final row = _row(title);
        await _reveal(tester, row);
        expect(
          tester.widget<NgRow>(row).onTap,
          isNotNull,
          reason: destination.$1,
        );
        await tester.tap(row);
      }
      await pumpNgD5(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == destination.$3,
        ),
        findsOneWidget,
        reason: 'selection must navigate, not only render a title',
      );
      if (destination.$1 != 'parallel-workspace') {
        expect(find.byType(NgMorePage), findsNothing);
      }
      // Parallel opens inside its entry host; that host retains More underneath.
    });
  }
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
      'localized destination inventory and accessible actions $locale',
      (tester) async {
        tester.view.physicalSize = const Size(400, 3000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final l = await loadTestL10n(locale);
        await _mount(tester, locale: locale);
        final semantics = tester.ensureSemantics();
        try {
          for (final d in _destinations.where((d) => d.$1 != 'unassigned')) {
            final row = _row(d.$2(l));
            await _reveal(tester, row);
            // Logical IDs are exercised by the route matrix above; translated
            // labels can legitimately repeat in separate cards.
            expect(row, findsWidgets, reason: d.$1);
            for (final action in tester.widgetList<NgRow>(row)) {
              expect(action.onTap, isNotNull, reason: d.$1);
            }
            final node = tester.getSemantics(row.first);
            expect(
              node.getSemanticsData().label,
              contains(d.$2(l)),
              reason: d.$1,
            );
          }
          expect(find.text('Organisation'), findsNothing);
        } finally {
          semantics.dispose();
        }
      },
    );
  }
  for (final rest in [false, true]) {
    testWidgets('Dashboard capability and exact external URL rest=$rest', (
      tester,
    ) async {
      final g = await _mount(tester, rest: rest);
      final urls = <String>[];
      await mountNgD5Widget(
        tester,
        g,
        NgMorePage(
          onOpenSession: (_) {},
          onOpenDashboard: (url) async => urls.add(url),
        ),
      );
      final action = find.byKey(const Key('ng-more-open-dashboard'));
      if (rest) {
        expect(action, findsNothing);
      } else {
        await _reveal(tester, action);
        await tester.tap(action);
        await pumpNgD5(tester);
        expect(urls, [g.dashboard.baseUrl]);
      }
    });
    testWidgets(
      'model refuses an unavailable Dashboard rather than a dead route rest=$rest',
      (tester) async {
        final l = await loadTestL10n();
        await _mount(tester, rest: rest);
        final row = _row(l.ng_model_management);
        await _reveal(tester, row);
        if (rest) {
          expect(
            tester.widget<NgRow>(row).onTap,
            isNull,
            reason: 'legacy REST has no Dashboard model administration',
          );
          expect(tester.widget<NgRow>(row).subtitle, isNotEmpty);
        } else {
          expect(tester.widget<NgRow>(row).onTap, isNotNull);
        }
      },
    );
  }
  testWidgets('CLI explains insecure origin and never opens a host shell', (
    tester,
  ) async {
    await _mount(tester);
    final row = find.byKey(const Key('ng-more-cli-unavailable'));
    await _reveal(tester, row);
    final item = tester.widget<NgRow>(row);
    expect(item.onTap, isNull);
    expect(item.subtitle, isNotEmpty);
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      'last entry reachable with narrow phone large text $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _mount(tester, brightness: brightness);
        final row = _row('DeepSeek');
        await _reveal(tester, row);
        expect(row.hitTestable(), findsOneWidget);
        await tester.tap(row);
        await pumpNgD5(tester);
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'ProviderScreen',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'Settings logical destination moved to actual NextGen root and remains selectable',
    (tester) async {
      final connection = ngD5Connection('ng-d5-more-settings');
      final g = NgD5RpcGateway(
        connection,
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: MockClient(
            (_) async => http.Response('{"sessions":[],"data":[]}', 200),
          ),
        ),
        respond: (m, p) async => ngD5RpcReply(m, p),
      );
      await mountNgD5Root(tester, g);
      if (find.text('Settings').hitTestable().evaluate().isEmpty) {
        await tester.tap(
          find.byKey(const Key('ng-sidebar-button')).hitTestable().first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(find.text('Settings').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Settings').hitTestable());
      await pumpNgD5(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'NgSettingsPage',
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'profile-unqualified legacy parallel entry refuses cross-profile history',
    (tester) async {
      final l = await loadTestL10n();
      await _mount(tester, rest: true);
      final row = _row(l.ng_release_more_parallel_workspace);
      await _reveal(tester, row);
      expect(
        tester.widget<NgRow>(row).onTap,
        isNull,
        reason:
            'a legacy connection cannot claim a named-profile history scope',
      );
      expect(tester.widget<NgRow>(row).subtitle, contains('profile'));
    },
  );
  for (final id in [
    'files',
    'assets',
    'cron',
    'skills',
    'memory',
    'provider-sign-in',
    'nous-portal',
    'provider-admin',
    'nous-billing',
    'openrouter',
    'openai',
    'anthropic',
    'deepseek',
  ]) {
    testWidgets(
      'REST without Dashboard cannot select $id and explains unavailable capability',
      (tester) async {
        final l = await loadTestL10n();
        final gateway = await _mount(tester, rest: true);
        expect(gateway.isRestOnly, isTrue);
        final destination = _destinations.singleWhere((d) => d.$1 == id);
        final row = _row(destination.$2(l));
        await _reveal(tester, row);
        final before = List.of(gateway.calls);
        expect(
          tester.widget<NgRow>(row).onTap,
          isNull,
          reason: '$id depends on an unavailable Dashboard',
        );
        expect(
          tester.widget<NgRow>(row).subtitle,
          l.needs_a_reachable_hermes_dashboard_check_the_host_port_and,
        );
        await tester.tap(row);
        await pumpNgD5(tester);
        expect(find.byType(NgMorePage), findsOneWidget);
        expect(gateway.calls, before);
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == destination.$3,
          ),
          findsNothing,
        );
      },
    );
  }
  testWidgets(
    'Assets explains its saved-chat scope instead of an unexplained media action',
    (tester) async {
      final l = await loadTestL10n();
      await _mount(tester);
      final row = _row(l.assets);
      await _reveal(tester, row);
      expect(tester.widget<NgRow>(row).onTap, isNotNull);
      expect(
        tester.widget<NgRow>(row).subtitle,
        'Find files shared by Hermes in saved chats',
      );
    },
  );
}
