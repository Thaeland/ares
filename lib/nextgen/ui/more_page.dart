// "More": archived chats, the raw config editor, the Models page and every
// classic Hermes Android feature Kyllene doesn't have (memory, projects,
// provider sign-in, Nous Portal, the full cron editor...), opened in place.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/l10n.dart';
import '../../core/models/hermes_project.dart';
import '../../core/models/session.dart';
import '../../core/render/contributions_page.dart';
import '../../core/render/render_scope.dart';
import '../../core/screens/assets_screen.dart';
import '../../core/screens/cron_screen.dart';
import '../../core/screens/files_screen.dart';
import '../../core/screens/fleet_screen.dart';
import '../../core/screens/memory_screen.dart';
import '../../core/screens/model_admin_screen.dart';
import '../../core/screens/nous_portal_screen.dart';
import '../../core/screens/open_router_screen.dart';
import '../../core/screens/parallel_workspace_entry.dart';
import '../../core/screens/projects_root_screen.dart';
import '../../core/screens/provider_oauth_screen.dart';
import '../../core/screens/provider_screen.dart';
import '../../core/screens/skills_screen.dart';
import '../../core/services/provider_oauth_flow_store.dart';
import '../../core/services/quick_chat_store.dart';
import '../../core/services/server_profile_switcher.dart';
import '../../core/capabilities/capability_admin.dart';
import '../../core/capabilities/capability_pages.dart';
import '../../core/screens/workspace_profiles_screen.dart';
import '../../core/services/chat_assets_client.dart';
import '../../core/screens/workspace_workers_screen.dart';
import '../../core/screens/host_operations_screen.dart';
import '../../core/screens/kanban_board_screen.dart';
import '../../core/screens/bots_screen.dart';
import '../../core/screens/memory_graph_screen.dart';
import '../../core/screens/schedule_desk_screen.dart';
import '../../core/services/dashboard_api_client.dart';
import '../../core/services/remote_files_client.dart';
import '../../core/utils/session_sources.dart';
import '../data/more_capabilities.dart';
import '../data/nextgen_gateway.dart';
import '../data/model_capabilities.dart';
import '../theme/nextgen_theme.dart';
import 'cli_page.dart';
import 'models_page.dart';
import 'nextgen_scope.dart';
import 'parallel_workspace_page.dart';
import 'projects_page.dart';
import 'scheduled_page.dart';
import 'sessions_sidebar.dart';
import 'widgets.dart';
import 'unassigned_page.dart';
import '../nextgen_l10n.dart';

CapabilityAdmin _capabilityAdmin(BuildContext context) {
  final gateway = NgScope.of(context).gateway;
  return CapabilityAdmin.fromDashboard(
    gateway.dashboard,
    profile: gateway.profile,
    rpc: (method, params) async {
      await gateway.connected();
      return gateway.call(method, params, timeout: const Duration(seconds: 45));
    },
  );
}

const _providerUsageEntries = <(String, String)>[
  ('openai', 'OpenAI'),
  ('anthropic', 'Claude (Anthropic)'),
  ('deepseek', 'DeepSeek'),
];

class NgMorePage extends StatefulWidget {
  const NgMorePage({
    super.key,
    required this.onOpenSession,
    this.onNewProjectChat,
    this.onOpenDashboard,
  });
  final ValueChanged<Session> onOpenSession;
  final ValueChanged<HermesProject>? onNewProjectChat;

  @visibleForTesting
  final Future<void> Function(String url)? onOpenDashboard;

  @override
  State<NgMorePage> createState() => _NgMorePageState();
}

class _NgMorePageState extends State<NgMorePage> {
  MoreCapabilities? _capabilities;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = MoreCapabilities.forGateway(NgScope.of(context).gateway);
    if (identical(next, _capabilities)) return;
    _generation++;
    _capabilities?.removeListener(_changed);
    _capabilities = next;
    next.addListener(_changed);
    unawaited(next.load());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _generation++;
    _capabilities?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = NgScope.of(context);
    return ParallelWorkspaceEntryHost(
      owner: scope.gateway,
      connection: scope.connection,
      workspace: (_) => NgParallelWorkspacePage(gateway: scope.gateway),
      home: (openParallel) => _menu(context, scope, openParallel),
    );
  }

  Widget _menu(BuildContext context, NgScope scope, VoidCallback openParallel) {
    final conn = scope.connection;
    final capabilities = _capabilities!;
    final generation = _generation;
    NgRow dashboardRow({
      Key? key,
      required IconData icon,
      required String title,
      String? subtitle,
      VoidCallback? onTap,
    }) => NgRow(
      key: key,
      icon: icon,
      title: title,
      subtitle: capabilities.dashboardAvailable
          ? subtitle
          : context
                .sharedL10n
                .needs_a_reachable_hermes_dashboard_check_the_host_port_and,
      onTap:
          capabilities.dashboardAvailable &&
              capabilities.current &&
              onTap != null
          ? () {
              if (!mounted ||
                  generation != _generation ||
                  !identical(capabilities, _capabilities) ||
                  !identical(scope.gateway, NgScope.of(context).gateway) ||
                  !capabilities.current) {
                return;
              }
              onTap();
            }
          : null,
    );
    final workers = WorkspaceWorkersScreen.capture(
      scope.gateway.workspace,
      conn.label,
    );
    void push(Widget page) {
      if (!mounted ||
          generation != _generation ||
          !identical(scope.gateway, NgScope.of(context).gateway) ||
          !capabilities.current) {
        return;
      }
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    }

    return NgPage(
      title: ngL.ng_more,
      actions: [
        Tooltip(
          message: context.sharedL10n.unassigned_chats,
          child: TextButton.icon(
            key: const Key('ng-more-unassigned'),
            icon: const Icon(Icons.inbox_outlined),
            label: Text(context.sharedL10n.unassigned),
            onPressed: () =>
                push(NgUnassignedPage(onOpenSession: widget.onOpenSession)),
          ),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          NgSectionLabel(ngL.ng_chats),
          NgCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                NgRow(
                  icon: Icons.archive_outlined,
                  title: ngL.ng_archived_chats,
                  onTap: () =>
                      push(NgArchivedPage(onOpenSession: widget.onOpenSession)),
                ),
                NgRow(
                  icon: Icons.view_week_outlined,
                  title: ngL.ng_release_more_parallel_workspace,
                  subtitle: ngL.ng_release_more_parallel_workspace_subtitle,
                  onTap: openParallel,
                ),
                // Same origin rule as the gateway terminal itself: a
                // plain-HTTP LAN gateway can never open a host shell.
                if (capabilities.dashboardAvailable &&
                    scope.gateway.workspace.canOpenHostTerminal)
                  NgRow(
                    icon: Icons.terminal,
                    title: ngL.ng_release_more_cli,
                    subtitle: ngL.ng_release_more_cli_subtitle,
                    onTap: () => push(NgCliPage(gateway: scope.gateway)),
                  )
                else
                  NgRow(
                    key: const ValueKey('ng-more-cli-unavailable'),
                    icon: Icons.terminal,
                    title: ngL.ng_release_more_cli,
                    subtitle: ngL.ng_release_more_cli_insecure,
                  ),
                NgRow(
                  icon: Icons.folder_outlined,
                  title: ngL.ng_projects,
                  subtitle: ngL.ng_chats_grouped_by_project_and_workspace,
                  onTap: () => push(
                    NgProjectsPage(
                      onOpenSession: widget.onOpenSession,
                      onNewProjectChat: widget.onNewProjectChat,
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.folder_open_outlined,
                  title: context.sharedL10n.files,
                  onTap: () => FilesScreen.open(
                    context,
                    scope.gateway.createFilesClient(),
                  ),
                ),
                dashboardRow(
                  icon: Icons.perm_media_outlined,
                  title: context.sharedL10n.assets,
                  subtitle: context.sharedL10n.assets_recent_subtitle,
                  onTap: () => push(
                    AssetsScreen(
                      source: ChatAssetsClient(
                        dashboard: scope.gateway.dashboard,
                        profile: scope.gateway.profile,
                      ),
                      filesClient: (session) => scope.gateway.createFilesClient(
                        sessionId: session.id,
                        maxDownloadBytes: maxAttachmentDownloadBytes,
                      ),
                      onOpenSession: (session) {
                        if (!context.mounted ||
                            generation != _generation ||
                            !capabilities.current ||
                            !identical(
                              NgScope.of(context).gateway,
                              scope.gateway,
                            )) {
                          return;
                        }
                        Navigator.of(
                          context,
                        ).popUntil((route) => route.isFirst);
                        widget.onOpenSession(session);
                      },
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.drive_file_move_outline,
                  title: context.sharedL10n.projects_root_title,
                  subtitle: context.sharedL10n.projects_root_more_subtitle,
                  onTap: () => push(ProjectsRootScreen(connection: conn)),
                ),
                NgRow(
                  icon: Icons.extension_outlined,
                  title: ngL.render_contributions,
                  subtitle: ngL.ng_release_more_contributions_subtitle,
                  onTap: () => push(
                    ContributionsPage(
                      scope: renderConnectionKey(scope.gateway.connection),
                    ),
                  ),
                ),
              ],
            ),
          ),
          NgSectionLabel(ngL.ng_agent),
          NgCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                NgRow(
                  icon: Icons.people_outline,
                  title: ngL.ng_release_more_gateway_fleet,
                  onTap: () => push(
                    FleetScreen(
                      serving: scope.gateway.workspace,
                      label: conn.label,
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.people_outline,
                  title: ngL.ng_profiles,
                  subtitle: ngL.ng_agent_gateway,
                  onTap: () => push(
                    WorkspaceProfilesScreen(
                      nextGen: true,
                      owner: scope.gateway.workspace,
                      connection: conn,
                      label: conn.label,
                      route: scope.gateway.workspace.route(),
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.account_tree_outlined,
                  title: ngL.workspace_workers,
                  subtitle: ngL.ng_show_subagents,
                  onTap: () => workers.open(context),
                ),
                dashboardRow(
                  icon: Icons.view_kanban_outlined,
                  title: ngL.ng_more_kanban,
                  subtitle: ngL.ng_more_kanban_subtitle,
                  onTap: () => push(
                    KanbanBoardScreen(
                      owner: scope.gateway.workspace,
                      route: scope.gateway.workspace.route(),
                      connection: conn,
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.pets_outlined,
                  title: ngL.ng_more_bots,
                  subtitle: ngL.ng_more_bots_subtitle,
                  onTap: () => push(
                    BotsScreen(
                      owner: scope.gateway.workspace,
                      route: scope.gateway.workspace.route(),
                      connection: conn,
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.memory,
                  title: ngL.ng_memory,
                  subtitle: ngL.ng_what_hermes_remembers_about_you,
                  onTap: () => push(MemoryScreen(connection: conn)),
                ),
                dashboardRow(
                  icon: Icons.hub_outlined,
                  title: ngL.ng_release_more_memory_graph,
                  subtitle: ngL.ng_release_more_memory_graph_subtitle,
                  onTap: () => push(
                    MemoryGraphScreen(
                      owner: scope.gateway.workspace,
                      route: scope.gateway.workspace.route(),
                      connection: conn,
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.auto_fix_high_outlined,
                  title: ngL.ng_skills_library,
                  subtitle: ngL.ng_browse_and_read_installed_skills,
                  onTap: () => push(SkillsScreen(connection: conn)),
                ),
                dashboardRow(
                  icon: Icons.extension_outlined,
                  title: ngL.ng_capabilities,
                  subtitle: ngL.ng_release_more_capabilities_subtitle,
                  onTap: () => push(
                    CapabilityAdminScreen(admin: _capabilityAdmin(context)),
                  ),
                ),
                dashboardRow(
                  icon: Icons.vpn_key_outlined,
                  title: ngL.ng_release_more_browser_vault,
                  subtitle: ngL.ng_release_more_browser_vault_subtitle,
                  onTap: () => push(
                    BrowserVaultScreen(admin: _capabilityAdmin(context)),
                  ),
                ),
                dashboardRow(
                  icon: Icons.admin_panel_settings_outlined,
                  title: ngL.ng_release_more_agent_policy,
                  subtitle: ngL.ng_release_more_agent_policy_subtitle,
                  onTap: () =>
                      push(AgentPolicyScreen(admin: _capabilityAdmin(context))),
                ),
                dashboardRow(
                  icon: Icons.event_repeat,
                  title: ngL.ng_cron_editor,
                  subtitle: ngL.ng_edit_schedules_prompts_and_delivery,
                  onTap: () => push(
                    CronScreen(
                      connection: conn,
                      onOpenSession: (session) {
                        if (!context.mounted ||
                            generation != _generation ||
                            !capabilities.current ||
                            !identical(
                              NgScope.of(context).gateway,
                              scope.gateway,
                            )) {
                          return;
                        }
                        Navigator.of(
                          context,
                        ).popUntil((route) => route.isFirst);
                        widget.onOpenSession(session);
                      },
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.event_note_outlined,
                  title: ngL.ng_release_more_schedules,
                  subtitle: ngL.ng_release_more_schedules_subtitle,
                  onTap: () => push(
                    ScheduleDeskScreen(
                      owner: scope.gateway.workspace,
                      route: scope.gateway.workspace.route(),
                      connection: conn,
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.monitor_heart_outlined,
                  title: ngL.host,
                  subtitle: ngL.ng_release_more_host_subtitle,
                  onTap: () => push(
                    HostOperationsScreen(
                      owner: scope.gateway.workspace,
                      route: scope.gateway.workspace.route(),
                      connection: conn,
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.code,
                  title: ngL.ng_config_file,
                  subtitle: ngL.ng_edit_config_yaml_on_the_gateway,
                  onTap: () => push(const NgConfigPage()),
                ),
              ],
            ),
          ),
          NgSectionLabel(ngL.ng_models_and_providers),
          if (capabilities.dashboardAvailable)
            NgRow(
              key: const Key('ng-more-provider-discovery'),
              icon: Icons.manage_search,
              title: ngL.ng_models_and_providers,
              subtitle: capabilities.loading
                  ? context.sharedL10n.loading
                  : capabilities.error ??
                        [
                          for (final (id, title) in [
                            ('openrouter', 'OpenRouter'),
                            ..._providerUsageEntries,
                          ])
                            if ((capabilities.providers?.contains(id) ??
                                    false) ||
                                (id == 'openai' &&
                                    (capabilities.providers?.contains(
                                          'openai-codex',
                                        ) ??
                                        false)))
                              title,
                        ].join(', '),
              trailing: capabilities.error == null
                  ? null
                  : TextButton(
                      key: const Key('ng-more-provider-retry'),
                      onPressed: () {
                        if (!mounted ||
                            generation != _generation ||
                            !identical(capabilities, _capabilities) ||
                            !capabilities.current) {
                          return;
                        }
                        unawaited(capabilities.load());
                        setState(() {});
                      },
                      child: Text(ngL.ng_retry),
                    ),
            ),
          NgCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                dashboardRow(
                  icon: Icons.tune,
                  title: ngL.ng_model_management,
                  subtitle: ngL.ng_default_fallback_and_auxiliary_models,
                  onTap: () => push(
                    NgModelsPage(
                      connection: conn,
                      client: scope.gateway.dashboard,
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.key_outlined,
                  title: ngL.ng_provider_sign_in,
                  subtitle: ngL.ng_connect_provider_accounts_with_oauth,
                  onTap: () => push(
                    ProviderOAuthScreen(
                      connection: conn,
                      dashboardClient: scope.gateway.dashboard,
                      flowStore: ProviderOAuthFlowStore(scope.prefs),
                      onProviderChanged: () {
                        unawaited(
                          NgModelCapabilities.of(
                            scope.gateway.dashboard,
                          ).invalidate(),
                        );
                        unawaited(capabilities.load());
                      },
                    ),
                  ),
                ),
                dashboardRow(
                  icon: Icons.account_balance_wallet_outlined,
                  title: ngL.ng_nous_portal,
                  subtitle: ngL.ng_subscription_credits_and_usage,
                  onTap: () => push(NousPortalScreen(connection: conn)),
                ),
                dashboardRow(
                  icon: Icons.key_outlined,
                  title: ngL.ng_release_more_providers_routes,
                  subtitle: ngL.ng_release_more_providers_routes_subtitle,
                  onTap: () {
                    final socket = scope.gateway.socket;
                    push(
                      ModelAdminScreen(
                        connection: conn,
                        dashboard: scope.gateway.dashboard,
                        rpc: socket != null && socket.isConnected
                            ? socket.send
                            : null,
                      ),
                    );
                  },
                ),
                dashboardRow(
                  icon: Icons.payments_outlined,
                  title: ngL.ng_release_more_credits_plans,
                  subtitle: ngL.ng_release_more_credits_plans_subtitle,
                  onTap: () {
                    final socket = scope.gateway.socket;
                    push(
                      ModelAdminScreen(
                        connection: conn,
                        dashboard: scope.gateway.dashboard,
                        initialSection: ModelAdminSection.billing,
                        rpc: socket != null && socket.isConnected
                            ? socket.send
                            : null,
                      ),
                    );
                  },
                ),
                dashboardRow(
                  icon: Icons.public,
                  title: 'OpenRouter',
                  subtitle: context.sharedL10n.provider_usage,
                  onTap: () => push(OpenRouterScreen(connection: conn)),
                ),
                for (final (providerId, title) in _providerUsageEntries)
                  dashboardRow(
                    icon: Icons.public,
                    title: title,
                    subtitle: context.sharedL10n.provider_usage,
                    onTap: () => push(
                      ProviderScreen(
                        connection: conn,
                        providerId: providerId,
                        title: title,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (capabilities.dashboardAvailable) ...[
            NgSectionLabel(context.sharedL10n.system),
            NgCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: dashboardRow(
                key: const Key('ng-more-open-dashboard'),
                icon: Icons.open_in_new,
                title: context.sharedL10n.open_the_hermes_dashboard,
                subtitle: context
                    .l10n
                    .everything_not_yet_native_in_the_authenticated_web_dashboard,
                onTap: () => unawaited(
                  _openDashboard(context, scope.gateway.dashboard.baseUrl),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openDashboard(BuildContext context, String url) async {
    final launcher = widget.onOpenDashboard;
    if (launcher != null) {
      await launcher(url);
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final owner = _capabilities;
    final generation = _generation;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!mounted ||
        generation != _generation ||
        !identical(owner, _capabilities) ||
        owner?.current != true) {
      return;
    }
    if (!launched && context.mounted) {
      ngToast(context, context.sharedL10n.could_not_open_the_hermes_dashboard);
    }
  }
}

class NgArchivedPage extends StatefulWidget {
  const NgArchivedPage({super.key, required this.onOpenSession});
  final ValueChanged<Session> onOpenSession;

  @override
  State<NgArchivedPage> createState() => _NgArchivedPageState();
}

class _NgArchivedPageState extends State<NgArchivedPage>
    with WidgetsBindingObserver {
  List<Session>? _sessions;
  String? _error;
  String _query = '';
  final _renaming = <String>{};
  final _promoting = <String>{};
  NextGenGateway? _gateway;
  Timer? _poll;
  int _generation = 0;
  bool _loading = false;
  bool _resumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      final route = mounted ? ModalRoute.of(context) : null;
      if (_resumed && route?.isCurrent != false) _load();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final gateway = NgScope.of(context).gateway;
    if (identical(gateway, _gateway)) return;
    _gateway = gateway;
    _generation++;
    _sessions = null;
    _query = '';
    _error = null;
    _loading = false;
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (_resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _generation++;
    super.dispose();
  }

  Future<List<Session>> _read(NextGenGateway gateway) async {
    final quickStore = QuickChatStore(
      NgScope.of(context).prefs,
      connectionId: connectionProfileScopeKey(
        gateway.connection.id,
        gateway.profile,
      ),
    );
    final rows = await _readArchived(gateway);
    final quickIds = (await quickStore.load()).archivedAt(DateTime.now());
    if (quickIds.isEmpty) return rows;

    // Expiry is not deletion. Supplement the server's archive with expired
    // Quick rows still present in the live list, never with machine runs.
    final indices = <String, int>{
      for (var i = 0; i < rows.length; i++) rows[i].id: i,
    };
    var offset = 0;
    for (var page = 0; page < 5; page++) {
      final data = await gateway.dashboard.apiGet(
        'sessions',
        queryParameters: {
          'archived': 'exclude',
          'order': 'recent',
          'limit': '100',
          'offset': '$offset',
          'profile': ?gateway.profile,
        },
      );
      final raw = data['sessions'] ?? data['data'];
      final pageRows = [
        for (final row in raw is List ? raw : const [])
          if (row is Map<String, dynamic>) Session.fromJson(row),
      ];
      offset += pageRows.length;
      for (final row in pageRows) {
        if (!quickIds.contains(row.id) || isMachineSession(row)) continue;
        final previous = indices[row.id];
        if (previous == null) {
          indices[row.id] = rows.length;
          rows.add(row);
        } else {
          rows[previous] = row;
        }
      }
      if (data['has_more'] != true || pageRows.isEmpty) break;
    }
    return rows;
  }

  Future<List<Session>> _readArchived(NextGenGateway gateway) async {
    final rows = <Session>[];
    final indices = <String, int>{};
    var offset = 0;
    for (var page = 0; page < 5; page++) {
      final response = await gateway.dashboard.apiRequest(
        'GET',
        'sessions',
        queryParameters: {
          'archived': 'only',
          'order': 'recent',
          'limit': '100',
          'offset': '$offset',
          'profile': ?gateway.profile,
        },
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw DashboardRequestException(
          response.statusCode,
          dashboardErrorMessage(response),
        );
      }
      final decoded = response.body.trim().isEmpty
          ? <String, dynamic>{}
          : jsonDecode(response.body);
      final data = decoded is Map<String, dynamic>
          ? decoded
          : <String, dynamic>{};
      final raw = data['sessions'] ?? data['data'];
      final pageRows = [
        for (final row in raw is List ? raw : const [])
          if (row is Map<String, dynamic>) Session.fromJson(row),
      ];
      offset += pageRows.length;
      for (final row in pageRows) {
        if (isMachineSession(row)) continue;
        final previous = indices[row.id];
        if (previous == null) {
          indices[row.id] = rows.length;
          rows.add(row);
        } else {
          rows[previous] = row;
        }
      }
      if (data['has_more'] != true || pageRows.isEmpty) return rows;
    }
    throw StateError('Archived session scan exceeded its page bound');
  }

  Future<void> _load() async {
    final gateway = _gateway;
    if (!mounted || gateway == null) return;
    final generation = ++_generation;
    _loading = true;
    try {
      final rows = await _read(gateway);
      if (!mounted ||
          generation != _generation ||
          !identical(gateway, _gateway) ||
          !identical(NgScope.of(context).gateway, gateway)) {
        return;
      }
      setState(() {
        _sessions = rows;
        _error = null;
      });
    } catch (e) {
      if (mounted &&
          generation == _generation &&
          identical(gateway, _gateway)) {
        setState(() => _error = '$e');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  QuickChatStore _quickStore(NextGenGateway gateway) => QuickChatStore(
    NgScope.of(context).prefs,
    connectionId: connectionProfileScopeKey(
      gateway.connection.id,
      gateway.profile,
    ),
  );

  bool _currentGateway(NextGenGateway gateway) =>
      mounted &&
      identical(gateway, _gateway) &&
      identical(NgScope.of(context).gateway, gateway);

  Future<void> _rename(Session session) async {
    final gateway = _gateway;
    if (gateway == null || _renaming.contains(session.id)) return;
    final title = await ngPromptText(
      context,
      title: ngL.ng_rename_chat,
      initial: ngSessionTitle(session),
    );
    final trimmed = title?.trim() ?? '';
    if (!_currentGateway(gateway) ||
        trimmed.isEmpty ||
        trimmed == ngSessionTitle(session)) {
      return;
    }
    _renaming.add(session.id);
    try {
      final saved = await gateway.api.renameSession(
        sessionId: session.id,
        title: trimmed,
      );
      if (!_currentGateway(gateway)) return;
      setState(() {
        final rows = _sessions;
        if (rows == null) return;
        final index = rows.indexWhere((row) => row.id == session.id);
        if (index >= 0) rows[index] = rows[index].withTitle(saved);
      });
    } catch (error) {
      if (_currentGateway(gateway) && mounted) {
        ngToast(context, '$error'.replaceFirst('Exception: ', ''));
      }
    } finally {
      _renaming.remove(session.id);
    }
  }

  Future<void> _actions(Session session) async {
    final choice = await showNgSheet<String>(
      context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              enabled: !_renaming.contains(session.id),
              leading: const Icon(Icons.edit_outlined),
              title: Text(ngL.ng_rename),
              onTap: _renaming.contains(session.id)
                  ? null
                  : () => Navigator.pop(sheetContext, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.restore),
              title: Text(ngL.ng_restore),
              onTap: () => Navigator.pop(sheetContext, 'restore'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'rename') await _rename(session);
    if (choice == 'restore') await _restore(session);
  }

  Future<void> _promote(Session session) async {
    final gateway = _gateway;
    if (gateway == null || _promoting.contains(session.id)) return;
    final quickStore = _quickStore(gateway);
    _promoting.add(session.id);
    try {
      final picked = await ngMoveSessionToProject(
        context,
        session,
        autoSelectSingle: true,
      );
      if (picked == null || !_currentGateway(gateway) || !mounted) {
        return;
      }
      await gateway.api.setSessionArchived(
        sessionId: session.id,
        archived: false,
      );
      await quickStore.promote(session.id);
      if (!_currentGateway(gateway) || !mounted) return;
      setState(() => _sessions?.removeWhere((row) => row.id == session.id));
      ngToast(context, picked.name);
    } catch (error) {
      if (_currentGateway(gateway) && mounted) {
        ngToast(context, '$error');
      }
    } finally {
      _promoting.remove(session.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _restore(Session s) async {
    final gateway = _gateway;
    if (gateway == null) return;
    final quickStore = _quickStore(gateway);
    try {
      await gateway.api.setSessionArchived(sessionId: s.id, archived: false);
      await quickStore.promote(s.id);
      if (!_currentGateway(gateway) || !mounted) return;
      setState(() => _sessions?.removeWhere((x) => x.id == s.id));
      ngToast(context, ngL.ng_restored);
    } catch (e) {
      if (_currentGateway(gateway) && mounted) ngToast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final needle = _query.trim().toLowerCase();
    final rows = _sessions
        ?.where(
          (session) =>
              needle.isEmpty ||
              [
                session.title,
                session.preview,
                session.id,
                session.model,
              ].any((value) => value.toLowerCase().contains(needle)),
        )
        .toList();
    final retry = TextButton(
      onPressed: _loading ? null : _load,
      child: Text(context.sharedL10n.retry),
    );
    return NgPage(
      title: ngL.ng_archived,
      body: RefreshIndicator(
        onRefresh: _load,
        child: rows == null && _error == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: context.sharedL10n.search,
                      ),
                      onChanged: (value) => setState(() => _query = value),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          Text(
                            ngL.ng_couldn_t_load_archived_chats,
                            style: NgType.body.copyWith(color: c.danger),
                          ),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: NgType.bodySmall.copyWith(color: c.text3),
                          ),
                          retry,
                        ],
                      ),
                    ),
                  if (rows != null && rows.isNotEmpty)
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                        itemCount: rows.length,
                        itemBuilder: (context, i) {
                          final s = rows[i];
                          return NgRow(
                            icon: Icons.chat_bubble_outline,
                            title: ngSessionTitle(s),
                            subtitle: ngWhen(ngSessionTime(s)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip:
                                      context.sharedL10n.promote_to_project,
                                  onPressed: _promoting.contains(s.id)
                                      ? null
                                      : () => _promote(s),
                                  icon: const Icon(Icons.folder_outlined),
                                ),
                                TextButton(
                                  onPressed: () => _restore(s),
                                  child: Text(
                                    ngL.ng_restore,
                                    style: TextStyle(color: c.accentText),
                                  ),
                                ),
                              ],
                            ),
                            onLongPress: () => _actions(s),
                            onTap: () {
                              Navigator.of(context).popUntil((r) => r.isFirst);
                              widget.onOpenSession(s);
                            },
                          );
                        },
                      ),
                    )
                  else if (_error == null)
                    Expanded(
                      child: NgEmpty(
                        icon: Icons.archive_outlined,
                        title: needle.isEmpty
                            ? ngL.ng_nothing_archived
                            : ngL.ng_no_chats_match,
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class NgConfigPage extends StatefulWidget {
  const NgConfigPage({super.key});

  @override
  State<NgConfigPage> createState() => _NgConfigPageState();
}

class _NgConfigPageState extends State<NgConfigPage> {
  final _text = TextEditingController();
  String? _path;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  String _original = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Map<String, String>? _query() {
    final p = NgScope.of(context).gateway.profile;
    return p == null ? null : {'profile': p};
  }

  Future<void> _load() async {
    try {
      final res = await NgScope.of(context).gateway.dashboard.apiRequest(
        'GET',
        'config/raw',
        queryParameters: _query(),
      );
      if (res.statusCode != 200) {
        throw DashboardRequestException(
          res.statusCode,
          dashboardErrorMessage(res),
        );
      }
      final data = jsonDecode(res.body) as Map;
      _original = '${data['yaml'] ?? ''}';
      _text.text = _original;
      _path = data['path']?.toString();
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final res = await NgScope.of(context).gateway.dashboard.apiRequest(
        'PUT',
        'config/raw',
        queryParameters: _query(),
        body: {'yaml_text': _text.text},
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw DashboardRequestException(
          res.statusCode,
          dashboardErrorMessage(res),
        );
      }
      _original = _text.text;
      if (mounted) ngToast(context, ngL.ng_saved_new_chats_use_it);
    } catch (e) {
      if (mounted) ngToast(context, ngL.ng_couldn_t_save(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return NgPage(
      title: ngL.ng_config_file,
      actions: [
        TextButton(
          onPressed: _loading || _saving || _error != null ? null : _save,
          child: Text(_saving ? ngL.ng_saving : ngL.ng_save),
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? NgEmpty(
              icon: Icons.code_off,
              title: ngL.ng_couldn_t_load,
              body: _error,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_path != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      _path!,
                      style: NgType.caption.copyWith(color: c.text3),
                    ),
                  ),
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    decoration: BoxDecoration(
                      color: c.well,
                      borderRadius: BorderRadius.circular(NgRadii.md),
                      border: Border.all(color: c.stroke),
                    ),
                    child: TextField(
                      controller: _text,
                      expands: true,
                      maxLines: null,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType: TextInputType.multiline,
                      style: NgType.code.copyWith(color: c.text),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.all(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
