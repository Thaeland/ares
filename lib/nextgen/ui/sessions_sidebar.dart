// The NextGen sidebar (Kyllene's session drawer): search, shortcut tiles,
// pinned chats, All / Running / Needs you filters and the gateway switcher.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/l10n/l10n.dart';
import '../../core/services/ai_search_query_rewriter.dart';
import '../../core/services/model_picker_visibility.dart';
import '../../core/models/hermes_project.dart';
import '../../core/models/session_search_hit.dart';
import '../../core/services/session_search_projection.dart';
import '../../core/services/session_search_preferences.dart';
import '../../core/widgets/new_chat_sheet.dart' show ProjectPickerSheet;
import '../../core/widgets/session_search_mode_menu.dart';
import '../../core/services/session_search_client.dart';
import '../../core/services/composer_draft_store.dart';
import '../../core/services/connection_manager.dart';
import '../../core/services/dashboard_api_client.dart';
import '../../core/services/local_chat_pin_store.dart';
import '../../core/services/server_profile_switcher.dart';
import '../../core/services/session_source_filter_preference.dart';
import '../../core/utils/session_sources.dart';
import '../../core/widgets/copy_session_id.dart';
import '../../core/widgets/server_profile_sheet.dart';
import '../../core/widgets/session_organisation.dart';
import '../data/seen_chats.dart';
import '../theme/nextgen_theme.dart';
import 'nextgen_scope.dart';
import 'widgets.dart';
import '../nextgen_l10n.dart';

enum NgSidebarFilter { all, recent, running, needsYou, crons }

/// How a chat row is highlighted, most urgent first: orange while the agent
/// waits on a question or approval, green when it finished with a reply
/// unread, blue while it runs with updates unread.
enum NgChatAttention { waiting, finished, updates, none }

enum NgDestination {
  scheduled,
  insights,
  capabilities,
  archived,
  more,
  settings,
}

/// Holds the sidebar's session list so it survives the drawer closing.
class NgSessionsModel extends ChangeNotifier {
  NgSessionsModel(NgScope scope) : _scope = scope {
    _bindSearchAccess();
    _loadExcludedSources();
    _bindLocalPins();
    sessionSourceFilterChanges.addListener(_onSourceFilterChanged);
    _listen();
  }

  bool _disposed = false;

  void _notifyListeners() {
    if (!_disposed) notifyListeners();
  }

  Set<String> _excludedSources = const <String>{};
  late LocalChatPinStore _localPinStore;
  Set<String> _localPinnedIds = <String>{};

  void _bindLocalPins() {
    _localPinStore = LocalChatPinStore(
      _scope.prefs,
      connectionId: _sourceScopeKey,
    );
    _localPinnedIds = <String>{};
    unawaited(_loadLocalPins(_localPinStore));
  }

  Future<void> _loadLocalPins(LocalChatPinStore store) async {
    final ids = await store.load();
    if (!identical(store, _localPinStore)) return;
    _localPinnedIds = ids.toSet();
    _notifyListeners();
  }

  bool isPinnedLocally(String sessionId) => _localPinnedIds.contains(sessionId);

  bool isSessionPinned(Session s) =>
      s.pinKnown ? s.pinned : _localPinnedIds.contains(s.id);

  Future<bool> toggleLocalPin(String sessionId) async {
    final next = !_localPinnedIds.contains(sessionId);
    final updated = await _localPinStore.setPinned(sessionId, pinned: next);
    _localPinnedIds = updated.toSet();
    _notifyListeners();
    return next;
  }

  String get _sourceScopeKey =>
      connectionProfileScopeKey(_scope.connection.id, _scope.gateway.profile);

  void _loadExcludedSources() {
    _excludedSources = readExcludedSessionSources(
      _scope.prefs,
      _sourceScopeKey,
    );
  }

  void _onSourceFilterChanged() {
    final next = readExcludedSessionSources(_scope.prefs, _sourceScopeKey);
    if (setEquals(next, _excludedSources)) return;
    _excludedSources = next;
    _notifyListeners();
    unawaited(refresh());
  }

  bool isSourceExcluded(String source) => _excludedSources.contains(source);

  late SessionSearchAccess searchAccess;
  void _bindSearchAccess() {
    searchAccess = SessionSearchAccess(
      SessionSearchPreferences(scope.prefs),
      sessionSearchIdentity(scope.connection),
    )..addListener(_modeChanged);
  }

  void _modeChanged() {
    if (query.isNotEmpty) {
      search(query);
    } else {
      _notifyListeners();
    }
  }

  NgScope _scope;
  NgScope get scope => _scope;
  set scope(NgScope value) {
    if (identical(value.gateway, _scope.gateway) &&
        sessionSearchIdentity(value.connection) == searchAccess.identity) {
      _scope = value;
      return;
    }
    _generation++;
    searchAccess.dispose();
    _scope = value;
    _bindSearchAccess();
    _loadExcludedSources();
    _bindLocalPins();
    _seen = null;
    _showSubagents = null;
    _debounce?.cancel();
    _changedDebounce?.cancel();
    query = '';
    rewrittenQuery = null;
    error = null;
    _browseRows = [];
    projectLabels = <String, String>{};
    _projectGeneration++;
    _localReplacements.clear();
    excerpts = {};
    sessions = [];
    _serverOffset = 0;
    hasMore = false;
    _listen();
  }

  List<Session> sessions = [];
  List<Session> _browseRows = [];
  Map<String, String> excerpts = {};
  final _localReplacements = <String, Session>{};

  // Only older reads need this overlay. A later physical read can observe a
  // legitimate unarchive, so start a fresh set with each request generation.
  Set<String>? _removedDuringRead;
  bool _removed(Session row) =>
      _removedDuringRead?.contains(row.id) == true ||
      _removedDuringRead?.contains(row.lineageRootId) == true;

  void _projectSearch(Iterable<SessionSearchHit> hits) {
    final matches = projectSessionSearch(
      _browseRows,
      hits,
      query,
    ).where((h) => !h.session.isUntitledCronShell && !h.session.archived);
    sessions = [for (final h in matches) h.session];
    excerpts = {for (final h in matches) h.session.id: h.snippet};
  }

  void _projectLocalSearch() {
    final needle = query.toLowerCase();
    sessions = [
      for (final row in _browseRows)
        if (!row.isUntitledCronShell &&
            !row.archived &&
            [
              row.title,
              row.preview,
              row.model,
            ].any((value) => value.toLowerCase().contains(needle)))
          row,
    ];
    excerpts = {};
  }

  bool _browsingCrons = false;
  bool? _showSubagents;

  /// Search retains its existing source scope. Normal chat presentation and
  /// filling share one policy, including badges and attention summaries.
  bool includesChat(Session session) =>
      !session.archived &&
      !isCronSession(session) &&
      (!session.hasKnownMessageCount ||
          session.messageCount > 0 ||
          session.isLocalDraft ||
          session.isActive) &&
      (query.isNotEmpty ||
          (!_excludedSources.contains(session.source) &&
              !isInternalListingSession(
                session,
                showSubagents: _showSubagents,
              )));

  void browseCrons(bool value) {
    if (_browsingCrons == value) return;
    _browsingCrons = value;
    // A page already in flight is the shared physical authority. Reproject it
    // for the newly selected view instead of discarding it and reading page
    // zero a second time.
    if (_refreshing != null) {
      _notifyListeners();
      return;
    }
    _generation++;
    unawaited(refresh());
  }

  /// The chat on screen: never unread while it's shown.
  String? currentId;

  NgSeenStore? _seen;
  NgSeenStore get seen => _seen ??= NgSeenStore(
    scope.prefs,
    supportsServerProfileSwitching(scope.connection)
        ? connectionProfileScopeKey(scope.connection.id, scope.gateway.profile)
        : scope.connection.id,
  );

  StreamSubscription<dynamic>? _changes;
  Timer? _changedDebounce;

  /// When true (app backgrounded), socket-driven refreshes are suppressed.
  bool paused = false;

  /// Whether the sidebar drawer is open: use a shorter debounce when visible.
  bool drawerOpen = false;

  /// Another client (or a background turn) moved the gateway's chats on:
  /// read the list again so new progress shows as unread. Throttled to avoid
  /// 1 Hz HTTP churn while multiple chats stream.
  void _listen() {
    _changes?.cancel();
    _changes = scope.gateway.events.listen((event) {
      if (event.type != 'sessions.changed' && event.type != 'session.title') {
        return;
      }
      if (paused) return;
      _changedDebounce?.cancel();
      final delay = drawerOpen
          ? const Duration(seconds: 2)
          : const Duration(seconds: 5);
      _changedDebounce = Timer(delay, refresh);
    });
  }

  /// Whether [s] has progress the user hasn't seen (Kyllene's unread mark).
  bool isUnread(Session s) => s.id != currentId && seen.chats.isUnread(s);

  /// The highlight [s] gets in the list.
  NgChatAttention attentionOf(Session s, {Set<String>? needsYou}) {
    if ((needsYou ?? scope.gateway.needsYou).contains(s.id)) {
      return NgChatAttention.waiting;
    }
    if (!isUnread(s)) return NgChatAttention.none;
    return s.isActive ? NgChatAttention.updates : NgChatAttention.finished;
  }

  /// Chats besides the one on screen with something to see, for the badge.
  int get unreadCount => sessions
      .where(
        (s) =>
            includesChat(s) &&
            s.id != currentId &&
            attentionOf(s) != NgChatAttention.none,
      )
      .length;

  /// The most urgent highlight among chats besides the one on screen.
  NgChatAttention get topAttention {
    final needsYou = scope.gateway.needsYou;
    var top = NgChatAttention.none;
    for (final s in sessions) {
      if (!includesChat(s) || s.id == currentId) continue;
      final a = attentionOf(s, needsYou: needsYou);
      if (a.index < top.index) top = a;
    }
    return top;
  }

  /// Records the user saw [id] up to now (or its newest activity), clearing
  /// the gateway's shared unread mark too when it keeps one.
  void markRead(String? id, {bool running = false}) {
    if (id == null || id.isEmpty) return;
    final i = sessions.indexWhere((s) => s.id == id);
    final row = i >= 0 ? sessions[i] : null;
    final now = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final activity = row == null
        ? 0.0
        : (row.lastActive > 0 ? row.lastActive : row.startedAt);
    seen.markLooked(id, activity > now ? activity : now, running: running);
    if (row != null && (row.unread || row.lastReadAt != null)) {
      sessions[i] = row.withReadState(unread: false, lastReadAt: now);
      final api = scope.gateway.sessionApi;
      if (api is DashboardApiClient &&
          (row.unread || (row.lastReadAt ?? 0) < activity)) {
        unawaited(api.setSessionUnread(id, unread: false).catchError((_) {}));
      }
    }
    _notifyListeners();
  }

  /// Marks [s] unread here and, when the gateway keeps read state, for every
  /// client.
  void markUnread(Session s) {
    seen.markUnread(s.id);
    final i = sessions.indexWhere((e) => e.id == s.id);
    if (i >= 0 && s.lastReadAt != null) {
      sessions[i] = s.withReadState(unread: true, lastReadAt: 0);
      final api = scope.gateway.sessionApi;
      if (api is DashboardApiClient) {
        unawaited(api.setSessionUnread(s.id, unread: true).catchError((_) {}));
      }
    }
    _notifyListeners();
  }

  bool loading = false;
  bool hasMore = false;

  /// One server page. Browse reads several when cron or internal runs fill
  /// an older server's first pages with rows the chat list hides.
  static const int _pageSize = 60;

  /// Stop filling once the chat list has this many rows to show.
  static const int _targetChats = 20;

  /// Hard bound on one refresh so a cron-heavy store cannot turn it into an
  /// unbounded scan; Load more continues past it.
  static const int _maxRefreshPages = 10;

  /// Raw rows consumed from the current server scope. Shell suppression and
  /// visible-source filtering must never be used as a server offset.
  int _serverOffset = 0;

  String? error;
  String query = '';
  String? rewrittenQuery;
  SessionSort sort = SessionSort.recent;
  SessionGroup group = SessionGroup.standard;
  bool details = false;
  Timer? _debounce;
  int _generation = 0;
  Future<void>? _refreshing;
  bool _refreshPending = false;
  bool _refreshDispatched = false;

  /// Calls arriving before physical dispatch share one operation and one
  /// trailing read. Once a request is held by the server, a new refresh owns a
  /// fresh generation and physical read instead of borrowing that older I/O.
  Future<void> refresh() {
    if (_disposed) return Future<void>.value();
    final current = _refreshing;
    if (current != null && !_refreshDispatched) {
      _refreshPending = true;
      return current;
    }
    _refreshPending = false;
    _refreshDispatched = false;
    late final Future<void> operation;
    operation = _runRefresh(++_generation).whenComplete(() {
      if (identical(_refreshing, operation)) {
        _refreshing = null;
        _refreshDispatched = false;
      }
    });
    _refreshing = operation;
    return operation;
  }

  Future<void> _runRefresh(int generation) async {
    await _refreshOnce(generation);
    if (_disposed || generation != _generation || !_refreshPending) return;
    _refreshPending = false;
    await _refreshOnce(++_generation);
  }

  Future<void> _refreshOnce(int generation) async {
    if (_disposed || generation != _generation) return;
    _removedDuringRead = {};
    void beforePhysicalRead() {
      if (generation == _generation) _refreshDispatched = true;
    }

    final api = scope.gateway.sessionApi;
    final access = searchAccess;
    final gateway = scope.gateway;
    final requestMode = access.mode;
    final originalQuery = query;
    bool maySearch() =>
        gateway.draftAccountCurrent &&
        identical(gateway, scope.gateway) &&
        query == originalQuery &&
        access.mode == requestMode &&
        generation == _generation &&
        identical(access, searchAccess) &&
        access.isActive &&
        access.value;
    loading = true;
    error = null;
    _notifyListeners();
    try {
      if (query.isNotEmpty && searchAccess.value) {
        if (!maySearch()) return;
        var effectiveQuery = originalQuery;
        if (requestMode == SessionSearchMode.ai) {
          final model = access.aiModel;
          if (model == null) {
            throw AiSearchRewriteException(
              ngL.choose_an_ai_search_model_before_using_ai_search,
            );
          }
          effectiveQuery = await gateway.rewriteSessionSearch(
            originalQuery,
            model,
          );
          if (!maySearch()) return;
        }
        // Search is one server-side read; it does not page.
        beforePhysicalRead();
        final page = api is DashboardApiClient
            ? await api.getSessionsPage(
                limit: _pageSize,
                title: effectiveQuery,
                maySendSearch: maySearch,
              )
            : await api.getSessionsPage(
                limit: _pageSize,
                title: effectiveQuery,
              );
        if (!maySearch()) return;
        rewrittenQuery = requestMode == SessionSearchMode.ai
            ? effectiveQuery
            : null;
        _projectSearch([
          for (final row in page.sessions)
            if (!_removed(row))
              SessionSearchHit(
                session: row,
                snippet: page.searchExcerpts[row.id] ?? '',
              ),
        ]);
        _serverOffset = 0;
        hasMore = false;
      } else {
        // A profile-local read preserves the gateway's Show subagents choice
        // even on servers that ignore exclude_sources. Never write config.
        if (!_browsingCrons && api is DashboardApiClient) {
          final showSubagents = await api.showSubagentSessions();
          if (generation != _generation) return;
          _showSubagents = showSubagents;
        }
        // Older gateways may ignore exclusions. Count only visible rows, but
        // advance through raw windows so machine-heavy pages cannot starve
        // real chats (#297, #362). Crons retains its unfiltered transport.
        final collected = <Session>[];
        final collectedIndices = <String, int>{};
        var offset = 0;
        var pages = 0;
        var more = false;
        void publish() {
          _browseRows = [
            for (final row in collected)
              if (!_removed(row)) _localReplacements[row.id] ?? row,
          ];
          if (originalQuery.isNotEmpty) {
            _projectLocalSearch();
          } else {
            sessions = _browseRows;
          }
          _serverOffset = offset;
          hasMore = more;
          _notifyListeners();
        }

        while (pages < _maxRefreshPages) {
          beforePhysicalRead();
          final page = api is DashboardApiClient
              ? await api.getSessionsPage(
                  limit: _pageSize,
                  offset: offset,
                  excludeSources: _browsingCrons
                      ? null
                      : kChatListingExcludedSources,
                )
              : await api.getSessionsPage(limit: _pageSize, offset: offset);
          if (generation != _generation) return;
          pages++;
          offset += page.sessions.length;
          for (final s in page.sessions) {
            if (s.isUntitledCronShell) continue;
            final previous = collectedIndices[s.id];
            if (previous == null) {
              collectedIndices[s.id] = collected.length;
              collected.add(s);
            } else {
              // Pinned back-fill can serve an id again. The later physical
              // row is newer metadata, not another session.
              collected[previous] = s;
            }
          }
          final full = page.sessions.length >= _pageSize;
          more = page.sessions.isNotEmpty && (page.hasMore || full);
          publish();
          if (!more) break;
          final visible = collected
              .where(_browsingCrons ? isCronSession : includesChat)
              .length;
          if (visible >= _targetChats) break;
          // A full page with has_more=false can be an older gateway's bad
          // signal. Hedge a bounded number of times, but retain continuation
          // authority rather than claiming that the filtered list is empty.
          if (!page.hasMore && pages >= 3) break;
        }
        if (generation != _generation) return;
        publish();
        _localReplacements.clear();
      }
      // The chat on screen is read through whatever the list now says.
      final current = currentId;
      if (current != null) {
        final row = sessions.where((s) => s.id == current).firstOrNull;
        if (row != null && seen.chats.isUnread(row)) {
          markRead(current);
        }
      }
    } catch (e) {
      if (generation != _generation) return;
      if (query.isNotEmpty) {
        if (searchAccess.value) {
          _projectSearch(const []);
        } else {
          _projectLocalSearch();
        }
      }
      error = query.isEmpty || !searchAccess.value
          ? '$e'.replaceFirst('Exception: ', '')
          : e is AiSearchRewriteException
          ? e.message
          : e is SessionSearchException
          ? e.message
          : ngL.ng_release_message_search_unavailable;
    } finally {
      if (generation == _generation) {
        _removedDuringRead = null;
        loading = false;
        _notifyListeners();
      }
    }
  }

  Future<void> loadMore() async {
    if (_disposed || loading || !hasMore || query.isNotEmpty) return;
    final generation = _generation;
    _removedDuringRead = {};
    loading = true;
    _notifyListeners();
    try {
      final api = scope.gateway.sessionApi;
      final browsingCrons = _browsingCrons;
      final collected = [...sessions];
      final known = collected.map((s) => s.id).toSet();
      var addedVisible = 0;
      for (var pages = 0; pages < _maxRefreshPages; pages++) {
        final page = api is DashboardApiClient
            ? await api.getSessionsPage(
                limit: _pageSize,
                offset: _serverOffset,
                excludeSources: browsingCrons
                    ? null
                    : kChatListingExcludedSources,
              )
            : await api.getSessionsPage(
                limit: _pageSize,
                offset: _serverOffset,
              );
        if (generation != _generation) return;
        _serverOffset += page.sessions.length;
        for (final session in page.sessions) {
          if (session.isUntitledCronShell || !known.add(session.id)) continue;
          collected.add(session);
          if (browsingCrons ? isCronSession(session) : includesChat(session)) {
            addedVisible++;
          }
        }
        _browseRows = sessions = collected.where((s) => !_removed(s)).toList();
        hasMore = page.sessions.isNotEmpty && page.hasMore;
        if (!hasMore || addedVisible >= _targetChats) break;
      }
    } catch (_) {
      if (generation != _generation) return;
      hasMore = false;
    } finally {
      if (generation == _generation) {
        _removedDuringRead = null;
        loading = false;
        _notifyListeners();
      }
    }
  }

  void search(String value) {
    ++_generation; // Invalidate in-flight hits before the debounce fires.
    query = value.trim();
    rewrittenQuery = null;
    error = null;
    loading = query.isEmpty || searchAccess.value;
    hasMore = false;
    if (query.isEmpty) {
      sessions = _browseRows;
      excerpts = {};
    } else if (searchAccess.value) {
      _projectSearch(const []);
    } else {
      _projectLocalSearch();
    }
    _notifyListeners();
    _debounce?.cancel();
    if (loading) _debounce = Timer(const Duration(milliseconds: 300), refresh);
  }

  void clearSearch() {
    _debounce?.cancel();
    ++_generation;
    query = '';
    rewrittenQuery = null;
    sessions = _browseRows;
    excerpts = {};
    unawaited(refresh());
  }

  Map<String, String> projectLabels = <String, String>{};
  int _projectGeneration = 0;

  Future<void> refreshProjects() async {
    if (_disposed || scope.gateway.isRestOnly) return;
    final generation = ++_projectGeneration;
    final gateway = scope.gateway;
    try {
      final tree = await gateway
          .projects(scope.prefs)
          .repository
          .overview(refresh: true);
      if (_disposed ||
          generation != _projectGeneration ||
          !identical(gateway, scope.gateway)) {
        return;
      }
      final labels = <String, String>{};
      for (final id in tree.sessionProjects.keys) {
        final label = tree.ownerLabelOf(id);
        if (label != null) labels[id] = label;
      }
      projectLabels = labels;
      _notifyListeners();
    } catch (_) {
      // Project labels are optional metadata; chats remain usable without them.
    }
  }

  void replace(Session updated) {
    if (_disposed) return;
    _localReplacements[updated.id] = updated;
    final browseIndex = _browseRows.indexWhere((s) => s.id == updated.id);
    if (browseIndex >= 0) _browseRows[browseIndex] = updated;
    final i = sessions.indexWhere((s) => s.id == updated.id);
    if (i >= 0) {
      sessions[i] = updated;
      _notifyListeners();
    }
    if (group == SessionGroup.project) unawaited(refreshProjects());
  }

  void remove(String id) {
    if (_disposed) return;
    _localReplacements.remove(id);
    final removed = _removedDuringRead;
    if (removed != null) {
      removed.add(id);
      for (final row in [...sessions, ..._browseRows]) {
        if (row.id == id && row.lineageRootId != null) {
          removed.add(row.lineageRootId!);
        }
      }
    }
    excerpts.remove(id);
    _browseRows.removeWhere((s) => s.id == id);
    sessions.removeWhere((s) => s.id == id);
    _notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    sessionSourceFilterChanges.removeListener(_onSourceFilterChanged);
    searchAccess.dispose();
    _generation++;
    _refreshPending = false;
    _debounce?.cancel();
    _changedDebounce?.cancel();
    _changes?.cancel();
    super.dispose();
  }
}

String ngSessionTitle(Session s) {
  if (s.title.trim().isNotEmpty) return s.title.trim();
  if (s.preview.trim().isNotEmpty) return s.preview.trim();
  return ngL.ng_new_chat;
}

DateTime? ngSessionTime(Session s) {
  final t = s.lastActive > 0 ? s.lastActive : s.startedAt;
  if (t <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch((t * 1000).round());
}

int _ngDateGroupIndex(Session session, DateTime now) {
  final activity = ngSessionTime(session);
  if (activity == null) return 3;
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(activity.year, activity.month, activity.day);
  final difference = today.difference(day).inDays;
  if (difference <= 0) return 0;
  if (difference == 1) return 1;
  if (difference < 7) return 2;
  return 3;
}

/// Files [session] through the gateway's real Projects repository. A null
/// result means the user cancelled or the move could not be completed.
Future<HermesProject?> ngMoveSessionToProject(
  BuildContext context,
  Session session, {
  bool autoSelectSingle = false,
}) async {
  final scope = NgScope.of(context);
  final gateway = scope.gateway;
  final repository = gateway.projects(scope.prefs).repository;
  if (repository.current.projects.isEmpty) await repository.refresh();
  if (!context.mounted ||
      !gateway.draftAccountCurrent ||
      !identical(NgScope.of(context).gateway, gateway)) {
    return null;
  }
  final projects = repository.current.projects
      .where((project) => !project.archived)
      .toList();
  if (projects.isEmpty) {
    ngToast(context, context.sharedL10n.no_projects_yet);
    return null;
  }
  final picked = autoSelectSingle && projects.length == 1
      ? projects.single
      : await showModalBottomSheet<HermesProject>(
          context: context,
          isScrollControlled: true,
          builder: (_) => ProjectPickerSheet(projects: projects),
        );
  if (picked == null ||
      !context.mounted ||
      !gateway.draftAccountCurrent ||
      !identical(NgScope.of(context).gateway, gateway)) {
    return null;
  }
  final failure = await repository.moveSessionToProject(session.id, picked.id);
  if (failure != null) {
    if (context.mounted) ngToast(context, failure);
    return null;
  }
  return picked;
}

/// One of a chat row's actions: the value [NgSessionsSidebarState] runs,
/// and how both the long-press sheet and the desktop menu show it.
typedef _NgChatAction = ({
  String value,
  IconData icon,
  String label,
  bool danger,
});

/// Desktop platforms, where a mouse is the main pointer: the open chat's row
/// keeps its ⋯ button in view there.
bool get _desktopPointer => switch (defaultTargetPlatform) {
  TargetPlatform.windows ||
  TargetPlatform.macOS ||
  TargetPlatform.linux => true,
  TargetPlatform.android ||
  TargetPlatform.iOS ||
  TargetPlatform.fuchsia => false,
};

class NgSessionsSidebar extends StatefulWidget {
  const NgSessionsSidebar({
    super.key,
    required this.model,
    required this.currentSessionId,
    required this.onOpen,
    required this.onNewChat,
    required this.onDestination,
    this.docked = false,
  });

  final NgSessionsModel model;
  final String? currentSessionId;
  final ValueChanged<Session> onOpen;
  final VoidCallback onNewChat;
  final ValueChanged<NgDestination> onDestination;

  /// When true the sidebar renders as a persistent docked pane (wide windows)
  /// rather than a modal [Drawer]. The search/filter/scroll state is identical
  /// in both modes so resizing across the breakpoint preserves it.
  final bool docked;

  @override
  State<NgSessionsSidebar> createState() => NgSessionsSidebarState();
}

class NgSessionsSidebarState extends State<NgSessionsSidebar> {
  void focusSearch() => _searchFocus.requestFocus();
  final _search = TextEditingController();
  late SessionSearchAccess _searchOwner;
  final _searchFocus = FocusNode();
  final _scroll = ScrollController();
  final _renaming = <String>{};
  Timer? _silentRefresh;
  NgSidebarFilter _filter = NgSidebarFilter.all;

  @override
  void initState() {
    super.initState();
    _searchOwner = widget.model.searchAccess;
    _search.text = widget.model.query;
    // The model and its server cursor outlive the drawer. Reopening it must
    // not show All while still paging the unfiltered Crons authority.
    _filter = widget.model._browsingCrons
        ? NgSidebarFilter.crons
        : NgSidebarFilter.all;
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) widget.model.loadMore();
    });
    _silentRefresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || widget.model.paused) return;
      final route = ModalRoute.of(context);
      if (route?.isCurrent == false) return;
      unawaited(widget.model.refresh());
    });
  }

  void _syncSearchOwner() {
    final owner = widget.model.searchAccess;
    if (identical(owner, _searchOwner)) return;
    _searchOwner = owner;
    // The retained field must not keep a departed profile's query while the
    // model has already cleared it. Re-entering the same text must be a real
    // edit for the newly scoped browser, not an ignored identical value.
    _search.text = widget.model.query;
  }

  @override
  void didUpdateWidget(covariant NgSessionsSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSearchOwner();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSearchOwner();
  }

  @override
  void dispose() {
    _silentRefresh?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The actions offered for [s], in order. The long-press sheet and the
  /// mouse/keyboard menu both show exactly these.
  List<_NgChatAction> _actionItems(Session s) {
    final unread = widget.model.isUnread(s);
    final pinned = widget.model.isSessionPinned(s);
    final canMoveToProject = !widget.model.scope.gateway.isRestOnly;
    return [
      (
        value: 'pin',
        icon: pinned ? Icons.push_pin_outlined : Icons.push_pin,
        label: pinned ? ngL.ng_unpin : ngL.ng_pin,
        danger: false,
      ),
      if (s.id != widget.currentSessionId)
        (
          value: 'read',
          icon: unread
              ? Icons.mark_chat_read_outlined
              : Icons.mark_chat_unread_outlined,
          label: unread ? ngL.ng_mark_as_read : ngL.ng_mark_as_unread,
          danger: false,
        ),
      if (canCopySessionId(s))
        (
          value: 'copyId',
          icon: Icons.copy_outlined,
          label: ngL.copy_session_id,
          danger: false,
        ),
      if (canMoveToProject)
        (
          value: 'moveToProject',
          icon: Icons.folder_outlined,
          label: context.sharedL10n.move_to_project,
          danger: false,
        ),
      (
        value: 'rename',
        icon: Icons.edit_outlined,
        label: ngL.ng_rename,
        danger: false,
      ),
      (
        value: 'archive',
        icon: Icons.archive_outlined,
        label: ngL.ng_archive,
        danger: false,
      ),
      (
        value: 'delete',
        icon: Icons.delete_outline,
        label: ngL.ng_delete,
        danger: true,
      ),
    ];
  }

  /// Opens [s]'s actions: a menu at the global point [at] for a mouse or
  /// keyboard, otherwise (long-press) the bottom sheet.
  Future<void> _actions(Session s, {Offset? at}) async {
    final api = NgScope.of(context).gateway.sessionApi;
    final choice = at == null
        ? await _actionSheet(s)
        : await _actionMenu(s, at);
    if (!mounted ||
        choice == null ||
        !identical(widget.model.scope.gateway.sessionApi, api)) {
      return;
    }
    final current = widget.model.sessions
        .where((row) => row.id == s.id)
        .firstOrNull;
    if (current == null ||
        !_actionItems(current).any((a) => a.value == choice)) {
      return;
    }
    await _runAction(current, choice, api);
  }

  Future<String?> _actionSheet(Session s) {
    final c = NgColors.of(context);
    return showNgSheet<String>(
      context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: Text(
                  ngSessionTitle(s),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: NgType.heading.copyWith(color: c.text),
                ),
              ),
              for (final a in _actionItems(s))
                ListTile(
                  enabled: a.value != 'rename' || !_renaming.contains(s.id),
                  leading: Icon(a.icon, color: a.danger ? c.danger : null),
                  title: Text(
                    a.label,
                    style: a.danger ? TextStyle(color: c.danger) : null,
                  ),
                  onTap: a.value == 'rename' && _renaming.contains(s.id)
                      ? null
                      : () => Navigator.pop(context, a.value),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The desktop presentation: a compact menu anchored at [at].
  Future<String?> _actionMenu(Session s, Offset at) {
    final c = NgColors.of(context);
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    return showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(at) & Size.zero,
        Offset.zero & overlay.size,
      ),
      color: c.sheet,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(NgRadii.md),
        side: BorderSide(color: c.stroke),
      ),
      items: [
        for (final a in _actionItems(s))
          PopupMenuItem<String>(
            value: a.value,
            enabled: a.value != 'rename' || !_renaming.contains(s.id),
            height: 40,
            child: Row(
              children: [
                Icon(a.icon, size: 18, color: a.danger ? c.danger : c.text3),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    a.label,
                    style: NgType.bodySmall.copyWith(
                      color: a.danger ? c.danger : c.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _runAction(Session s, String choice, ApiClient api) async {
    bool currentOwner() =>
        mounted && identical(widget.model.scope.gateway.sessionApi, api);
    try {
      switch (choice) {
        case 'copyId':
          await copySessionId(context, s);
        case 'read':
          if (widget.model.isUnread(s)) {
            widget.model.markRead(s.id);
          } else {
            widget.model.markUnread(s);
          }
        case 'pin':
          if (s.pinKnown) {
            final pinned = await api.setSessionPinned(
              sessionId: s.id,
              pinned: !s.pinned,
            );
            if (!currentOwner()) return;
            widget.model.replace(s.withPinned(pinned));
            await widget.model.refresh();
          } else {
            await widget.model.toggleLocalPin(s.id);
          }
        case 'moveToProject':
          final picked = await ngMoveSessionToProject(context, s);
          if (picked == null || !currentOwner()) return;
          await widget.model.refreshProjects();
          if (currentOwner() && mounted) ngToast(context, picked.name);
        case 'rename':
          if (_renaming.contains(s.id)) return;
          final title = await ngPromptText(
            context,
            title: ngL.ng_rename_chat,
            initial: ngSessionTitle(s),
          );
          final trimmed = title?.trim() ?? '';
          if (trimmed.isEmpty ||
              trimmed == ngSessionTitle(s) ||
              !currentOwner()) {
            return;
          }
          _renaming.add(s.id);
          try {
            final saved = await api.renameSession(
              sessionId: s.id,
              title: trimmed,
            );
            if (!currentOwner()) return;
            final latest = widget.model.sessions
                .where((row) => row.id == s.id)
                .firstOrNull;
            widget.model.replace((latest ?? s).withTitle(saved));
            await widget.model.refresh();
          } finally {
            _renaming.remove(s.id);
          }
        case 'archive':
          await api.setSessionArchived(
            sessionId: s.id,
            archived: true,
            clearPin: true,
          );
          if (!currentOwner()) return;
          widget.model.remove(s.id);
          if (mounted) ngToast(context, ngL.ng_archived);
        case 'delete':
          final ok = await ngConfirm(
            context,
            title: ngL.ng_delete_this_chat,
            body: ngL.ng_it_is_removed_from_the_gateway,
          );
          if (!ok || !currentOwner()) return;
          final ownerGateway = widget.model.scope.gateway;
          await api.deleteSession(s.id);
          await ComposerDraftStore.remove(
            connectionId: ownerGateway.connection.id,
            profile: ownerGateway.profile,
            sessionId: s.id,
          );
          if (!currentOwner()) return;
          widget.model.remove(s.id);
      }
    } catch (e) {
      if (currentOwner() && mounted) {
        ngToast(context, '$e'.replaceFirst('Exception: ', ''));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final scope = NgScope.of(context);
    final content = SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.model, scope.gateway]),
        builder: (context, _) {
          final needsYou = scope.gateway.needsYou;
          final all = widget.model.sessions;
          final chats = all.where(widget.model.includesChat).toList();
          final recentFloor = DateTime.now().subtract(const Duration(days: 7));
          final filtered = widget.model.sort.apply(switch (_filter) {
            NgSidebarFilter.all => chats,
            NgSidebarFilter.recent => chats.where((s) {
              final at = ngSessionTime(s);
              return at != null && !at.isBefore(recentFloor);
            }).toList(),
            NgSidebarFilter.running => chats.where((s) => s.isActive).toList(),
            NgSidebarFilter.needsYou =>
              chats
                  .where(
                    (s) => needsYou.contains(s.id) || widget.model.isUnread(s),
                  )
                  .toList(),
            NgSidebarFilter.crons =>
              all
                  .where(
                    (s) =>
                        !s.archived &&
                        isCronSession(s) &&
                        !widget.model.isSourceExcluded(s.source),
                  )
                  .toList(),
          });
          final pinned = _filter == NgSidebarFilter.all
              ? filtered.where(widget.model.isSessionPinned).toList()
              : <Session>[];
          final rest = filtered.where((s) => !pinned.contains(s)).toList();
          final organisation = SessionOrganisationMenu(
            sort: widget.model.sort,
            group: widget.model.group,
            rows: filtered,
            details: widget.model.details,
            projects: !scope.gateway.isRestOnly,
            onSort: (s) => setState(() => widget.model.sort = s),
            onGroup: (g) {
              setState(() => widget.model.group = g);
              if (g == SessionGroup.project) {
                unawaited(widget.model.refreshProjects());
              }
            },
            onDetails: () =>
                setState(() => widget.model.details = !widget.model.details),
          );
          final now = DateTime.now();
          final dateLabels = [
            context.sharedL10n.date_today,
            context.sharedL10n.date_yesterday,
            context.sharedL10n.this_week,
            context.sharedL10n.date_earlier,
          ];
          final dateGroups = labelledGroups(
            rest,
            (session) => dateLabels[_ngDateGroupIndex(session, now)],
          );
          final projectGroups = labelledGroups(
            rest,
            (session) =>
                widget.model.projectLabels[session.id] ??
                context.sharedL10n.unassigned,
          );
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                child: TextField(
                  key: const Key('ng-session-search'),
                  controller: _search,
                  focusNode: _searchFocus,
                  onChanged: (value) {
                    widget.model.search(value);
                    setState(() {});
                  },
                  style: NgType.body.copyWith(color: c.text),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: c.input,
                    prefixIcon: SessionSearchModeMenu(
                      widget.model.searchAccess,
                      maySelect: () =>
                          mounted &&
                          scope.gateway.draftAccountCurrent &&
                          identical(NgScope.of(context).gateway, scope.gateway),
                      aiUnavailableReason: scope.gateway.canRewriteSessionSearch
                          ? null
                          : 'AI search unavailable: this profile has no verified scoped rewrite endpoint.',
                      aiModels: scope.gateway.canRewriteSessionSearch
                          ? () async {
                              final options = await scope.gateway.sessionApi
                                  .getModelOptions();
                              final visibility =
                                  await ModelPickerVisibilityStore.load(
                                    scope.connection,
                                  );
                              final current = widget.model.searchAccess.aiModel;
                              return AiSearchModel.configuredFromOptions(
                                    options,
                                  )
                                  .where(
                                    (choice) =>
                                        (choice.provider == current?.provider &&
                                            choice.model == current?.model) ||
                                        (visibility.providerChoice(
                                                  choice.provider,
                                                ) !=
                                                ProviderVisibility.hide &&
                                            !visibility.isModelHidden(
                                              choice.provider,
                                              choice.model,
                                            )),
                                  )
                                  .toList();
                            }
                          : null,
                    ),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_search.text.isNotEmpty)
                          IconButton(
                            key: const Key('ng-clear-search'),
                            tooltip: ngL.clear_search,
                            icon: const Icon(Icons.clear, size: 18),
                            color: c.text3,
                            constraints: const BoxConstraints.tightFor(
                              width: 40,
                              height: 40,
                            ),
                            onPressed: () {
                              _search.clear();
                              widget.model.clearSearch();
                              _searchFocus.requestFocus();
                              setState(() {});
                            },
                          ),
                        organisation,
                      ],
                    ),
                    hintText: ngL.ng_search_chats,
                    hintStyle: NgType.body.copyWith(color: c.textMuted),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(NgRadii.full),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: widget.model.refresh,
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                    children: [
                      if (widget.model.rewrittenQuery case final rewritten?)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            ngL.ai_searched_for(rewritten),
                            key: const Key('ng-ai-searched-for'),
                            style: NgType.caption.copyWith(color: c.text2),
                          ),
                        ),
                      _tiles(c),
                      const SizedBox(height: 8),
                      _filters(
                        c,
                        chats
                            .where(
                              (s) =>
                                  needsYou.contains(s.id) ||
                                  widget.model.isUnread(s),
                            )
                            .length,
                      ),
                      if (pinned.isNotEmpty) ...[
                        NgSectionLabel(ngL.ng_pinned),
                        for (final s in pinned) _tile(c, s, needsYou),
                      ],
                      if (pinned.isNotEmpty && rest.isNotEmpty)
                        NgSectionLabel(ngL.ng_recent),
                      if (widget.model.error != null &&
                          (widget.model.query.isNotEmpty || all.isEmpty))
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              Text(
                                widget.model.error!,
                                style: NgType.bodySmall.copyWith(
                                  color: c.danger,
                                ),
                              ),
                              TextButton(
                                onPressed: widget.model.loading
                                    ? null
                                    : widget.model.refresh,
                                child: Text(context.sharedL10n.retry),
                              ),
                            ],
                          ),
                        )
                      else if (!widget.model.loading && filtered.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            switch (_filter) {
                              _ when widget.model.query.isNotEmpty =>
                                ngL.ng_no_chats_match,
                              NgSidebarFilter.all => ngL.ng_no_chats_yet,
                              NgSidebarFilter.recent =>
                                ngL.activity_empty_title,
                              NgSidebarFilter.running =>
                                ngL.ng_nothing_is_running,
                              NgSidebarFilter.needsYou =>
                                ngL.ng_nothing_is_waiting_on_you,
                              NgSidebarFilter.crons =>
                                ngL.cron_conversations_empty,
                            },
                            textAlign: TextAlign.center,
                            style: NgType.bodySmall.copyWith(color: c.text3),
                          ),
                        ),
                      if (widget.model.group == SessionGroup.status)
                        for (final g in labelledGroups(
                          rest,
                          (s) => needsYou.contains(s.id)
                              ? ngL.ng_needs_you_2
                              : s.isActive
                              ? ngL.ng_running
                              : ngL.status_idle,
                        ).entries) ...[
                          NgSectionLabel(g.key),
                          for (final s in g.value) _tile(c, s, needsYou),
                        ]
                      else if (widget.model.group == SessionGroup.project)
                        for (final g in projectGroups.entries) ...[
                          NgSectionLabel(g.key, uppercase: false),
                          for (final s in g.value) _tile(c, s, needsYou),
                        ]
                      else
                        for (final label in dateLabels)
                          if (dateGroups[label] case final group?) ...[
                            NgSectionLabel(label, uppercase: false),
                            for (final s in group) _tile(c, s, needsYou),
                          ],
                      // A short list has no scroll extent, so scroll-only
                      // paging cannot grow it; offer an explicit read on.
                      if (widget.model.hasMore &&
                          !widget.model.loading &&
                          widget.model.query.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Center(
                            child: TextButton.icon(
                              key: const Key('ng-sessions-load-more'),
                              onPressed: widget.model.loadMore,
                              icon: const Icon(Icons.expand_more, size: 18),
                              label: Text(ngL.load_more),
                            ),
                          ),
                        ),
                      if (widget.model.loading)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _footer(c, scope),
            ],
          );
        },
      ),
    );
    if (widget.docked) {
      return Material(
        color: c.sidebar,
        child: SizedBox(width: 330, child: content),
      );
    }
    return Drawer(
      backgroundColor: c.sidebar,
      width: 330,
      shape: const RoundedRectangleBorder(),
      child: content,
    );
  }

  Widget _tiles(NgColors c) {
    Widget tile(IconData icon, String label, NgDestination d) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Material(
          color: c.surface,
          borderRadius: BorderRadius.circular(NgRadii.md),
          child: InkWell(
            borderRadius: BorderRadius.circular(NgRadii.md),
            onTap: () => widget.onDestination(d),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  Icon(icon, size: 20, color: c.text2),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NgType.caption.copyWith(color: c.text2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            tile(Icons.schedule, ngL.ng_scheduled, NgDestination.scheduled),
            tile(
              Icons.insights_outlined,
              ngL.ng_insights,
              NgDestination.insights,
            ),
            tile(
              Icons.extension_outlined,
              ngL.ng_capabilities,
              NgDestination.capabilities,
            ),
          ],
        ),
        Row(
          children: [
            tile(
              Icons.archive_outlined,
              ngL.ng_archived,
              NgDestination.archived,
            ),
            tile(Icons.apps, ngL.ng_more, NgDestination.more),
            tile(
              Icons.settings_outlined,
              ngL.ng_settings,
              NgDestination.settings,
            ),
          ],
        ),
      ],
    );
  }

  Widget _filters(NgColors c, int waiting) {
    Widget chip(NgSidebarFilter f, String label) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: _filter == f,
        showCheckmark: false,
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        labelStyle: NgType.label.copyWith(
          color: _filter == f ? c.text : c.text3,
        ),
        selectedColor: c.thumb,
        backgroundColor: Colors.transparent,
        side: BorderSide(color: _filter == f ? c.strokeStrong : c.stroke),
        shape: const StadiumBorder(),
        onSelected: (_) {
          setState(() => _filter = f);
          widget.model.browseCrons(f == NgSidebarFilter.crons);
        },
      ),
    );
    // Compact chips wrap in narrow drawers so no operation is off-screen.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Wrap(
        children: [
          chip(NgSidebarFilter.all, ngL.ng_all),
          chip(NgSidebarFilter.recent, ngL.ng_recent),
          chip(NgSidebarFilter.running, ngL.ng_running),
          chip(
            NgSidebarFilter.needsYou,
            waiting > 0 ? ngL.ng_needs_you(waiting) : ngL.ng_needs_you_2,
          ),
          chip(NgSidebarFilter.crons, ngL.crons),
        ],
      ),
    );
  }

  Widget _tile(NgColors c, Session s, Set<String> needsYou) {
    final selected = s.id == widget.currentSessionId;
    final waiting = needsYou.contains(s.id);
    final attention = selected
        ? NgChatAttention.none
        : widget.model.attentionOf(s, needsYou: needsYou);
    final marked = attention != NgChatAttention.none;
    final (Color tone, Color tint, String label) = switch (attention) {
      NgChatAttention.waiting => (
        c.warning,
        c.warningSoft,
        ngL.ng_hermes_is_waiting_for_you,
      ),
      NgChatAttention.finished => (
        c.success,
        c.successSoft,
        ngL.ng_unread_finished,
      ),
      NgChatAttention.updates => (
        c.accent,
        c.accentSoft,
        ngL.ng_unread_updates,
      ),
      NgChatAttention.none => (c.accent, Colors.transparent, ''),
    };
    final time = Text(
      ngAgo(ngSessionTime(s)),
      style: NgType.caption.copyWith(
        color: marked ? c.text2 : c.textMuted,
        fontWeight: marked ? FontWeight.w600 : null,
      ),
    );
    final projectLabel = widget.model.projectLabels[s.id];
    final details =
        widget.model.group == SessionGroup.project && !widget.model.details
        ? projectLabel ?? ''
        : [
            sessionDetails(s),
            projectLabel ?? '',
          ].where((value) => value.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: _NgRowActions(
        alwaysShow: selected && _desktopPointer,
        onMenu: (at) => _actions(s, at: at),
        builder: (context, showMore, openMenu) => Material(
          key: ValueKey(
            'ng-session-${s.id}${marked ? '-${attention.name}' : ''}',
          ),
          color: selected ? c.surface2 : tint,
          borderRadius: BorderRadius.circular(NgRadii.sm),
          child: Stack(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(NgRadii.sm),
                onTap: () => widget.onOpen(s),
                onLongPress: () => _actions(s),
                onSecondaryTapUp: (d) => openMenu(d.globalPosition),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(
                    children: [
                      if (waiting)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Icon(
                            Icons.pan_tool_alt,
                            size: 15,
                            color: c.warning,
                          ),
                        )
                      else if (s.isActive)
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: SizedBox(
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.6,
                              color: c.accent,
                            ),
                          ),
                        ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              ngSessionTitle(s),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: NgType.label.copyWith(
                                color: selected || marked ? c.text : c.text2,
                                fontWeight: marked
                                    ? FontWeight.w700
                                    : selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                            if (widget.model.details ||
                                (widget.model.group == SessionGroup.project &&
                                    widget.model.projectLabels[s.id] != null))
                              Text(
                                details,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NgType.caption.copyWith(color: c.text3),
                              ),
                            if (widget.model.excerpts[s.id] case final snippet?
                                when snippet.isNotEmpty)
                              Text(
                                snippet,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: NgType.caption.copyWith(color: c.text3),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      // The ⋯ button takes the time's place rather than
                      // adding width, so the title never moves.
                      Visibility(
                        visible: !showMore,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: time,
                      ),
                      if (marked)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Semantics(
                            label: label,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: tone,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (showMore)
                Positioned(
                  top: 0,
                  bottom: 0,
                  // Over the time, clear of the unread dot.
                  right: marked ? 20 : 4,
                  child: Center(
                    child: Builder(
                      builder: (context) => IconButton(
                        key: ValueKey('ng-session-more-${s.id}'),
                        tooltip: ngL.chat_actions,
                        icon: const Icon(Icons.more_horiz),
                        iconSize: 18,
                        color: c.text2,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () {
                          final box = context.findRenderObject()! as RenderBox;
                          openMenu(
                            box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _footer(NgColors c, NgScope scope) {
    final state = scope.gateway.state;
    final tone = switch (state.phase) {
      _ when state.isConnected => c.success,
      _ => c.warning,
    };
    final canSwitchProfile = supportsServerProfileSwitching(scope.connection);
    final activeProfile = scope.gateway.profile ?? ngL.ng_server_default;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.stroke)),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canSwitchProfile) ...[
            InkWell(
              key: const ValueKey('ng-server-profile-button'),
              borderRadius: BorderRadius.circular(NgRadii.md),
              onTap: () => _pickServerProfile(scope),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.layers_outlined, size: 16, color: c.accentText),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            ngL.server_profile_label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: NgType.caption.copyWith(color: c.text3),
                          ),
                          Text(
                            activeProfile,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: NgType.label.copyWith(color: c.text),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.unfold_more, size: 18, color: c.text3),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
          Row(
            children: [
              Expanded(
                child: InkWell(
                  key: const ValueKey('ng-gateway-switcher-button'),
                  borderRadius: BorderRadius.circular(NgRadii.md),
                  onTap: () => _switcher(scope),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: tone,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                scope.connection.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NgType.label.copyWith(color: c.text),
                              ),
                              Text(
                                state.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NgType.caption.copyWith(color: c.text3),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.unfold_more, size: 18, color: c.text3),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                flex: 0,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.accent,
                    foregroundColor: c.onAccent,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: widget.onNewChat,
                  icon: const Icon(Icons.edit_square, size: 18),
                  label: Text(ngL.ng_new_chat),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _pickServerProfile(NgScope scope) async {
    final gateway = scope.gateway;
    final selection = await showServerProfileSheet(
      context,
      connection: scope.connection,
      dashboard: gateway.dashboard,
      loadProfiles: scope.testProfileLoader,
      useNextGenTheme: true,
    );
    if (selection == null || !mounted) return;
    if (!identical(NgScope.of(context).gateway, gateway)) return;
    try {
      await scope.switchServerProfile?.call(selection.profile);
    } catch (_) {
      if (mounted) ngToast(context, ngL.server_profile_save_failed);
    }
  }

  Future<void> _switcher(NgScope scope) async {
    final c = NgColors.of(context);
    final picked = await showNgSheet<String>(
      context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    ngL.ng_gateways,
                    style: NgType.title.copyWith(color: c.text),
                  ),
                ),
              ),
              for (final conn in scope.connections)
                ListTile(
                  leading: Icon(
                    conn.id == scope.connection.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: conn.id == scope.connection.id ? c.accent : c.text3,
                  ),
                  title: Text(conn.label),
                  subtitle: Text(
                    conn.singleLogin
                        ? (conn.gatewayProfile != null
                              ? '${conn.singleLoginUrl ?? conn.baseUrl} · ${conn.gatewayProfile}'
                              : (conn.singleLoginUrl ?? conn.baseUrl))
                        : ngL.ng_classic_connection(conn.baseUrl),
                  ),
                  onTap: () => Navigator.pop(context, conn.id),
                ),
              ListTile(
                leading: const Icon(Icons.add),
                title: Text(ngL.ng_add_a_gateway),
                onTap: () => Navigator.pop(context, '+'),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    if (picked == '+') {
      await scope.addGateway();
    } else if (picked != scope.connection.id) {
      await scope.switchTo(picked);
    }
  }
}

/// Tracks whether a chat row is under a mouse, holds keyboard focus or has
/// its menu open, which is when its ⋯ button shows, and opens the row's menu
/// from the keyboard (Shift+F10 or the context-menu key). Touch never hovers,
/// so a phone's rows look exactly as they did.
class _NgRowActions extends StatefulWidget {
  const _NgRowActions({
    required this.alwaysShow,
    required this.onMenu,
    required this.builder,
  });

  /// Show the ⋯ button even without hover or focus.
  final bool alwaysShow;

  /// Opens the row's menu at a global point and runs the chosen action.
  final Future<void> Function(Offset at) onMenu;

  /// Builds the row; `openMenu` opens its menu at a global point.
  final Widget Function(
    BuildContext context,
    bool showMore,
    ValueChanged<Offset> openMenu,
  )
  builder;

  @override
  State<_NgRowActions> createState() => _NgRowActionsState();
}

class _NgRowActionsState extends State<_NgRowActions> {
  bool _hovered = false;
  bool _focused = false;
  bool _menuOpen = false;

  void _update({bool? hovered, bool? focused, bool? menuOpen}) {
    if (!mounted) return;
    setState(() {
      _hovered = hovered ?? _hovered;
      _focused = focused ?? _focused;
      _menuOpen = menuOpen ?? _menuOpen;
    });
  }

  /// Keeps the ⋯ button up while its menu (and the chosen action) is open.
  Future<void> _openMenu(Offset at) async {
    _update(menuOpen: true);
    try {
      await widget.onMenu(at);
    } finally {
      _update(menuOpen: false);
    }
  }

  void _keyboardMenu() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    _openMenu(box.localToGlobal(box.size.bottomLeft(const Offset(12, 0))));
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => _update(hovered: true),
    onExit: (_) => _update(hovered: false),
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) => _update(focused: focused),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.f10, shift: true):
              _keyboardMenu,
          const SingleActivator(LogicalKeyboardKey.contextMenu): _keyboardMenu,
        },
        child: widget.builder(
          context,
          widget.alwaysShow || _hovered || _focused || _menuOpen,
          _openMenu,
        ),
      ),
    ),
  );
}
