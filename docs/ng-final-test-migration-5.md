# Shard 5 — completed NextGen source migration, behavior RED

## Authoritative checkpoint

All **25 owned files** are migrated to production NextGen/shared APIs. The eight previously unported files now compile and run; the old 217-error / 17-file checkpoint is superseded. This is a **test-only source-migration checkpoint, not a green behavior gate**.

- Scope: existing `ares-ng-final-tests-5` only; inherited HEAD `f834309db12f01f113968028c38518f1181ca71e`, manifest base `b8dc473c`.
- Format: exit **0**, all 25 tests plus **7** `ng_migration_d5_*.dart` helpers.
- `flutter analyze --no-pub --fatal-infos`: exit **0**, **32 items, No issues found**.
- Complete all-25 bounded run: exit **1**, terminal `done.success=false`, **384 actual test cases: 286 passed / 98 failed / 0 skipped**. **25 hidden loading successes are separate**, not counted as passing cases.
- **8 files fully green / 17 files contract-RED**. No loading/compiler failures; no timeout or pending-timer records. Terminal JSON time `93227` ms.
- No production/dependency/version changes, native builds, emulator runs, full-suite run, publication, other-worktree edits, fake Classic controllers/APIs, skips or exclusions. Three **pre-existing single-import** `depend_on_referenced_packages` directives remain for the original preference/platform fault-injection imports; verified against inherited HEAD. No new analyzer suppression was added; the old `avoid_print` suppression was removed.

The case counts below and machine reports come solely from `closure-all-8-tests.jsonl`. Earlier partial/interrupted runs and pre-closure checkpoints are historical evidence only and must not be added to these totals. The old `checkpoint-summary.json` / `checkpoint-failures.json` are superseded by `closure-final-*`, not current reports. Additional isolation diagnostics are **not added** to the primary totals.

## Eight formerly unported sources

- `chat_composer_interaction_test.dart`: real `NgChatView` / `NgChatController` composer. Uploaded audio reference/playback and generic file prompts are tested in the production reference-first envelope, not the deleted Classic text ordering. IME behavior is asserted from the actual widget configuration. Held project bootstrap preserves duplicate-admission and newer-intent contracts; REST image and departure contracts stay enabled.
- `chat_draft_hydration_outage_test.dart`: real draft hydration/preferences/registry leases. Physical read and alias-baseline outages remain injected below the production store. No `firstWhere` fixture barrier remains; explicit empty values retain their provenance obligation.
- `chat_history_request_start_test.dart`: physical production REST starts, accepted-vs-failed supersession, owner/admission/account/disposal fences, reentrant access and SSE/cold/older windows. Public controller state transitions are unit-level owner-boundary probes; actual create/bind/resume/root ownership is independently exercised by the wire/root files. No copied history-start owner/controller was introduced.
- `chat_mid_turn_send_test.dart`: real `session.steer`, ACK, three completion flags, settlement failure, Stop, durable-marker outage and actual REST cancel-before-new-send. Guidance, newer edits and control geometry are semantic assertions, not presence-only placeholders.
- `composer_recheck_regression_classic_test.dart`: the filename is ownership only. Actual NextGen drop/drag/paste guards, max-draft send, model/provider recovery and full viewport/inset/keyboard/status matrix are enabled.
- `home_pane_test.dart`: surviving shared digest policy plus its actual NextGen sidebar replacement. Policy success is explicitly separated from the failing attention-first/reason consumer obligation. Actual server pagination/retry/queued refresh and selection are retained.
- `more_pane_test.dart`: no test-side `MoreEntry` catalog API. Logical IDs map to actual `NgMorePage` destination navigation, owning pages, exact external Dashboard URL and root Settings. Locale/action semantics, unavailable capability/refusal reasons, named-profile safety and phone/theme reachability remain enabled.
- `workspace_sessions_screen_test.dart`: no recreated `WorkspaceChatsFilter`, grouping helpers or Classic workspace screen. Actual sidebar/archive/project/unassigned pages and server APIs carry search, rename/read-back, pin, move, refresh and archive contracts. Missing Recent/date/local-Quick/promote/rename affordances remain explicit enabled RED tests rather than retirement or skips.

## Fixture/precondition fixes and independent diagnostics

1. **Audit WS:** deployment-token bootstrap uses the real dashboard/WS endpoint including the ephemeral server port. The connection now reaches `gateway.ready`; a physical `session.open`/`session.create` request-start barrier precedes negotiation checks. The remaining two wire failures are the actual NextGen v2 route-selection barrier, not the old refused-connection fixture. The two shared coordinator/journal tests pass. Later Stop/reconcile UI assertions remain blocked by negotiation.
2. **Crons:** establish the real scope-transition read before holding/releasing it; assert physical post-gesture ownership. All **3** authority cases pass, including Chats/Crons and archive-retry independence.
3. **Search:** fixture `results` obey the real decoder; direct session API preflight proves the same bytes decode. Enter query through actual `ng-session-search` TextField, not direct model mutation. Both query cases pass. The result-label finder excludes the editor text, so it does not double-count a genuine result as a fixture failure. This is not reported as a product search failure.
4. **Settings/localization:** use the hit-testable root sidebar control and start the animation frame before advancing time; do not tap an off-screen retained Settings text. Root Settings passes. Repeated localized labels are allowed while every matching row's action/semantics are checked; independent real navigation establishes logical destination identity.
5. **Rename contamination:** actual production dialog controller disposal can corrupt subsequent widget-tree checks. The focused browser diagnostic has **7 passing cases**, a successful terminal event and exit 0. **4 failures in the primary run pass in that isolated run on identical source**; they are classified as blocked by same-file framework contamination, not independent pin/queue product defects. Query cases are also in this diagnostic. The focused Settings diagnostic separately has **1 pass**, terminal success and exit 0.
6. Browser fixture metadata follows actual RPC **`session.workspace.move`**, captured **`session_key` / `cwd`** and authoritative filed-session membership. A missing owning-project label is not mislabeled as a transport failure. Stream completion is recognized only after a real session-scoped error, not a fabricated `NgErrorItem`.

## Per-file reconciliation

| Owned file (`test/`) | Pass | Fail | Production coverage / retained obligation |
|---|---:|---:|---|
| `api_only_permission_guidance_test.dart` | 53 | 7 | Actual composer credential/refusal matrix, localized guidance, no replay. |
| `audit207_recovery_stop_wire_test.dart` | 2 | 2 | Durable shared recovery journal plus real advertised-v2 NextGen HTTP/WS negotiation and downstream Stop ownership. |
| `chat_composer_interaction_test.dart` | 17 | 3 | Actual composer newline/audio/duplicate setup/newer intent/departure/REST image/file/SSE contracts. |
| `chat_draft_hydration_outage_test.dart` | 15 | 3 | Physical preference failures, lease replacement/revocation, alias baseline/chronology, explicit clear/restart. |
| `chat_history_request_start_test.dart` | 23 | 11 | Physical REST start/supersession/owner/admission/account/dispose fences; SSE and cold/older paging. |
| `chat_mid_turn_send_test.dart` | 13 | 8 | Actual steer/prompt.submit ACK/settlement/Stop/durable-marker outage; newer edits; controls; real SSE cancel ordering. |
| `chat_release_l10n_test.dart` | 2 | 2 | Actual comfortable/compact sender accessibility and live locale switch. |
| `chat_sse_retention_test.dart` | 0 | 4 | Actual SSE timestamps, bounded tool/text retention and durable identities. |
| `classic_bubble_regenerate_test.dart` | 0 | 2 | Actual saved REST/stock-RPC ask-again append, no truncate, newer intent. |
| `classic_resume_fresh_chat_test.dart` | 2 | 0 | Actual root fresh/resume stored-identity ownership. |
| `composer_recheck_regression_classic_test.dart` | 19 | 1 | Actual drop/drag/paste admission, ten-draft send, scoped failure model/provider recovery, complete layout matrix. |
| `deeplink_prefill_draft_test.dart` | 5 | 0 | Actual root deep-link prefill consumption/append/route ownership. |
| `gateway_turn_legacy_turn_keepalive_test.dart` | 3 | 0 | Actual saved-account single-login HTTP/WS, activity/native keepalive and unresolved disconnect. |
| `home_pane_test.dart` | 11 | 1 | Shared digest reasons/order/projects/recency/cap/stale IDs plus actual retained NextGen paging/retry/queue/selection/attention consumer. |
| `late_identity_sse_test.dart` | 0 | 4 | Actual SSE tools and canonical reload, learned identities, disclosure pins, eviction and ambiguous names. |
| `more_pane_test.dart` | 50 | 16 | All logical destinations navigate real pages; actual root Settings; exact Dashboard URL; locale/action, offline capability/reason, named-profile and reachability matrix. |
| `normal_gateway_reasoning_pin_authority_widget_test.dart` | 0 | 4 | Actual root normal-gateway HTTP/WS lifecycle resync across narrow/wide and initial reasoning pin states. |
| `normal_gateway_unknown_floor_wire_test.dart` | 1 | 0 | Actual root create/bind/send and canonical identity adoption without duplicate rows. |
| `quality_active_authority_test.dart` | 3 | 0 | Actual retained Chats/Crons physical post-gesture and held archive/retry read barriers. |
| `render_recheck_blockers_test.dart` | 18 | 0 | Actual NextGen reply/vision render, current-revision copy, truncated fences, image budget, theme/width/text scale. |
| `session_browser_loader_test.dart` | 6 | 0 | Actual session API REST paging/source/credential/window authority. |
| `slash_new_local_test.dart` | 11 | 4 | Actual RPC/REST local commands, literal //new, root title/cwd inheritance. |
| `video_playback_memory_test.dart` | 5 | 0 | Actual NextGen transcript and real surviving lazy playback/memory/disposal boundary. |
| `workspace_project_metadata_test.dart` | 13 | 1 | Actual sidebar/projects/unassigned server-tree membership, Home exclusion, canonical project labels and transport ownership. |
| `workspace_sessions_screen_test.dart` | 14 | 25 | Actual browser query/projection, source/archive/Recent/date/project views, copy/draft, REST+Dashboard rename/pin/races, real move, local Quick archive, archive rename/promote and retained refresh. |

All rows have analyzer acceptance. A failing early assertion does **not** verify later rename metadata, pin, retry, model/provider payload, recovery Stop, attention-reason or disclosure-pin assertions. The failure artifact retains each exact case name, first framework/test errors and diagnostic stack, with explicit isolated-pass classifications.

## Root observations versus blocked assertions

The **98 failures are not 98 independent product bugs**. Categories group observed barriers; their counts describe affected test cases, not defect totals. No production fix was attempted on this older base.

- **`guidance` (7 failing cases):** NextGen refusal does not consume the API-principal guidance localization.
- **`recovery` (2 failing cases):** WS now connects successfully; NextGen chooses session.create instead of advertised recovery-v2 session.open. Stop/reconcile assertions after negotiation are blocked, not proven separate defects. Shared durable coordinator passes.
- **`composer` (3 failing cases):** Stop disappears with newer text; departing unedited pre-wire setup loses the prompt; REST image preparation can POST after disposal. Separate newer-edit/explicit-clear negatives execute.
- **`draft-alias` (3 failing cases):** Failed physical alias baseline loses saved intent / explicit-empty provenance on reopen. Other hydration, restart and lease revocation cases pass.
- **`history` (11 failing cases):** Accepted later reads and mutable owner/account/admission authority do not fence reloadTranscript; older results can overwrite a newer accepted window or SSE final. Failed-later-read negative cases pass.
- **`mid-turn` (8 failing cases):** Guidance is cleared before ACK and not restored on reject/uncertain/settled-before-ACK; durable settlement path is absent; controls are 40px and Stop vanishes while typing. Newer-edit and completion-flag cases are separate.
- **`sender-l10n` (2 failing cases):** Actual user bubbles omit the localized sender accessibility label in both densities.
- **`sse` (12 failing cases):** REST token/tool callbacks bypass canonical retention/budgets and durable tool identity, collapse same-name calls and drop received reasoning on resync. Downstream pin/visit assertions are not thereby verified.
- **`ask-again` (2 failing cases):** retryLast returns notFound without append-style fallback on saved REST/stock-RPC replies; no-truncate/newer-intent assertions remain downstream.
- **`model-recovery` (1 failing cases):** Session-scoped error card is real, but REST model-switch/no-retry disclosure is missing. Exact provider/model/require_model_lock and newer draft assertions remain after it.
- **`home-attention` (1 failing cases):** Digest policy passes; actual browser does not put blocked work first. The specific reason display assertion is downstream of that ordering failure.
- **`more-capability` (14 failing cases):** Actual More entries remain selectable when Dashboard capability is unavailable; unavailable reason, no-navigation and no-RPC assertions remain after first failure.
- **`more-profile` (1 failing cases):** Profile-unqualified legacy parallel entry remains selectable rather than refusing unsafe history scope.
- **`more-assets` (1 failing case):** Assets navigates, but omits the saved-chat-scope description.
- **`new-command` (4 failing cases):** Literal //new reaches transport; actual new-chat root loses inherited title/cwd.
- **`project-label` (3 failing cases):** Sidebar does not show the owning mapped project label or expected project grouping. Membership and real move transport are separately covered.
- **`browser-dialog` (14 failing cases):** ngPromptText disposes its TextEditingController before reverse-transition widgets finish using it. Root framework failure blocks rename/no-op/single-flight/stale metadata/disposed-save assertions and contaminates later widget tests in this file.
- **`browser-capability` (7 failing cases):** Missing Recent/date grouping, local Quick archive merge/search/promote, archive-row rename or Unassigned move affordance. Server archive restore and actual sidebar move RPC are separate.
- **`browser-archive-filter` (1 failing cases):** Active browser includes an explicitly archived row leaked by an older server.
- **`browser-interval` (1 failing cases):** Debounced retained-model event refresh works in isolation, but no silent foreground interval refresh is performed.

## Evidence and reproduction

All current evidence is under `build/ng-final-migration-5/` in this worktree:

- `closure-all-8-format.log`, `closure-all-8-format.stderr` — actual formatting output.
- `closure-all-8-analysis.log`, `closure-all-8-analysis.stderr` — compile/analyzer acceptance, fatal infos enabled.
- `closure-all-8-tests.jsonl`, `closure-all-8-tests.stderr` — complete all-25 run, terminal failure event, separate stderr.
- `closure-all-8-exits.json` — exact argv, captured actual exit status and stdout/stderr paths for all three phases.
- `closure-final-summary.json` — reconciled all-25 coverage/count map, seven helpers, root observations and isolation evidence.
- `closure-final-failures.json` — exhaustive **98-case** failure map, raw diagnostics/errors and blocked/isolated classification.
- `browser-isolation-8.jsonl/.stderr`, `settings-fixture-8.jsonl/.stderr` — independent fixture/contamination diagnostics, both actual exits 0.

The supplied ownership manifest remains `/Users/sam.russell/.hermes/cache/scratch/ares-ng-final-migration-5.json`. The bounded sequential verifier is `/Users/sam.russell/.hermes/cache/scratch/ares-d5-closure-verify.py`; it asserts 25 unique owned paths, discovers the seven helpers and records actual subprocess exits. Reproduce from **this worktree only** with:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-d5-closure-verify.py closure-recheck
```

Its Flutter test argv is `flutter test --no-pub -j1 --reporter json --timeout 30s` followed by **all 25 manifest paths**. Its analyze argv is `flutter analyze --no-pub --fatal-infos` followed by **all 25 paths plus seven helpers**. Every Flutter command goes through `env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- ...`; one shard process runs at a time. Reports/build evidence are ignored local artifacts, not committed production files. Rerun on the parent's combined production fixes before any green merge claim; this checkpoint neither backports nor duplicates those fixes.
