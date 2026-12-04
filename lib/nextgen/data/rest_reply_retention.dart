import 'dart:collection';

import '../../core/utils/rest_chat_reply_retention.dart';

/// Presentation bridge only: raw history and the shared Classic policy retain
/// authority. Local rows have object identity, never invented durable IDs or
/// text-based correspondence. Only received rows retain their presentation.
class NgRestReplyRetention<T> {
  RestChatReplyRetention? _policy;
  List<Map<String, dynamic>> rows = [];
  bool historyKnown = false;
  final _received = HashMap<Map<String, dynamic>, T>.identity();

  RestChatReplyRetention admit() =>
      RestChatReplyRetention.admit(rows, historyKnown: historyKnown);

  T? received(Map<String, dynamic> row) => _received[row];

  void complete(
    RestChatReplyRetention admission,
    List<Map<String, dynamic>> before,
    Map<Map<String, dynamic>, T> received,
  ) {
    _received.addAll(received);
    rows = [...before, ...received.keys];
    admission.complete(rows);
    _policy = admission;
    _prune();
  }

  List<Map<String, dynamic>> reconcile(List<Map<String, dynamic>> canonical) {
    historyKnown = true;
    rows = _policy?.reconcile(canonical) ?? canonical;
    _prune();
    return rows;
  }

  void prepend(List<Map<String, dynamic>> older) {
    rows = [...older, ...rows];
  }

  void _prune() {
    final retained = HashSet<Map<String, dynamic>>.identity()..addAll(rows);
    _received.removeWhere((row, _) => !retained.contains(row));
  }
}
