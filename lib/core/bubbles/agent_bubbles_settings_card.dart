import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../nextgen/theme/nextgen_theme.dart';
import 'agent_bubbles_platform.dart';
import 'agent_bubbles_prefs.dart';

/// Settings card for Agent Bubbles.
///
/// Hidden completely on unsupported platforms (including iOS, which forbids
/// floating overlays over other apps).
class AgentBubblesSettingsCard extends StatefulWidget {
  const AgentBubblesSettingsCard({
    super.key,
    this.prefs,
    this.platform,
  });

  final AgentBubblesPrefs? prefs;
  final AgentBubblesPlatform? platform;

  @override
  State<AgentBubblesSettingsCard> createState() =>
      _AgentBubblesSettingsCardState();
}

class _AgentBubblesSettingsCardState extends State<AgentBubblesSettingsCard> {
  AgentBubblesPrefs get _prefs => widget.prefs ?? AgentBubblesPrefs.instance;
  AgentBubblesPlatform get _platform =>
      widget.platform ?? AgentBubblesPlatform.instance;

  AndroidBubblesStatus? _androidStatus;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (!_prefs.loaded) {
      unawaited(_prefs.load());
    }
    if (_isAndroid) {
      unawaited(_refreshAndroidStatus());
    }
  }

  Future<void> _refreshAndroidStatus() async {
    final status = await _platform.getAndroidStatus();
    if (mounted) setState(() => _androidStatus = status);
  }

  @override
  Widget build(BuildContext context) {
    if (!supportsAgentBubbles) return const SizedBox.shrink();
    final c = NgColors.of(context);
    return ListenableBuilder(
      listenable: _prefs,
      builder: (context, _) {
        final enabled = _prefs.enabled;
        final pinned = _prefs.pinnedAgents;
        final status = _androidStatus;
        return Card(
          key: const ValueKey('ng-agent-bubbles-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                key: const ValueKey('ng-agent-bubbles-toggle'),
                secondary: Icon(Icons.bubble_chart_outlined, color: c.accent),
                title: const Text('Agent bubbles'),
                subtitle: const Text(
                  'Show floating bubbles for pinned agents when Ares is '
                  'minimised. Click a bubble to open a quick chat popup over '
                  'other apps.',
                ),
                value: enabled,
                onChanged: (value) => unawaited(_prefs.setEnabled(value)),
              ),
              if (enabled) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pinned.isEmpty
                            ? 'No agents pinned yet. Pin agents from the '
                                'Agents menu to show them as bubbles.'
                            : 'Pinned bubbles (${pinned.length}/$maxPinnedAgentBubbles)',
                        style: TextStyle(fontSize: 12.5, color: c.text2),
                      ),
                      if (pinned.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final name in pinned)
                              InputChip(
                                key: ValueKey('ng-bubble-pin-$name'),
                                label: Text(
                                  name == 'default' ? 'Hermes' : name,
                                ),
                                onDeleted: () =>
                                    unawaited(_prefs.setPinned(name, false)),
                              ),
                          ],
                        ),
                      ],
                      if (_isAndroid && status != null) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                status.bubblesAllowed
                                    ? 'Android Bubbles are allowed for Ares.'
                                    : 'Allow Bubbles in Android notification '
                                        'settings so pinned agents can float '
                                        'over other apps.',
                                style: TextStyle(fontSize: 12, color: c.text3),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              key: const ValueKey(
                                'ng-agent-bubbles-android-settings',
                              ),
                              onPressed: () async {
                                await _platform.openAndroidBubbleSettings();
                                await _refreshAndroidStatus();
                              },
                              child: const Text('Bubble settings'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
