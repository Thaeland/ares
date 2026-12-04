# NextGen transcript presentation repair

## Scope and disposition

Verified against exact base `dddb095c50fe9aec552e86eb1b00bc3b6f841b8b` in the isolated
`fix/ng-transcript-presentation-parity` worktree. This is a bounded presentation repair,
not full Classic parity, APK readiness, native/runtime inference proof, or phone testing.
No candidate-tree edits, other agents, provider/configuration changes, dependency changes,
native changes, skips, ignored tests, fake `onSent`, or publication were used.

The interrupted worker **had edited four files before quota interruption**. Its actual
patch is preserved at `build/transcript-presentation-repair/interrupted-worker.patch`.
Process inspection found only the parent's independent frozen-candidate Flutter proof;
there was no surviving proof process against this worktree before editing. Earlier worker
logs were inspected but are not substituted for the fresh exact-base and final runs below.

## Changes retained and corrected

- Quiet saved history now uses the retained shared `buildConversationDisplayItems`
  finality/public-content predicate per assistant row; assistant segments no longer merge
  intermediate commentary/tools into a later final. Raw source rows are not rewritten.
- Verbose preserves partial saved details, model metadata, reasoning and tool diagnostics.
  Received items keep their original scope/outcome authority; failed/unknown warnings
  remain visible in quiet mode, even when intermediate prose is hidden.
- Report cards start collapsed in verbose and stay hidden in quiet; public user quotes,
  ordinary answers, local command output and active operational status are not blanket-hidden.
  Expanded report text is exact, not diagnostic-capped. Tapping expanded text folds the
  card without sending a request or consuming a draft; text remains selectable/copyable.
- All manual expansion maps are bounded and view-owned, keyed by projected item identity,
  not raw body equality. Refresh, lazy eviction and route cover retain choices; a new view,
  controller or presentation/account scope resets them. Existing registry aliases provide
  scope ownership; `sharesScopeWith` compares redirected roots so convergence onto an
  already-created canonical scope does not reset the same visit.
- REST text/tool/text rendering and status/tool-progress payload handling were retained
  after inspection, with quiet selection restricted to final prose, not every text segment.
- **Rejected** the interrupted worker's `_restRetainedItems`/`_restRetainedFirstId` engine:
  it froze the whole projected list after a success and discarded subsequent fresh history.
  Restoring a source-owned, authoritative REST retention policy remains unresolved; it
  must reuse/audit the existing `RestChatReplyRetention` contract, not add a shadow engine.

No WAL/admission/receipt reducer, immutable approval authority, prepared-image fencing,
WS authentication implementation, rewind policy or REST pane cancellation owner was changed.

## Primary sources and fixture correction

Classic `512ccbd3:lib/core/screens/chat_screen.dart` owns visit-local report expansion
maps (983–990), uses the shared quiet/verbose projection (12301–12307,12668–12682), and
keeps command output in both modes (12309–12315). The current shared source
`lib/core/utils/chat_conversation_projection.dart:55–125` independently establishes
positive finality, public-content and report exclusion, without text-based source adoption.

The migrated same-State ownership fixtures incorrectly set verbose=false before tapping
model-facing reports that the preceding tests require hidden in quiet mode. Their actual
Classic predecessors explicitly set `verbose_mode: true` at
`512ccbd3:test/chat_background_report_test.dart:525` and `:585`, with a 1000×1400 viewport.
Restored those prerequisites, retaining all semantic assertions and adding convergence
onto a **pre-existing** canonical scope plus an actual same-State widget update.

## Reproducible proof

All Flutter invocations used:

```text
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Tests used `--no-pub -j1 --reporter json`, separate stderr, terminal completion and actual
nonzero exit propagation. No source edits occurred during any proof run. Existing package
resolution was usable; no pubget was necessary. Every counted run has a terminal `done`
event and zero unfinished tests. Hidden loading/teardown events are not user passes.
Zero skips. Counts below are visible tests unless stated otherwise.

| Proof | Pass | Error | Hidden | Process exit |
|---|---:|---:|---:|---:|
| Fresh exact base, mandatory 12 files | 184 | 174 | 13 | 1 |
| Final, same 12 files + presentation-state tests | 313 | 53 | 14 | 1 |
| Final-byte alias identity mutation | 0 | 1 | 1 | 1 |
| Whole-project analyze `--no-pub --fatal-infos` | No issues | — | — | 0 |

Compared by `(suite path, exact test name)`: **121 original failed names resolved;
53 original failed names remain; zero new failed names**. The final adds eight passing
presentation-state tests; these are not included in the original-name improvement count.
Fresh target baselines were background **14 pass/106 errors**, verbose **0 pass/51 errors**
(not the older 48-error estimate). Final targets are background **120 pass/0 errors**,
verbose **10 pass/41 errors**. Reasoning visits improved from **6 pass/17 errors** to
**11 pass/12 errors**, but are not green.

The strengthened alias test first failed with the interrupted implementation. Then the
final test bytes were exercised against a mutation making scope comparison object-only:
it failed at retained expansion, proving root-alias comparison is required. The mutation
was restored before the final full regression batch. No new independent test cases were
added; existing assertions were strengthened.

### Final per-file counts

| File | Pass | Error | Hidden |
|---|---:|---:|---:|
| `chat_background_report_test.dart` | 120 | 0 | 1 |
| `chat_presentation_state_test.dart` | 8 | 0 | 1 |
| `chat_verbose_mode_test.dart` | 10 | 41 | 1 |
| `deployment_token_transport_test.dart` | 5 | 0 | 1 |
| `duplicate_review_owner_context_test.dart` | 4 | 0 | 1 |
| `local_runtime_integration_test.dart` | 13 | 0 | 1 |
| `ng_receipt_history_coordination_test.dart` | 4 | 0 | 1 |
| `ng_rest_pane_isolation_test.dart` | 4 | 0 | 1 |
| `normal_gateway_response_presentation_test.dart` | 50 | 0 | 1 |
| `prepared_image_recovery_test.dart` | 13 | 0 | 1 |
| `reasoning_visit_main81d_test.dart` | 11 | 12 | 2 |
| `received_scope_outcome_test.dart` | 9 | 0 | 1 |
| `theme_ui_colors_test.dart` | 62 | 0 | 1 |

## Remaining acceptance gates

Failures are enabled and reproduced on exact base, not automatically classified as
product defects. `chat_verbose_mode_test.dart` still uses `NgD2ChatGateway.call/rpc`
(`test/support/ng_migration_d2_chat_chat.dart:40–70`), but the retained stock owner sends
through the actual `WsClient.submitPrompt`. Many cases fail at **expected one request,
actual zero**, before exercising their intended receipt/outcome assertions. This seam
was identified but **not repaired in this bounded pass**. It still needs real loopback
HTTP/WS with ticket-subprotocol authentication and canonical wire validation, not a
manufactured send callback. A green subset cannot establish those scenarios.

One verbose saved-detail case expects `Internal report body` without expansion, conflicting
with the explicit initial-collapse background contract. It was left unchanged and RED,
not silently weakened. Eight SSE retention/order cases remain RED after rejecting the
unsafe list-freezing engine. The 12 reasoning failures include missing received elements,
wire conditions that never arrive, and transport timer leaks; their intended scenarios
are not verified. Full-project tests, manual visits/selection, native/phone and APK gates
remain outside this pass.

### Exact remaining failed names

- `chat_verbose_mode_test.dart` — `current work and detail follow live reasoning/tools/subagents: verbose=false`
- `chat_verbose_mode_test.dart` — `parent settlement ignores running and late children: verbose=false`
- `chat_verbose_mode_test.dart` — `leave, fail, reopen retains a non-spinning error: verbose=false`
- `chat_verbose_mode_test.dart` — `owned failure revokes prose before held durable receipt: verbose=false`
- `chat_verbose_mode_test.dart` — `owned failure revokes prose before rejected durable receipt: verbose=false`
- `chat_verbose_mode_test.dart` — `current work and detail follow live reasoning/tools/subagents: verbose=true`
- `chat_verbose_mode_test.dart` — `parent settlement ignores running and late children: verbose=true`
- `chat_verbose_mode_test.dart` — `leave, fail, reopen retains a non-spinning error: verbose=true`
- `chat_verbose_mode_test.dart` — `owned failure revokes prose before held durable receipt: verbose=true`
- `chat_verbose_mode_test.dart` — `owned failure revokes prose before rejected durable receipt: verbose=true`
- `chat_verbose_mode_test.dart` — `quiet active reattachment retains stored owner without resending`
- `chat_verbose_mode_test.dart` — `message.complete is a reply receipt, not RPC or lifecycle settlement`
- `chat_verbose_mode_test.dart` — `owned successful turn.end promotes final deltas once and survives reopen`
- `chat_verbose_mode_test.dart` — `quiet response_previewed selects only the final preview once`
- `chat_verbose_mode_test.dart` — `quiet response_reused selects only the final preview once`
- `chat_verbose_mode_test.dart` — `quiet response_transformed selects only the final preview once`
- `chat_verbose_mode_test.dart` — `quiet failed completion never promotes partial prose`
- `chat_verbose_mode_test.dart` — `quiet interrupted completion never promotes partial prose`
- `chat_verbose_mode_test.dart` — `quiet unknown completion never promotes partial prose`
- `chat_verbose_mode_test.dart` — `idle recovery and next turn cannot revive interrupted content: unknownFloor=false`
- `chat_verbose_mode_test.dart` — `idle recovery and next turn cannot revive interrupted content: unknownFloor=true`
- `chat_verbose_mode_test.dart` — `successful A message.complete cannot complete B: identified=false`
- `chat_verbose_mode_test.dart` — `successful A message.complete cannot complete B: identified=true`
- `chat_verbose_mode_test.dart` — `successful A turn.end cannot complete B: identified=false`
- `chat_verbose_mode_test.dart` — `successful A turn.end cannot complete B: identified=true`
- `chat_verbose_mode_test.dart` — `verbose exposes saved details while private tool bodies still require a gesture`
- `chat_verbose_mode_test.dart` — `message metadata survives refresh and lazy eviction and manual detail resets on reopen`
- `chat_verbose_mode_test.dart` — `verbose preview preserves distinct reasoning pins and source order: response_previewed`
- `chat_verbose_mode_test.dart` — `verbose preview preserves distinct reasoning pins and source order: response_reused`
- `chat_verbose_mode_test.dart` — `manual detail choices survive updates and real lazy eviction, reset on reopen: completedAway=false`
- `chat_verbose_mode_test.dart` — `manual detail choices survive updates and real lazy eviction, reset on reopen: completedAway=true`
- `chat_verbose_mode_test.dart` — `quiet to verbose reopen reveals retained details without resending`
- `chat_verbose_mode_test.dart` — `retained received output remains distinguishable from unconfirmed saved history`
- `chat_verbose_mode_test.dart` — `verbose SSE retains text-tool-text source order through stale success and refresh`
- `chat_verbose_mode_test.dart` — `successful SSE survives empty history and a rejected later send`
- `chat_verbose_mode_test.dart` — `successful SSE survives previous history and a rejected later send`
- `chat_verbose_mode_test.dart` — `successful SSE survives user-only history and a rejected later send`
- `chat_verbose_mode_test.dart` — `successful SSE survives failed history and a rejected later send`
- `chat_verbose_mode_test.dart` — `successful SSE survives untyped history and a rejected later send`
- `chat_verbose_mode_test.dart` — `successful SSE survives partial history and a rejected later send`
- `chat_verbose_mode_test.dart` — `successful SSE survives commentary history and a rejected later send`
- `reasoning_visit_main81d_test.dart` — `MAIN81D C/R visit cover lazy reopen width=400.0 verbose=false manual=false`
- `reasoning_visit_main81d_test.dart` — `MAIN81D C/R visit cover lazy reopen width=400.0 verbose=false manual=true`
- `reasoning_visit_main81d_test.dart` — `MAIN81D C/R visit cover lazy reopen width=400.0 verbose=true manual=false`
- `reasoning_visit_main81d_test.dart` — `MAIN81D C/R visit cover lazy reopen width=400.0 verbose=true manual=true`
- `reasoning_visit_main81d_test.dart` — `MAIN81D C/R visit cover lazy reopen width=1000.0 verbose=false manual=false`
- `reasoning_visit_main81d_test.dart` — `MAIN81D C/R visit cover lazy reopen width=1000.0 verbose=false manual=true`
- `reasoning_visit_main81d_test.dart` — `MAIN81D C/R visit cover lazy reopen width=1000.0 verbose=true manual=false`
- `reasoning_visit_main81d_test.dart` — `MAIN81D C/R visit cover lazy reopen width=1000.0 verbose=true manual=true`
- `reasoning_visit_main81d_test.dart` — `MAIN81D reasoning.available replaces a received snapshot without changing identity`
- `reasoning_visit_main81d_test.dart` — `MAIN81D quiet output requires finality width=400.0 rest=false`
- `reasoning_visit_main81d_test.dart` — `MAIN81D quiet output requires finality width=1000.0 rest=false`
- `reasoning_visit_main81d_test.dart` — `MAIN81D legacy saved reasoning survives NextGen hydration rest=false`

## Evidence custody

Local evidence directory: `build/transcript-presentation-repair/` (Git-ignored build
artifacts, retained in this worktree). `summarize.py` parses suite IDs and testDone events;
`summary.json` contains exact per-file counts, unfinished lists, failed-name comparisons,
resolved names and SHA-256 hashes. The committed document records hashes below so the
local evidence can be verified independently. Logs were generated by real execution;
pre-interruption logs remain separately named and are not final proof.

### SHA-256 of source inputs and principal proof artifacts

```text
ffbd20937c6f2c3078d93b37e39a50fc4262cd8153fe6369fdaacec99aa83843  lib/core/services/chat_presentation_state.dart
0d466561f2a2a2d88587421cf3185a0922bbe3917575d4b2f4b48d113a70554c  lib/nextgen/data/chat_controller.dart
393e20d571dac0c7e2b7fb2570ca3f2c02e47a6cb564608ccb3a96b8d98e0554  lib/nextgen/data/stock_owner_presenter.dart
6fabb4f2b223affb27961f907b36d5a629265b10ff3c5472e61652288604105d  lib/nextgen/ui/chat_view.dart
04a8919534b972258b1253760aab7f263a55316854bc1dfaab8c9969d6f1653c  test/chat_background_report_test.dart
18dde6df0b97bbe7482ddc51f56d45e1337b688057edb1fc531e1aec0d87e87a  test/chat_verbose_mode_test.dart
629de01a10094ae7c4c8e141af8964f260f5246125d6c5aea81e0f6ed98359cf  build/transcript-presentation-repair/alias-final-bytes-mutation.jsonl
4eb872f57850bb6c86b1880d5b4abb2cd20185a16c5b160de0f7a295157aed4a  build/transcript-presentation-repair/exact-base.jsonl
b7f04561ebc1c2870cb2334751db1acaf48523ff650d48dba1d29b489b3bb0ad  build/transcript-presentation-repair/final-regressions.jsonl
d04ae2fa0f451cde85a34482977b613de7965895faf6df2ff17758ac69d197a2  build/transcript-presentation-repair/final-analyze.stdout
879fe3fb8fc77b883ba1b2570c6b51fcd1f782de0199fdc653fd4676b331c35d  build/transcript-presentation-repair/final-analyze.stderr
```
