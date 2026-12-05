import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/services/phone_use_platform.dart';
import '../theme/nextgen_theme.dart';
import 'phone_use_remote_guide.dart';
import 'widgets.dart';

/// Ares → Settings → Phone use.
///
/// Explains what phone use does, holds the master and per-category switches
/// (all off by default), links the Android permissions it needs, links the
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
  PhoneUsePlatform get _platform =>
      widget.platform ?? PhoneUsePlatform.instance;
  PhoneUseStatus? _status;
  List<Map<String, Object?>> _audit = const [];
  bool _saving = false;
  int _generation = 0;

  static const _labels = <String, (String, String, IconData)>{
    PhoneCategories.screenRead: (
      'Read the screen',
      'What is on screen and screenshots (needs the accessibility service)',
      Icons.visibility_outlined,
    ),
    PhoneCategories.screenControl: (
      'Control the screen',
      'Tap, type, swipe, scroll, back/home',
      Icons.touch_app_outlined,
    ),
    PhoneCategories.apps: (
      'Open apps and links',
      'Launch apps by name, open web links',
      Icons.apps_outlined,
    ),
    PhoneCategories.calendar: (
      'Calendar',
      'Read events; new events open in your calendar to save',
      Icons.event_outlined,
    ),
    PhoneCategories.contacts: (
      'Contacts',
      'Search names, numbers and emails',
      Icons.contacts_outlined,
    ),
    PhoneCategories.messaging: (
      'SMS and call drafts',
      'Opens a draft or the dialer; you press Send/Call',
      Icons.sms_outlined,
    ),
    PhoneCategories.alarms: (
      'Alarms and timers',
      'Opens the Clock app with the alarm or timer',
      Icons.alarm_outlined,
    ),
    PhoneCategories.location: (
      'Location',
      'Last known location (no GPS is switched on)',
      Icons.place_outlined,
    ),
    PhoneCategories.notifications: (
      'Notifications',
      'Read current notifications (needs notification access)',
      Icons.notifications_outlined,
    ),
    PhoneCategories.clipboard: (
      'Clipboard',
      'Read and copy text',
      Icons.content_paste_outlined,
    ),
  };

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
      audit = await _platform
          .audit(limit: 50)
          .catchError((_) => const <Map<String, Object?>>[]);
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _status = status;
      _audit = audit;
    });
  }

  Future<void> _save(PhoneUseSettings next) async {
    setState(() => _saving = true);
    try {
      final status = await _platform.saveSettings(next);
      if (!mounted) return;
      setState(() => _status = status);
      unawaited(_refresh());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save phone use settings.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _openGuide() => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const PhoneUseRemoteGuidePage()),
  );

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final status = _status;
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
                  if (!status.supported)
                    NgCard(
                      child: Text(
                        'Phone use is not available on this device or in this Ares build.',
                        style: NgType.body.copyWith(color: c.text2),
                      ),
                    )
                  else ...[
                    _master(c, status),
                    if (status.settings.masterEnabled) ...[
                      const SizedBox(height: 16),
                      NgSectionLabel('Android access'),
                      _access(c, status),
                      const SizedBox(height: 16),
                      NgSectionLabel('What Hermes may use'),
                      _categories(c, status.settings),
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
        Text(
          'Let Hermes use this phone',
          style: NgType.heading.copyWith(color: c.text),
        ),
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
          'On-device Hermes: works as is, nothing to install.\n'
          'Remote Hermes server: install the ares_phone plugin on the server first.',
          style: NgType.body.copyWith(color: c.text),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          key: const ValueKey('phone-use-remote-guide-link'),
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: _openGuide,
          icon: const Icon(Icons.menu_book_outlined, size: 18),
          label: const Text(
            'How to set up phone use on a remote Hermes server',
          ),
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
      onChanged: _saving
          ? null
          : (v) => _save(status.settings.copyWith(masterEnabled: v)),
    ),
  );

  Widget _access(NgColors c, PhoneUseStatus s) {
    Widget row(
      String key,
      String title,
      bool ok,
      String okText,
      String fixText,
      VoidCallback fix,
    ) => NgRow(
      key: ValueKey(key),
      icon: ok ? Icons.check_circle_outline : Icons.error_outline,
      title: title,
      subtitle: ok ? okText : fixText,
      trailing: ok
          ? null
          : TextButton(onPressed: fix, child: const Text('Open')),
      onTap: ok ? null : fix,
    );
    final perms = s.permissions;
    return NgCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        children: [
          row(
            'phone-use-a11y',
            'Accessibility service',
            s.accessibilityEnabled,
            'On',
            'Needed to read and control the screen. Turn on "Ares phone use".',
            () => _platform.openAccessibilitySettings(),
          ),
          row(
            'phone-use-notifications',
            'Notification access',
            s.notificationAccessEnabled,
            'On',
            'Optional: needed only to read notifications.',
            () => _platform.openNotificationAccessSettings(),
          ),
          row(
            'phone-use-calendar',
            'Calendar permission',
            perms['calendar'] == true,
            'Granted',
            'Optional: needed to read events.',
            () => _platform.requestPermission('calendar'),
          ),
          row(
            'phone-use-contacts',
            'Contacts permission',
            perms['contacts'] == true,
            'Granted',
            'Optional: needed to search contacts.',
            () => _platform.requestPermission('contacts'),
          ),
          row(
            'phone-use-location',
            'Location permission',
            perms['location'] == true,
            perms['locationFine'] == true ? 'Precise' : 'Approximate',
            'Optional: needed for location.',
            () => _platform.requestPermission('location'),
          ),
        ],
      ),
    );
  }

  Widget _categories(NgColors c, PhoneUseSettings settings) => NgCard(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
    child: Column(
      children: [
        for (final key in PhoneCategories.all) ...[
          SwitchListTile(
            key: ValueKey('phone-use-cat-$key'),
            secondary: Icon(_labels[key]!.$3),
            title: Text(_labels[key]!.$1),
            subtitle: Text(_labels[key]!.$2),
            value: settings.enabled.contains(key),
            onChanged: _saving
                ? null
                : (v) => _save(
                    settings.copyWith(
                      enabled: {...settings.enabled}
                        ..removeWhere((e) => e == key)
                        ..addAll(v ? {key} : const {}),
                      allowWithoutAsking: v
                          ? settings.allowWithoutAsking
                          : ({...settings.allowWithoutAsking}..remove(key)),
                    ),
                  ),
          ),
          if (settings.enabled.contains(key) &&
              PhoneCategories.withActions.contains(key))
            Padding(
              padding: const EdgeInsets.only(left: 56),
              child: CheckboxListTile(
                key: ValueKey('phone-use-allow-$key'),
                dense: true,
                title: const Text('Allow without asking'),
                value: settings.allowWithoutAsking.contains(key),
                onChanged: _saving
                    ? null
                    : (v) => _save(
                        settings.copyWith(
                          allowWithoutAsking: {...settings.allowWithoutAsking}
                            ..removeWhere((e) => e == key)
                            ..addAll(v == true ? {key} : const {}),
                        ),
                      ),
              ),
            ),
        ],
      ],
    ),
  );

  Widget _auditList(NgColors c) {
    if (_audit.isEmpty) {
      return NgCard(
        child: Text(
          'No phone actions yet.',
          style: NgType.body.copyWith(color: c.text2),
        ),
      );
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
