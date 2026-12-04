# NextGen notification approval handoff

## Root cause and operational contract

The root captured `NotificationApprovalAuthority` correctly, but dispatched into
`nextGenNotificationAnswer`, a single `ValueNotifier` slot. `NgMainPage` then
cleared that slot before delivery and kept one more page-local pending slot.
Rapid actions could overwrite each other at either boundary. Retained gateways
also cleared the signal before validation/dispatch. The retained core
`pendingNotificationApprovals` queue was consequently never populated by the
NextGen root; ROOT37's real-root fixture correctly exposed the missing handoff.

There is now one authoritative pending list: `pendingNotificationApprovals`.
`nextGenNotificationAnswer` remains only a compatibility head projection onto
that list, not another mailbox. Production consumers never clear that view.

- The root uses its stable State identity as capture owner. Repeated native
  deliveries deduplicate by exact owner/account/mutation + session/request.
- The immutable normalized profile is captured with authority, not selected
  from whichever profile is active later. Explicit conflicting profiles fail
  admission; missing legacy profile hints cannot override the captured profile.
- Each action is a real NextGen handoff. Both foreground and retained gateways
  use `answerQueuedNotificationApproval`; retained request redelivery retries
  matching handoffs too. Navigation/resume follows the queue head, not the most
  recent action. Other ready requests may answer independently.
- Consumers claim before credential refresh, then check owner, live gateway,
  queue membership/deadline, account/profile/mutation authority, immutable raw
  request identity, request kind (`approval`) and runtime/stored session mapping
  again after the await. A reused id alone is never a target.
- The boolean socket dispatch result is authoritative. Only `respond == true`
  acknowledges an answer. Missing requests, refusals, exceptions and changed
  request identity retain the exact action for later delivery; stale authority
  is pruned rather than retargeted. Claims release in `finally`.
- Successful dispatch and authoritative server settlement are terminal for
  that capture/session/request. Tombstones prevent repeated native delivery
  from answering twice. Mutation or owner teardown retires stale tombstones.
- A 30-second deadline withdraws missing handoffs without answering. Duplicate
  deliveries do not extend it. Expiry timers run only while consumers listen,
  cancel when the last consumer leaves, and retain original deadlines across
  listener replacement; synchronous dispatch also checks the deadline.
- Server withdrawal removes only matching connection authority/session/request
  entries, including requests remembered across a dropped socket. A dropped
  socket alone is not settlement. Root mutation pruning remains the existing
  observer path, including fault isolation for unrelated saved accounts.

No Classic UI, alternate approval store, native code, dependency/version change,
or fake mirrored queue entries were added.

## Tests and RED → GREEN evidence

All Flutter commands used:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Tests used `-j 1 --reporter json` (later runs also `--no-pub`). Counts below are
parsed visible `testDone` records; hidden loading records are excluded. Every
reported successful batch has a terminal `done.success: true`, with no skips.

1. **Original ROOT37 RED:** unchanged
   `test/connection_mutation_observer_root_test.dart`: 2 visible errors, 1 hidden
   load, `done.success: false`. Both failed while waiting for the real queued B.
   Log: `ng-queue-root-red.json` in the Hermes scratch directory.
2. **New queue regressions RED:** initial 9-case queue test batch: 7 visible
   passes, 2 failures, 1 hidden load, `done.success: false`. The failures proved
   that a refused socket dispatch was incorrectly acknowledged and that server
   withdrawal did not retire a pending handoff. Log: `ng-queue-new-red.json`.
3. **Final focused GREEN:** 113 visible passes, 9 hidden loads, no skips,
   `done.success: true`, exit 0. Log: `ng-queue-final-green.json`.

   | File | Visible passes |
   | --- | ---: |
   | `nextgen_notification_approval_queue_test.dart` | 13 |
   | `nextgen_notification_approval_root_test.dart` | 1 |
   | `connection_mutation_observer_root_test.dart` | 2 |
   | `notification_approval_authority_test.dart` | 12 |
   | `turn_notification_service_test.dart` | 36 |
   | `nextgen_brand_test.dart` | 21 |
   | `nextgen_catch_up_test.dart` | 11 |
   | `application_root_navigation_authority_test.dart` | 14 |
   | `server_profile_nextgen_turn_preservation_regression_test.dart` | 3 |

4. **Mounted approval-specific GREEN:** `chat_turn_notification_wiring_test.dart`
   filtered with `--name 'notification approval|notification response|queued notification|held stale answer|throw while answering|same endpoint sibling'`:
   8 visible passes, 1 hidden load, no skips, `done.success: true`, exit 0.
   Log: `ng-queue-chat-green.json`.
5. **Analysis:** `flutter analyze --no-pub --fatal-infos` on the 8 changed
   production Dart files and 3 changed/added test files: no issues, exit 0.
   `dart format` and `git diff --check` also passed.

The loopback root test delivers two real native notification actions through
`notificationResponseHandler`, observes the shared entries remain pending,
waits for an actual wrong-session request in NextGen's gateway and proves it
receives no answer, then observes the two exact JSON-RPC replies and individual
queue acknowledgement. Repeating a completed native action produces no replay.
Unit regressions additionally cover concurrent claimants, delayed delivery,
refused dispatch, session/kind/raw-request replacement, stale owner and newer
owner with reused ids, profile conflict, mutation, withdrawal during refresh,
and expiry.

### Fixture/predicate decisions

ROOT37 and its existing alias to `NgD1MutationObserverRootFixture` are unchanged.
Its queued B is now an actual NextGen handoff, not a Classic-only marker. Its
observer-fault, unrelated-account preservation, reset and authority assertions
remain intact; neither test was weakened.

Two existing held-stale-answer tests unconditionally redelivered the fresh raw
request *after* its action could already complete, then expected that newly
manufactured raw request to disappear. That is not a valid queue-acknowledgement
contract: automatic replay is forbidden. They now first assert the exact fresh
answer, empty queue and empty gateway, then redeliver and assert **no second
answer and no queued replay**. The stale true/false result and reused-authority
intent are preserved, with an explicit stronger no-double-answer check.

## Broader existing failures (not claimed green)

A separate 5-file related batch was executed against restored base production
and then against this repair (production diff was reapplied immediately):

- Base: 35 visible tests, 20 successes, 15 errors, 5 hidden loads,
  `done.success: false` (`ng-queue-related-baseline.json`).
- Repair: 35 visible tests, 24 successes, 11 errors, 5 hidden loads,
  `done.success: false` (`ng-queue-related-final.json`).

All 11 remaining failures also occur on base production. They are enabled and
were not suppressed or weakened:

- `server_profile_notification_routing_regression_test.dart`: 3 body-tap / cold
  relaunch / Windows-origin profile-navigation failures.
- `chat_turn_notification_wiring_test.dart`: 4 failure/interruption notification
  and background approval/secret redaction failures (not approval handoff).
- `mobile_push_root_routing_test.dart`: 1 cold/warm push-navigation failure.
- `recovery_owner_root_teardown_test.dart`: 2 same-value root-replacement failures.
- `windows_toast_navigation_test.dart`: 1 initial-ticket sibling-selection failure.

The four base failures repaired in this batch are multi-action delivery,
refused dispatch, thrown dispatch and wrong-session approval handling. No
full-suite, emulator, device, native build, publication or installed-Hermes gate
was run. Combined integration/final gates remain with the parent worker.
