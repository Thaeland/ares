part of 'chat_controller.dart';

/// Read-only stock-owner export adapter. Saved and received rows remain
/// available for an explicit diagnostic export, but this projection never
/// constructs NextGen's visible timeline.
class _NgStockPresenter {
  final List<Map<String, dynamic>> olderRows = [];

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
        // Explicit exports retain the full public diagnostic projection,
        // independently of the current reading preference.
        verbose: true,
      );
}
