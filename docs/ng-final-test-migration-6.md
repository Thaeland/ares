# NextGen final test migration — shard 6

## Checkpoint and scope

All **25 manifest-owned test files** are migrated and accounted for. This checkpoint finalizes the six remaining reviewed wire tests, their new fixture, and shard-6 evidence. It is **test-only, not a green release gate or a product repair**.

- Manifest: `/Users/sam.russell/.hermes/cache/scratch/ares-ng-final-migration-6.json`.
- Exclusive worktree: `/Volumes/Storage/Hermes/workspace/ares-ng-final-tests-6`.
- Exact product base: `b8dc473cca1079b6f10e6d12b3aac8027cba4a57`.
- Prior test commits: `b1332671` (lazy direct-audio lifecycle) and `54d8f2fbfa79eb72fd9a8e666569d6d2dcd58007` (chat/navigation/render migration).
- Production `lib` tree: `a5a63111d46ea645b68f6f444f5207a4e6143c10`, identical at product base and pre-finalization HEAD. No production files are included in this checkpoint.

**Baseline limitation:** The parent combined candidate contains newer product repairs not present on this worktree. Every RED below is an observed assertion against the precise base above, not a claim that the parent's current candidate still fails it. Re-test the relevant files after integration to classify repaired versus outstanding behavior. No newer parent source was imported or edited here.

## Independently reconciled execution

`build/ng-final-migration-6/final-tests.jsonl` is a completed serial **25-file scoped run**, not the repository's full suite. Independent parsing of raw events matches `final-summary.json` exactly:

| Event/result | Actual count |
|---|---:|
| Loaded suites | 25 |
| Visible successes | 210 |
| Visible `error` results | 109 |
| Visible `failure` results | 1 |
| Visible cases total | 320 |
| Hidden loader successes | 25 |
| Started / completed records | 345 / 345 |
| Skips / loader errors / unfinished records | 0 / 0 / 0 |
| Terminal `done` | 1, `success=false`, 186418 ms |
| Test process exit | 1 |
| Fatal-infos analyzer exit | 0; 28 items, `No issues found!` (4.5 s) |

The 110 visible non-success results classify as **108 observed product-assertion cases and 2 explicit environmental prerequisites**. Do not count the 111 raw `error` events as distinct failed tests: one test can emit more than one error event. Hidden loading records are not user passes.

### Review correction and current-source evidence

Only `normal_gateway_unreconciled_widget_test.dart` changed during this final review. Its old reader subclass overrode `NgReadAloud.read`, falsely implying execution of the production playback path. The test now uses actual `NgReadAloud` and records dispatch at the injected native `VoiceReplySpeaker` boundary, preserving `isCurrent()` ownership. It still asserts no speech from stored history, exactly the current answer once, and no duplicate on remount/refresh.

The **entire affected file** was rerun, not just its green voice case: 18 visible cases = **13 pass / 5 product errors**, 1 hidden loader success, zero skips, no unfinished/loader failures, terminal `done.success=false` at 11303 ms, process exit 1. This is exactly the same per-case outcome set as the original combined run. Its file/helper fatal-infos analyzer exits 0 with `No issues found!` (2.7 s). Thus effective current-source totals remain **210 pass / 108 product assertion RED / 2 prerequisites**. This combines unchanged-file historical evidence with the affected-file rerun; it is not misrepresented as a new post-edit all-25 execution.

No other test bytes were edited or rerun merely for handoff. The all-25 analyzer covers every unchanged file and all three new shard helpers; the affected-file analyzer supersedes its one edited source.

## Exhaustive 25-file migration and outcome map

Counts below are visible cases; every row also has one passing hidden loader. “RED” means observed on this product base, not certified outstanding on the parent's repaired candidate. Detailed subgroup reports explain the exact assertion mappings and downstream checks not reached after the first failure.

| Manifest-owned test | Retained behavior → actual successor boundary | Pass | Product RED | Prerequisite | Detail |
|---|---|---:|---:|---:|---|
| `application_root_alias_handoff_test.dart` | Root/notification alias ownership → real HermesApp/NextGenHome/NgMainPage and loopback gateway; retain canonical State, winner-only admission, drafts, keepalive and profile/account authority. | 1 | 10 | 0 | [wire](ng-final-test-migration-6-wire.md) |
| `browser_refresh_authority_test.dart` | Chats/Crons/Activity refresh → NgSessionsModel/sidebar plus independent NgArchivedPage; physical read/rename ownership, stale refresh and recovery fences. | 2 | 3 | 0 | [nav](ng-final-test-migration-6-nav.md) |
| `chat_composer_keyboard_test.dart` | Classic composer → actual NgChatView; photos/chip ordering, caret/control geometry, real notice, phone/large-text/landscape/IME boundaries. | 5 | 2 | 0 | [render](ng-final-test-migration-6-render.md) |
| `chat_draft_lifecycle_test.dart` | Real NgChatView/controller and held physical SharedPreferences.reload; stale hydration/lease fences, local→stored recovery and newer mounted-owner edits. | 4 | 0 | 0 | [chat](ng-final-test-migration-6-chat.md) |
| `chat_history_scroll_test.dart` | Unified NextGen transcript + TranscriptReader; exact REST/SSE tool/text projection, identity, paging/disclosure, reader/follow/unread, formatting/server files, palette and public code copy. | 36 | 16 | 0 | [render](ng-final-test-migration-6-render.md) |
| `chat_principal_routing_test.dart` | Actual REST SSE versus Basic/cookie/ticket WS; exact default/named profile and stored/runtime IDs, one prompt, credential isolation and refusal/unknown outcomes. | 8 | 2 | 0 | [wire](ng-final-test-migration-6-wire.md) |
| `chat_remote_submit_failure_test.dart` | Actual NextGen failed user row/Retry plus real composer/share intake and physical WS closure; ordered attachments, editable refusal, stable submission ID, no replay. | 3 | 1 | 0 | [chat](ng-final-test-migration-6-chat.md) |
| `chat_turn_notification_wiring_test.dart` | Actual NgMainPage cached controllers, lifecycle and notification answers; privacy, false/throw retention, backlog, cross-session/profile, held-authority/ABA and two-session settlement. | 14 | 8 | 0 | [chat](ng-final-test-migration-6-chat.md) |
| `classic_failure_switch_retry_test.dart` | Historical path, NextGen-only controller/view over real loopback WS; recovery card, config-before-truncating-retry, durable row/draft ownership, cancel/dispose and background fallback. | 10 | 1 | 0 | [chat](ng-final-test-migration-6-chat.md) |
| `client_direct_voice_player_test.dart` | NextGen chat mount plus production direct-audio sink/speaker; no eager/global player, unique player IDs, exact disposal of owned versus injected sinks. | 4 | 0 | 0 | `b1332671` + this report |
| `composer_resume_hosts_test.dart` | Classic hosts → NgParallelWorkspacePage/pane, resumableChatRoute and PopoutChatApp; real roster/stored owner, replacement/stack/close and construction-site onResume audit. | 4 | 0 | 0 | [nav](ng-final-test-migration-6-nav.md) |
| `delegated_task_timeline_test.dart` | Production shared timeline/controller and NextGen subagent dock; locale/failure/paging/disposal, ACK/live identity and durable/live child reachability with frozen parent reader/draft. | 12 | 6 | 0 | [render](ng-final-test-migration-6-render.md) |
| `gateway_wake_owner_classic_test.dart` | Historical path → NextGenLiveFixture plus real NextGenHome shell; exact A→B/same-profile fresh/in-place wake owner, missing-profile refusal, one-shot expiry and no hearing-chat microphone/send. | 9 | 0 | 0 | [render](ng-final-test-migration-6-render.md) |
| `independent_core78_physical_received_test.dart` | Physical held-old/fresh-new dashboard HTTP reads into real NgChatController/view; failed assistant identity, fresh shapes, stale 200/503, exact State/scroll and one submit at two widths. | 0 | 12 | 0 | [wire](ng-final-test-migration-6-wire.md) |
| `late_identity_stock_test.dart` | Actual canonical NextGen tool IDs/history hydration; anonymous/evicted/unknown admission fences, retained-ID completion, disclosure, independent tool cap, aggregate run/text caps. | 3 | 4 | 0 | [chat](ng-final-test-migration-6-chat.md) |
| `normal_gateway_alias_handoff_wire_test.dart` | Real create/resume/submit + one/two NextGen routes; create and local-bind refusal/retry, exact receipt/no duplicate create, newer draft, local unsent persistence and active canonical-first restart/no replay. | 7 | 0 | 0 | [wire](ng-final-test-migration-6-wire.md) |
| `normal_gateway_review_regression_test.dart` | Actual NgMainPage/controller, canonical WS and notification sink; pre-admission refusal, live/recovered terminal matrices, suppression/duplicate fence, unresolved loss, idle recovery and canonical draft reopen. | 6 | 10 | 0 | [wire](ng-final-test-migration-6-wire.md) |
| `normal_gateway_unreconciled_widget_test.dart` | Unified transcript with real canonical WS/REST, export and NgReadAloud/speaker; quiet/verbose policy, held/failing history, concurrent live item/tool/draft/scroll ownership, unread and current-only speech. | 13 | 5 | 0 | [wire](ng-final-test-migration-6-wire.md) |
| `quick_chat_lifecycle_test.dart` | Retained digest policies plus actual NgMainPage New Chat/controller and Project picker; exact stored ID/cwd, project exclusion and 72-hour quick registration. | 7 | 1 | 0 | [nav](ng-final-test-migration-6-nav.md) |
| `rest_run_approval_test.dart` | Exact REST authority parsing/preflight/Bearer/path/body/ack and actual NextGen SSE cards; typed generation, fail-closed malformed/missing/duplicate/revoked identities, no resend and explicit choice/Back. | 26 | 5 | 0 | [chat](ng-final-test-migration-6-chat.md) |
| `session_list_archive_menu_test.dart` | Classic list → NgSessionsModel/sidebar and NgArchivedPage; confirmed PATCH/GET authority, retry/disposal, physical paging/backfill, stale action callbacks, rich server/AI search metadata and unarchive fences. | 8 | 15 | 0 | [nav](ng-final-test-migration-6-nav.md) |
| `spaces_screen_test.dart` | Classic local Spaces → actual NgProjectsPage/ProjectsPane; unsupported-server profile-local counts/browse/open/create/rename remain enabled; supported project CRUD and drill-in assert exact RPC params. | 3 | 4 | 0 | [render](ng-final-test-migration-6-render.md) |
| `widget_test.dart` | MessageBubble → actual NgChatView history; contrast/dark Markdown, exact assistant/user clipboard, cross-reply inline selection, Romanian read-aloud, 48-px action semantics and code wrap/copy. | 10 | 1 | 0 | [render](ng-final-test-migration-6-render.md) |
| `workspace_project_move_rows_test.dart` | Classic filters/cards → actual NextGen row sheet and ProjectsRepository; exact move session/cwd, full row metadata, held owner/concurrent rename/two rows, cancellation/retry/disposal/double callback and archived move-before-restore. | 10 | 2 | 0 | [nav](ng-final-test-migration-6-nav.md) |
| `workspace_terminal_review_test.dart` | Production terminal page/TerminalChatLink over real loopback HostTerminalFixture; reviewed keyboard/drop/mouse paste, no unreviewed bytes, stale-owner refusal, exact profile/attach/close; two local PTY prerequisites remain enabled. | 5 | 0 | 2 | [nav](ng-final-test-migration-6-nav.md) |
| **Total (25 files)** | **320 visible cases, all completed** | **210** | **108** | **2** | |

Historical filenames containing `classic` remain manifest-owned paths; their migrated implementations do not import the removed Classic screen. This finalization adds no compatibility shim, skip, ignore, exclusion or visibility-only replacement. The previously committed `chat_draft_lifecycle_test.dart:17` does contain `// ignore: depend_on_referenced_packages` solely for the platform-interface import needed to hold the real preferences reload; this is an analyzer lint directive, not a skipped/suppressed test. It remains unchanged. The older chat report's blanket no-ignore wording should be read with this explicit exception.

## Reconciliation of stale subgroup evidence

The raw final report supersedes earlier subgroup totals, not merely their predicted status:

- **Wire:** final 35 pass / 39 product errors, not 26/48. Principal routing is 8/2: dashboard refusal/lost-delivery projections now pass after waiting for transport; both REST-only cases reach visible error text but fail `lastTurnFailed`. CORE78 executes its physical history race and fails retained assistant identity after history replacement, not the initial rendered-text precondition. All seven alias-handoff cases pass. Review is 6/10; live `error` passes. Unreconciled is 13/5; verbose reasoning and real current-owned speech pass.
- **Root:** six alias/inactive cases observe no winning prompt. Four active cases successfully settle activity/keepalive, verify notification ownership and (when enabled) refocus, then fail the old source controller's canonical stored-ID binding. The older stuck-active/cover-focus diagnosis is superseded. Explicit old-owner retry remains enabled downstream, not claimed passed.
- **Chat:** the old six-file 59/18 table precedes the two restored remote-submit cases. Final remote-submit has 3 pass / 1 editable-composer-refusal error, including a passing physical WS-close case. The final combined map is authoritative.
- **Render:** final history/scroll is 36 pass / 16 errors after restoring explicit per-message unread accounting; the subgroup 36/15 predates it. Other render file counts remain as reported.
- **Navigation:** counts remain unchanged. Two terminal failures are missing local-PTY prerequisites, not product REDs. All five gateway/clipboard/view/environment terminal cases pass.
- **Direct audio:** all four cases pass; mounts and pre-playback operations create no audio player, real sink IDs remain unique and disposal releases only owned resources.

The [reviewed wire report](ng-final-test-migration-6-wire.md) explicitly separates real-loopback/custom-server/native-service boundaries from actual application behavior. In particular, the historical alias test named “canonical reopen reads the migrated new-chat draft” proves local unsent-key persistence only; it is not inflated into a passing canonical-reopen claim. The two real canonical-reopen durability cases remain enabled REDs in `normal_gateway_review_regression_test.dart`.

## Prerequisites, not product defects

`workspace_terminal_review_test.dart` has exactly two enabled prerequisite failures because `ARES_TERMINAL_FIXTURE_HELPER` is absent:

1. `Close shell ends a local PTY after the originating chat closes` — widget test emits `visible:error`.
2. `background jobs die when the local shell helper closes` — native process-tree case emits `visible:failure`.

The machine-readable evidence records the raw test name for both. No native helper was built or installed; no test was skipped. This checkpoint does not claim those native contracts verified.

## Provenance, checksums and source ledger

[ng-final-test-migration-6-evidence.json](ng-final-test-migration-6-evidence.json) is the committed machine-readable companion. It includes:

- all 320 original visible case names, file owners, raw results and classifications;
- all 18 affected-file rerun results, plus terminal/count metadata;
- SHA-256 values for all 25 final owned tests and three new shard helpers;
- exact base, pre-finalization HEAD and production `lib` tree;
- checksums for raw reports, analyzer logs, exit-code/command manifests and console output.

This is an honest **retrospective** source checksum ledger: no contemporaneous pre-run cryptographic source ledger was found, and none was invented. All unchanged sources' filesystem modification times precede the final analyzer; the 19 already committed owned tests additionally match pre-finalization HEAD byte-for-byte. The one review-edited test was rerun in full. Reports are independently parsed, deduplicated by test ID, checked against all 25 manifest owners and checked against the prior summary. Current source/report hashes are verified against this ledger before commit. Raw build reports remain local ignored artifacts; the committed evidence preserves their checksums and complete outcome inventory.

Primary raw report SHA-256:

```text
final-tests.jsonl
b3a361d7c351f6a06878cf44b7b9f8d01ee0288933bdf8b6468c72513cf386e7
final-analysis.log
2957d6d78bdf217d627ffdda824a55e6fe4b42780ec1e13d4a0e4c95723323ab
finalization-unreconciled.jsonl
0844ca173ec23fc535ce9d090f4dbe2907afe6260682d17a6b4328ce4f890c71
```

## Reproducible commands and constraints

Exact original command arrays and process exits are retained in `build/ng-final-migration-6/final-exit-codes.json`; the affected rerun's are in `finalization-exits.json`. Tests use:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json --timeout 30s <owned files>
```

Analysis uses the same wrapper with `flutter analyze --no-pub --fatal-infos <owned files and helpers>`. Only one Flutter process was run at a time, real return codes were preserved, and complete terminal events were required before counting results.

The remaining commit is restricted to the six wire tests, `test/support/ng_migration_d6_wire_chat.dart`, this consolidated report, its evidence ledger and the reconciled wire report. No production, pre-existing support, other worktree, dependencies, versions, native/emulator operations, full suite, publication, provider probes, nested agents or installed Hermes were touched. The already-committed chat/nav/render reports remain historical subgroup detail, with this report authoritative for final counts. `git diff --check`, explicit staged-path audit and clean post-commit status are final checkpoint gates.
