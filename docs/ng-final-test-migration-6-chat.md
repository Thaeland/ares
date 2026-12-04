# NextGen final test migration 6 — chat shard

Scope was restricted to the six assigned test files, the new
`test/support/ng_migration_d6_chat.dart`, and this report. Production and all
existing shared support were read-only. No Classic compatibility harness,
skip, ignore, exclusion, blanket deletion, or visibility-only replacement was
introduced.

## Executed subgroup checkpoint (final combined report supersedes counts)

The final mandated serial run is
`build/ng-final-migration-6/chat-all6-terminal.jsonl`. It loaded all six suites,
ran every visible test, recorded zero skips, and reached terminal
`{"success":false,"type":"done","time":32505}`. The false result consists
only of enabled, source-traced product assertions below; no suite-load,
fixture, timeout, plugin, socket-bind, or teardown error remains.

| File | Passed | Product RED | Skipped | Final disposition |
|---|---:|---:|---:|---|
| `chat_draft_lifecycle_test.dart` | 4 | 0 | 0 | GREEN |
| `chat_remote_submit_failure_test.dart` | 2 | 0 | 0 | GREEN |
| `chat_turn_notification_wiring_test.dart` | 14 | 8 | 0 | Executed; notification/approval REDs |
| `classic_failure_switch_retry_test.dart` | 10 | 1 | 0 | Executed; live `turn.error` recovery RED |
| `late_identity_stock_test.dart` | 3 | 4 | 0 | Executed; disclosure and retention REDs |
| `rest_run_approval_test.dart` | 26 | 5 | 0 | Executed; REST SSE approval REDs |
| **Total** | **59** | **18** | **0** | **77 visible tests, terminal done** |

The final wrapped analysis is
`build/ng-final-migration-6/chat-analysis-terminal.log`: all seven owned Dart
files, `No issues found! (ran in 3.2s)`. `git diff --check` is clean.

## Per-file equivalence and original-contract audit

### `chat_draft_lifecycle_test.dart`

All four tests mount real `NgChatView`/`NgChatController` owners. The original
held-hydration contract is not represented by an already-completed read:
`_HeldReloadPreferences` captures the physical snapshot returned by the real
`SharedPreferences.reload()` inside `ComposerDraftStore.read`, blocks it while
a newer mounted route edits and clears the shared lease, then releases the
stale snapshot. The test waits for that reload to return, proves the stale
owner cannot hydrate `Obsolete hydration`, proves durable state is null, and
then proves a later explicit edit by the old route legitimately reclaims the
lease. The remaining tests retain fresh-process local→stored alias recovery,
post-submit unsent draft preservation, one-submit wire count, and protection
against an older still-mounted route erasing a newer route's draft. Final 4/4.

### `chat_remote_submit_failure_test.dart`

The retired Classic composer-tile layout maps to NextGen's operational failed
`NgUserItem`: the exact prompt and three original attached drafts remain in
order with `attached` status, names and `@file` references, the UI pills retain
that order, and Retry is invoked rather than merely found. The tests assert no
automatic retry, exact two wire attempts, identical `submission_id`, and the
actual NextGen ref-before-prompt serialization. The accepted prompt remains
cleared after the terminal connection-loss error and its draft is absent. Final
2/2.

### `chat_turn_notification_wiring_test.dart`

The fixture mounts actual `NgMainPage(coldStart: false)`, waits for the real
resumed chat/runtime, drives real lifecycle callbacks, gateway request streams,
`nextGenNotificationAnswer`, and cached controllers. It retains foreground and
background completion, return-without-`cancelAll`, failed/interrupted outcome,
approval/clarify/sudo/secret privacy, withdrawal and same-frame stale-card
suppression, cold pre-mount and mounted exact answers, simultaneous backlog,
false/throw retention, cross-session and sibling-profile isolation, same-ID
authority ABA fencing, two cached-session settlement ownership, and disposal.

The original held-answer matrix is restored with a real
`NotificationApprovalAuthority.validate` gate and
`ConnectionMutationBarrier` epoch change. Both stale-result variants pass: the
old answer never acknowledges the reused ID and the fresh `deny` is delivered
once. Cold and mounted exact-answer tests also pass. The original two-session
listener case now uses two actual cached NextGen controllers and passes. Final
REDs are listed in NG6-NOTIFY below; they reached target behavior.

### `classic_failure_switch_retry_test.dart`

The historical filename remains, but all eleven cases mount production
`NgChatView`/`NgChatController` over a real loopback `/api/ws` JSON-RPC peer.
They retain detached/live failure inputs, the suggestion label, `config.set`
before exactly one truncating retry, durable row identity, first/later turn,
newer composer draft, cancel/no-send, disposal during held `config.set`,
assistant Retry with and without a durable row, and the two method-not-found
versus real-error `/background` outcomes. The recovery-v2/legacy branches were
duplicate Classic transports and converge on this one canonical NextGen wire.
The removed CR2 picker/drop ordering matrix maps exactly to the actual NextGen
tests in `nextgen_intake_race_test.dart`: `NR2 Attach picker (2 files) + drop
(picker-first) at 9 drafts give exactly 10` and the corresponding `drop-first`
case. Final 10 pass / 1 live recovery RED.

### `late_identity_stock_test.dart`

Canonical NextGen requires a `tool_id` at start, so the retired anonymous
Classic presentation identity maps to assertions that anonymous starts are
inert, explicit canonical IDs never steal each other, and an evicted known ID
cannot be resurrected. The saturation test also retains rejected evicted and
unknown completion-only frames, a valid retained-ID terminal update, and a
fresh start/completion admission. Tool input/output retains the independent
`ngStoredToolChars` cap. The hydration matrix now begins with a live tool,
opens its output, applies the durable history projection to that same
controller, checks correlation/data, and separately requires a new visit to
reset only disclosure. The text assertion sums every retained assistant item,
not merely the last item. Final 3 pass / 4 RED.

### `rest_run_approval_test.dart`

All non-widget contracts remain: exact canonical prompt ID and typed
generation, malformed fail-closed parsing, all four choices, exact lookup
instead of first prompt/clarify, missing/identityless/duplicate/malformed/
mismatch/revoked/read-failure no-POST behavior, stale/not-pending/invalid/
lost/bad acknowledgements with one request and no refreshed resend, legacy
projection, exact Bearer credential/path/body, and malformed-generation
no-downgrade. Five real REST `NextGenGateway` widget cases feed actual SSE bytes
and require the inline card, captured or preflight generation, explicit choice,
and one approval POST. The actual inline-card Back contract is explicit: Back
does not invent a denial; held preflight cannot produce a second response; a
failed preflight leaves the card for explicit Deny. Final 26 pass / 5 RED.

## Enabled product REDs and source traces

### NG6-NOTIFY — eight notification/approval safety regressions

1. Failed background turn: the failure-channel body contains `Remote failed`,
   but the title is `Roadmap`, not a failed title. `_turnFinished` passes the
   ordinary chat title to `showTurnFailed` (`main_page.dart:813-845`).
2. Interrupted background turn: expected one failed notification; actual zero.
   `_turnFinished` returns without posting at `main_page.dart:804-811`.
3. Approval privacy: actual body is `PRIVATE-DESCRIPTION-SENTINEL`.
   `_notifyRequest` forwards `input.body` or `input.command` directly at
   `main_page.dart:583-622`.
4. Secret privacy: title/body contains `PRIVATE-FIELD-SENTINEL
   PRIVATE-PROMPT-SENTINEL`; the same forwarding path is responsible. Clarify
   and sudo pass their no-private-data assertions.
5. Two actions queued before pumping: expected both answers; actual only
   `req-a`. The single `_pendingAnswer` is overwritten and `_answerPending`
   exits while busy (`main_page.dart:709-742`); completion does not drain its
   successor (`:768-770`).
6. A response callback returning false: the request is removed instead of
   remaining for retry. `_answerPending` ignores the boolean then
   unconditionally forgets it (`main_page.dart:758-767`).
7. A response callback throwing: `StateError('synthetic response failure')`
   escapes and retry attempts are 1, not 2. `_pendingAnswer` is cleared before
   callback invocation and `finally` only resets busy (`main_page.dart:758-770`).
8. Cross-session action: an answer naming `some-other-session` consumes the
   current chat's `req-12`. `_answerPending` checks request ID but never compares
   `answer.sessionId` to request/runtime (`main_page.dart:731-765`). Profile
   isolation and mutation-epoch ABA cases pass.

### NG6-FAILURE-1 — live `turn.error` drops structured recovery

The live-turn test reaches a `FailureRecoveryCard`, but `Switch to GPT-5 mini`
never appears. Detached `error` parsing and all other retry cases pass. The
controller's `error` branch parses `FailureSurface`
(`chat_controller.dart:2207-2214`), while `turn.error` at `:2240-2245` records
only the message and finishes. `_errorBar` therefore has no aligned recovery
surface (`chat_view.dart:3878-3899`).

### NG6-STOCK-1 — live-to-durable tool disclosure is lost

Both variants prove live output is expanded, then apply durable history with
the same canonical `tool_id`. Controller data contains
`summary\nOUTPUT_SENTINEL`, but the expanded view shows zero matches before any
remount. `_setRows` clears and recreates items (`chat_controller.dart:1339-1350`)
while `_ToolRow` stores disclosure only in local `_open`
(`chat_view.dart:5821-5844`).

### NG6-STOCK-2 — no inherited 1024-run cap

Observed `_runCount` is 1802, expected at most 1024. Live text/tool frames are
appended at `chat_controller.dart:2055-2124` with no transcript run trim. The
test also retains the evicted/unknown completion and fresh-admission contracts.

### NG6-STOCK-3 — no aggregate 1 MiB text cap

Observed retained assistant text is 1,500,067 code units, expected at most
1,048,576. The test aggregates every assistant item across interim scopes.
`message.delta` and interim handling append without a cap at
`chat_controller.dart:2055-2067`.

### NG6-REST-1 — REST approval frames are discarded before the controller

All five widget scenarios submit one REST completion and feed an
`approval.request` SSE frame; every case observes zero `Allow this command?`
cards. `_sendRest` registers token, reasoning, tool, done and error callbacks
but omits approval (`chat_controller.dart:3224-3274`). The transport supports
`onApproval` (`connection_manager.dart:2492-2505`) and dispatches parsed
approval frames at `:2610-2612`.

## Parent restoration of the remaining remote-submit audit gaps

After the six-file checkpoint above, two additional cases were added to
`chat_remote_submit_failure_test.dart`; the checkpoint table is not the final
current-source total. `remote-complete.jsonl` independently executes the full
four-case file: **3 visible successes, 1 enabled product error, 0 skipped,
1 hidden loading success, terminal `done.success=false`**. Fatal-infos analysis
of the file and amended chat helper is clean (`remote-complete-analysis.log`).

- `a refused composer send retains an editable prompt and all prepared drafts`
  uses actual share intake for three files, the actual NextGen composer Send
  button, and a refused production-controller submit. It retains the original
  editable prompt/draft restoration contract, not merely failed-row Retry.
  It observes an empty composer where `Editable after refusal` is required.
  The subsequent original chip order, no-auto-retry, explicit editing/resend,
  exact three-ref wire body, and accepted-send clearing assertions remain
  enabled. Trace: `NgChatView._send`, `chat_view.dart:2129-2148`, clears `_input`
  and `_drafts` before awaiting `chat.send`, without restoring them on refusal.
  Existing failed-row Retry coverage remains in its own passing case.
- `physical WebSocket loss after admission does not restore or replay the
  composer` passes against an actual loopback `NextGenGateway` and
  `StrictAuthorityGateway`: real connect/resume, one real `prompt.submit`,
  then physical TCP/WebSocket peer closure **without** a `turn.error` event.
  It checks disconnected connection state, retained user content, empty
  composer, absent persisted draft, and one wire submit. Thus the original
  transport-loss distinction is no longer represented only by an injected
  terminal error.

The final all-25 gate in `ng-final-test-migration-6.md` is authoritative for
current-source totals.

## Verification commands and constraints

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter analyze --no-pub test/chat_draft_lifecycle_test.dart test/chat_remote_submit_failure_test.dart test/chat_turn_notification_wiring_test.dart test/classic_failure_switch_retry_test.dart test/late_identity_stock_test.dart test/rest_run_approval_test.dart test/support/ng_migration_d6_chat.dart

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json --timeout 30s test/chat_draft_lifecycle_test.dart test/chat_remote_submit_failure_test.dart test/chat_turn_notification_wiring_test.dart test/classic_failure_switch_retry_test.dart test/late_identity_stock_test.dart test/rest_run_approval_test.dart
```

No unwrapped Flutter analyze/test, `pub get`, full suite, native build,
emulator, dependency/version operation, installed Hermes, other worktree,
production or other-group edit, staging, commit, reset, checkout, push, skip,
ignore, or exclusion was used.
