# REST older-history ownership-generation fence

## Outcome and scope

Verified the review finding against exact combined base
`224234c3cef84fbf968461a831904fb65f91f41d` in the isolated
`ares-ng-rest-older-read-fence` worktree, branch `fix/ng-rest-older-read-fence`.
The finding is execution-proven, not a speculative hardening patch.

Only production change: `NgChatController.loadOlder` captures the existing
`_restGeneration` before the physical older-page read and rejects a REST page if
that generation changed while awaiting it. This check runs before kanban source
observation, paging accounting, projection or retention prepend. It supplements,
not replaces, the existing disposed/account/session/window-count/shift guards.
No new lifecycle, source-adoption or retention state machine was added.

No previous REST worktree, parent integration-proof tree, frozen main tree or
sibling recovery/export tree was edited. No Antigravity/nested agents, provider/
configuration/dependency/native/emulator changes, publication, invented IDs,
body matching, skips or uncertain prompt replay were used. Fresh checkout
`flutter pub get --offline` completed with exit 0 and unchanged package files.

## Genuine adverse schedule and called path

Added `test/ng_rest_older_read_fence_test.dart`, reusing the unchanged public REST
transport fixture from `ng_rest_reply_retention_test.dart` without invoking its
`main`. Tests drive the real `NgChatController.loadOlder`, `ApiClient.getMessages`
and SSE client with injected HTTP byte streams; they are not a real-socket or
native-device claim. The older response uses the actual `{"data": [...]}` envelope.

The adverse test:

1. Loads 60 canonical rows and completes an actual SSE reply under session `a`.
2. Holds the real `/api/sessions/a/messages?…offset=60…` request; verifies
   `limit=60`, `order=latest`, authentication and that older loading is active.
3. Replaces `a`→`b`→`a`, loads a different 60-row window, and completes a new
   replacement-owner SSE reply. The old scope's success must not leak into it.
4. Releases the old-generation two-row older page. On base production, the first
   assertion at test line 62 fails: obsolete rows prepend before the captured
   replacement items. This is an assertion failure, not a fixture/load failure.
5. On final production, the replacement items and received reply keep exact
   identity; stale pagination does not close `hasOlder`. A fresh explicit retry
   again requests offset **60**, accepts the current-owner older page, preserves
   every replacement item/reply, and does not replay either prompt.

That repeated physical offset proves equal raw-window accounting (60 rows and
zero shift); the old session-string/count/shift guards cannot reject the ABA page.
A separate positive control accepts a held older page when ownership is unchanged,
so a blanket suppression of older history cannot satisfy the new tests.

Adjacent checks were inspected: account authority, disposal, stored session and
retention session were already checked after the await. Latest reads already use
issuance fencing, and REST callbacks already use send-generation ownership. The
unfenced older generation was the directly related gap; no broad rewrite followed.

## Policy preserved

Shared `RestChatReplyRetention` and its NextGen adapter are byte-for-byte unchanged
from the combined base, as are the existing 12 REST tests and 47 policy tests.
Public/finality/provenance rules, source identity, authoritative prefix corrections,
prior independent successes, pane-owned cancellation, held queues, prepared images,
Android wrappers, strict gateway rewind and completed REST ask-again semantics
are not replaced by this fix.

The existing SSE callback still supplies no canonical durable reply ID. Unknown-ID
received replies remain local to their controller/scope; unrelated newer numeric
rows or equal answer bodies do not prove adoption. This follow-up adds no inferred
canonical receipts or automatic convergence/replay.

## Reproducible verification

Every Flutter command used:

```text
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Tests used `--no-pub -j1 --reporter json`, separate stderr and per-command `.exit`
files. Shared-slot waiting was allowed to complete; no unrelated job was stopped.
Every run below has an actual terminal `done` event, zero unfinished tests and
zero skips. Hidden loading records are counted separately from visible passes.
No source edits occurred during a proof sequence. The new test bytes are identical
in base RED and final GREEN; final source hashes were checked after verification.

| Proof | Visible passes | Visible errors | Visible assertion failures | Hidden success | Exit |
|---|---:|---:|---:|---:|---:|
| Exact combined base, new older-read file | 1 | 0 | 1 | 1 | 1 |
| Final, same new older-read bytes | 2 | 0 | 0 | 1 | 0 |
| Exact base, selected existing SSE names | 9 | 0 | 0 | 1 | 0 |
| Final, same selected existing SSE names | 9 | 0 | 0 | 1 | 0 |
| Exact base, 15 complete regression files | 291 | 13 | 3 | 15 | 1 |
| Final, same 15 complete regression files | 291 | 13 | 3 | 15 | 1 |

Selected SSE expression: `verbose SSE retains|successful SSE survives`. This runs
all nine existing SSE order/retention cases, **not the full verbose file**. No
full-verbose GREEN claim is made. The complete-file regression comparison by
`(suite path, exact test name)` has **16 unchanged failed names, zero new failures
and zero unrelated recoveries**. Separately, the new adverse ABA failure is resolved.

Whole-project `flutter analyze --no-pub --fatal-infos`: **No issues found**, exit 0.
`dart format --output=none --set-exit-if-changed` and `git diff --check` passed.
The combined final command process `proc_49b13c7cd5c4` exits 0 because analysis is
last; `final-regressions.exit` correctly remains **1**. This is not broad-green,
full-suite, full Classic parity, APK readiness or physical-phone proof.

### Complete-file final counts

| File | Visible pass | Error | Assertion failure | Hidden success |
|---|---:|---:|---:|---:|
| `ng_rest_reply_retention_test.dart` | 12 | 0 | 0 | 1 |
| `rest_chat_reply_retention_test.dart` | 47 | 0 | 0 | 1 |
| `client_held_rest_refusal_test.dart` | 10 | 0 | 0 | 1 |
| `client_held_queue_uncertain_test.dart` | 6 | 0 | 0 | 1 |
| `ng_rest_pane_isolation_test.dart` | 4 | 0 | 0 | 1 |
| `prepared_image_recovery_test.dart` | 13 | 0 | 0 | 1 |
| `chat_background_report_test.dart` | 120 | 0 | 0 | 1 |
| `context_composer_spacing_test.dart` | 8 | 0 | 0 | 1 |
| `local_runtime_integration_test.dart` | 13 | 0 | 0 | 1 |
| `deployment_token_transport_test.dart` | 5 | 0 | 0 | 1 |
| `nextgen_legacy_rest_parity_test.dart` | 4 | 0 | 0 | 1 |
| `chat_history_request_start_test.dart` | 30 | 4 | 0 | 1 |
| `nextgen_long_chat_test.dart` | 10 | 9 | 3 | 1 |
| `ng_receipt_history_coordination_test.dart` | 4 | 0 | 0 | 1 |
| `chat_history_window_test.dart` | 5 | 0 | 0 | 1 |

The original REST 12 and shared-policy 47 pass in full. Required refusal/uncertainty,
pane isolation, image recovery, context spacing, runtime integration, token transport,
legacy REST parity and background-report tests pass in full. Relevant history/latest-
read/long-chat/receipt coordination/window tests were included rather than silently
excluded on encountering their unrelated RED.

### Exact unchanged failed names

These failures were reproduced on the exact combined base and left enabled and
unchanged. Reproduction is not a blanket classification as product defects; this
narrow pass did not reconcile their fixture/presentation/policy contracts.

- `test/chat_history_request_start_test.dart` — `READ actual NextGen reload failed oldFails=false`
- `test/chat_history_request_start_test.dart` — `READ actual held NextGen reload fenced by admission fails=false`
- `test/chat_history_request_start_test.dart` — `READ actual held NextGen reload fenced by close fails=false`
- `test/chat_history_request_start_test.dart` — `READ physical start accepts older success after newer failure oldFails=false`
- `test/nextgen_long_chat_test.dart` — `NextGen find should seek the matching reply, not the attached tool label`
- `test/nextgen_long_chat_test.dart` — `Paging across live growth a growth burst never re-fetches an offset`
- `test/nextgen_long_chat_test.dart` — `Paging across live growth a live turn does not re-insert its stored rows as older items`
- `test/nextgen_long_chat_test.dart` — `Paging across live growth a live turn growing the chat does not end pagination`
- `test/nextgen_long_chat_test.dart` — `Paging across live growth a turn longer than five pages adopts all its stored rows`
- `test/nextgen_long_chat_test.dart` — `Paging across live growth adoption during an in-flight page does not overshoot`
- `test/nextgen_long_chat_test.dart` — `Paging across live growth growth beside a tool-heavy turn loses no stored rows`
- `test/nextgen_long_chat_test.dart` — `Paging across live growth paging across a turn end skips no stored rows`
- `test/nextgen_long_chat_test.dart` — `history paging a latest page with nothing to show reaches back, a few pages at most`
- `test/nextgen_long_chat_test.dart` — `history paging keeps only so much of a huge tool output in memory`
- `test/nextgen_long_chat_test.dart` — `history paging opens on the latest page and pages back to the first prompt`
- `test/nextgen_long_chat_test.dart` — `history paging scrolling to the top of a long chat loads the page before`

## Evidence and prior mutation custody

Evidence: `build/rest-older-read-fence/`. `summarize.py` produces `summary.json`
with exact names, per-file/result/hidden counts, error events, exit codes, terminal
records, unfinished lists, base/final comparisons and source/artifact SHA-256 hashes.
`final-source.sha256` records verified proof inputs. The previous source-ID handover
and failed-prose finality mutation logs, stderr and exits were copied **read-only**
from the previous REST worktree into `prior-retention-mutations/` with unchanged
hashes. They remain evidence from the prior retention repair, not newly executed
mutations against this follow-up. The current new ABA test has direct combined-base
RED proof; no mutation is needed to manufacture its failure.

Principal source and proof hashes:

```text
0c7d6394efa60d36da5c54e54c95fd6c44de2a0d64e3bf1bc9fd2896a374ef32  lib/nextgen/data/chat_controller.dart
13cd183c48109a6521ad68bbfae62ff622c572b82014de385e4c5057c2840060  lib/core/utils/rest_chat_reply_retention.dart
3a0994a6a9c7338f1fed842cf1d705c07b424e891b2b1c45d4e5af5573a8b12b  lib/nextgen/data/rest_reply_retention.dart
ea4731b6ea83afa16ff9e465306bd0f48cf9098adbb73c7cf7497c8d082cbf39  test/ng_rest_older_read_fence_test.dart
dba15292f9cfa864fec68c8bfe7c2f78b1d19ff86544ab593985fe5ffd77f635  test/ng_rest_reply_retention_test.dart
fd791f24a01eb0605b09f070a9d560ca335163e28e3360ee743b7cb46224a0d9  test/rest_chat_reply_retention_test.dart
7d89dcb8fc49a898372cfe8030d0a4edc5d6c1af1beeec3997853ccfc4536485  test/chat_verbose_mode_test.dart
e014a41979874131d34b9d909d99afb931ab632a3b509571e3d43cae6c3bbf56  build/rest-older-read-fence/base-adverse.jsonl
f02e7f43a36f7b1c50879a6b16cd7b8acdd9f581a4010c7ab60c4f61b4279c46  build/rest-older-read-fence/final-adverse.jsonl
86bc79ab08bb3bf9c8fa624113c6a86b689ff3a753604af28af753325f0a9120  build/rest-older-read-fence/base-sse-selected.jsonl
98a15bf0e00e64b1004fed54ade4ba72ae5539362b506627de011cf308d2d2b3  build/rest-older-read-fence/final-sse-selected.jsonl
67f108a171786d774afce5a7d82d3a65802e93a46f044067e7579bf134841364  build/rest-older-read-fence/base-regressions.jsonl
42a9ceee4b78de89e68ea71b49e7961dd1ff51ca3088cd543a700aeb96add159  build/rest-older-read-fence/final-regressions.jsonl
0f4e4fc4e095933ef33d09a683e08a3d1fa1e11f6c2f3f76b476d3f67c23f1d4  build/rest-older-read-fence/final-analyze.stdout
1f7581781a8ccf6d901481645a3d6bff9830bb44e9b658a5459d28b508ce4aa8  build/rest-older-read-fence/prior-retention-mutations/mutation-no-handover.jsonl
73b6d878ee8120fe5b26cc33d2704de698808df386528f5b54ac0156226bef31  build/rest-older-read-fence/prior-retention-mutations/mutation-failure-finality.jsonl
```
