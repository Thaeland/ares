// Native background-work registration for the on-device Hermes account.
//
// While the user has enabled "Keep working in background for cloud models",
// every running cloud-model turn on the device account is registered with the
// native runtime (`setBackgroundWork`), which holds the `:local_hermes`
// foreground service ("Hermes is working" notification) while at least one
// unit of work is registered, and refuses its own trim/finish stops meanwhile.
// Turns on the on-device model never register: the local model is
// foreground-only and is unloaded in the background. Registration happens when
// the turn starts, i.e. while Ares is visible (Android 12+ forbids starting a
// foreground service from the background).
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/services/local_runtime_platform.dart';
import 'local_background_controller.dart';
import 'model_capabilities.dart';
import 'nextgen_gateway.dart';

/// Sets one unit of native background work active/inactive; true when the
/// native side accepted it.
typedef LocalBackgroundWorkSetter =
    Future<bool> Function(String workId, {required bool active, String? label});

@immutable
class LocalBackgroundWorkItem {
  const LocalBackgroundWorkItem(this.id, this.label);
  final String id;
  final String label;
}

/// One account's chats as [localCloudWorkItems] needs them.
@immutable
class LocalWorkAccount {
  const LocalWorkAccount({
    required this.connectionId,
    required this.isLocalDevice,
    required this.chats,
  });
  final String connectionId;
  final bool isLocalDevice;
  final Iterable<NgTrackedChat> chats;
}

/// Running chats on the device account whose current model is a cloud model.
/// A chat whose provider is not known yet (no `session.info`) is not claimed.
List<LocalBackgroundWorkItem> localCloudWorkItems(
  Iterable<LocalWorkAccount> accounts, {
  required String? Function(NgTrackedChat chat) providerOf,
}) {
  final items = <LocalBackgroundWorkItem>[];
  final seen = <String>{};
  for (final account in accounts) {
    if (!account.isLocalDevice) continue;
    for (final chat in account.chats) {
      if (!chat.running) continue;
      final provider = providerOf(chat)?.trim();
      if (provider == null || provider.isEmpty) continue;
      if (ngIsOnDeviceProvider(provider)) continue;
      final id =
          'chat:${account.connectionId}:${chat.storedId ?? chat.draftKey}';
      if (!seen.add(id)) continue;
      // Keep conversation titles and tool descriptions out of lock-screen
      // notifications; details remain inside Ares.
      items.add(LocalBackgroundWorkItem(id, 'Hermes is working'));
    }
  }
  return items;
}

class LocalBackgroundWorkSync {
  LocalBackgroundWorkSync({
    LocalBackgroundWorkSetter? setWork,
    bool Function()? enabled,
  }) : _setWork = setWork ?? methodChannelSetBackgroundWork,
       _enabled =
           enabled ?? (() => LocalCloudBackgroundController.instance.enabled);

  static LocalBackgroundWorkSync instance = LocalBackgroundWorkSync();

  final LocalBackgroundWorkSetter _setWork;
  final bool Function() _enabled;

  /// Work ids registered with the native side (label per id).
  final Map<String, String> _registered = {};
  Future<void> _tail = Future.value();

  /// True while any cloud turn holds the native background service.
  bool get hasActiveWork => _registered.isNotEmpty;

  /// Completes when every queued native call has finished.
  Future<void> get idle => _tail;

  /// Reconciles the native registration with [items] (the current running
  /// cloud turns on the device account). Cheap and idempotent: only changes
  /// reach the native side, in order.
  void sync(Iterable<LocalBackgroundWorkItem> items) {
    final desired = <String, String>{
      if (_enabled())
        for (final item in items) item.id: item.label,
    };
    final removed = _registered.keys
        .where((id) => !desired.containsKey(id))
        .toList();
    final added = desired.keys
        .where((id) => !_registered.containsKey(id))
        .toList();
    for (final id in removed) {
      _registered.remove(id);
      _enqueue(() => _setWork(id, active: false));
    }
    for (final id in added) {
      final label = desired[id]!;
      _registered[id] = label;
      _enqueue(() => _setWork(id, active: true, label: label));
    }
  }

  void _enqueue(Future<bool> Function() call) {
    _tail = _tail.then((_) async {
      try {
        await call();
      } catch (_) {
        // A refused or unavailable native call leaves the turn running; the
        // registration is retried by the next change for that id.
      }
    });
  }
}
