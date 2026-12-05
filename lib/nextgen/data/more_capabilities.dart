import 'package:flutter/foundation.dart';

import '../../core/services/connection_mutation_barrier.dart';
import 'nextgen_gateway.dart';

/// Optional catalog hints, not an inventory of provider account capabilities.
/// Empty/partial catalogs must never hide usage or imply unsupported accounts.
class MoreCapabilities extends ChangeNotifier {
  MoreCapabilities._(this.gateway)
    : _account = ConnectionMutationBarrier.capture(gateway.connection.id);

  static final _owners = Expando<MoreCapabilities>();
  static MoreCapabilities forGateway(NextGenGateway gateway) =>
      _owners[gateway] ??= MoreCapabilities._(gateway);

  final NextGenGateway gateway;
  final Object? _account;
  Future<void>? _pending;
  Set<String>? _providers;
  Set<String>? get providers => _providers;
  String? _error;
  String? get error => _error;
  bool get loading => _pending != null;
  bool get current =>
      !gateway.isDisposed &&
      ConnectionMutationBarrier.isCurrent(gateway.connection.id, _account);

  bool get dashboardAvailable =>
      !gateway.isRestOnly && gateway.connection.host.trim().isNotEmpty;

  /// A fresh visit can retry failure. Rebuilds and concurrent visits coalesce.
  Future<void> load() {
    if (!current || !dashboardAvailable || providers != null) {
      return Future.value();
    }
    return _pending ??= _load().whenComplete(() {
      _pending = null;
      if (current) notifyListeners();
    });
  }

  Future<void> _load() async {
    _error = null;
    try {
      final options = await gateway.dashboard.getModelOptions();
      if (!current) return;
      final rows = options['providers'];
      if (rows is! List) {
        throw const FormatException('Missing provider catalog');
      }
      _providers = Set.unmodifiable(
        rows
            .whereType<Map>()
            .map((row) => row['slug'] ?? row['id'])
            .whereType<String>(),
      );
    } catch (e) {
      if (!current) return;
      _error = '$e';
    }
  }
}
