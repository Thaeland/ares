// Unassigned is a server membership projection, never an empty-project guess.
import 'package:flutter/material.dart';

import '../../core/l10n/l10n.dart';
import '../../core/models/projects_tree_overview.dart';
import '../../core/models/session.dart';
import '../../core/utils/session_sources.dart';
import '../../core/services/connection_mutation_barrier.dart';
import '../data/nextgen_gateway.dart';
import 'nextgen_scope.dart';
import 'sessions_sidebar.dart';
import 'widgets.dart';

class NgUnassignedPage extends StatelessWidget {
  const NgUnassignedPage({super.key, required this.onOpenSession});
  final ValueChanged<Session> onOpenSession;

  @override
  Widget build(BuildContext context) {
    final scope = NgScope.of(context);
    return _Browser(
      key: ObjectKey(scope.gateway),
      gateway: scope.gateway,
      onOpenSession: onOpenSession,
    );
  }
}

class _Browser extends StatefulWidget {
  const _Browser({
    super.key,
    required this.gateway,
    required this.onOpenSession,
  });
  final NextGenGateway gateway;
  final ValueChanged<Session> onOpenSession;
  @override
  State<_Browser> createState() => _BrowserState();
}

class _BrowserState extends State<_Browser> {
  List<Session> _sessions = [];
  Set<String> _claimed = {};
  String _query = '';
  Object? _error;
  bool _loading = true;
  bool _more = false;
  int _offset = 0;
  int _generation = 0;
  final _moving = <String>{};
  bool get _current =>
      mounted &&
      widget.gateway.draftAccountCurrent &&
      identical(NgScope.of(context).gateway, widget.gateway);

  @override
  void initState() {
    super.initState();
    ConnectionMutationBarrier.addListener(_authorityChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _authorityChanged() {
    if (!mounted || widget.gateway.draftAccountCurrent) return;
    _generation++;
    setState(() {
      _sessions = [];
      _more = false;
      _loading = false;
      _error = StateError('Connection changed. Reopen Unassigned chats.');
    });
  }

  @override
  void dispose() {
    ConnectionMutationBarrier.removeListener(_authorityChanged);
    _generation++;
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    if (!_current) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // As in the original Workspace: Home is not a filing; unknown claims
      // must show an explicit failure instead of misclassifying every chat.
      final tree = await widget.gateway
          .projects(NgScope.of(context).prefs)
          .repository
          .overview(refresh: true)
          .timeout(const Duration(seconds: 8));
      if (!_current || generation != _generation) return;
      final claimed = {
        for (final entry in tree.sessionProjects.entries)
          if (entry.value != ProjectsTreeOverview.noProjectId) entry.key,
      };
      final rows = more ? [..._sessions] : <Session>[];
      final known = rows.map((s) => s.id).toSet();
      var offset = more ? _offset : 0;
      var hasMore = false;
      // Bound each action, but preserve an honest continuation, including
      // when the first windows contain only filed or machine conversations.
      for (var page = 0; page < 10; page++) {
        if (!_current || generation != _generation) return;
        final result = await widget.gateway.sessionApi.getSessionsPage(
          offset: offset,
          limit: 100,
        );
        if (!_current || generation != _generation) return;
        offset += result.sessions.length;
        rows.addAll(result.sessions.where((s) => known.add(s.id)));
        hasMore = result.hasMore && result.sessions.isNotEmpty;
        if (!hasMore) break;
      }
      if (!_current || generation != _generation) return;
      setState(() {
        _sessions = rows;
        _claimed = claimed;
        _offset = offset;
        _more = hasMore;
      });
    } catch (error) {
      if (_current && generation == _generation) {
        setState(() {
          _error = error;
        });
      }
    } finally {
      if (_current && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _move(Session session) async {
    if (!_current || _moving.contains(session.id)) return;
    final gateway = widget.gateway;
    _moving.add(session.id);
    try {
      final picked = await ngMoveSessionToProject(context, session);
      if (picked == null ||
          !_current ||
          !identical(gateway, widget.gateway) ||
          !mounted) {
        return;
      }
      setState(() {
        _sessions.removeWhere((row) => row.id == session.id);
        _claimed.add(session.id);
      });
      ngToast(context, picked.name);
    } catch (error) {
      if (_current && identical(gateway, widget.gateway) && mounted) {
        ngToast(context, '$error');
      }
    } finally {
      _moving.remove(session.id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.sharedL10n;
    final query = _query.toLowerCase().trim();
    final rows =
        _sessions
            .where(
              (s) =>
                  !s.archived &&
                  !s.isUntitledCronShell &&
                  !isMachineSession(s) &&
                  !_claimed.contains(s.id) &&
                  (query.isEmpty ||
                      [
                        s.title,
                        s.preview,
                        s.id,
                        s.model,
                      ].any((v) => v.toLowerCase().contains(query))),
            )
            .toList()
          ..sort((a, b) => b.lastActive.compareTo(a.lastActive));
    return NgPage(
      title: l.unassigned_chats,
      actions: [
        IconButton(
          key: const Key('ng-unassigned-refresh'),
          onPressed: () => _load(),
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              key: const Key('ng-unassigned-search'),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: l.search,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('$_error', key: const Key('ng-unassigned-error')),
            ),
          if (!_loading && _error == null && rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(l.no_unassigned_chats),
            ),
          Expanded(
            child: ListView(
              children: [
                for (final session in rows)
                  NgRow(
                    icon: Icons.chat_bubble_outline,
                    title: ngSessionTitle(session),
                    subtitle: session.preview,
                    trailing: IconButton(
                      tooltip: context.sharedL10n.move_to_project,
                      onPressed: _moving.contains(session.id)
                          ? null
                          : () => _move(session),
                      icon: const Icon(Icons.folder_outlined),
                    ),
                    onTap: () {
                      if (!_current) return;
                      Navigator.of(context).popUntil((route) => route.isFirst);
                      widget.onOpenSession(session);
                    },
                  ),
                if (_more && _error == null)
                  TextButton(
                    key: const Key('ng-unassigned-more'),
                    onPressed: _loading ? null : () => _load(more: true),
                    child: Text(l.load_more),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
