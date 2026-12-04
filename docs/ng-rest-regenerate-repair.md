# REST completed-reply regeneration parity

Base: `4094023808587952c02df6cc9e3aa94b5ab4926e`.

## Root cause and contract

The assistant bubble called `_retry()` for every connection. That is the dashboard/WS durable-rewind operation: `NgChatController.retryLast()` resolves a canonical row and submits truncation parameters. An API-only connection has no such RPC transport, so a completed saved reply's Retry sent nothing.

This is a real parity regression, not an obsolete fixture assertion. At `512ccbd3`, Classic `lib/core/screens/chat_screen.dart::_regenerateResponse` explicitly distinguishes dashboard replacement from REST ask-again: the latter appends a new turn without changing the current composer or staged attachments.

## Repair

`lib/nextgen/ui/chat_view.dart::_regenerateResponse` now handles the completed assistant bubble separately. Only REST-only, confirmed, closed replies can use the ask-again branch. It resolves the preceding non-steered user prompt in the captured controller, preserves its wire/display distinction and attachments, and calls the existing scoped send path. The current draft is not read, cleared or consumed. The reply must still belong to that controller, and running/pending prompts are refused.

Dashboard/WS retries, failed prompts and unconfirmed received output retain the existing strict retry path. No changes were made to core admission, recovery, WAL, durable-truncation or uncertain-replay policy. User-bubble retry and model-switch retry are unchanged.

## TDD and evidence

All Flutter commands use `env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...`.

- Initial current-base sample: two existing cron-follow-up retry tests failed at `submits == 1` (actual zero).
- New tests exercise completed REST replies both with and without saved row IDs. They require exactly one API request, the exact public prompt plus Android suffix, an unchanged newer draft, append rather than truncation, unchanged saved answer, and no dashboard-port probe.
- Initial RED: `build/rest-regenerate-repair/new-regressions-red.jsonl`, exit 1, both new cases failed on the missing submit.
- Final-byte mutation RED: revert only the assistant callback to `_retry()` while retaining the exact final test bytes. `final-test-bytes-mutation-red.jsonl`, exit 1. Restore the callback afterwards.
- Final GREEN: `final-green.jsonl`, exit 0, terminal success, four visible passes (two new cases and two existing cron cases).
- Whole-project `flutter analyze --no-pub --fatal-infos`: exit 0; `analysis.log`.
- Twelve-file compatibility comparison, independently parsed: exact base **47 passes / 139 errors**; repair **62 passes / 126 errors**. All reports have terminal events and no unfinished records. **13 existing cases recovered, two added cases passed, zero previously passing cases became nonpassing, zero new nonpassing names.** See `ng-rest-regenerate-repair-evidence.json` for source/report hashes, paths and exact recovered names.

The comparison command runs these complete files with `flutter test --no-pub -j1 --reporter json`: `chat_background_report_test.dart`, `classic_bubble_regenerate_test.dart`, `classic_failure_switch_retry_test.dart`, `client_held_lost_ack_test.dart`, `client_held_queue_uncertain_test.dart`, `client_held_queue_toolbar_test.dart`, `client_held_edit_race_test.dart`, `client_held_rest_refusal_test.dart`, `client_held_recovery_resume_test.dart`, `ng_rest_pane_isolation_test.dart`, `deployment_token_transport_test.dart`, `local_runtime_integration_test.dart`.

## Not acceptance

The compatibility batch is still RED; no tests were skipped, excluded from those files, or weakened. Most background-report cases still fail quiet-mode visibility/collapsed-state assertions, not Retry. Other remaining cases include recovery-v2/held-queue protocol and scheduling prerequisites, a composer overflow, and model-switch retry preconditions. They require separate repairs/classification. This checkpoint does not establish full Classic parity, native packaging, offline inference, physical-phone success or APK readiness. Nothing was pushed or released.
