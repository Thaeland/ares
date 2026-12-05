part of 'chat_controller.dart';

/// Humble presentation adapter. No history correspondence, admission, terminal
/// reduction or text matching lives here. Only canonical rows keep row IDs.
class _NgStockPresenter {
  final Map<String, NgItem> _cache = {};
  final Set<String> _shown = {};
  final List<Map<String, dynamic>> olderRows = [];
  final Map<Object, NgUserItem> _submittedUsers = {};
  NgUserItem? _pendingUser;
  String? _pendingTurn;

  int canonicalCount(NormalGatewayChatSnapshot state) => {
    for (final row in [
      ...olderRows,
      ...state.historyPresentationRows,
      ...state.historyRows,
    ])
      if (row['id'] is int) row['id'],
  }.length;

  void adoptUser(String? turn, NgUserItem? item) {
    _pendingTurn = turn;
    _pendingUser = item;
  }

  List<Map<String, dynamic>> canonicalRows(NormalGatewayChatSnapshot state) {
    final canonicalById = <int, Map<String, dynamic>>{};
    final anonymous = <Map<String, dynamic>>[];
    for (final row in [
      ...olderRows,
      ...state.historyPresentationRows,
      ...state.historyRows,
    ]) {
      final id = row['id'];
      if (id is int) {
        canonicalById[id] = row;
      } else if (state.historyRows.contains(row)) {
        anonymous.add(row);
      }
    }
    final ids = canonicalById.keys.toList()..sort();
    return [for (final id in ids) canonicalById[id]!, ...anonymous];
  }

  // Share the publication veto with export. Raw owner/history facts are intact.
  List<Map<String, dynamic>> publishedRows(List<Map<String, dynamic>> rows) =>
      rows
          .where((row) => row['role'] != 'assistant' || row['partial'] != true)
          .toList();

  List<ChatDisplaySection> exportSections(NormalGatewayChatSnapshot state) =>
      buildNormalChatDisplaySections(
        canonicalRows: publishedRows(canonicalRows(state)),
        receivedRows: state.displayRows,
        receivedTools: state.tools,
        receivedTimeline: state.timeline,
        receivedOutcomes: state.receivedOutcomes,
        // Classic explicitly exports the full public diagnostic projection,
        // independently of the current quiet/verbose reading preference.
        verbose: true,
      );

  void present(NgChatController controller, NormalGatewayChatSnapshot state) {
    final canonical = canonicalRows(state);
    final projected = <NgItem>[];
    final rowCounters = <String, int>{};
    String keyFor(Map<String, dynamic> row, String prefix, String source) {
      final identity =
          row['_timeline_id'] ??
          row['_normal_projection_id'] ??
          row['id'] ??
          identityHashCode(row);
      final base = 'stock:$source:$identity:$prefix';
      final ordinal = rowCounters.update(base, (n) => n + 1, ifAbsent: () => 0);
      return '$base:$ordinal';
    }

    projected.addAll(
      controller._itemsFrom(
        publishedRows(canonical),
        keyFor: (row, prefix) => keyFor(row, prefix, 'canonical'),
      ),
    );
    final sections = buildNormalChatDisplaySections(
      canonicalRows: const [],
      receivedRows: state.displayRows,
      receivedTools: state.tools,
      receivedTimeline: state.timeline,
      receivedOutcomes: state.receivedOutcomes,
      verbose: true,
    );
    final lastUserScope = state.displayRows
        .where((row) => row['role'] == 'user')
        .lastOrNull?['_normal_projection_id'];
    final runScopes = {
      for (final run in state.timeline.runs) run.id: run.scope,
    };
    final toolScopes = Map<Object, Object>.identity();
    for (final run in state.timeline.runs) {
      if (run.activity != null) toolScopes[run.activity!] = run.scope;
    }
    ReceivedScopeOutcome? outcomeForScope(Object? scope) {
      if (scope == null) return null;
      for (final fact in state.receivedOutcomes) {
        if (fact.scopes.contains(scope)) return fact;
      }
      return null;
    }

    for (final section in sections) {
      for (final value in section.items) {
        final identity = chatDisplayItemIdentity(value);
        final key = 'stock:received:$identity';
        final outcome = section.outcomes[identity];
        if (value is Map<String, dynamic>) {
          final scope = value['_normal_projection_id'];
          final scopeOutcome = outcomeForScope(scope) ?? outcome;
          final row = <String, dynamic>{
            ...value,
            // A received projection cannot acquire a canonical rewind target.
            'id': null,
            if (value.containsKey('_display_content'))
              'display_content': value['_display_content'],
          };
          final next = controller._itemsFrom([
            row,
          ], keyFor: (_, prefix) => '$key:$prefix');
          for (var item in next) {
            if (item is NgUserItem && scope != null) {
              if (_pendingTurn == state.turnId &&
                  scope == lastUserScope &&
                  _pendingUser != null) {
                _submittedUsers[scope] = _pendingUser!;
              }
              item = _submittedUsers[scope] ?? item;
              item.pending = !state.wireEmitted && state.hasActiveTurn;
            }
            if (item is NgAssistantItem) {
              item.open = state.hasActiveTurn && scopeOutcome == null;
              item.receivedOutcome = scopeOutcome?.outcome;
              item.receivedUnconfirmed = true;
              item.quietVisible = buildConversationDisplayItems(
                messages: [value],
                received: true,
              ).isNotEmpty;
            }
            projected.add(item);
          }
        } else if (value is ChatReasoningItem) {
          final scopeOutcome = outcomeForScope(runScopes[value.id]) ?? outcome;
          projected.add(
            NgAssistantItem(key, open: false)
              ..reasoning = value.text
              ..receivedOutcome = scopeOutcome?.outcome
              ..receivedUnconfirmed = true
              ..quietVisible = false,
          );
        } else if (value is ChatToolActivityGroup) {
          var groupOutcome = outcome;
          if (groupOutcome == null) {
            for (final activity in value.activities) {
              groupOutcome = outcomeForScope(toolScopes[activity]);
              if (groupOutcome != null) break;
            }
          }
          final item = NgAssistantItem(key, open: false)
            ..receivedOutcome = groupOutcome?.outcome
            ..receivedUnconfirmed = true
            ..quietVisible = false;
          for (final activity in value.activities) {
            final diagnostic =
                state.toolDiagnostics[activity.identity] ?? const {};
            item.tools.add(
              NgTool(
                id: activity.toolId ?? activity.identity,
                name: activity.name,
                running: !activity.isTerminal && groupOutcome == null,
                detail: activity.detail,
                durationSeconds: activity.durationSeconds,
                failed: activity.isFailed,
                startedAt: activity.startedAt,
                finishedAt: activity.isTerminal
                    ? activity.lastActivityAt
                    : null,
                input: diagnostic['input'] as String?,
                output: diagnostic['output'] as String?,
                summary: diagnostic['summary'] as String?,
              )..deliveredFiles = activity.deliveredFiles,
            );
          }
          projected.add(item);
        }
      }
    }
    // Preserve object identity for uncorrelated received scopes across later
    // turns. Equal text in canonical history never adopts these objects.
    final stable = <NgItem>[];
    for (final item in projected) {
      final old = _cache[item.key];
      if (old is NgAssistantItem && item is NgAssistantItem) {
        old.text = item.text;
        old.reasoning = item.reasoning;
        old.model = item.model;
        old.quietVisible = item.quietVisible;
        old.open = item.open;
        old.time = item.time;
        old.timeSource = item.timeSource;
        old.receivedOutcome = item.receivedOutcome;
        old.receivedUnconfirmed = item.receivedUnconfirmed;
        old.tools
          ..clear()
          ..addAll(item.tools);
        stable.add(old);
      } else {
        _cache[item.key] = item;
        stable.add(item);
      }
    }
    final extras = controller.items
        .where(
          (item) =>
              !_shown.contains(item.key) && !identical(item, _pendingUser),
        )
        .toList();
    _shown
      ..clear()
      ..addAll(stable.map((item) => item.key));
    _cache.removeWhere((key, _) => !_shown.contains(key));
    controller.items
      ..clear()
      ..addAll(stable)
      ..addAll(extras);
    controller.kanban.observeHistoryRows(canonical);
  }
}
