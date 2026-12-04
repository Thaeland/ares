import 'chat_conversation_projection.dart';

/// A successful SSE response is evidence even when a subsequent history GET
/// succeeds before persistence. A newer row is not evidence of correspondence;
/// retain the local transcript until an exact authoritative response ID matches.
class RestChatReplyRetention {
  final int? admissionFloor;
  final Set<int> _admissionIds;
  final Set<Map<String, dynamic>> _admissionRows;
  List<Map<String, dynamic>>? _completedRows;
  int? _completedReplyId;

  RestChatReplyRetention.admit(
    List<Map<String, dynamic>> history, {
    required bool historyKnown,
  }) : admissionFloor = historyKnown && history.every((row) => _id(row) != null)
           ? history.fold<int>(0, (floor, row) {
               final id = _id(row)!;
               return id > floor ? id : floor;
             })
           : null,
       _admissionIds = history.map(_id).whereType<int>().toSet(),
       _admissionRows = Set<Map<String, dynamic>>.identity()..addAll(history);

  static int? _id(Map<String, dynamic> row) =>
      int.tryParse(row['id']?.toString() ?? '');

  bool get hasRetainedReply => _completedRows != null;

  void complete(List<Map<String, dynamic>> rows) {
    _completedRows = List.of(rows);
    _completedReplyId = null;
    // Only this response's own durable ID can authorise handover. The current
    // SSE contract supplies no such ID, so its receipt stays route-local.
    final lastAssistant = rows.lastIndexWhere(
      (row) => row['role'] == 'assistant' || row['role'] == 'agent',
    );
    if (lastAssistant < 0) return;
    final reply = rows[lastAssistant];
    final id = _id(reply);
    if (id != null &&
        (admissionFloor == null || id > admissionFloor!) &&
        buildConversationDisplayItems(
          messages: [reply],
          received: true,
        ).isNotEmpty) {
      _completedReplyId = id;
    }
  }

  List<Map<String, dynamic>> reconcile(List<Map<String, dynamic>> canonical) {
    final retained = _completedRows;
    if (retained == null) return canonical;
    final replyId = _completedReplyId;
    if (replyId != null &&
        buildConversationDisplayItems(
          messages: canonical.where((row) => _id(row) == replyId).toList(),
        ).any((row) => row['role'] == 'assistant')) {
      _completedRows = null;
      _completedReplyId = null;
      return canonical;
    }
    // Older pages can be prepended by identity without replacing the streamed
    // tail. Unknown-floor histories are deliberately not text-deduplicated.
    final ids = retained.map(_id).whereType<int>().toList()..sort();
    // Retaining the received tail must not freeze already identified history.
    // Canonical corrections/metadata for the same durable source row win; this
    // is identity-based prefix refresh, not adoption of an unrelated new reply.
    final canonicalById = {
      for (final row in canonical)
        if (_admissionIds.contains(_id(row))) _id(row)!: row,
    };
    final reconciled = <Map<String, dynamic>>[
      if (ids.isNotEmpty)
        ...canonical.where((row) => _id(row) != null && _id(row)! < ids.first),
      for (final row in retained)
        _admissionRows.contains(row) ? canonicalById[_id(row)] ?? row : row,
    ];
    _admissionRows
      ..addAll(canonicalById.values)
      ..retainAll(reconciled);
    _completedRows = reconciled;
    return reconciled;
  }
}
