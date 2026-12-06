import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/ws_client.dart';

typedef NgRpcFixtureCall =
    Future<Map<String, dynamic>> Function(
      String method,
      Map<String, dynamic> params,
    );

/// Connected in-memory transport for the production stock-owner adapter.
/// Platform sockets replaced by an RPC fixture must not retain a false
/// `isConnected` state or attempt real network I/O.
class NgRpcFixtureSocket extends Fake implements WsClient {
  NgRpcFixtureSocket(this.call);

  final NgRpcFixtureCall call;

  @override
  bool get isConnected => true;

  @override
  int get socketEpoch => 1;

  @override
  void close() {}

  @override
  Future<ResumedGatewaySession> resumeSessionDetails(String sessionId) async {
    final result = await call('session.resume', {
      'session_id': sessionId,
      'source': 'desktop',
      'omit_messages': true,
      'defer_history': true,
    });
    final runtime = result['session_id'];
    if (runtime is! String || runtime.isEmpty) {
      throw StateError('session.resume returned no runtime session.');
    }
    return ResumedGatewaySession(
      runtimeSessionId: runtime,
      running: result['running'] as bool?,
      status: result['status']?.toString(),
      inflight: result['inflight'] is Map
          ? Map<String, dynamic>.from(result['inflight'] as Map)
          : null,
      openRequests: result['open_requests'] is List
          ? List<dynamic>.from(result['open_requests'] as List)
          : const [],
      executionGeneration: result['execution_generation'] is int
          ? result['execution_generation'] as int
          : null,
      replayEpoch: result['replay_epoch'] as String?,
      lastSequence: result['last_sequence'] is int
          ? result['last_sequence'] as int
          : null,
      pending: result['pending'] is List
          ? [
              for (final row in result['pending'] as List)
                if (row is Map) Map<String, dynamic>.from(row),
            ]
          : const [],
      snapshot: Map<String, dynamic>.unmodifiable(result),
    );
  }

  @override
  Future<void> submitPrompt(
    String message, {
    required String sessionId,
    required StreamCallback onEvent,
    void Function()? onSent,
    void Function()? onAccepted,
    bool Function()? maySend,
    Future<bool> Function()? beforeSend,
    String? submissionId,
    Future<void> Function()? beforeLegacy,
    Future<void> Function(Object?, String)? onReceipt,
    Duration timeout = const Duration(minutes: 10),
    Map<String, Object?> extraParams = const {},
  }) async {
    if (beforeSend != null && !await beforeSend()) {
      throw StateError('Notification admission revoked');
    }
    if (maySend?.call() == false) {
      throw StateError('Prompt admission is no longer owned.');
    }
    try {
      final result = await call('prompt.submit', {
        ...extraParams,
        'session_id': sessionId,
        'text': message,
        'submission_id': ?submissionId,
      });
      onSent?.call();
      await onReceipt?.call(result, sessionId);
      onAccepted?.call();
    } on JsonRpcError catch (error) {
      if (error.reason != 'rejected' && error.code != -32602) onSent?.call();
      rethrow;
    } catch (_) {
      // A lost acknowledgement is delivery-uncertain, never a safe restore.
      onSent?.call();
      rethrow;
    }
  }
}
