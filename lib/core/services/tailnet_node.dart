import '../models/connection.dart';
import 'tailnet_native.dart';
import 'tailnet_settings.dart';
import 'tailnet_transport.dart';
import 'tls_client_factory.dart';

/// Process-wide embedded-node lifecycle. No global socket or proxy is installed.
/// Callers must explicitly inject [tlsClientFactoryFor] into saved-connection
/// REST and WebSocket clients; normal connections never consult this service.
final class TailnetNodeService {
  TailnetNodeService({
    required this._backend,
    required TailnetSettingsStore settingsStore,
    required String stateDirectory,
  }) : _settings = settingsStore,
       _stateDirectory = stateDirectory {
    if (stateDirectory.trim().isEmpty) {
      throw ArgumentError.value(
        stateDirectory,
        'stateDirectory',
        'Use Android noBackupFilesDir for tsnet node keys',
      );
    }
  }

  final TailnetNodeBackend _backend;
  final TailnetSettingsStore _settings;
  final String _stateDirectory;

  TailnetNodeStatus _status = const TailnetNodeStatus(state: 'stopped');
  String? _connectionId;
  SavedConnection? _activeConnection;
  SavedConnection? _suspendedConnection;
  TailnetDialer? _dialer;
  bool _transitioning = false;

  TailnetNodeStatus get status => _status;
  String? get activeConnectionId => _connectionId;
  bool isRunningFor(SavedConnection connection) =>
      _connectionId == connection.id &&
      _activeConnection?.host == connection.host &&
      _activeConnection?.port == connection.port &&
      _dialer != null;
  Future<TailnetStoredSettings> settingsFor(String connectionId) =>
      _settings.read(connectionId);

  Future<TailnetNodeStatus> start(SavedConnection connection) async {
    if (_transitioning) {
      throw StateError('An embedded Tailscale lifecycle change is in progress');
    }
    if (_connectionId != null && _connectionId != connection.id) {
      throw StateError(
        'The embedded node is already owned by another connection',
      );
    }
    if (_connectionId == connection.id && _dialer != null) {
      return _status;
    }
    final stored = await _settings.read(connection.id);
    if (!stored.settings.enabled) {
      _status = const TailnetNodeStatus(state: 'disabled');
      return _status;
    }
    _transitioning = true;
    _status = const TailnetNodeStatus(state: 'starting');
    try {
      final result = await _backend.start(
        stateDirectory: _stateDirectory,
        authKey: await _settings.authKeyForStart(connection.id) ?? '',
        settings: stored.settings,
      );
      // Disabling is an explicit user choice and must win over a registration
      // that was still in flight. Re-read the physical store before publishing
      // a dialer; otherwise a late native result could resurrect the opted-in
      // transport after the connection had already reopened directly.
      final current = await _settings.read(connection.id);
      if (!current.settings.enabled) {
        await _backend.close();
        _clearTransport();
        _suspendedConnection = null;
        _status = const TailnetNodeStatus(state: 'disabled');
        return _status;
      }
      final dialer = TailnetDialer.forConnection(
        connection,
        proxyHost: result.proxyHost,
        proxyPort: result.proxyPort,
        proxyUsername: result.proxyUsername,
        proxyPassword: result.proxyPassword,
      );
      _connectionId = connection.id;
      _activeConnection = connection;
      _suspendedConnection = null;
      _dialer = dialer;
      _status = TailnetNodeStatus(
        state: result.status.state,
        tailscaleIps: List<String>.unmodifiable(result.status.tailscaleIps),
      );
      // Auth keys are needed only for initial registration. Existing tsnet state
      // is authoritative after a successful Up, so erase the secure-store key.
      await _settings.write(connection.id, stored.settings, clearAuthKey: true);
      return _status;
    } on TailnetNativeException catch (error) {
      return _startFailed(error.code);
    } on TailnetTransportException catch (error) {
      return _startFailed(error.code);
    } catch (_) {
      return _startFailed('start_failed');
    } finally {
      _transitioning = false;
    }
  }

  Future<TailnetNodeStatus> _startFailed(String code) async {
    try {
      await _backend.close();
    } catch (_) {
      // Native close is best-effort during an already failed start.
    } finally {
      _clearTransport();
      _status = TailnetNodeStatus(state: 'error', lastError: code);
    }
    return _status;
  }

  /// A factory for the active SavedConnection only. An opted-in connection can
  /// never silently fall back to direct networking when its node is unavailable.
  TlsClientFactory tlsClientFactoryFor(SavedConnection connection) {
    if (_connectionId != connection.id ||
        _activeConnection?.host != connection.host ||
        _activeConnection?.port != connection.port ||
        _dialer == null) {
      throw StateError('The embedded Tailscale node is not running');
    }
    return TlsClientFactory(tailnetDialer: _dialer);
  }

  Future<TailnetNodeStatus> refreshStatus() async {
    try {
      final next = await _backend.status();
      _status = TailnetNodeStatus(
        state: next.state,
        tailscaleIps: List<String>.unmodifiable(next.tailscaleIps),
      );
      return _status;
    } on TailnetNativeException catch (error) {
      _status = TailnetNodeStatus(state: 'error', lastError: error.code);
      return _status;
    }
  }

  Future<void> close() async {
    if (_transitioning) {
      throw StateError('An embedded Tailscale lifecycle change is in progress');
    }
    _transitioning = true;
    try {
      await _backend.close();
      _clearTransport();
      _suspendedConnection = null;
      _status = const TailnetNodeStatus(state: 'stopped');
    } finally {
      _transitioning = false;
    }
  }

  Future<void> suspendForBackground() async {
    final active = _activeConnection;
    if (active == null) return;
    await close();
    _suspendedConnection = active;
  }

  Future<TailnetNodeStatus> resumeFromBackground() async {
    final connection = _suspendedConnection;
    _suspendedConnection = null;
    if (connection == null) {
      return _status;
    }
    return start(connection);
  }

  /// Account deletion/import cleanup is local and unconditional even if the
  /// control-plane logout fails. The explicit Forget UI uses [forgetNode]
  /// instead, which retains settings for retry when logout fails.
  Future<void> purgeAccount(String connectionId) async {
    final ownsNode = _connectionId == connectionId;
    try {
      if (ownsNode) {
        await _backend.logout();
      }
    } finally {
      if (ownsNode) {
        _clearTransport();
        _suspendedConnection = null;
        _status = const TailnetNodeStatus(state: 'stopped');
      }
      await _settings.clear(connectionId);
    }
  }

  /// Logs the node out of the tailnet, closes its proxy and erases the selected
  /// connection's auth key and opt-in settings. This is the Forget-node action's
  /// service boundary; UI activation must ask for explicit confirmation first.
  Future<void> forgetNode(String connectionId) async {
    if (_transitioning) {
      throw StateError('An embedded Tailscale lifecycle change is in progress');
    }
    _transitioning = true;
    try {
      try {
        await _backend.logout();
      } finally {
        _clearTransport();
      }
      await _settings.clear(connectionId);
      _status = const TailnetNodeStatus(state: 'stopped');
    } finally {
      _transitioning = false;
    }
  }

  void _clearTransport() {
    _connectionId = null;
    _activeConnection = null;
    _dialer = null;
  }
}
