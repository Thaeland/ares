import '../../core/services/turn_notification_service.dart';
import 'chat_controller.dart';
import 'nextgen_gateway.dart';

/// The foreground page and retained gateways consume the same queue. Claim
/// before refreshing credentials; re-check the exact socket request afterwards.
/// A missing request or a failed handoff leaves the action queued for redelivery.
Future<bool> answerQueuedNotificationApproval(
  NextGenGateway gateway,
  PendingNotificationApproval answer, {
  required bool Function() ownerIsCurrent,
  void Function()? onAnswered,
}) async {
  final authority = answer.authority;
  bool current() =>
      ownerIsCurrent() &&
      !gateway.isDisposed &&
      authority?.isCurrentFor(gateway.connection) == true &&
      isPendingNotificationApproval(answer);
  final request = gateway.openRequests[answer.requestId];
  bool matches() =>
      request != null &&
      request.method == 'approval' &&
      identical(gateway.openRequests[answer.requestId], request) &&
      (request.sessionId == answer.sessionId ||
          gateway.storedIdFor(request.sessionId ?? '') == answer.sessionId);
  if (!current() || !matches() || !claimNotificationApproval(answer)) {
    return false;
  }
  try {
    if (!await authority!.validate() || !current() || !matches()) return false;
    if (!request!.raw.respond({'choice': answer.choice})) return false;
    // Commit before forgetRequest publishes withdrawal and queue listeners run.
    completeNotificationApproval(answer);
    gateway.forgetRequest(answer.requestId);
    for (final chat in gateway.trackedChats) {
      if (chat is NgChatController) chat.forgetRequest(answer.requestId);
    }
    onAnswered?.call();
    return true;
  } catch (_) {
    // Keep the captured action for a later gateway update, never retarget it.
    return false;
  } finally {
    releaseNotificationApproval(answer);
    prunePendingNotificationApprovals();
  }
}
