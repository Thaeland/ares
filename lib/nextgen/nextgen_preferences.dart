// Device preferences for the NextGen interface.
//
// NextGen and the classic interface share every saved connection, chat and
// sign-in. Only how the app looks and which connection NextGen opens on launch
// are kept here.
import 'package:flutter/material.dart';
import '../core/services/normal_gateway_application_session.dart'
    show NormalGatewayChatActivity;
import '../core/services/notification_approval_authority.dart';
import '../core/services/server_profile_switcher.dart';
import '../core/services/theme_preference.dart';
import '../core/services/turn_notification_service.dart'
    show WindowsToastTarget;
import '../core/theme/hermes_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the app runs the NextGen interface. Toggled from Settings in either
/// interface; the root rebuilds when it changes. [NextGenPreferences.load]
/// resolves it at startup: a saved choice wins, fresh installs get NextGen.
final ValueNotifier<bool> nextGenEnabled = ValueNotifier(false);

/// A chat a notification tap asked NextGen to open, carrying its immutable
/// origin profile and optional account/mutation provenance.
typedef NgOpenRequest = ({
  String connectionId,
  String sessionId,
  String? profile,
  bool hasProfile,
  String? accountBinding,
  String? originMutation,
});

/// Set by the app root when a notification is tapped while NextGen runs.
/// NextGen switches to the connection (and immutable origin profile), opens
/// the chat and clears it.
final ValueNotifier<NgOpenRequest?> nextGenOpenRequest = ValueNotifier(null);

/// Set by the app root when something owned by a connection (a quick-entry
/// hand-back waiting in the deep-link service) must be shown there: NextGen
/// switches to that connection and clears it. Its main page then consumes
/// the owned link.
final ValueNotifier<String?> nextGenConnectionRequest = ValueNotifier(null);

/// Routes a notification tap to NextGen. Returns false when NextGen is off
/// or the payload names no chat, so the classic routing handles it.
WindowsToastTarget? pendingWindowsToastTarget;

bool routeNotificationToNextGen(
  String? connectionId,
  String? sessionId, {
  String? profile,
  bool hasProfile = false,
  String? accountBinding,
  String? originMutation,
  WindowsToastTarget? target,
}) {
  if (!nextGenEnabled.value) return false;
  if (connectionId == null || connectionId.isEmpty) return false;
  if (sessionId == null || sessionId.isEmpty) return false;
  pendingWindowsToastTarget = target;
  nextGenOpenRequest.value = (
    connectionId: connectionId,
    sessionId: sessionId,
    profile: normalizeServerProfile(profile),
    hasProfile: hasProfile,
    accountBinding: accountBinding,
    originMutation: originMutation,
  );
  return true;
}

/// An approval answered from a notification's button while NextGen runs.
/// Requires a validated [NotificationApprovalAuthority] bound to the exact
/// origin connection, profile, credentials, and mutation epoch.
typedef NgNotificationAnswer = ({
  String connectionId,
  String? profile,
  bool hasProfile,
  String? sessionId,
  String requestId,
  String choice,
  NotificationApprovalAuthority authority,
});

/// Set by the app root when an approval notification's button is pressed;
/// NextGen answers the request on the owning profile's socket and clears it.
final ValueNotifier<NgNotificationAnswer?> nextGenNotificationAnswer =
    ValueNotifier(null);

/// Routes an approval button to NextGen; rejects when NextGen is off or
/// when validated [authority] proof is missing or no longer current.
bool routeNotificationAnswerToNextGen({
  required String? connectionId,
  String? profile,
  bool hasProfile = false,
  required String? sessionId,
  required String? requestId,
  required String? choice,
  required NotificationApprovalAuthority? authority,
}) {
  if (!nextGenEnabled.value) return false;
  if (connectionId == null || connectionId.isEmpty) return false;
  if (requestId == null || requestId.isEmpty || choice == null) return false;
  if (authority == null || !authority.isCurrent) return false;
  if (authority.connectionId != connectionId) return false;
  nextGenNotificationAnswer.value = (
    connectionId: connectionId,
    profile: normalizeServerProfile(profile),
    hasProfile: hasProfile,
    sessionId: sessionId,
    requestId: requestId,
    choice: choice,
    authority: authority,
  );
  return true;
}

/// Whether a NextGen turn is running, so the app root keeps the process up
/// (its foreground service) while the app is in the background, as Kyllene's
/// ChatService does.
final ValueNotifier<bool> nextGenTurnActive = ValueNotifier(false);

/// Active running NextGen chats across foreground and retained gateways, used
/// by the root notification owner to keep Android ongoing-chat notifications
/// in sync with backgrounded NextGen turns.
final ValueNotifier<List<NormalGatewayChatActivity>> nextGenOngoingActivities =
    ValueNotifier<List<NormalGatewayChatActivity>>(const []);

/// Push-hint wakeup published by mobile push reception so NextGen gateways can
/// resync open requests and reconnect promptly when woken in the background.
final ValueNotifier<({String connectionId, List<String> sessionIds, int seq})?>
nextGenPushHint =
    ValueNotifier<({String connectionId, List<String> sessionIds, int seq})?>(
      null,
    );

int _nextGenPushHintSeq = 0;

void publishNextGenPushHint(String connectionId, List<String> sessionIds) {
  nextGenPushHint.value = (
    connectionId: connectionId,
    sessionIds: List<String>.unmodifiable(sessionIds),
    seq: ++_nextGenPushHintSeq,
  );
}

/// The accents NextGen offers (Kyllene's palette: one blue, five others).
enum NgAccent { blue, violet, green, orange, pink, teal }

/// Look-and-feel settings for NextGen, observed by its theme.
class NextGenLook extends ChangeNotifier {
  NextGenLook._();
  static final NextGenLook instance = NextGenLook._();

  ThemeMode themeMode = ThemeMode.system;
  NgAccent accent = NgAccent.blue;
  bool pureBlack = false;

  /// Soft coloured light behind the top of each screen.
  bool glow = true;

  void _apply(void Function() change) {
    change();
    notifyListeners();
  }
}

abstract final class NextGenPreferences {
  static const enabledKey = 'nextgen_enabled';
  static const currentConnectionKey = 'nextgen_current_connection';
  static const themeModeKey = 'nextgen_theme_mode';
  static const accentKey = 'nextgen_accent';
  static const pureBlackKey = 'nextgen_pure_black';
  static const glowKey = 'nextgen_glow';
  static const starredModelsKey = 'nextgen_starred_models';
  static const recentModelsKey = 'nextgen_recent_models';
  static const lastSessionKeyPrefix = 'nextgen_last_session.';

  /// The connection manager's saved-connection list.
  static const savedConnectionsKey = 'saved_connections';

  /// Classic HomeScreen's last-opened connection preference key.
  static const classicLastConnectionKey = 'last_connection_id';

  /// Maps a Classic [HermesPalette] to its closest NextGen [NgAccent].
  static NgAccent mapClassicPalette(HermesPalette palette) => switch (palette) {
    HermesPalette.blue => NgAccent.blue,
    HermesPalette.purple || HermesPalette.indigo => NgAccent.violet,
    HermesPalette.green => NgAccent.green,
    HermesPalette.orange || HermesPalette.gold => NgAccent.orange,
    HermesPalette.pink || HermesPalette.red => NgAccent.pink,
    HermesPalette.teal || HermesPalette.cyan => NgAccent.teal,
  };

  /// Idempotently copies matching Classic preferences into NextGen keys when
  /// the corresponding NextGen preference is absent. Explicit NextGen values
  /// always win, and original Classic keys are preserved non-destructively.
  static Future<void> migrateFromClassic(SharedPreferences prefs) async {
    if (!prefs.containsKey(themeModeKey)) {
      final classicMode = prefs.get(ThemePreferenceStore.modeKey);
      if (classicMode == 'light' ||
          classicMode == 'dark' ||
          classicMode == 'system') {
        await prefs.setString(themeModeKey, classicMode as String);
      }
    }
    if (!prefs.containsKey(accentKey)) {
      final classicPaletteName = prefs.get(ThemePreferenceStore.paletteKey);
      if (classicPaletteName is String) {
        final match = HermesPalette.values
            .where((p) => p.name == classicPaletteName)
            .firstOrNull;
        if (match != null) {
          await prefs.setString(accentKey, mapClassicPalette(match).name);
        }
      }
    }
    if (!prefs.containsKey(currentConnectionKey)) {
      final classicLast = prefs.get(classicLastConnectionKey);
      if (classicLast is String && classicLast.trim().isNotEmpty) {
        await prefs.setString(currentConnectionKey, classicLast.trim());
      }
    }
  }

  /// NextGen is now the sole interface; existing Classic installs migrate in
  /// place without resetting accounts, sessions, or credentials.
  static bool resolveEnabled(SharedPreferences prefs) => true;

  /// Saves the interface [resolveEnabled] picked when nothing was saved yet.
  static Future<void> pinInstallDefault(SharedPreferences prefs) async {
    if (prefs.containsKey(enabledKey)) return;
    await prefs.setBool(enabledKey, true);
  }

  /// Reads every NextGen preference into memory. Synchronous: the shared
  /// [SharedPreferences] instance is already loaded at startup.
  static void load(SharedPreferences prefs) {
    nextGenEnabled.value = resolveEnabled(prefs);
    final look = NextGenLook.instance;
    final rawMode =
        prefs.getString(themeModeKey) ??
        (prefs.get(ThemePreferenceStore.modeKey) is String
            ? prefs.get(ThemePreferenceStore.modeKey) as String
            : null);
    look.themeMode = switch (rawMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final rawAccent = prefs.getString(accentKey);
    if (rawAccent != null) {
      look.accent = NgAccent.values.firstWhere(
        (a) => a.name == rawAccent,
        orElse: () => NgAccent.blue,
      );
    } else {
      final classicPalette = prefs.get(ThemePreferenceStore.paletteKey);
      final match = classicPalette is String
          ? HermesPalette.values
                .where((p) => p.name == classicPalette)
                .firstOrNull
          : null;
      look.accent = match != null ? mapClassicPalette(match) : NgAccent.blue;
    }
    look.pureBlack = prefs.getBool(pureBlackKey) ?? false;
    look.glow = prefs.getBool(glowKey) ?? true;
  }

  static Future<void> setEnabled(SharedPreferences prefs, bool enabled) async {
    nextGenEnabled.value = enabled;
    await prefs.setBool(enabledKey, enabled);
  }

  static String? currentConnectionId(SharedPreferences prefs) =>
      prefs.getString(currentConnectionKey);

  static Future<void> setCurrentConnectionId(
    SharedPreferences prefs,
    String? id,
  ) => id == null
      ? prefs.remove(currentConnectionKey)
      : prefs.setString(currentConnectionKey, id);

  static Future<void> setThemeMode(
    SharedPreferences prefs,
    ThemeMode mode,
  ) async {
    NextGenLook.instance._apply(() => NextGenLook.instance.themeMode = mode);
    await prefs.setString(themeModeKey, mode.name);
  }

  static Future<void> setAccent(
    SharedPreferences prefs,
    NgAccent accent,
  ) async {
    NextGenLook.instance._apply(() => NextGenLook.instance.accent = accent);
    await prefs.setString(accentKey, accent.name);
  }

  static Future<void> setPureBlack(SharedPreferences prefs, bool value) async {
    NextGenLook.instance._apply(() => NextGenLook.instance.pureBlack = value);
    await prefs.setBool(pureBlackKey, value);
  }

  static Future<void> setGlow(SharedPreferences prefs, bool value) async {
    NextGenLook.instance._apply(() => NextGenLook.instance.glow = value);
    await prefs.setBool(glowKey, value);
  }

  static List<String> starredModels(SharedPreferences prefs) =>
      prefs.getStringList(starredModelsKey) ?? const [];

  static Future<void> setStarredModels(
    SharedPreferences prefs,
    List<String> keys,
  ) => prefs.setStringList(starredModelsKey, keys);

  static List<String> recentModels(SharedPreferences prefs) =>
      prefs.getStringList(recentModelsKey) ?? const [];

  static Future<void> pushRecentModel(SharedPreferences prefs, String key) {
    final next = [key, ...recentModels(prefs).where((k) => k != key)];
    return prefs.setStringList(recentModelsKey, next.take(6).toList());
  }

  static const reopenKey = 'nextgen_reopen_last_chat';
  static bool reopenLastChat(SharedPreferences prefs) =>
      prefs.getBool(reopenKey) ?? true;
  static const _lastSessionOwnerPrefix = 'nextgen_last_session_owner.';
  static const _defaultProfileMarker = '__default__';

  static String _lastSessionProfileSlot(String? profile) =>
      normalizeServerProfile(profile) ?? _defaultProfileMarker;

  static String _lastSessionScopedKey(String connectionId, String? profile) {
    final slot = _lastSessionProfileSlot(profile);
    return '$lastSessionKeyPrefix$connectionId::profile:${Uri.encodeComponent(slot)}';
  }

  static String? launchSession(
    SharedPreferences prefs,
    String connectionId, {
    String? profile,
    String? requested,
  }) =>
      requested ??
      (reopenLastChat(prefs)
          ? lastSession(prefs, connectionId, profile: profile, scopedOnly: true)
          : null);

  /// The chat NextGen last had open on [connectionId] (and [profile]),
  /// reopened on launch.
  ///
  /// When [scopedOnly] is false (default, used by connection-level callers
  /// that do not pass [profile]), reads the profile-scoped key if [profile]
  /// is supplied, or the active-connection mirror when omitted. When
  /// [scopedOnly] is true, reads strictly for [profile] (falling back to the
  /// legacy unscoped key only when no other profile owns it).
  static String? lastSession(
    SharedPreferences prefs,
    String connectionId, {
    String? profile,
    bool scopedOnly = false,
  }) {
    if (!scopedOnly && profile == null) {
      return prefs.getString('$lastSessionKeyPrefix$connectionId');
    }
    final slot = _lastSessionProfileSlot(profile);
    final scopedKey = _lastSessionScopedKey(connectionId, profile);
    final scoped = prefs.getString(scopedKey);
    if (scoped != null) return scoped;
    final owner = prefs.getString('$_lastSessionOwnerPrefix$connectionId');
    if (owner == null && profile == null) {
      return prefs.getString('$lastSessionKeyPrefix$connectionId');
    }
    if (owner == slot) {
      return prefs.getString('$lastSessionKeyPrefix$connectionId');
    }
    return null;
  }

  static Future<void> setLastSession(
    SharedPreferences prefs,
    String connectionId,
    String? sessionId, {
    String? profile,
  }) async {
    final slot = _lastSessionProfileSlot(profile);
    final scopedKey = _lastSessionScopedKey(connectionId, profile);
    final mirrorKey = '$lastSessionKeyPrefix$connectionId';
    final ownerKey = '$_lastSessionOwnerPrefix$connectionId';
    if (sessionId == null) {
      await prefs.remove(scopedKey);
      if (prefs.getString(ownerKey) == slot ||
          (prefs.getString(ownerKey) == null && profile == null)) {
        await prefs.remove(mirrorKey);
      }
      await prefs.setString(ownerKey, slot);
    } else {
      await prefs.setString(scopedKey, sessionId);
      await prefs.setString(mirrorKey, sessionId);
      await prefs.setString(ownerKey, slot);
    }
  }
}
