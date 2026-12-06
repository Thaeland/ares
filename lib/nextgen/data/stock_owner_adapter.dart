import 'dart:async';

import '../../core/services/background_work_prefs.dart' as background_policy;
import '../../core/services/connection_mutation_barrier.dart';
import '../../core/services/desktop_gateway_client.dart';
import '../../core/services/gateway_turn_application_controller.dart';
import '../../core/services/normal_gateway_application_session.dart';
import '../../core/services/normal_gateway_pending_store.dart';
import '../../core/services/operational_activity_store.dart';
import '../../core/services/ws_client.dart';
import 'nextgen_gateway.dart';

/// Transport/admission adapter. The retained stock owner remains WAL,
/// recovery and completion authority; NextGen owns its visible transcript.
/// No controller, notification observer, prompt journal or second socket is
/// created here. Obtain through [NextGenGateway.stockOwner], once per
/// gateway/account/profile.
class NgStockOwnerAdapter {
  factory NgStockOwnerAdapter(
    NextGenGateway gateway, {
    NormalGatewayPendingStore? pendingStore,
    OperationalActivityStore? activityStore,
  }) => _owners[gateway] ??= NgStockOwnerAdapter._(
    gateway,
    pendingStore: pendingStore,
    activityStore: activityStore,
  );

  static final _owners = Expando<NgStockOwnerAdapter>();

  NgStockOwnerAdapter._(
    this.gateway, {
    NormalGatewayPendingStore? pendingStore,
    OperationalActivityStore? activityStore,
  }) {
    if (gateway.isRestOnly ||
        gateway.isDisposed ||
        !gateway.draftAccountCurrent) {
      throw StateError('Stock WS ownership requires a current WS gateway.');
    }
    session = NormalGatewayApplicationSession(
      connection: gateway.connection,
      scope: GatewayTurnApplicationController.normalScopeFor(
        gateway.connection,
      ),
      presentation: gateway.draftPresentation,
      pendingStore: pendingStore,
      activityStore: activityStore,
      onActivityChanged: gateway.noteChatActivityChanged,
      ownsAttentionNotifications: false,
      ownsAuxiliaryNotifications: false,
      allocate: _allocate,
      submit: _submit,
      resume: _resume,
      history: _history,
      settledHistoryRefresh: refreshHistory,
      steer: _steer,
      observedSteer: _steerObserved,
      observedInterrupt: _interruptObserved,
    );
    _events = gateway.events.listen(_receive);
    gateway.addListener(_connectionChanged);
    ConnectionMutationBarrier.addListener(_mutationChanged);
    background_policy.backgroundWorkEnabled.addListener(_workPolicyChanged);
    _connectionChanged();
  }

  final NextGenGateway gateway;
  late final NormalGatewayApplicationSession session;
  late final StreamSubscription<StreamEvent> _events;
  final Map<String, _Binding> _bindings = {};
  final Map<String, Map<String, Object?>> _allocationParams = {};

  /// Presentation/configuration metadata only, never admission authority.
  void configureAllocation(
    NormalGatewayChatOwner chat,
    Map<String, Object?> params,
  ) {
    _check();
    if (chat.storedSessionId == null) {
      _allocationParams[chat.localSessionId] = Map.unmodifiable(params);
    }
  }

  String? runtimeFor(NormalGatewayChatOwner chat) =>
      _bindings[chat.storedSessionId]?.runtime;

  final Map<NormalGatewayChatOwner, Future<void>> _attaches = {};
  Future<void> attach(NormalGatewayChatOwner chat) =>
      _attaches[chat] ??= _attachBinding(chat).whenComplete(() {
        _attaches.remove(chat);
      });

  /// Initializes the retained owner from the resume NextGen already performed.
  /// Sharing that observation keeps admission/WAL fencing intact without a
  /// second RPC consuming the canonical replay watermark or changing its order.
  void adoptResume(NormalGatewayChatOwner chat, Map<String, dynamic> snapshot) {
    final stored = chat.storedSessionId;
    final runtime = snapshot['session_id'];
    final socket = gateway.socket;
    if (stored == null ||
        runtime is! String ||
        runtime.isEmpty ||
        socket == null) {
      return;
    }
    _check(socket);
    final rawRequests = snapshot['open_requests'];
    final rawPending = snapshot['pending'];
    final result = ResumedGatewaySession(
      runtimeSessionId: runtime,
      running: snapshot['running'] as bool?,
      status: snapshot['status']?.toString(),
      inflight: snapshot['inflight'] is Map
          ? Map<String, dynamic>.from(snapshot['inflight'] as Map)
          : null,
      openRequests: rawRequests is List ? rawRequests : const [],
      executionGeneration: snapshot['execution_generation'] is num
          ? (snapshot['execution_generation'] as num).toInt()
          : null,
      replayEpoch: snapshot['replay_epoch']?.toString(),
      lastSequence: snapshot['last_sequence'] is num
          ? (snapshot['last_sequence'] as num).toInt()
          : null,
      pending: rawPending is List
          ? [
              for (final row in rawPending)
                if (row is Map) Map<String, dynamic>.from(row),
            ]
          : const [],
      snapshot: Map<String, dynamic>.unmodifiable(snapshot),
    );
    _remember(socket, runtime, stored, snapshot: result.snapshot);
    final epoch = socket.socketEpoch;
    final read = chat.beginBindingObservation(
      storedSessionId: stored,
      transportCurrent: () =>
          _current &&
          identical(socket, gateway.socket) &&
          socket.isConnected &&
          socket.socketEpoch == epoch,
    );
    if (read.isCurrent) chat.observeBinding(read, result);
    chat.requestRecovery();
  }

  Future<void> _attachBinding(NormalGatewayChatOwner chat) async {
    final stored = chat.storedSessionId;
    if (stored == null) return;
    final socket = await _connected();
    final epoch = socket.socketEpoch;
    final read = chat.beginBindingObservation(
      storedSessionId: stored,
      transportCurrent: () =>
          _current &&
          identical(socket, gateway.socket) &&
          socket.isConnected &&
          socket.socketEpoch == epoch,
    );
    final result = await _resume(
      localSessionId: chat.localSessionId,
      storedSessionId: stored,
      mayBind: () => read.isCurrent,
    );
    if (read.isCurrent) chat.observeBinding(read, result);
    chat.requestRecovery();
  }

  NormalGatewayPromptSubmit preparedSubmit({
    required String submissionId,
    required Map<String, Object?> params,
    Future<void> Function()? beforeLegacy,
    Future<void> Function(Object?, String)? onReceipt,
    void Function()? onAccepted,
    bool Function()? maySend,
  }) =>
      ({
        required String sessionId,
        required String text,
        required StreamCallback onEvent,
        required void Function() onSent,
      }) => _submit(
        sessionId: sessionId,
        text: text,
        onEvent: onEvent,
        onSent: onSent,
        submissionId: submissionId,
        params: params,
        beforeLegacy: beforeLegacy,
        onReceipt: onReceipt,
        onAccepted: onAccepted,
        extraMaySend: maySend,
      );
  final Set<String> _uncertainCreates = {};
  bool _closed = false;
  Future<void>? _closing;

  Future<void> get ready => session.ready;
  bool get _current =>
      !_closed && gateway.draftAccountCurrent && session.hasCurrentAccount;

  void _check([WsClient? socket]) {
    if (!_current ||
        (socket != null &&
            (!identical(gateway.socket, socket) || !socket.isConnected))) {
      throw StateError(
        'Stock transport belongs to a closed or replaced owner.',
      );
    }
  }

  Future<NormalGatewayChatOwner> chatFor(
    String localSessionId, {
    String? storedSessionId,
    required String title,
    String? workingDirectory,
    String? lineageRootId,
  }) async {
    await ready; // receipt restoration must win before any route can reserve
    _check();
    return chatForPreparation(
      localSessionId,
      storedSessionId: storedSessionId,
      title: title,
      workingDirectory: workingDirectory,
      lineageRootId: lineageRootId,
    );
  }

  /// Obtains identity only. The core's reserveWhenReady keeps restoration
  /// ahead of real reservation; callers cannot emit or allocate from intent.
  NormalGatewayChatOwner chatForPreparation(
    String localSessionId, {
    String? storedSessionId,
    required String title,
    String? workingDirectory,
    String? lineageRootId,
  }) {
    _check();
    return session.chatFor(
      localSessionId,
      storedSessionId: storedSessionId,
      title: title,
      workingDirectory: workingDirectory,
      lineageRootId: lineageRootId,
    );
  }

  Future<WsClient> _connected() async {
    _check();
    final socket = await gateway.connected();
    _check(socket);
    return socket;
  }

  Map<String, dynamic> bindingSnapshot(NormalGatewayChatOwner chat) =>
      _bindings[chat.storedSessionId]?.snapshot ?? const {};

  void _remember(
    WsClient socket,
    String runtime,
    String stored, {
    Map<String, dynamic> snapshot = const {},
  }) {
    _check(socket);
    _bindings[stored] = _Binding(socket, runtime, stored, snapshot);
    gateway.bindRuntime(runtime, stored);
  }

  Future<CreatedGatewaySession> _allocate({
    required String localSessionId,
    String? workingDirectory,
  }) async {
    if (_uncertainCreates.contains(localSessionId)) {
      throw StateError(
        'Previous session allocation is uncertain; cannot repeat.',
      );
    }
    final socket = await _connected();
    // Mark before sending: even a malformed successful result can have created
    // a session. Only a contract-level pre-handler refusal permits a retry.
    _uncertainCreates.add(localSessionId);
    try {
      final cwd =
          _allocationParams[localSessionId]?['cwd'] as String? ??
          workingDirectory;
      final result = await gateway.call('session.create', {
        ...?_allocationParams[localSessionId],
        'source': gateway.sessionAuthority ? 'gui' : 'desktop',
        if (cwd != null && cwd.isNotEmpty) ...{
          'cwd': cwd,
          'cwd_explicit': true,
        },
      });
      _check(socket);
      final runtime = result['session_id'];
      final stored = result['stored_session_id'];
      if (runtime is! String ||
          runtime.isEmpty ||
          stored is! String ||
          stored.isEmpty) {
        throw StateError('Session allocation returned incomplete identities.');
      }
      _remember(socket, runtime, stored, snapshot: Map.unmodifiable(result));
      _uncertainCreates.remove(localSessionId);
      return CreatedGatewaySession(
        runtimeSessionId: runtime,
        storedSessionId: stored,
        hasEmptyHistory:
            result['message_count'] is int &&
            result['message_count'] == 0 &&
            result['messages'] is List &&
            (result['messages'] as List).isEmpty,
      );
    } on JsonRpcError catch (error) {
      if ({-32601, -32602, 4000}.contains(error.code)) {
        _uncertainCreates.remove(localSessionId);
      }
      rethrow;
    }
  }

  Future<ResumedGatewaySession> _resume({
    required String localSessionId,
    required String storedSessionId,
    bool Function()? mayBind,
  }) async {
    final socket = await _connected();
    final known = gateway.openRequestIdsFor([storedSessionId]);
    final result = await socket.resumeSessionDetails(storedSessionId);
    _check(socket);
    if (mayBind?.call() == false) return result;
    if (result.snapshot['stored_session_id'] != null &&
        result.snapshot['stored_session_id'] != storedSessionId) {
      throw StateError('Resume returned a different durable identity.');
    }
    _remember(
      socket,
      result.runtimeSessionId,
      storedSessionId,
      snapshot: result.snapshot,
    );
    gateway.reconcileOpenRequests(result.openRequests, known: known);
    return result; // core owns the post-await generation check and reduction
  }

  Future<void> ensureRuntime(NormalGatewayChatOwner chat) async {
    await _binding(chat.localSessionId);
  }

  Future<_Binding> _binding(String local) async {
    _check();
    final chat = session.findChat(local);
    final stored = chat?.storedSessionId;
    if (stored == null) throw StateError('No durable binding before submit.');
    final socket = await _connected();
    var binding = _bindings[stored];
    if (binding == null || !identical(binding.socket, socket)) {
      await _resume(localSessionId: local, storedSessionId: stored);
      binding = _bindings[stored];
    }
    _check(socket);
    if (binding == null) throw StateError('No current runtime binding.');
    return binding;
  }

  Future<void> _submit({
    required String sessionId,
    required String text,
    required StreamCallback onEvent,
    required void Function() onSent,
    String? submissionId,
    Map<String, Object?> params = const {},
    Future<void> Function()? beforeLegacy,
    Future<void> Function(Object?, String)? onReceipt,
    void Function()? onAccepted,
    bool Function()? extraMaySend,
  }) async {
    final admitted = session.findChat(sessionId);
    final turn = admitted?.snapshot.turnId;
    bool maySend() =>
        _current &&
        turn != null &&
        session.findChat(sessionId)?.snapshot.turnId == turn &&
        admitted!.snapshot.hasActiveTurn &&
        (extraMaySend?.call() ?? true);
    if (!maySend()) throw StateError('Prompt admission is no longer owned.');
    final binding = await _binding(sessionId);
    _check(binding.socket);
    if (!maySend()) throw StateError('Prompt admission is no longer owned.');
    final socketEpoch = binding.socket.socketEpoch;
    final accepted = admitted!.captureSubmissionAcceptance(
      transportCurrent: () =>
          maySend() &&
          identical(gateway.socket, binding.socket) &&
          binding.socket.isConnected &&
          binding.socket.socketEpoch == socketEpoch &&
          runtimeFor(admitted) == binding.runtime,
    );
    await binding.socket.submitPrompt(
      text,
      sessionId: binding.runtime,
      submissionId: submissionId,
      extraParams: params,
      beforeLegacy: beforeLegacy,
      onReceipt: onReceipt,
      onAccepted: () {
        accepted();
        onAccepted?.call();
      },
      onSent: onSent, // WsClient calls at the actual channel write, not RPC ACK
      onEvent: (_) {}, // ONLY gateway.events feeds the core reducer below
      maySend: () => maySend() && identical(gateway.socket, binding.socket),
    );
  }

  Future<bool> _steerObserved({
    required String runtimeSessionId,
    required int? executionGeneration,
    String? text,
  }) => _controlObserved(
    'session.steer',
    runtimeSessionId,
    executionGeneration,
    text,
  );
  Future<bool> _interruptObserved({
    required String runtimeSessionId,
    required int? executionGeneration,
    String? text,
  }) => _controlObserved(
    'session.interrupt',
    runtimeSessionId,
    executionGeneration,
    null,
  );

  Future<bool> _controlObserved(
    String method,
    String runtime,
    int? generation,
    String? text,
  ) async {
    final binding = _bindings.values
        .where((b) => b.runtime == runtime)
        .firstOrNull;
    if (binding == null) return false;
    _check(binding.socket);
    if (gateway.sessionAuthority &&
        (generation == null ||
            binding.socket.executionGenerationFor(runtime) != generation)) {
      return false;
    }
    final response = await binding.socket.send(method, {
      'session_id': runtime,
      if (gateway.sessionAuthority) 'execution_generation': generation,
      'text': ?text,
    });
    _check(binding.socket);
    final error = response['error'];
    if (error != null) throw JsonRpcError(method, error.toString());
    final result = response['result'];
    return text == null || (result is Map && result['status'] == 'queued');
  }

  Future<bool> _steer({required String sessionId, required String text}) async {
    final binding = await _binding(sessionId);
    final result = await binding.socket.steerSession(binding.runtime, text);
    _check(binding.socket);
    return result;
  }

  Future<List<Map<String, dynamic>>> _history(String stored) async {
    _check();
    final rows = await gateway.sessionApi.getMessages(
      stored,
      limit: 50,
      latest: true,
    );
    _check();
    return rows;
  }

  /// Capture BEFORE physical latest I/O; older windows never gain baseline or
  /// receipt authority. Core keeps received scopes when history still lags.
  final Map<NormalGatewayChatOwner, bool> _hasOlder = {};
  final Map<NormalGatewayChatOwner, int> _historyRefreshRevision = {};
  int _historyRefreshSerial = 0;
  bool hasOlder(NormalGatewayChatOwner chat) =>
      _hasOlder[chat] ?? chat.snapshot.historyRows.length >= 60;
  int historyRefreshRevision(NormalGatewayChatOwner chat) =>
      _historyRefreshRevision[chat] ?? 0;

  Future<bool> refreshHistory(NormalGatewayChatOwner chat) async {
    _check();
    final stored = chat.storedSessionId;
    if (stored == null || !identical(session.findChat(stored), chat)) {
      throw StateError('History read does not belong to this stock owner.');
    }
    final read = chat.beginHistoryRead(stored);
    final rows = await gateway.sessionApi.getMessages(
      stored,
      limit: 60,
      latest: true,
    );
    _check();
    if (!read.isCurrent) return false;
    final context = List<Map<String, dynamic>>.of(rows);
    // Bounded receipt context, never another latest/admission observation.
    // Keep the offset-zero fence through every physical page.
    var page = rows;
    var contextFailed = false;
    for (
      var offset = 60;
      page.length == 60 &&
          offset < 480 &&
          chat.persistedTurnContextKey(context) != null;
      offset += 60
    ) {
      if (!read.isCurrent) return false;
      try {
        page = await gateway.sessionApi.getMessages(
          stored,
          limit: 60,
          offset: offset,
          latest: true,
        );
        _check();
        if (!read.isCurrent) return false;
        context.insertAll(0, page);
      } catch (_) {
        // Latest succeeded; incomplete context cannot confirm a receipt or
        // trigger automatic older-page retries until manual Refresh.
        contextFailed = true;
        break;
      }
    }
    final nextRevision = ++_historyRefreshSerial;
    final previousHasOlder = _hasOlder[chat];
    final previousRevision = _historyRefreshRevision[chat];
    _hasOlder[chat] = !contextFailed && page.length >= 60;
    _historyRefreshRevision[chat] = nextRevision;
    final accepted = chat.observeHistory(
      rows,
      read: read,
      confirmedRows: context,
    );
    if (!accepted && _historyRefreshRevision[chat] == nextRevision) {
      if (previousHasOlder == null) {
        _hasOlder.remove(chat);
      } else {
        _hasOlder[chat] = previousHasOlder;
      }
      if (previousRevision == null) {
        _historyRefreshRevision.remove(chat);
      } else {
        _historyRefreshRevision[chat] = previousRevision;
      }
    }
    return accepted;
  }

  void _receive(StreamEvent event) {
    if (!_current) return;
    final id = event.sessionId;
    if (id == null) return;
    final stored = gateway.storedIdFor(id) ?? id;
    final chat = session.findChat(stored);
    if (chat != null) {
      session.receiveEvent(chat.localSessionId, event);
    }
  }

  void _connectionChanged() {
    if (!_current) return;
    session.connectionChanged(switch (gateway.state.phase) {
      NgConnectionPhase.connected => DesktopConnectionState.connected,
      NgConnectionPhase.connecting ||
      NgConnectionPhase.reconnecting => DesktopConnectionState.connecting,
      _ => DesktopConnectionState.disconnected,
    });
  }

  void _mutationChanged() {
    if (!_current) unawaited(close());
  }

  bool _background = false;
  void _workPolicyChanged() => setLifecycle(background: _background);

  void setLifecycle({required bool background, bool? backgroundWorkEnabled}) {
    if (!_current) return;
    _background = background;
    session.setLifecycle(
      background: background,
      backgroundWorkEnabled:
          backgroundWorkEnabled ??
          background_policy.backgroundWorkEnabled.value,
    );
  }

  Future<void> close() {
    if (_closing != null) return _closing!;
    _closed = true; // fence ingress/writes synchronously, before cancellation
    gateway.removeListener(_connectionChanged);
    ConnectionMutationBarrier.removeListener(_mutationChanged);
    background_policy.backgroundWorkEnabled.removeListener(_workPolicyChanged);
    _hasOlder.clear();
    _historyRefreshRevision.clear();
    _allocationParams.clear();
    final closingCore = session.close();
    _bindings.clear();
    return _closing = Future.wait<void>([
      _events.cancel(),
      closingCore,
    ]).then((_) {});
  }
}

class _Binding {
  const _Binding(this.socket, this.runtime, this.stored, this.snapshot);
  final WsClient socket;
  final String runtime;
  final String stored;
  final Map<String, dynamic> snapshot;
}
