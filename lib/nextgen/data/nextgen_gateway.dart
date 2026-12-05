// One signed-in gateway for NextGen: its REST client and one authenticated
// `/api/ws` JSON-RPC connection kept alive with a fresh single-use ticket per
// attempt, exponential backoff, and terminal states for an expired sign-in or
// a Host/Origin guard rejection.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/connection_manager.dart';
import '../../core/services/ai_search_query_rewriter.dart';
import '../../core/services/session_search_preferences.dart';
import '../../core/services/dashboard_api_client.dart';
import '../../core/services/desktop_gateway_client.dart';
import '../../core/services/hermes_sign_in.dart';
import '../../core/services/notification_prefs.dart';
import '../../core/services/turn_notification_service.dart';
import '../../core/services/remote_files_client.dart';
import '../../core/services/remote_workspace.dart';
import '../../core/services/chat_presentation_state.dart';
import '../../core/services/connection_mutation_barrier.dart';
import '../../core/services/gateway_wake_word.dart';
import '../../core/services/gpt_live_conversation.dart';
import '../../core/services/voice_live_mode.dart';
import '../../core/services/ws_client.dart';
import '../nextgen_l10n.dart';
import 'nextgen_projects.dart';
import 'stock_owner_adapter.dart';
import '../../core/services/normal_gateway_pending_store.dart';
import '../../core/services/operational_activity_store.dart';
import '../../core/services/system_sleep_gate.dart';

enum NgConnectionPhase {
  idle,
  connecting,
  connected,
  reconnecting,
  sessionExpired,
  failed,
}

@immutable
class NgConnectionState {
  final NgConnectionPhase phase;
  final int attempt;
  final DateTime? retryAt;
  final String? reason;
  const NgConnectionState(
    this.phase, {
    this.attempt = 0,
    this.retryAt,
    this.reason,
  });

  bool get isConnected => phase == NgConnectionPhase.connected;

  String get label => switch (phase) {
    NgConnectionPhase.idle => ngL.ng_offline,
    NgConnectionPhase.connecting => ngL.ng_connecting,
    NgConnectionPhase.connected => ngL.ng_connected,
    NgConnectionPhase.reconnecting => ngL.ng_reconnecting,
    NgConnectionPhase.sessionExpired => ngL.ng_signed_out,
    NgConnectionPhase.failed => ngL.ng_connection_failed,
  };
}

/// Minimal lifecycle contract for live NextGen chat controllers owned or
/// parked by a [NextGenGateway], avoiding a circular import with
/// `chat_controller.dart`.
abstract interface class NgTrackedChat {
  String? get storedId;
  String get draftKey;
  String get title;
  String? get status;
  bool get running;
  bool get hasOpenRequest;
  void dispose();
}

/// A server→client request (approval, clarify, sudo, secret…) routed to the
/// chat whose runtime session it names.
class NgServerRequest {
  final GatewayServerRequest raw;
  final String? sessionId;
  NgServerRequest(this.raw) : sessionId = raw.params['session_id']?.toString();

  String get id => raw.id;
  String get method => raw.method;
  Map<String, dynamic> get params => raw.params;
}

class NextGenGateway extends ChangeNotifier {
  static bool isRestOnlyConnection(SavedConnection connection) =>
      !connection.singleLogin &&
      !connection.hasDashboardAuth &&
      (connection.desktopGatewayUrl?.trim().isEmpty ?? true);

  NextGenGateway(
    this.connection, {
    DashboardClient? dashboard,
    @visibleForTesting http.Client? restHttpClient,
  }) : url = GatewayUrl.parse(
         connection.singleLoginUrl ??
             (isRestOnlyConnection(connection)
                 ? connection.baseUrl
                 : DesktopGatewayClient.normalizedGatewayBaseUrl(connection)),
       ),
       dashboard = dashboard ?? DashboardClient.fromConnection(connection) {
    // NextGen reads chats from the dashboard for every dashboard/single-login
    // connection, so stored ids always match the ones its `/api/ws` socket
    // resumes. Legacy API-server-only connections (port 8642 + API key, no
    // dashboard auth) use the direct REST/SSE API client instead.
    api = DashboardApiClient.withDashboard(this.dashboard, profile: profile);
    if (isRestOnly) {
      _restApi = ApiClient.forConnection(
        connection,
        httpClient: restHttpClient,
      );
    }
    _searchHttpClient = restHttpClient;
    _draftAccount = ConnectionMutationBarrier.capture(connection.id);
    writes = DashboardSessionWrites(this.dashboard, profile: profile);
    workspace = RemoteWorkspaceOwner(
      connectionId: connection.id,
      expectedBaseUrl: DesktopGatewayClient.normalizedGatewayBaseUrl(
        connection,
      ),
      profile: profile,
      dashboard: this.dashboard,
      connect: connected,
      ownsSocket: (ws) => !_disposed && identical(ws, _ws) && ws.isConnected,
    );
    SystemSleepGate.instance.addListener(_onSystemSleep);
  }

  /// The socket was stopped because the computer slept or the session
  /// locked; it restarts when [SystemSleepGate] clears. Open chats resume
  /// through [reconnected]; nothing is sent again.
  bool _pausedForSleep = false;

  void _onSystemSleep() {
    if (_disposed) return;
    if (SystemSleepGate.instance.value) {
      if (!_running) return;
      stop();
      _pausedForSleep = true;
      return;
    }
    if (!_pausedForSleep) return;
    _pausedForSleep = false;
    _attempt = 0;
    start();
  }

  late final RemoteWorkspaceOwner workspace;
  late final draftPresentation = ChatPresentationRegistry.forConnection(
    connection,
  );
  late final Object? _draftAccount;
  bool get draftAccountCurrent =>
      !_disposed &&
      ConnectionMutationBarrier.isCurrent(connection.id, _draftAccount);

  /// Browsers and attachment cards close their own clients, never the live gateway.
  RemoteFilesClient createFilesClient({
    String? sessionId,
    int? maxDownloadBytes,
  }) => RemoteFilesClient.fromConnection(
    connection,
    sessionId: sessionId,
    maxDownloadBytes: maxDownloadBytes,
  );

  http.Client? _searchHttpClient;

  // The retained REST rewrite endpoint has no verified profile selector.
  // Never silently spend the default profile's credentials for a named one.
  bool get canRewriteSessionSearch =>
      // Reserved by the incoming native-runtime integration. Its zero-tool
      // profile must never probe a cloud/provider rewrite endpoint.
      connection.signInMethod != 'local_device' &&
      (profile == null || profile == 'default') &&
      connection.baseUrl.startsWith(RegExp(r'https?://'));

  Future<String> rewriteSessionSearch(String query, AiSearchModel model) async {
    if (!draftAccountCurrent || !canRewriteSessionSearch) {
      throw const AiSearchRewriteException(
        'AI search is unavailable for this profile: the rewrite endpoint has no verified profile selector.',
      );
    }
    final rewriter = AiSearchQueryRewriter(
      baseUrl: connection.baseUrl,
      pathPrefix: connection.gatewayPrefix ?? '',
      apiKey: connection.apiKey,
      clientCertificate: connection.clientCertificate,
      httpClient: _searchHttpClient,
      requireSupport: true,
    );
    try {
      return await rewriter.rewrite(
        query: query,
        provider: model.provider,
        model: model.model,
      );
    } finally {
      // Injected clients are owned by the caller, not by one search request.
      if (_searchHttpClient == null) rewriter.close();
    }
  }

  NgProjects? _projects;
  GatewayWakeWordController? _wakeWord;
  VoiceLiveModeController? _voiceLiveMode;

  NgProjects projects(SharedPreferences preferences) =>
      _projects ??= NgProjects(this, preferences);

  /// Gateway-backed wake-word controller scoped to this connection/profile.
  GatewayWakeWordController get wakeWord =>
      _wakeWord ??= GatewayWakeWordController(
        transport: GatewayWakeTransport.fromNextGen(this),
      );

  @visibleForTesting
  set debugWakeWord(GatewayWakeWordController? controller) {
    _wakeWord?.dispose();
    _wakeWord = controller;
  }

  /// Gateway-backed GPT-Live / Chained mode controller for this profile.
  VoiceLiveModeController get voiceLiveMode =>
      _voiceLiveMode ??= VoiceLiveModeController.fromNextGen(this);

  @visibleForTesting
  set debugVoiceLiveMode(VoiceLiveModeController? controller) {
    _voiceLiveMode?.dispose();
    _voiceLiveMode = controller;
  }

  GptLiveTransport createGptLiveTransport() =>
      GptLiveGatewayTransport.fromDashboard(dashboard, profile: profile);

  NgStockOwnerAdapter? _stockOwner;

  bool _applicationBackground = false;

  void setApplicationBackground(bool background) {
    _applicationBackground = background;
    _stockOwner?.setLifecycle(background: background || retainedInBackground);
  }

  /// Retained WS ownership; REST keeps its per-controller SSE client.
  NgStockOwnerAdapter stockOwner({
    NormalGatewayPendingStore? pendingStore,
    OperationalActivityStore? activityStore,
  }) {
    return _stockOwner ??=
        (NgStockOwnerAdapter(
          this,
          pendingStore: pendingStore,
          activityStore: activityStore,
        )..setLifecycle(
          background: _applicationBackground || retainedInBackground,
        ));
  }

  final SavedConnection connection;
  final GatewayUrl url;
  final DashboardClient dashboard;

  /// True for legacy API-server-only connections (port 8642 + API key,
  /// without dashboard credentials or a desktop WS gateway URL).
  bool get isRestOnly => isRestOnlyConnection(connection);

  /// Session/history REST surface (dashboard-backed for single sign-in).
  /// Assignable so tests can serve history pages.
  late DashboardApiClient api;
  ApiClient? _restApi;
  final Set<GatewayChatClient> _restChats = {};

  /// Active session/history API client: direct REST API client for legacy
  /// REST-only connections, otherwise [api] (dashboard-backed).
  ApiClient get sessionApi => _restApi ?? api;

  /// One cancellation owner per pane; account-level sharing cancels siblings.
  GatewayChatClient? createRestChatClient() {
    final restApi = _restApi;
    if (restApi == null || _disposed) return null;
    final client = GatewayChatClient(restApi);
    _restChats.add(client);
    return client;
  }

  void releaseRestChatClient(GatewayChatClient? client) {
    if (client == null) return;
    _restChats.remove(client);
    client.abort();
  }

  late final DashboardSessionWrites writes;

  String? get profile {
    final p = connection.gatewayProfile?.trim();
    return p == null || p.isEmpty ? null : p;
  }

  NgConnectionState _state = const NgConnectionState(NgConnectionPhase.idle);
  NgConnectionState get state => _state;

  WsClient? _ws;
  WsClient? get socket => _ws;
  Map<String, dynamic>? readyFrame;
  bool get sessionAuthority =>
      WsClient.readyFrameHasSessionAuthority(readyFrame);

  final _events = StreamController<StreamEvent>.broadcast();
  final _requests = StreamController<NgServerRequest>.broadcast();
  final _reconnected = StreamController<void>.broadcast();
  final _withdrawn = StreamController<String>.broadcast();

  /// Every server event on the current socket.
  Stream<StreamEvent> get events => _events.stream;

  /// Server→client requests on the current socket.
  Stream<NgServerRequest> get serverRequests => _requests.stream;

  /// Fires after each successful (re)connection, so open chats can resume.
  Stream<void> get reconnected => _reconnected.stream;

  /// Requests not yet answered, by id, so a chat opened later still sees them.
  final Map<String, NgServerRequest> openRequests = {};

  /// Live session id → stored session id, for every chat opened on this
  /// socket, so the sidebar can tell which stored chats are waiting on you.
  final Map<String, String> _storedByRuntime = {};

  void bindRuntime(String runtimeId, String storedId) {
    if (_storedByRuntime[runtimeId] == storedId) return;
    _storedByRuntime[runtimeId] = storedId;
    if (!_disposed) notifyListeners();
  }

  /// The stored session behind live session [runtimeId], when known.
  String? storedIdFor(String runtimeId) => _storedByRuntime[runtimeId];

  /// Stored ids of chats blocked on an approval, question or secret.
  Set<String> get needsYou => {
    for (final r in openRequests.values)
      if (r.sessionId != null) _storedByRuntime[r.sessionId!] ?? r.sessionId!,
  };

  /// Requests a dropped socket took with it, by id → live session id. A
  /// dropped connection is no answer: the server may still wait on each, so
  /// its notification stays up until a redelivery confirms it, or a
  /// `request.cancel` or an authoritative read settles it.
  final Map<String, String> _dropped = {};
  static const _maxDropped = 64;

  /// The socket is gone: its requests can no longer be answered on it.
  void _forgetSocket() {
    _ws = null;
    _rememberDropped();
    openRequests.clear();
    _storedByRuntime.clear();
  }

  /// Drops the socket as a lost connection does (tests only).
  @visibleForTesting
  void debugDropSocket() {
    _forgetSocket();
    if (!_disposed) notifyListeners();
  }

  void _rememberDropped() {
    for (final entry in openRequests.entries) {
      final sid = entry.value.sessionId;
      if (sid != null) _dropped[entry.key] = sid;
    }
    while (_dropped.length > _maxDropped) {
      _dropped.remove(_dropped.keys.first);
    }
  }

  /// Whether [id] may still be waiting for an answer: open on this socket,
  /// or open on a dropped one and not settled since.
  bool awaitsAnswer(String id) =>
      openRequests.containsKey(id) || _dropped.containsKey(id);

  /// Live chat controllers bound to this gateway (active or parked).
  final Set<NgTrackedChat> _trackedChats = {};
  final LinkedHashMap<String, NgTrackedChat> _parkedChats = LinkedHashMap();
  NgTrackedChat? _parkedActiveChat;
  final List<VoidCallback> _activityListeners = [];

  /// True while [NextGenHome] retains this gateway in the background after the
  /// user switched to another server profile with active work still running.
  bool _retainedInBackground = false;
  bool get retainedInBackground => _retainedInBackground;
  set retainedInBackground(bool value) {
    _retainedInBackground = value;
    if (!_disposed) {
      _stockOwner?.setLifecycle(background: _applicationBackground || value);
    }
  }

  /// Callback installed by [NextGenHome] while this gateway is parked so a
  /// retained chat finishing out of view still triggers background alerts and
  /// settlement bookkeeping without a mounted [NgMainPage].
  void Function(NgTrackedChat chat)? onParkedTurnFinished;

  /// Deduplication state shared between the mounted [NgMainPage] and a parked
  /// background watcher so switching profiles never duplicates or strands
  /// notifications.
  final Map<
    String,
    ({
      HermesNotificationKind kind,
      String? sessionId,
      String connectionId,
      String? profile,
    })
  >
  postedNotificationRequests = {};
  final LinkedHashSet<String> notifiedRequestIds = LinkedHashSet();
  static const maxNotifiedRequestIds = 256;
  final Set<String> postedReplySessionIds = {};

  bool rememberNotifiedRequest(String id) {
    if (!notifiedRequestIds.add(id)) return false;
    while (notifiedRequestIds.length > maxNotifiedRequestIds) {
      notifiedRequestIds.remove(notifiedRequestIds.first);
    }
    return true;
  }

  Iterable<NgTrackedChat> get trackedChats => List.of(_trackedChats);

  bool get isDisposed => _disposed;

  bool get hasRunningChat =>
      (_stockOwner?.session.hasActiveTurn ?? false) ||
      _trackedChats.any((c) => c.running);

  bool get hasOpenWork =>
      hasRunningChat ||
      openRequests.isNotEmpty ||
      _trackedChats.any((c) => c.hasOpenRequest);

  void addActivityListener(VoidCallback listener) =>
      _activityListeners.add(listener);

  void removeActivityListener(VoidCallback listener) =>
      _activityListeners.remove(listener);

  void registerChat(NgTrackedChat chat) {
    if (_disposed) return;
    _trackedChats.add(chat);
    noteChatActivityChanged();
  }

  void unregisterChat(NgTrackedChat chat) {
    _trackedChats.remove(chat);
    if (identical(_parkedActiveChat, chat)) _parkedActiveChat = null;
    _parkedChats.removeWhere((_, value) => identical(value, chat));
    noteChatActivityChanged();
  }

  void noteChatActivityChanged() {
    if (_disposed) return;
    for (final listener in List.of(_activityListeners)) {
      listener();
    }
  }

  /// Transfers live chat controllers from an unmounting [NgMainPage] so a
  /// retained background gateway keeps receiving wire events and approvals.
  void parkChats({
    NgTrackedChat? active,
    required Map<String, NgTrackedChat> cached,
  }) {
    if (_disposed) return;
    _parkedActiveChat = active;
    _parkedChats
      ..clear()
      ..addAll(cached);
    final activeId = active?.storedId;
    if (active != null && activeId != null && activeId.isNotEmpty) {
      _parkedChats[activeId] = active;
    }
  }

  /// Hands back parked chat controllers when [NgMainPage] remounts on this
  /// retained gateway.
  ({NgTrackedChat? active, Map<String, NgTrackedChat> cached})
  takeParkedChats() {
    final active = _parkedActiveChat;
    final cached = Map<String, NgTrackedChat>.of(_parkedChats);
    _parkedActiveChat = null;
    _parkedChats.clear();
    return (active: active, cached: cached);
  }

  /// Marks [id] answered (or cancelled) and tells listeners.
  void resolveRequest(String id) {
    final request = openRequests.remove(id);
    final droppedSession = _dropped[id];
    final dropped = _dropped.containsKey(id);
    _dropped.remove(id);
    final open = request != null;
    if (!open && !dropped) return;
    final session = request?.sessionId ?? droppedSession;
    for (final action in pendingNotificationApprovals.value.toList()) {
      if (action.requestId == id &&
          action.authority?.isCurrentFor(connection) == true &&
          (action.sessionId == session ||
              _storedByRuntime[session] == action.sessionId)) {
        withdrawNotificationApproval(action);
      }
    }
    if (!_withdrawn.isClosed) _withdrawn.add(id);
    if (open && !_disposed) {
      notifyListeners();
      noteChatActivityChanged();
    }
  }

  /// Ids of requests answered, withdrawn by the server, or found settled by
  /// an authoritative read: a chat showing one takes its card down.
  Stream<String> get withdrawnRequests => _withdrawn.stream;

  /// Ids of the cached requests (open, or taken by a dropped socket) that
  /// belong to any of [sessionIds] (runtime or stored ids). Capture this
  /// before an authoritative read so a request that arrives while the read is
  /// in flight is never mistaken for settled.
  Set<String> openRequestIdsFor(Iterable<String?> sessionIds) {
    final ids = sessionIds.whereType<String>().toSet();
    if (ids.isEmpty) return const {};
    return {
      for (final entry in openRequests.entries)
        if (_belongsTo(entry.value.sessionId, ids)) entry.key,
      for (final entry in _dropped.entries)
        if (_belongsTo(entry.value, ids)) entry.key,
    };
  }

  bool _belongsTo(String? sid, Set<String> sessionIds) {
    if (sid == null) return false;
    return sessionIds.contains(sid) ||
        sessionIds.contains(_storedByRuntime[sid]);
  }

  /// Applies the server's authoritative `open_requests` for one session (a
  /// `session.resume` or `session.events.since` reply): every request in
  /// [known] (cached when the read started) that the server no longer lists
  /// was settled — answered on another device, timed out or withdrawn — and
  /// is dropped; the listed ones are (re)delivered. A reply without the list
  /// ([open] not a List) says nothing and changes nothing. Never answers
  /// anything.
  void reconcileOpenRequests(Object? open, {required Set<String> known}) {
    if (open is! List) return;
    _dropUnlisted(open, known);
    if (open.isNotEmpty) socket?.deliverOpenRequests(open);
  }

  void _dropUnlisted(Object? open, Set<String> known) {
    if (open is! List) return;
    final listed = {
      for (final raw in open)
        if (raw is Map && raw['id'] is String) raw['id'] as String,
    };
    for (final id in known) {
      if (!listed.contains(id)) resolveRequest(id);
    }
  }

  /// Re-reads which cached requests the server still has open and drops the
  /// rest. Needed for the legacy sidecar gateway only: when another client
  /// answers, it settles the request without telling the other viewers
  /// (`tui_gateway/server_requests.py` sends `request.cancel` only for a
  /// timeout or withdrawal). A session-authority gateway always withdraws a
  /// settled request with `request.cancel reason: resolved` to every attached
  /// viewer, and its `session.events.since` moves this connection's replay
  /// cursor, so it is not probed. A failed read leaves the cache as it is.
  Future<void> revalidateOpenRequests({Set<String>? sessions}) async {
    if (_disposed || sessionAuthority) return;
    final bySession = <String, Set<String>>{};
    void add(String id, String? sid) {
      if (sid == null || (sessions != null && !sessions.contains(sid))) return;
      bySession.putIfAbsent(sid, () => <String>{}).add(id);
    }

    for (final entry in openRequests.entries) {
      add(entry.key, entry.value.sessionId);
    }
    for (final entry in _dropped.entries) {
      add(entry.key, entry.value);
    }
    await Future.wait([
      for (final entry in bySession.entries)
        _revalidateSession(entry.key, entry.value),
    ]);
  }

  /// Larger than any event seq, so the read carries `open_requests` and no
  /// replayed events.
  static const _probeLastSeen = 9007199254740991;

  Future<void> _revalidateSession(String sessionId, Set<String> known) async {
    final inFlight = _probing[sessionId];
    if (inFlight != null) return inFlight;
    final probe = () async {
      try {
        final reply = await call('session.events.since', {
          'session_id': sessionId,
          'last_seen': _probeLastSeen,
        }, timeout: const Duration(seconds: 10));
        if (_disposed) return;
        final open = reply['open_requests'];
        _dropUnlisted(open, known);
        if (open is List) {
          // A dropped socket's request the server still waits on is
          // answerable again on this one.
          final restore = [
            for (final raw in open)
              if (raw is Map && _dropped.containsKey(raw['id'])) raw,
          ];
          if (restore.isNotEmpty) socket?.deliverOpenRequests(restore);
        }
      } catch (_) {
        // Unknown: keep what the socket delivered.
      }
    }();
    _probing[sessionId] = probe;
    try {
      await probe;
    } finally {
      if (identical(_probing[sessionId], probe)) _probing.remove(sessionId);
    }
  }

  final Map<String, Future<void>> _probing = {};
  final Map<String, Timer> _activityProbes = {};

  /// Every server event on the socket, before chats see it. A withdrawal is
  /// applied here for every session — not only the one whose chat is open —
  /// so the needs-you highlight and notifications follow it. On the legacy
  /// gateway, activity in a session parked on a request (the agent carried
  /// on: someone answered elsewhere) re-reads that session's open requests.
  void _onSocketEvent(StreamEvent event) {
    if (event.type == 'request.cancel') {
      final id =
          (event.data['id'] ??
                  event.data['request_id'] ??
                  event.data['prompt_id'])
              ?.toString();
      if (id != null && id.isNotEmpty) resolveRequest(id);
    } else if (event.type == 'clarify.request') {
      // A session-authority gateway publishes one `clarify.request` event per
      // question (prompt_id, execution_generation, question, choices,
      // multi_select) when the submitter didn't declare `clarify_batch`.
      // Surface it through the same request path the JSON-RPC shape uses.
      _surfaceCanonicalClarify(event);
      if (!_events.isClosed) _events.add(event);
      return;
    } else {
      _scheduleActivityProbe(event.sessionId);
    }
    if (!_events.isClosed) _events.add(event);
  }

  /// Builds and delivers a [NgServerRequest] for a canonical `clarify.request`
  /// event; false when the event carries no usable identity.
  bool _surfaceCanonicalClarify(StreamEvent event) {
    if (_disposed) return false;
    final p = event.data;
    final id =
        p['prompt_id']?.toString().trim() ??
        p['request_id']?.toString().trim() ??
        p['id']?.toString().trim() ??
        '';
    if (id.isEmpty) return false;
    if (openRequests.containsKey(id) || _dropped.containsKey(id)) return false;
    if (_events.isClosed) return false;
    final request = GatewayServerRequest.synthetic(
      id: id,
      method: 'clarify',
      params: Map<String, dynamic>.from(p),
      respond: (result) => _respondCanonicalClarify(id, result),
    );
    final wrapped = NgServerRequest(request);
    openRequests[id] = wrapped;
    if (!_requests.isClosed) _requests.add(wrapped);
    if (!_disposed) notifyListeners();
    return true;
  }

  /// Sends a canonical clarify answer through the socket. The legacy peer-request
  /// path responds via a JSON-RPC server response; a canonical event is answered
  /// via the `clarify.respond` RPC (one prompt per event, flat question shape).
  bool _respondCanonicalClarify(String id, Map<String, dynamic> result) {
    final socket = _ws;
    if (socket == null || !socket.isConnected) return false;
    final answer = result['answer']?.toString() ?? '';
    unawaited(
      socket
          .respondToClarify(requestId: id, answer: answer)
          .then<void>((_) {}, onError: (_, _) {}),
    );
    return true;
  }

  void _scheduleActivityProbe(String? sessionId) {
    if (sessionId == null || _disposed || sessionAuthority) return;
    if (_activityProbes.containsKey(sessionId)) return;
    if (!openRequests.values.any((r) => r.sessionId == sessionId) &&
        !_dropped.containsValue(sessionId)) {
      return;
    }
    _activityProbes[sessionId] = Timer(const Duration(seconds: 1), () {
      _activityProbes.remove(sessionId);
      unawaited(revalidateOpenRequests(sessions: {sessionId}));
    });
  }

  bool _running = false;
  bool _disposed = false;
  int _attempt = 0;
  int _ticketRejections = 0;
  Completer<void>? _wake;
  final _connectionWaits = <Completer<WsClient>>{};
  DateTime? _connectedAt;

  static const _backoff = [1, 2, 4, 8, 16, 30];
  static const answerableMethods = {
    'approval',
    'setup_beat',
    'clarify',
    'sudo',
    'secret',
    'vault.unlock_prompt',
    'vault.code',
    'vault.save_login',
    // Client-executed tools (phone use): answered by PhoneToolRequestBroker
    // through the owning chat; only sent to clients that declared them.
    'client.tool',
  };

  void _set(NgConnectionState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  /// Starts keeping the socket alive. Safe to call repeatedly. While the
  /// computer sleeps or the session is locked it waits for the wake.
  void start() {
    if (_running || _disposed || _localRuntimeRecovery) return;
    if (SystemSleepGate.instance.value) {
      _pausedForSleep = true;
      return;
    }
    _running = true;
    unawaited(_loop());
  }

  /// Set by the app root for the on-device account. A user Retry must first
  /// verify (and if needed restart) the local runtime: redialing the dead
  /// loopback port of a runtime Android stopped/froze can never recover.
  void Function()? onLocalRuntimeRetry;

  /// User-initiated Retry (connection banner). Remote accounts, and local
  /// ones without a recovery owner, keep plain transport [retry].
  void requestRetry() {
    final hook = onLocalRuntimeRetry;
    if (!_disposed && connection.isLocalDevice && hook != null) {
      hook();
      return;
    }
    retry();
  }

  bool _localRuntimeRecovery = false;

  /// True while the app root is restarting the on-device runtime for this
  /// gateway; the socket loop is parked and does not redial.
  bool get localRuntimeRecovering => _localRuntimeRecovery;

  /// Parks the socket loop while the local runtime is (re)started, showing
  /// [status]. Waiters fail exactly as on a dropped connection; nothing that
  /// was in flight is resent.
  void beginLocalRuntimeRecovery(String status) {
    if (_disposed || !connection.isLocalDevice) return;
    _localRuntimeRecovery = true;
    stop();
    _set(NgConnectionState(NgConnectionPhase.connecting, reason: status));
  }

  /// Ends [beginLocalRuntimeRecovery]: reconnects to the same verified
  /// endpoint, or shows [failure] with Retry available.
  void endLocalRuntimeRecovery({String? failure}) {
    if (!_localRuntimeRecovery || _disposed) return;
    _localRuntimeRecovery = false;
    if (failure != null) {
      _fail(failure);
      return;
    }
    _attempt = 0;
    _ticketRejections = 0;
    start();
  }

  /// Skips the current backoff wait, or restarts after a failure.
  void retry() {
    if (!_running) {
      _attempt = 0;
      _ticketRejections = 0;
      start();
      return;
    }
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  Future<String?> _mintTicket() async {
    final res = await dashboard.apiRequest('POST', 'auth/ws-ticket');
    if (res.statusCode == 401) {
      _set(const NgConnectionState(NgConnectionPhase.sessionExpired));
      _running = false;
      return null;
    }
    if (res.statusCode == 429) {
      throw _Retry(ngL.ng_rate_limited_by_gateway);
    }
    if (res.statusCode != 200) {
      throw _Retry(
        ngL.ng_couldn_t_open_the_chat_connection(dashboardErrorMessage(res)),
      );
    }
    final data = jsonDecode(res.body);
    final ticket = data is Map ? data['ticket'] : null;
    if (ticket is! String || ticket.isEmpty) {
      throw _Retry(ngL.ng_the_gateway_returned_no_websocket_ticket);
    }
    return ticket;
  }

  Future<void> _restLoop() async {
    final restApi = _restApi;
    if (restApi == null) return;
    while (_running && !_disposed) {
      _attempt++;
      _set(NgConnectionState(NgConnectionPhase.connecting, attempt: _attempt));
      try {
        final result = await restApi.checkHealth();
        if (!_running || _disposed) return;
        if (result.isHealthy) {
          _connectedAt = DateTime.now();
          _set(const NgConnectionState(NgConnectionPhase.connected));
          if (!_reconnected.isClosed) _reconnected.add(null);
          _running = false;
          return;
        }
        final status = result.statusCode;
        if (status == 401 || status == 403) {
          _fail('HTTP $status');
          return;
        }
        await _backoffWait(
          status != null ? 'HTTP $status' : ngL.ng_release_gateway_unreachable,
        );
      } catch (e) {
        if (!_running || _disposed) return;
        await _backoffWait(_short(e.toString()));
      }
    }
  }

  Future<void> _loop() async {
    if (isRestOnly) {
      await _restLoop();
      return;
    }
    while (_running && !_disposed) {
      _attempt++;
      _set(NgConnectionState(NgConnectionPhase.connecting, attempt: _attempt));
      WsClient? client;
      try {
        // A remote deployment-token connection authenticates the upgrade with
        // `?token=` exactly as Hermes Desktop does; loopback gateways cannot
        // mint `POST /api/auth/ws-ticket` tickets. Native local-device Hermes
        // uses its mobile ASGI wrapper to mint single-use subprotocol tickets
        // over `POST /api/auth/ws-ticket` (no query-string token).
        final deploymentToken = dashboard.deploymentToken;
        final useSubprotocolTicket =
            deploymentToken == null || connection.isLocalDevice;
        String? ticket;
        if (useSubprotocolTicket) {
          try {
            ticket = await _mintTicket();
          } on DashboardHttpException catch (e) {
            if (e.statusCode == 401) {
              _set(const NgConnectionState(NgConnectionPhase.sessionExpired));
              _running = false;
              return;
            }
            rethrow;
          }
          if (ticket == null) return;
        }
        if (!_running || _disposed) return;
        client = !useSubprotocolTicket
            ? WsClient(
                dashboard.baseUrl,
                token: deploymentToken,
                profile: profile,
                clientCertificate: connection.clientCertificate,
                customHeaders: connection.customHeaders,
              )
            : WsClient(
                dashboard.baseUrl,
                ticket: ticket,
                profile: profile,
                clientCertificate: connection.clientCertificate,
                customHeaders: connection.customHeaders,
                ticketInSubprotocol: true,
              );
        final closed = Completer<void>();
        client.onStreamEvent = _onSocketEvent;
        client.onServerRequest = acceptServerRequest;
        client.onConnectionClosed = () {
          if (!closed.isCompleted) closed.complete();
        };
        await client.connect();
        final ready = await client.waitForGatewayReady();
        if (!_running || _disposed) {
          client.close();
          return;
        }
        readyFrame = ready;
        _ws = client;
        _connectedAt = DateTime.now();
        _ticketRejections = 0;
        _set(const NgConnectionState(NgConnectionPhase.connected));
        if (!_reconnected.isClosed) _reconnected.add(null);
        // Requests the last socket took with it: ask which are still open.
        if (_dropped.isNotEmpty) {
          unawaited(revalidateOpenRequests(sessions: {..._dropped.values}));
        }
        await closed.future;
        _forgetSocket();
        if (!_running || _disposed) return;
        final held =
            _connectedAt != null &&
            DateTime.now().difference(_connectedAt!) >
                const Duration(seconds: 30);
        if (held) _attempt = 0;
        await _backoffWait(ngL.ng_connection_lost);
      } on _Retry catch (e) {
        client?.close();
        if (!_running || _disposed) return;
        await _backoffWait(e.message);
      } catch (e) {
        client?.close();
        _ws = null;
        if (!_running || _disposed) return;
        final message = e.toString();
        final status = RegExp(
          r"(?:status code:? |HTTP |')(\d{3})",
        ).firstMatch(message)?.group(1);
        if (status == '404') {
          _fail(ngL.ng_this_dashboard_has_no_chat_endpoint_2);
          return;
        }
        if (status == '403' || message.contains('4403')) {
          if (++_ticketRejections > 2) {
            _fail(ngL.ng_the_gateway_refused_the_chat_connection_2);
            return;
          }
        }
        if (message.contains('4401')) {
          if (++_ticketRejections > 2) {
            _set(const NgConnectionState(NgConnectionPhase.sessionExpired));
            _running = false;
            return;
          }
        }
        await _backoffWait(_short(message));
      }
    }
  }

  void _fail(String reason) {
    _running = false;
    _set(NgConnectionState(NgConnectionPhase.failed, reason: reason));
  }

  static String _short(String message) {
    final clean = message
        .replaceFirst('Exception: ', '')
        .replaceFirst(RegExp(r'^JsonRpcError\([^)]*\): '), '');
    return clean.length > 160 ? '${clean.substring(0, 160)}…' : clean;
  }

  Future<void> _backoffWait(String reason) async {
    if (!_running || _disposed) return;
    final seconds = _backoff[(_attempt - 1).clamp(0, _backoff.length - 1)];
    final retryAt = DateTime.now().add(Duration(seconds: seconds));
    _set(
      NgConnectionState(
        NgConnectionPhase.reconnecting,
        attempt: _attempt,
        retryAt: retryAt,
        reason: reason,
      ),
    );
    final wake = _wake = Completer<void>();
    final timer = Timer(Duration(seconds: seconds), () {
      if (!wake.isCompleted) wake.complete();
    });
    try {
      await wake.future;
    } finally {
      timer.cancel();
    }
  }

  /// Sends one JSON-RPC call on the live socket and returns its `result`.
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final ws = _ws;
    if (ws == null || !ws.isConnected) {
      throw StateError(ngL.ng_release_gateway_not_connected);
    }
    final response = await ws.send(method, params, timeout: timeout);
    final error = response['error'];
    if (error != null) {
      throw JsonRpcError.fromGateway(
        method,
        error is Map ? error : const {},
        fallbackMessage: ngL.ng_the_gateway_refused(method),
      );
    }
    final result = response['result'];
    return result is Map<String, dynamic>
        ? result
        : result is Map
        ? Map<String, dynamic>.from(result)
        : <String, dynamic>{};
  }

  /// Waits until connected (or gives up after [timeout]).
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final ws = _ws;
    if (ws != null && ws.isConnected) return ws;
    start();
    retry();
    if (_disposed) {
      throw StateError(ngL.ng_the_gateway_connection_dropped_try_again);
    }
    final done = Completer<WsClient>();
    _connectionWaits.add(done);
    void check() {
      final current = _ws;
      if (current != null && current.isConnected && !done.isCompleted) {
        done.complete(current);
      } else if ((_state.phase == NgConnectionPhase.sessionExpired ||
              _state.phase == NgConnectionPhase.failed) &&
          !done.isCompleted) {
        done.completeError(StateError(_state.reason ?? _state.label));
      }
    }

    addListener(check);
    check();
    try {
      return await done.future.timeout(timeout);
    } on TimeoutException {
      throw StateError(_state.reason ?? ngL.ng_release_gateway_unreachable);
    } finally {
      _connectionWaits.remove(done);
      removeListener(check);
    }
  }

  void forgetRequest(String id) => resolveRequest(id);

  /// Takes a request the socket delivered (live or replayed); false when this
  /// client cannot answer its method.
  @visibleForTesting
  bool acceptServerRequest(GatewayServerRequest request) {
    if (!answerableMethods.contains(request.method)) return false;
    final wrapped = NgServerRequest(request);
    _dropped.remove(request.id); // still open: redelivered on this socket
    openRequests[request.id] = wrapped;
    if (!_requests.isClosed) _requests.add(wrapped);
    if (!_disposed) {
      notifyListeners();
      noteChatActivityChanged();
    }
    return true;
  }

  /// Feeds a server event as if it arrived on the socket.
  @visibleForTesting
  void debugEmit(StreamEvent event) => _onSocketEvent(event);

  /// Feeds a server request as if it arrived on the socket.
  @visibleForTesting
  void debugRequest(GatewayServerRequest request) {
    final wrapped = NgServerRequest(request);
    _dropped.remove(request.id);
    openRequests[request.id] = wrapped;
    _requests.add(wrapped);
    notifyListeners();
    noteChatActivityChanged();
  }

  void stop() {
    // An explicit stop also cancels a wake-up restart.
    _pausedForSleep = false;
    _running = false;
    for (final pending in _connectionWaits.toList()) {
      if (!pending.isCompleted) {
        pending.completeError(
          StateError(ngL.ng_the_gateway_connection_dropped_try_again),
        );
      }
    }
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
    _ws?.close();
    _ws = null;
    _set(const NgConnectionState(NgConnectionPhase.idle));
  }

  @override
  void dispose() {
    unawaited(_stockOwner?.close());
    retainedInBackground = false;
    _activityListeners.clear();
    final parked = <NgTrackedChat>{?_parkedActiveChat, ..._parkedChats.values};
    _parkedActiveChat = null;
    _parkedChats.clear();
    for (final chat in parked) {
      chat.dispose();
    }
    _trackedChats.clear();
    _wakeWord?.dispose();
    _wakeWord = null;
    _voiceLiveMode?.dispose();
    _voiceLiveMode = null;
    SystemSleepGate.instance.removeListener(_onSystemSleep);
    // Retained host shells are closed through the dashboard; keep it open
    // until those close requests settle.
    final releasing = workspace.close();
    draftPresentation.close();
    _projects?.close();
    stop();
    _disposed = true;
    for (final timer in _activityProbes.values) {
      timer.cancel();
    }
    _activityProbes.clear();
    _events.close();
    _requests.close();
    _reconnected.close();
    _withdrawn.close();
    for (final client in _restChats) {
      client.abort();
    }
    _restChats.clear();
    _restApi?.close();
    if (releasing == null) {
      api.close();
      dashboard.close();
    } else {
      unawaited(
        releasing.whenComplete(() {
          api.close();
          dashboard.close();
        }),
      );
    }
    super.dispose();
  }
}

class _Retry implements Exception {
  final String message;
  const _Retry(this.message);
}
