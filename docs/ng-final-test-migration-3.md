# NextGen final test migration — shard 3 checkpoint

Worktree `ares-ng-final-tests-3`, branch `fix/ng-final-tests-3`; production base `b8dc473c`, interrupted checkpoint `e1e1523b`.

**All 25 owned test sources now have a NextGen disposition and executed coverage. This is a test-source checkpoint, not green parity or a release gate.** No production changes, Classic shell/shim, skip, ignore, exclusion, dependency/version/native/emulator/full-suite run or publication was introduced. Missing capabilities remain enabled RED contracts.

## Verified source and execution scope

- Final fatal-infos analyzer: **30 explicit inputs = 25 owned tests + five migration fixtures**, `flutter analyze --no-pub --fatal-infos`; **EXIT=0**, `No issues found!`.
- Exact final source: **325,308 test bytes + 42,685 direct fixture bytes**. `ng-final-test-migration-3.evidence.json` records each file's bytes, SHA-256, selected completed run, counts and first failing assertions. Final hashes were compared programmatically with corresponding executed snapshots, not inferred from an earlier compile.
- Final per-file union: **430 visible testDone records: 204 success, 4 failure, 222 error, zero skips, zero unfinished tests**. Hidden: **25 loading successes + two setUpAll + two tearDownAll**; not visible passes. Zero compile/load failures.
- Three completed JSON runs supply the final union; each has real shell **EXIT=1** and terminal **done.success=false**. This is not a single simultaneous all-25 final run:
  - `closure-verified-tests`: all 25; 193 visible success / 4 failure / 233 error; superseded only for six root-fixture consumers.
  - `closure-root-final-tests`: six root consumers; 54 success / 1 failure / 52 error; superseded only for shell/workspace source edits.
  - `closure-navigation-final-tests`: shell + workspace; 50 success / 0 failure / 25 error.
- Logs, separate stderr, actual exit files, snapshots and summaries remain in `build/ng-final-migration-3/`. Committed evidence JSON preserves count/hash/diagnostic results independently of ignored build output.
- Every Flutter invocation used `env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...`, one own process at a time. Tests used `--no-pub -j1 --reporter json --timeout 45s`. Final verification used `TMPDIR=/Users/sam.russell/.hermes/cache/scratch`.

## Review and fixture repairs

Reviewed all eight interrupted root/recovery test edits and both new helpers. Kept actual NextGen roots/controllers/routes, real REST boundaries and physical stock WS recovery. No replacement presentation or fabricated completion was added. Classic NavigationBar/FAB/ExpansionTile mechanisms retire as implementation details, not as authority to delete navigation/accessibility/new-chat/history/retained-evidence contracts. Operational Activity is explicitly not equated with Insights usage statistics.

- Fixed terminal-result import and all fatal analyzer infos without suppression.
- Stock JSON-RPC server request method is `approval`, not `approval.request`; `request.cancel` remains an event. This corrected false attention failures.
- Root REST lists use `data`, dashboard lists `sessions`: distinct canonical fixture preconditions.
- Root-owned voice recovery has an isolated path-provider filesystem boundary/image-picker recovery stub, not a replacement chat/controller. Recovery-chat probes use their published fake recorder adapter.
- Loopback HTTP also serves secondary clients constructing their own dashboard transport, removing `Mocked response` fixture noise.
- Shared-file IO runs outside the fake clock. Held project RPCs are released/awaited. Send lookup targets IconButton rather than RawTooltip; back navigation targets hit-testable BackButton. Cron detail has a full job response.
- Fixture owners close before widget timer invariants, not only in late addTearDown. Bounded frames finish route animations. Lifecycle transitions are paused -> hidden -> inactive -> resumed.
- WS-ticket authentication POSTs are setup, not prompt admission: no-send checks assert no actual `session.create` / `prompt.submit`.
- Initial `closure-tests` was terminated at fake-zone shared-file IO; it lacks terminal done/completed exit and is **not evidence**. Earlier subset/interrupted streams are superseded by the exact selection above.

## All-owned semantic disposition

S/F/E are actual **visible** `testDone.result` counts. Flutter widget assertions generally report as `error`, not compile failure. An early RED assertion does not verify downstream assertions.

| Owned source | S | F | E | Replacement and disposition |
|---|---:|---:|---:|---|
| `activity_pane_test.dart` | 5 | 1 | 9 | Authoritative shared feed; real root, physical WS approvals and manual refresh. Missing operational route gate retains polling/completeness/private-row contracts. 5 pass; partial/stale propagation RED plus absent operational Activity/Inbox entrypoints. Analytics is explicitly rejected as parity. Polling/row/refresh assertions remain downstream, not executed proof. |
| `attachment_preview_routes_test.dart` | 14 | 0 | 0 | Actual `NgChatView` attachment preview routes, gateway-bound `RemoteFilesClient`, exact references, bytes and lifecycle. Passing enabled contracts. |
| `chat_background_report_test.dart` | 0 | 0 | 118 | Actual REST history -> `NgChatController` -> `NgChatView`; cron/user discrimination, follow-up edit/retry wire, every internal fixture in quiet/verbose + refresh variants, exact raw report body, lazy eviction and same-State owner changes. R1: content/quiet/raw/expansion/retry RED; downstream cases are not separately proven defects. |
| `chat_dispose_stream_lifecycle_test.dart` | 6 | 0 | 0 | Actual REST stream ownership, cancellation/late callbacks, route/view disposal without cancelling another owner; teardown closes each actual gateway once. Passing enabled contracts. |
| `chat_hands_free_enabled_preference_test.dart` | 3 | 0 | 0 | Actual NextGen voice preference consumption, route observer and platform/read-aloud adapters; not merely preference visibility. Passing enabled contracts. |
| `chat_large_paste_wire_test.dart` | 2 | 0 | 0 | Actual NextGen HTTP POST with exact long-paste payload/wrapper and owner/session headers; no send callback substitute. Passing enabled contracts. |
| `chat_reattach_resync_test.dart` | 0 | 0 | 14 | Production WsClient close/reject ordering, NgChatController/View, stored IDs, physical HTTP/WS and bounded recovery gates. Physical close/reconnect, submit boundary, one-flight/backoff/lifecycle/row-watermark contracts enabled RED. Safety failures reproduced; exact read-count/no-idle-read and late-project UI expectations require product/precondition review rather than 14 distinct confirmed bugs. |
| `chat_retained_recovery_history_test.dart` | 0 | 0 | 10 | Production received/live history and route owners; saved-versus-retained provenance, inspector read-only/scroll isolation and no-replay. Real received output seeding succeeds; missing read-only retained inspector, durable receipt, refresh and empty/stale-history no-loss requirements remain RED. Inspector internals are blocked downstream. |
| `chat_voice_composer_test.dart` | 8 | 0 | 0 | Actual NextGen dictation/manual composer state and real POST payload with published `AndroidPromptContext.suffix`, preserving typed text/cursor and voice transitions. Passing enabled contracts. |
| `classic_parallel_chat_panes_test.dart` | 0 | 0 | 1 | Two actual `NgParallelChatPane`s share the gateway; distinct exact POST headers/prompts, both live streams and terminal settlement, no cross-pane reply. R2: concurrent REST ownership RED on old base; parent reports integration repair. |
| `compact_accessible_workspace_test.dart` | 0 | 0 | 2 | Actual root/sidebar and scheduled detail at 320dp/2x/safe area; title, search, filters, new chat and history accessibility. Actual 320dp/2x owner title has width zero; cron Archived/history selector is absent. Valid job-detail fixture now avoids null job data. |
| `crons_archive_scopes_test.dart` | 0 | 0 | 4 | Actual Scheduled detail and NgArchivedPage with held/failed paged reads, retained retry and human/cron authority separation. Missing job Archived selector blocks two paging/retry contracts; actual Archived route leaks cron rows and does not publish held partial pages. No fabricated archive UI. |
| `fallback_models_test.dart` | 40 | 0 | 0 | Actual `NgModelsPage` / `NgModelSettingsController`; retained shared FallbackModels component tests, atomic write/readback, preserved extras, fail-closed schema, retry, owner/profile/client replacement and late-write locks; real narrow/2x/inset interactions. Passing enabled contracts. |
| `hermes_shell_test.dart` | 11 | 0 | 5 | Actual NgMainPage/sidebar/destination routes; lazy reads, back/model identity, widths/locales/scaled semantics and attention counts. 11 pass; narrow 360dp New, layout/localization/semantics and uncapped attention presentation remain RED. Standard dashboard shell now uses authenticated physical socket fixtures, not an unauthenticated REST prerequisite. |
| `independent_receipt_review_test.dart` | 1 | 0 | 0 | Actual loopback HTTP/WS, two real same-owner controllers and Navigator routes, held older-page read and persisted turn evidence; exact current prompt/no-resubmit assertions survive. Passing enabled contracts. |
| `model_management_screen_test.dart` | 25 | 3 | 0 | Actual NextGen model catalogue/settings controller + page, authenticated/profile-scoped request fixture, private/invalid choices, partial status/schema, editing and mutation/readback contracts. R3: three invalid/private catalogue-source mutation failures. |
| `normal_gateway_fresh_chat_test.dart` | 0 | 0 | 1 | Actual loopback HTTP/WS; initial local 404 versus stored canonical baseline, write-ahead receipt at physical send, no duplicate prompt/reply across provenance and reading position/keyboard/sendability. R4: no stored canonical baseline before physical submit; downstream provenance blocked. |
| `normal_gateway_unknown_floor_lifecycle_test.dart` | 0 | 0 | 7 | All seven original create/resume/held/unavailable/malformed baseline modes; inspect real production pending store at physical socket send, preserve uncertainty, canonical/received provenance and route recreation. R5: all seven modes fail write-ahead receipt at physical submit; downstream lifecycle blocked. |
| `periodic_refresh_scope_test.dart` | 2 | 0 | 9 | Actual session model/routes and request counting for visible/hidden/background/archived authority, pin retention and Quick expiry. Explicit refresh and hidden-route checks pass. Missing periodic/Recent/Quick archive behavior, archive authority retention and background event reads remain RED. Canonical lifecycle sequence fixed. |
| `received_scope_outcome_export_test.dart` | 0 | 0 | 2 | Two viewport variants use actual loopback events/resume and actual NextGen export method channel; exact failed/completed scope association and no accidental extra submit retained. R6: two widths fail failed-state restoration before export; exports not verified. |
| `server_profile_draft_isolation_regression_test.dart` | 4 | 0 | 0 | Actual NextGen controller/sidebar ownership; draft/list/session selection isolation when owner/profile changes, including same slot. Passing enabled contracts. |
| `session_name_dialog_test.dart` | 1 | 0 | 0 | Actual NextGen name dialog and profile/session-targeted mutation, exact trimmed title. Passing enabled contracts. |
| `theme_ui_colors_test.dart` | 42 | 0 | 20 | Actual NextGen user/assistant Markdown and code, every legacy palette -> supported accent and brightness; paired ink/contrast, syntax, stateful live recolouring without remount. Shared theme/component tests retained. R7: 20 role checkbox paired-ink cases fail; same-State accent/code repaint passes. |
| `workspace_entry_point_test.dart` | 1 | 0 | 0 | Actual `NgMorePage` -> Parallel workspace -> Add chat -> real selected chat pane; same actual gateway owner. Passing enabled contracts. |
| `workspace_screen_test.dart` | 39 | 0 | 20 | Actual root/Projects/More/Unassigned routes, REST credentials and physical WS; project deletion/cwd/ownership, Markdown previews, intents/discovery/lifecycle. 39 pass including delete confirmation, actual profile/model navigation, project callbacks, Markdown routes and retained repository. Remaining discovery/project labels/refusal text/root freshness/Assets/New/share review/Activity/Inbox/dashboard feedback/Quick lifecycle are RED or candidate prerequisite failures; see triage below. |

## Product RED versus prerequisites and downstream behavior

### Confirmed boundaries on this production base

- **R1:** actual history/content/quiet/raw-body/expansion ownership and REST retry. Many cases stop at the same early presentation contract: 118 RED tests are not 118 separately isolated defects.
- **R2:** both concurrent REST POSTs occur, but the shared one-live-stream transport cancels the first pane. The parent reports this repaired in its combined branch; this base intentionally does not import that production fix.
- **R3:** private/invalid catalogue-source assignments fail fail-closed expectations.
- **R4/R5:** real HTTP/WS and actual pending-store preference at physical send. Local 404 is not stored canonical history; absent receipt cannot justify rewriting unknown floor as zero. Baseline/durable-admission prerequisites block later provenance/recovery proof.
- **R6:** failed inflight state in actual resume is not restored as `chat.error`; export assertions are downstream, not verified exports. Final receipt runs have no closed-socket fixture errors.
- **R7:** Markdown checkbox ink is not paired with its role surface; cached code/accent repaint passes.
- **Operational surfaces:** `/activity` opens `NgInsightsPage`, so tests fail explicitly before treating analytics refresh as operational polling. Inbox/cron Archived controls are absent; actual Archived leaks cron rows and omits progressive held pages.
- **Recovery safety:** after physical prompt emission and close, Send remains enabled with uncertain acceptance; definitive refusal/pre-wire bind loss fails to restore composer. Created-session recovery does not read detached history. Retained inspector/write-ahead receipt are absent; empty/stale no-loss checks remain enabled.
- **Root/freshness:** no periodic session timer; background socket changes still issue reads. Actual large-text/localized sidebar overflows and compact long title has zero width. Root bypasses Quick/Project choices/share review; Quick binding lacks lifecycle record.

### Candidates/prerequisites not promoted to independent confirmed bugs

- Recovery exact read counts, idle-reconnect read prohibition, old exponential schedule and late project label remain enabled. Distinguish normal NextGen subscription rebinding/canonical refresh and project-presentation prerequisites from duplicate-submit/lost-output proof. Their downstream assertions are not claimed reached.
- 360dp New fails to mount expected chat. Keep RED without claiming later send assertions ran; 900/1200 operations pass after separating authentication from mutation.
- Attention has 250 physical requests, but the UI badge derives from loaded session authority. Exact uncapped presentation requires combined review, not an unsupported-request fixture explanation.
- Folderless project creation is refused, but explanatory text is absent. REST-only Projects/unreachable-dashboard feedback need capability/precondition review, not a claim that forbidden mutation occurred.
- Assets discovery failure is a baseline candidate, not proof of download/owner leak. Parent reports media/files/content/export fixes on combined production, which this base predates.
- Three deactivated-ancestor teardown exception prints remain secondary to shell layout/semantics failures. They are **not** independent product bugs or fixture-clean pass evidence. Final selected runs have no missing-plugin, pending-timer, mocked-response, invalid-lifecycle or closed-StreamSink diagnostics.

## Integration gate left open

This is analyzer-clean test-source closure, not product acceptance. Integrate with parent production repairs and rerun relevant enabled RED contracts on the combined base. Missing features, canonical prerequisites, exact legacy operational requirements and accessibility teardown interactions need combined review. No full suite/native/device/emulator/publication or installed-Hermes changes were performed.
