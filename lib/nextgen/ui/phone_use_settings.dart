import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/services/phone_use_platform.dart';
import '../theme/nextgen_theme.dart';
import 'phone_use_remote_guide.dart';
import 'widgets.dart';

/// Prominent in-app disclosure copy for each sensitive Android access gate.
@immutable
class _DisclosureCopy {
  const _DisclosureCopy({
    required this.title,
    required this.dataAccessed,
  });

  final String title;
  final String dataAccessed;
}

/// Ares → Settings → Phone use.
///
/// Explains what phone use does, holds the master and per-category switches
/// (all off by default), shows a prominent in-app disclosure before any
/// sensitive Android access or runtime permission request, links the
/// remote-server setup guide, and shows the action log. Toggles take effect for
/// new chats (Ares declares phone support when it connects).
class PhoneUseSettingsPage extends StatefulWidget {
  const PhoneUseSettingsPage({super.key, this.platform});

  /// Test seam; defaults to [PhoneUsePlatform.instance].
  final PhoneUsePlatform? platform;

  @override
  State<PhoneUseSettingsPage> createState() => _PhoneUseSettingsPageState();
}

class _PhoneUseSettingsPageState extends State<PhoneUseSettingsPage>
    with WidgetsBindingObserver {
  PhoneUsePlatform get _platform => widget.platform ?? PhoneUsePlatform.instance;
  PhoneUseStatus? _status;
  List<Map<String, Object?>> _audit = const [];
  bool _saving = false;
  int _generation = 0;

  static const _labels = <String, (String, String, IconData)>{
    PhoneCategories.screenRead: ('Read the screen', 'What is on screen and screenshots (needs the accessibility service)', Icons.visibility_outlined),
    PhoneCategories.screenControl: ('Control the screen', 'Tap, type, swipe, scroll, back/home', Icons.touch_app_outlined),
    PhoneCategories.apps: ('Open apps and links', 'Launch apps by name, open web links', Icons.apps_outlined),
    PhoneCategories.calendar: ('Calendar', 'Read events; new events open in your calendar to save', Icons.event_outlined),
    PhoneCategories.contacts: ('Contacts', 'Search names, numbers and emails', Icons.contacts_outlined),
    PhoneCategories.messaging: ('SMS and call drafts', 'Opens a draft or the dialer; you press Send/Call', Icons.sms_outlined),
    PhoneCategories.alarms: ('Alarms and timers', 'Opens the Clock app with the alarm or timer', Icons.alarm_outlined),
    PhoneCategories.location: ('Location', 'Last known location (no GPS is switched on)', Icons.place_outlined),
    PhoneCategories.notifications: ('Notifications', 'Read current notifications (needs notification access)', Icons.notifications_outlined),
    PhoneCategories.clipboard: ('Clipboard', 'Read and copy text', Icons.content_paste_outlined),
  };

  static const _disclosures = <String, _DisclosureCopy>{
    PhoneDisclosures.accessibility: _DisclosureCopy(
      title: 'Accessibility access disclosure',
      dataAccessed:
          'When you ask Hermes to read or control your screen, Ares uses Android Accessibility to read on-screen text, interactive elements, the foreground app name, and (if requested) screenshots, and to perform taps, typing, swipes, scrolls, and navigation on your behalf. Password fields and Ares\'s own screens are always blocked.',
    ),
    PhoneDisclosures.notifications: _DisclosureCopy(
      title: 'Notification access disclosure',
      dataAccessed:
          'When you ask Hermes to check your notifications, Ares reads your currently active notifications. Notifications are never buffered or collected in the background.',
    ),
    PhoneDisclosures.calendar: _DisclosureCopy(
      title: 'Calendar access disclosure',
      dataAccessed:
          'When you ask Hermes to check your schedule, Ares reads events from your device calendar (read-only; creating an event opens your calendar app for you to save).',
    ),
    PhoneDisclosures.contacts: _DisclosureCopy(
      title: 'Contacts access disclosure',
      dataAccessed:
          'When you ask Hermes to find a contact, Ares searches contact names, phone numbers, and email addresses on your device.',
    ),
    PhoneDisclosures.location: _DisclosureCopy(
      title: 'Location access disclosure',
      dataAccessed:
          'When you ask Hermes for your location, Ares reads your device\'s last known location (without turning on continuous GPS tracking).',
    ),
  };

  static const _disclosureUsageNote =
      'How this data is used: it is accessed only while Phone use and its category are switched on, and only when needed to carry out your request. It is sent only to the Hermes server you connected (or processed on-device by your local Hermes) and is not shared with third parties by Ares.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Android Settings or a permission dialog: re-read the truth.
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    final status = await _platform.status();
    var audit = const <Map<String, Object?>>[];
    if (status.supported) {
      audit = await _platform.audit(limit: 50).catchError((_) => const <Map<String, Object?>>[]);
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _status = status;
      _audit = audit;
    });
  }

  Future<bool> _save(PhoneUseSettings next) async {
    setState(() => _saving = true);
    try {
      final status = await _platform.saveSettings(next);
      if (!mounted) return false;
      setState(() => _status = status);
      unawaited(_refresh());
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save phone use settings.')),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Shows the prominent in-app disclosure for [disclosureKey] if the user has
  /// not yet agreed to it. Returns true when consent is already recorded or the
  /// user affirmatively tapped "Agree & continue"; false on "Not now".
  Future<bool> _showDisclosureDialog(String disclosureKey) async {
    final copy = _disclosures[disclosureKey];
    if (copy == null) return true;
    final agreed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        key: ValueKey('phone-use-disclosure-dialog-$disclosureKey'),
        title: Text(copy.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(copy.dataAccessed),
              const SizedBox(height: 12),
              const Text(_disclosureUsageNote),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('phone-use-disclosure-decline'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            key: const ValueKey('phone-use-disclosure-agree'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Agree & continue'),
          ),
        ],
      ),
    );
    return agreed == true;
  }

  Future<void> _openAccessWithDisclosure(
    PhoneUseStatus status,
    String disclosureKey,
    Future<bool> Function() action,
  ) async {
    if (_saving) return;
    if (!status.settings.hasAcceptedDisclosure(disclosureKey)) {
      final agreed = await _showDisclosureDialog(disclosureKey);
      if (!agreed || !mounted) return;
      final saved = await _save(
        status.settings.copyWith(
          disclosuresAccepted: {
            ...status.settings.disclosuresAccepted,
            disclosureKey,
          },
        ),
      );
      if (!saved || !mounted) return;
    }
    await action();
  }

  Future<void> _toggleCategory(
    PhoneUseStatus status,
    String key,
    bool enabled,
  ) async {
    if (_saving) return;
    final settings = status.settings;
    if (!enabled) {
      await _save(
        settings.copyWith(
          enabled: {...settings.enabled}..remove(key),
          allowWithoutAsking: {...settings.allowWithoutAsking}..remove(key),
        ),
      );
      return;
    }
    final disclosureKey = PhoneDisclosures.forCategory(key);
    var accepted = settings.disclosuresAccepted;
    if (disclosureKey != null && !accepted.contains(disclosureKey)) {
      final agreed = await _showDisclosureDialog(disclosureKey);
      if (!agreed || !mounted) return;
      accepted = {...accepted, disclosureKey};
    }
    final saved = await _save(
      settings.copyWith(
        enabled: {...settings.enabled, key},
        disclosuresAccepted: accepted,
      ),
    );
    if (!saved || !mounted) return;
    // Runtime permissions are requested only when the user enables that
    // category, never at startup.
    if ((key == PhoneCategories.calendar ||
            key == PhoneCategories.contacts ||
            key == PhoneCategories.location) &&
        status.permissions[key] != true) {
      unawaited(_platform.requestPermission(key));
    }
  }

  void _openGuide() => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const PhoneUseRemoteGuidePage()),
  );

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final status = _status;
    final supported = status?.supportedCategories ?? const <String>{};
    final visibleCategories = [
      for (final k in PhoneCategories.all)
        if (supported.contains(k)) k,
    ];
    final hasAccessRows =
        supported.contains(PhoneCategories.screenRead) ||
        supported.contains(PhoneCategories.screenControl) ||
        supported.contains(PhoneCategories.notifications) ||
        supported.contains(PhoneCategories.calendar) ||
        supported.contains(PhoneCategories.contacts) ||
        supported.contains(PhoneCategories.location);
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        title: const Text('Phone use'),
      ),
      body: SafeArea(
        top: false,
        child: status == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                key: const ValueKey('phone-use-settings-list'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  _intro(c),
                  const SizedBox(height: 12),
                  if (!status.supported || visibleCategories.isEmpty)
                    NgCard(
                      child: Text(
                        'Phone use is not available on this device or in this Ares build.',
                        style: NgType.body.copyWith(color: c.text2),
                      ),
                    )
                  else ...[
                    _master(c, status),
                    if (status.settings.masterEnabled) ...[
                      if (hasAccessRows) ...[
                        const SizedBox(height: 16),
                        NgSectionLabel(
                          'Android access',
                          trailing: status.settings.disclosuresAccepted.isEmpty
                              ? null
                              : TextButton(
                                  key: const ValueKey(
                                    'phone-use-reset-disclosures',
                                  ),
                                  onPressed: _saving
                                      ? null
                                      : () => unawaited(
                                          _save(
                                            status.settings.copyWith(
                                              disclosuresAccepted: const {},
                                            ),
                                          ),
                                        ),
                                  child: const Text('Reset disclosures'),
                                ),
                        ),
                        _access(c, status, supported),
                      ],
                      const SizedBox(height: 16),
                      NgSectionLabel('What Hermes may use'),
                      _categories(c, status, visibleCategories),
                    ],
                    const SizedBox(height: 16),
                    NgSectionLabel(
                      'Activity',
                      trailing: _audit.isEmpty
                          ? null
                          : TextButton(
                              key: const ValueKey('phone-use-clear-audit'),
                              onPressed: () async {
                                await _platform.clearAudit();
                                unawaited(_refresh());
                              },
                              child: const Text('Clear'),
                            ),
                    ),
                    _auditList(c),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _intro(NgColors c) => NgCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Let Hermes use this phone', style: NgType.heading.copyWith(color: c.text)),
        const SizedBox(height: 8),
        Text(
          'Hermes can read the screen, tap and type for you, and use your calendar, contacts, '
          'SMS/call drafts, alarms, location, notifications and clipboard: only while this is on, '
          'only for the categories you allow, and it asks before changing anything. It never reads '
          'or types passwords and never acts inside Ares.',
          style: NgType.body.copyWith(color: c.text2),
        ),
        const SizedBox(height: 12),
        Text(
          'On-device Hermes: works as is, nothing to install. It already includes the client-toolsets patch and the ares_phone plugin.\n'
          'Remote Hermes server: requires the client-toolsets patch and the ares_phone plugin on the server.',
          style: NgType.body.copyWith(color: c.text),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          key: const ValueKey('phone-use-remote-guide-link'),
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: _openGuide,
          icon: const Icon(Icons.menu_book_outlined, size: 18),
          label: const Text('How to set up phone use on a remote Hermes server'),
        ),
      ],
    ),
  );

  Widget _master(NgColors c, PhoneUseStatus status) => NgCard(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
    child: SwitchListTile(
      key: const ValueKey('phone-use-master'),
      title: const Text('Phone use'),
      subtitle: Text(
        status.settings.masterEnabled
            ? 'On. New chats can use the categories below.'
            : 'Off. Hermes cannot use this phone.',
      ),
      value: status.settings.masterEnabled,
      onChanged: _saving ? null : (v) => _save(status.settings.copyWith(masterEnabled: v)),
    ),
  );

  Widget _access(NgColors c, PhoneUseStatus s, Set<String> supported) {
    Widget row(String key, String title, bool ok, String okText, String fixText, VoidCallback fix) => NgRow(
      key: ValueKey(key),
      icon: ok ? Icons.check_circle_outline : Icons.error_outline,
      title: title,
      subtitle: ok ? okText : fixText,
      trailing: ok ? null : TextButton(onPressed: fix, child: const Text('Open')),
      onTap: ok ? null : fix,
    );
    final perms = s.permissions;
    return NgCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        children: [
          if (supported.contains(PhoneCategories.screenRead) ||
              supported.contains(PhoneCategories.screenControl))
            row(
              'phone-use-a11y',
              'Accessibility service',
              s.accessibilityEnabled,
              'On',
              'Needed to read and control the screen. Turn on "Ares phone use".',
              () => unawaited(
                _openAccessWithDisclosure(
                  s,
                  PhoneDisclosures.accessibility,
                  _platform.openAccessibilitySettings,
                ),
              ),
            ),
          if (supported.contains(PhoneCategories.notifications))
            row(
              'phone-use-notifications',
              'Notification access',
              s.notificationAccessEnabled,
              'On',
              'Optional: needed only to read notifications.',
              () => unawaited(
                _openAccessWithDisclosure(
                  s,
                  PhoneDisclosures.notifications,
                  _platform.openNotificationAccessSettings,
                ),
              ),
            ),
          if (supported.contains(PhoneCategories.calendar))
            row(
              'phone-use-calendar',
              'Calendar permission',
              perms['calendar'] == true,
              'Granted',
              'Optional: needed to read events.',
              () => unawaited(
                _openAccessWithDisclosure(
                  s,
                  PhoneDisclosures.calendar,
                  () => _platform.requestPermission('calendar'),
                ),
              ),
            ),
          if (supported.contains(PhoneCategories.contacts))
            row(
              'phone-use-contacts',
              'Contacts permission',
              perms['contacts'] == true,
              'Granted',
              'Optional: needed to search contacts.',
              () => unawaited(
                _openAccessWithDisclosure(
                  s,
                  PhoneDisclosures.contacts,
                  () => _platform.requestPermission('contacts'),
                ),
              ),
            ),
          if (supported.contains(PhoneCategories.location))
            row(
              'phone-use-location',
              'Location permission',
              perms['location'] == true,
              perms['locationFine'] == true ? 'Precise' : 'Approximate',
              'Optional: needed for location.',
              () => unawaited(
                _openAccessWithDisclosure(
                  s,
                  PhoneDisclosures.location,
                  () => _platform.requestPermission('location'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _categories(
    NgColors c,
    PhoneUseStatus status,
    List<String> visibleCategories,
  ) {
    final settings = status.settings;
    return NgCard(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Column(
        children: [
          for (final key in visibleCategories) ...[
            SwitchListTile(
              key: ValueKey('phone-use-cat-$key'),
              secondary: Icon(_labels[key]!.$3),
              title: Text(_labels[key]!.$1),
              subtitle: Text(_labels[key]!.$2),
              value: settings.enabled.contains(key),
              onChanged: _saving
                  ? null
                  : (v) => unawaited(_toggleCategory(status, key, v)),
            ),
            if (settings.enabled.contains(key) && PhoneCategories.withActions.contains(key))
              Padding(
                padding: const EdgeInsets.only(left: 56),
                child: CheckboxListTile(
                  key: ValueKey('phone-use-allow-$key'),
                  dense: true,
                  title: const Text('Allow without asking'),
                  value: settings.allowWithoutAsking.contains(key),
                  onChanged: _saving
                      ? null
                      : (v) => _save(settings.copyWith(
                            allowWithoutAsking: {...settings.allowWithoutAsking}
                              ..removeWhere((e) => e == key)
                              ..addAll(v == true ? {key} : const {}),
                          )),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _auditList(NgColors c) {
    if (_audit.isEmpty) {
      return NgCard(child: Text('No phone actions yet.', style: NgType.body.copyWith(color: c.text2)));
    }
    return NgCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        children: [
          for (final e in _audit)
            NgRow(
              icon: e['allowed'] == true ? Icons.check : Icons.block,
              title: '${e['tool']}',
              subtitle: [
                if (e['result'] != 'ok') '${e['result']}',
                if (e['target_package'] != null) '${e['target_package']}',
                _time(e['ts']),
              ].join(' · '),
            ),
        ],
      ),
    );
  }

  static String _time(Object? ts) {
    if (ts is! num) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(ts.toInt());
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}
