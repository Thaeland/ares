import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n/l10n.dart';
import '../../core/models/session.dart';
import '../../core/utils/activity_feed.dart';
import '../../core/utils/operational_activity_feed.dart';
import '../theme/nextgen_theme.dart';
import 'sessions_sidebar.dart';
import 'widgets.dart';

/// Operational work, not usage analytics. The shared session model owns all
/// physical I/O; this route only projects and refreshes that authority.
class NgActivityPage extends StatefulWidget {
  const NgActivityPage({
    super.key,
    required this.model,
    required this.onOpenSession,
    this.inbox = false,
  });

  final NgSessionsModel model;
  final ValueChanged<Session> onOpenSession;
  final bool inbox;

  @override
  State<NgActivityPage> createState() => _NgActivityPageState();
}

class _NgActivityPageState extends State<NgActivityPage>
    with WidgetsBindingObserver {
  Timer? _poll;
  bool _foreground = true;
  bool _routeWasCurrent = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.of(context)?.isCurrent ?? true;
    if (current && !_routeWasCurrent && _foreground) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    }
    _routeWasCurrent = current;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _refresh();
  }

  void _refresh() {
    if (!mounted ||
        widget.model.loading ||
        !_foreground ||
        (ModalRoute.of(context)?.isCurrent ?? true) == false) {
      return;
    }
    unawaited(widget.model.refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  void _open(ActivityItem item) {
    final session = widget.model.sessions
        .where((row) => row.id == item.sessionId)
        .firstOrNull;
    if (session == null) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    widget.onOpenSession(session);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.sharedL10n;
    final c = NgColors.of(context);
    return NgPage(
      title: widget.inbox ? l10n.inbox : l10n.activity,
      body: ListenableBuilder(
        listenable: widget.model,
        builder: (context, _) {
          final sessions = widget.model.sessions
              .where(widget.model.includesChat)
              .toList();
          DateTime? snapshotTime;
          for (final session in sessions) {
            final at = ngSessionTime(session);
            if (at != null &&
                (snapshotTime == null || at.isAfter(snapshotTime))) {
              snapshotTime = at;
            }
          }
          final feed = buildOperationalActivityFeed(
            journalFeed: const ActivityFeed(
              groups: [],
              blockedCount: 0,
              runningCount: 0,
            ),
            records: const [],
            sessions: sessions,
            now: snapshotTime ?? DateTime.now(),
            l10n: l10n,
            isPartial: widget.model.hasMore,
          );
          final error = widget.model.error;
          final showInitialLoading =
              widget.model.loading && feed.isEmpty && error == null;
          return RefreshIndicator(
            onRefresh: widget.model.refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      children: [
                        Text(
                          l10n.could_not_read_activity,
                          style: NgType.body.copyWith(color: c.danger),
                        ),
                        if (!feed.isEmpty)
                          Text(
                            l10n.offline_showing_the_last_known_activity,
                            style: NgType.bodySmall.copyWith(color: c.text3),
                          ),
                        Text(
                          error,
                          textAlign: TextAlign.center,
                          style: NgType.caption.copyWith(color: c.text3),
                        ),
                        TextButton(
                          onPressed: widget.model.loading
                              ? null
                              : widget.model.refresh,
                          child: Text(l10n.retry),
                        ),
                      ],
                    ),
                  ),
                if (showInitialLoading)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (feed.isEmpty && error == null)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      widget.inbox
                          ? l10n.inbox_is_clear
                          : l10n.activity_empty_title,
                      textAlign: TextAlign.center,
                      style: NgType.body.copyWith(color: c.text3),
                    ),
                  ),
                for (final group in feed.groups) ...[
                  NgSectionLabel(group.title(l10n)),
                  for (final item in group.items)
                    NgRow(
                      icon: switch (group.kind) {
                        ActivityGroupKind.needsYou => Icons.pan_tool_alt,
                        ActivityGroupKind.running => Icons.sync,
                        ActivityGroupKind.failed => Icons.error_outline,
                        ActivityGroupKind.completed =>
                          Icons.check_circle_outline,
                        ActivityGroupKind.unconfirmed => Icons.help_outline,
                        ActivityGroupKind.recentlyUpdated =>
                          Icons.chat_bubble_outline,
                      },
                      title: item.title?.trim().isNotEmpty == true
                          ? item.title!
                          : item.sessionId,
                      subtitle: item.statusLabel ?? item.label,
                      onTap: () => _open(item),
                    ),
                  if (group.overflow > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Text(
                        '+${group.overflow}',
                        style: NgType.caption.copyWith(color: c.text3),
                      ),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
