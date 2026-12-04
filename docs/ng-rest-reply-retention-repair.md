# NextGen REST/SSE reply retention repair

## Disposition and scope

Bounded repair on exact base `0c74600b42e0e28490f3c9b6cc771afcbc1b7327`, branch
`fix/ng-rest-reply-retention`, isolated worktree `ares-ng-rest-reply-retention`.
The eight enabled REST/SSE presentation failures are recovered without editing
`test/chat_verbose_mode_test.dart`. This is **not** a broad-green, full Classic-parity,
APK, native/runtime inference, emulator or physical-phone result.

No Antigravity/nested agents, frozen parent-tree edits, WS fixture/presenter/UI edits,
provider/configuration/default/fallback changes, dependency/version changes, native
changes, uncertain replay, skips or publication were used. `flutter pub get --offline`
completed successfully on this fresh checkout; package files are unchanged.

## Source-backed contract and implementation

The shared helper is actually `lib/core/utils/rest_chat_reply_retention.dart`, not
`lib/core/services/rest_chat_reply_retention.dart`.

Classic `512ccbd3:lib/core/screens/chat_screen.dart:7955–7961` admits the shared policy
against known source rows; `8077–8079` completes it only after successful SSE completion;
`12292–12294` reconciles raw canonical history through that policy. Those exact source
excerpts are saved in `build/rest-reply-retention-repair/classic-retention-audit.txt`.

- Added a small `NgRestReplyRetention<T>` presentation bridge to that **existing**
  policy. It associates only received source-envelope identity with local presentation
  objects. It never invents durable IDs, matches answer text, manufactures canonical
  receipts, freezes the entire projected transcript, or implements a second finality/
  retention reducer. Only successful completion replaces the active retention policy;
  a refused/failed later send leaves previous successes independent and intact.
- `_setRows` reconciles raw sources, then reprojects contiguous canonical rows through
  the existing history projection. Only locally received rows reuse their actual
  items/tools. Thus refresh preserves text/tool/text order, true tool ID, status,
  timestamps and quiet final-prose selection. Canonical metadata/raw rows are not
  rewritten or reduced to controller text strings. Active-turn items are scoped to
  the one in-flight send; they are not a global saved-list freeze.
- The shared policy now accepts canonical corrections to source-identical admitted
  durable prefix rows while retaining the unmatched received tail. Exact current
  durable response ID plus the existing public/finality predicate still retires the
  receipt and hands over the **whole** authoritative history, including newer turns.
  Nonfinal/failed/partial/commentary/wrong-ID history cannot do that. The original
  47 shared-policy tests remain unchanged and pass.
- Account authority, session identity, per-controller send generation and latest-read
  issuance fence REST callbacks/reads. Session replacement resets this bridge;
  A→B→A cannot revive the old generation. Cancellation/disposal revoke that send's
  callbacks and retain only independent completed successes. Pane-owned streaming
  clients remain pane-owned; no shared API/client lifetime was changed.
- Successful prose selection uses the shared public-content predicate. No composer,
  held-prompt settlement/durable queue, Android wrapper, prepared-image policy,
  gateway rewind or REST completed-reply ask-again behavior was replaced.

### Actual callback contract, not an assumed socket-success signal

At this base, `GatewayChatClient.sendMessageStreaming` already has a one-terminal-
callback guard (`connection_manager.dart:2532–2536`) and chooses `onError` **or**
`onDone` only after body cancellation/join (`2681–2693`). A stop frame is provisional;
error after stop or EOF without positive completion is failure. This client source
was audited and is unchanged, with excerpts in `client-callback-audit.txt`.
The adapter also guards settlement locally; it never promotes prose on failed or
interrupted transport. New adverse tests send real SSE bytes, including stop→error→
[DONE] and bare EOF, rather than simulating a success callback.

### Explicit provenance limitation

The current REST/SSE callback API provides **no canonical durable response ID**.
An unidentified completed SSE reply therefore remains route/controller-local until
that scope is replaced/disposed. A newer numeric row, equal body, HTTP 200 or typed
unrelated final is **not** proof that history supersedes it. This conservative Classic
rule is intentionally retained, not silently relaxed. The exact-ID handover/newer-
history test is a **shared-policy input test**, not evidence that the current SSE
wire can supply such an ID. Fresh authoritative prefix corrections and replacement-
session history do win at the actual controller boundary. Automatic convergence of
an unidentified SSE reply to a different canonical tail remains unprovable under
this API; adding such inference is outside this repair.

## Verification and evidence custody

All Flutter commands used:

```text
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Tests used `--no-pub -j1 --reporter json`, separate stderr and `.exit` files, actual
process termination and terminal `done` events. All reported runs have **zero skipped
and zero unfinished tests**. Hidden loading events are counted separately, not as
visible passes. Source inputs were not edited during any individual proof run;
`final-source.sha256` was checked before and after the final sequence. Temporary
mutations/base restoration were reversed between, never during, proof runs.

### Selected-name proof versus complete-file RED

The selected expression was `verbose SSE retains|successful SSE survives`. It selects
nine tests: the eight owned failing names and the already-passing `typed-unrelated`
case. It does **not** establish that the full verbose file is green.

| Run | Visible pass | Visible error/failure | Hidden success | Exit |
|---|---:|---:|---:|---:|
| Exact base, selected SSE names | 1 | 8 errors | 1 | 1 |
| Final, same selected SSE names | 9 | 0 | 1 | 0 |
| Exact base, 11 complete regression files | 240 | 41 errors | 11 | 1 |
| Final, same 11 files + new REST file | 260 | 33 errors | 12 | 1 |
| Final-byte new REST tests on exact-base tracked production | 1 | 11 assertion failures | 1 | 1 |
| Final-byte no-handover mutation, selected new test | 0 | 1 assertion failure | 1 | 1 |
| Final-byte failed-prose-promotion mutation, selected new tests | 0 | 2 assertion failures | 1 | 1 |

The new REST file passes **12/12** on final production bytes. Its one base-passing
exact-ID policy test fails when handover is disabled, and the failure-finality tests
fail directly at quiet visibility when failed prose is promoted. The other eleven
new tests genuinely fail on exact-base production, with final test bytes; none are
compile-load failures. Original-name comparison by `(suite path, exact test name)`:
**eight resolved, 33 remaining, zero new failed names**. The twelve added passes
are not counted as original-name recoveries.

Whole-project `flutter analyze --no-pub --fatal-infos`: **No issues found**, exit 0.
`git diff --check` also passed. The final complete-file regression command still
exits **1**, as required by the preserved enabled unrelated RED cases.

### Preserved intermediate RED, not final proof

`iteration.jsonl` (exit 1) contained 45 visible passes, nine errors and one assertion
failure in a **selected-name** run across three files. The new fixture initially
returned a bare JSON list, whereas actual `ApiClient.getMessages:1957–1959` requires
`{"data": [...]}`. Initial `open()` caught that load exception, and the ordering
assertion consequently saw no saved prefix. Corrected only this new isolated
fixture's HTTP response shape, not existing assertions or production API behavior.
The fixture, tests and all earlier evidence remain available. `iteration-2.jsonl`
then passed 58 selected/complete tests before the additional session-rebound test.

`checkpoint-final-regressions.jsonl` had the same 260/33 classification, but the
associated fatal-infos analysis reported four style diagnostics. Fixed braces and
null-aware collection style, reran the final-byte exact-base new tests and the full
final sequence. Neither intermediate run is substituted for the final proof.

### Complete-file final counts

| File | Visible pass | Visible error | Hidden success |
|---|---:|---:|---:|
| `chat_verbose_mode_test.dart` | 18 | 33 | 1 |
| `client_held_rest_refusal_test.dart` | 10 | 0 | 1 |
| `client_held_queue_uncertain_test.dart` | 6 | 0 | 1 |
| `ng_rest_pane_isolation_test.dart` | 4 | 0 | 1 |
| `prepared_image_recovery_test.dart` | 13 | 0 | 1 |
| `chat_background_report_test.dart` | 120 | 0 | 1 |
| `context_composer_spacing_test.dart` | 8 | 0 | 1 |
| `local_runtime_integration_test.dart` | 13 | 0 | 1 |
| `deployment_token_transport_test.dart` | 5 | 0 | 1 |
| `nextgen_legacy_rest_parity_test.dart` | 4 | 0 | 1 |
| `rest_chat_reply_retention_test.dart` | 47 | 0 | 1 |
| `ng_rest_reply_retention_test.dart` | 12 | 0 | 1 |

All listed complete files were passed explicitly on the command line. This includes
held REST refusal, held uncertainty, pane isolation, prepared images, background
reports, composer spacing, local runtime integration, deployment tokens and legacy
REST parity. No all-project test-suite run or APK proof is claimed.

## Exact recovered original names

- `test/chat_verbose_mode_test.dart` — `successful SSE survives commentary history and a rejected later send`
- `test/chat_verbose_mode_test.dart` — `successful SSE survives empty history and a rejected later send`
- `test/chat_verbose_mode_test.dart` — `successful SSE survives failed history and a rejected later send`
- `test/chat_verbose_mode_test.dart` — `successful SSE survives partial history and a rejected later send`
- `test/chat_verbose_mode_test.dart` — `successful SSE survives previous history and a rejected later send`
- `test/chat_verbose_mode_test.dart` — `successful SSE survives untyped history and a rejected later send`
- `test/chat_verbose_mode_test.dart` — `successful SSE survives user-only history and a rejected later send`
- `test/chat_verbose_mode_test.dart` — `verbose SSE retains text-tool-text source order through stale success and refresh`

## Exact remaining original failed names

These names reproduce on the exact base and remain enabled and unchanged. They
are not blanket-classified as product defects: the earlier transcript report
identifies a stock WS fixture seam that does not exercise the actual retained owner,
and a saved-report assertion conflicts with initial collapsed presentation. This
worker did not repair or weaken those tests, or borrow the other worker's fixtures.

- `test/chat_verbose_mode_test.dart` — `current work and detail follow live reasoning/tools/subagents: verbose=false`
- `test/chat_verbose_mode_test.dart` — `current work and detail follow live reasoning/tools/subagents: verbose=true`
- `test/chat_verbose_mode_test.dart` — `idle recovery and next turn cannot revive interrupted content: unknownFloor=false`
- `test/chat_verbose_mode_test.dart` — `idle recovery and next turn cannot revive interrupted content: unknownFloor=true`
- `test/chat_verbose_mode_test.dart` — `leave, fail, reopen retains a non-spinning error: verbose=false`
- `test/chat_verbose_mode_test.dart` — `leave, fail, reopen retains a non-spinning error: verbose=true`
- `test/chat_verbose_mode_test.dart` — `manual detail choices survive updates and real lazy eviction, reset on reopen: completedAway=false`
- `test/chat_verbose_mode_test.dart` — `manual detail choices survive updates and real lazy eviction, reset on reopen: completedAway=true`
- `test/chat_verbose_mode_test.dart` — `message metadata survives refresh and lazy eviction and manual detail resets on reopen`
- `test/chat_verbose_mode_test.dart` — `message.complete is a reply receipt, not RPC or lifecycle settlement`
- `test/chat_verbose_mode_test.dart` — `owned failure revokes prose before held durable receipt: verbose=false`
- `test/chat_verbose_mode_test.dart` — `owned failure revokes prose before held durable receipt: verbose=true`
- `test/chat_verbose_mode_test.dart` — `owned failure revokes prose before rejected durable receipt: verbose=false`
- `test/chat_verbose_mode_test.dart` — `owned failure revokes prose before rejected durable receipt: verbose=true`
- `test/chat_verbose_mode_test.dart` — `owned successful turn.end promotes final deltas once and survives reopen`
- `test/chat_verbose_mode_test.dart` — `parent settlement ignores running and late children: verbose=false`
- `test/chat_verbose_mode_test.dart` — `parent settlement ignores running and late children: verbose=true`
- `test/chat_verbose_mode_test.dart` — `quiet active reattachment retains stored owner without resending`
- `test/chat_verbose_mode_test.dart` — `quiet failed completion never promotes partial prose`
- `test/chat_verbose_mode_test.dart` — `quiet interrupted completion never promotes partial prose`
- `test/chat_verbose_mode_test.dart` — `quiet response_previewed selects only the final preview once`
- `test/chat_verbose_mode_test.dart` — `quiet response_reused selects only the final preview once`
- `test/chat_verbose_mode_test.dart` — `quiet response_transformed selects only the final preview once`
- `test/chat_verbose_mode_test.dart` — `quiet to verbose reopen reveals retained details without resending`
- `test/chat_verbose_mode_test.dart` — `quiet unknown completion never promotes partial prose`
- `test/chat_verbose_mode_test.dart` — `retained received output remains distinguishable from unconfirmed saved history`
- `test/chat_verbose_mode_test.dart` — `successful A message.complete cannot complete B: identified=false`
- `test/chat_verbose_mode_test.dart` — `successful A message.complete cannot complete B: identified=true`
- `test/chat_verbose_mode_test.dart` — `successful A turn.end cannot complete B: identified=false`
- `test/chat_verbose_mode_test.dart` — `successful A turn.end cannot complete B: identified=true`
- `test/chat_verbose_mode_test.dart` — `verbose exposes saved details while private tool bodies still require a gesture`
- `test/chat_verbose_mode_test.dart` — `verbose preview preserves distinct reasoning pins and source order: response_previewed`
- `test/chat_verbose_mode_test.dart` — `verbose preview preserves distinct reasoning pins and source order: response_reused`

## Reproduction and hashes

Evidence is local Git-ignored `build/rest-reply-retention-repair/`. `summarize.py`
parses every JSON stream into `summary.json`, including all exact RED/GREEN names,
per-file/hidden/error counts, exits, terminal events, unfinished lists, comparisons
and SHA-256 hashes. `production.patch`, `final-source.sha256`, callback/Classic
source excerpts, original intermediate RED logs, baseline logs, mutation logs and
separate stderr are preserved. The final proof process was `proc_47d2f60fad93`;
its terminal exit was 0 because analysis was last, **not** because the regression
command passed. Per-command `.exit` records are authoritative for that distinction.

Principal source and proof hashes:

```text
13cd183c48109a6521ad68bbfae62ff622c572b82014de385e4c5057c2840060  lib/core/utils/rest_chat_reply_retention.dart
80f555e740e1c0be2e713e3d075d5f9d2effbc00139bc88989f440fdbdebba09  lib/nextgen/data/chat_controller.dart
3a0994a6a9c7338f1fed842cf1d705c07b424e891b2b1c45d4e5af5573a8b12b  lib/nextgen/data/rest_reply_retention.dart
dba15292f9cfa864fec68c8bfe7c2f78b1d19ff86544ab593985fe5ffd77f635  test/ng_rest_reply_retention_test.dart
18dde6df0b97bbe7482ddc51f56d45e1337b688057edb1fc531e1aec0d87e87a  test/chat_verbose_mode_test.dart
c931e30cd5c979aab8f32a6c1897cc6f86a7ca05421ffa7e2db8f9bfa60a9200  build/rest-reply-retention-repair/base-sse.jsonl
1df61c9801870fb7d03a294117934842852f020322f5f28af181fa74125d13be  build/rest-reply-retention-repair/base-regressions.jsonl
64ba914e6b5ee930100751412b148aa132b358cfd7944400cf48ba4df38371b9  build/rest-reply-retention-repair/base-new-tests.jsonl
387fbf0d86669b364b1aaf84d5d26a30ae26842a59f89c24532e4281cb505840  build/rest-reply-retention-repair/final-sse.jsonl
d1b5df821a65a437e7c3d9f85fea9a72d1d0e33e83a3c9d3c8eab76614526ae8  build/rest-reply-retention-repair/final-regressions.jsonl
1f7581781a8ccf6d901481645a3d6bff9830bb44e9b658a5459d28b508ce4aa8  build/rest-reply-retention-repair/mutation-no-handover.jsonl
73b6d878ee8120fe5b26cc33d2704de698808df386528f5b54ac0156226bef31  build/rest-reply-retention-repair/mutation-failure-finality.jsonl
4ca3f1105106cddf59f860e218f1764d924f27069c9000acc87714a4beacba66  build/rest-reply-retention-repair/final-analyze.stdout
```
