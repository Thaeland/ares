# NextGen final test migration — shard 4

Branch `fix/ng-final-tests-4`, base `b8dc473c`. Ownership: the exact 25-file manifest in `ares-ng-final-migration-4.json`. Production and pre-existing support files remained read-only. No native/emulator/full-suite/dependency/version/push/tag/release work was performed.

**Not release-ready.** These are behavioural ports, including enabled product RED requirements, not approval to drop meaningful Classic functionality. Compile and completed-test evidence are distinguished below; interrupted streams are never pass evidence.

## Exhaustive 25-file migration/coverage map

| Assigned file | Real NextGen replacement / retained behavioural assertions |
|---|---|
| `test/activity_source_integration_test.dart` | NgSessionsModel refresh generations, raw page offsets/scan bounds, stale metadata, lineage projection and actual sidebar open identity. Under-reported-page and duplicate-row freshness expectations stay enabled. |
| `test/audit207_recovery_composer_test.dart` | Actual NextGen view/controller with JSON-RPC and REST/SSE peers: Stop acknowledgement vs terminal, preidentity create/admission races, exact interrupt identity/count, terminal-first/rejection/disposal, delayed old turn, typed/attachment retention and cancellation. |
| `test/chat_composer_draft_test.dart` | NextGen REST editor persistence/remount, non-destructive share prefill, immutable account binding across endpoint changes, delayed clear/send hydration, exact one POST and durable rejected/accepted draft ownership. |
| `test/chat_draft_activity_reload_test.dart` | Actual NextGen composer plus FIFO SharedPreferences/OperationalActivityStore physical reload: four race/clear combinations preserve reopened and durable canonical draft bytes. |
| `test/chat_hands_free_voice_test.dart` | Actual NextGen hands-free start/consent, REST/gateway/reconnect completion, public reply-only speech, newer draft/owner/lifecycle/route revocation and compact keyboard bounds. Pinned Stop maps to the actual active composer stop button, with icon, hit target and stop effects, not a retired Classic key. |
| `test/chat_late_rejection_route_test.dart` | Two real NextGen controller/view owners share production gateway presentation leases; held canonical prompt rejection cannot overwrite newer typed or cleared canonical draft, visibly or durably. |
| `test/chat_recorded_voice_test.dart` | Actual NextGen record/review/pause/resume/transcription controls; canonical receipt identity, REST Authorization/body/SSE admission, no-token/mismatched/refused receipt safety, typed and attachment retention, cleanup and no duplicate send. |
| `test/chat_space_storage_ui_test.dart` | Actual Projects migration, exact immutable session/cwd retry and non-destructive local placement; actual localized Projects create/rename refusal, rollback and explicit retry operations (not merely read-only preview visibility); profile-isolated migration source. |
| `test/chats_crons_navigation_test.dart` | Actual NgSessionsSidebar/NgMainPage navigation: default human source filtering, actionable request identity/settlement, ended cron listing and server search, pushed Scheduled destination. |
| `test/classic_parallel_keyboard_test.dart` | Actual NgParallelWorkspacePage/NgParallelChatPane/NgChatView phone/landscape × keyboard × text scale × draft length matrix, hit targets/internal scroll, focused second-pane identity, outer chrome folding/restoration and 94% context usage. |
| `test/completion_cue_player_test.dart` | Shared sound/Silent/mute/dedupe plus actual NextGen canonical and REST completion, terminal-only cue and foreground/background ownership. Async gateway delivery is drained before plain-test cue assertions. |
| `test/crons_upcoming_history_test.dart` | Actual NgScheduledPage jobs/detail/run HTTP, future-before-first-run, exact run navigation, timezone provenance, connection replacement, capability/error/retry/stale rows, delivery target and lifecycle/polling requirements. |
| `test/fleet_primary_classic_test.dart` | Actual NextGenHome fleet-primary signature selection and landing; exact prior last-used connection preference is not mutated by primary launch. |
| `test/home_config_restore_test.dart` | Actual NextGenHome/connect/settings/main/chat routes, quick/share native intent consumption, public text/file content and no autosend, encrypted file-picker import/reload with secret preservation, merge/replace and empty REST dashboard URL. |
| `test/large_session_restore_test.dart` | Real REST latest-60 history/SSE: usable editor during held hydration, exact Bearer prompt POST, failed-send recovery, stale reload/newer-turn fence and Stop cancellation history release. |
| `test/model_picker_classic_chat_test.dart` | Actual NextGen model sheet with exact explicit_only wire trust split, configured credentials, provider Show/Hide and per-model Hide, pinned-model exception, all-hidden feedback and unfiltered provider merge. |
| `test/normal_gateway_persisted_turn_wire_test.dart` | Independent real loopback HTTP ticket/history + WS JSON-RPC: new/stored owners, exact create/cwd/submit identity, persisted row receipts, long 60-row pagination, content/tools/reasoning dedupe, idempotent reread and true controller/view reopen without resubmit. |
| `test/normal_gateway_unknown_floor_route_test.dart` | Independent real HTTP/WS NextGen open/create/resume/submit/history for pending, first-404, empty and older opening history; exact canonical owner and one prompt/reply after hydration, no disposal resubmit. |
| `test/prepared_image_composers_test.dart` | Actual NextGen canonical first upload plus empty/restored/edited image journals: frozen versus fresh path, immutable/new submission identity, mismatched receipt retention, explicit no-autosend recovery, cleanup cannot consume recovery bytes. |
| `test/recovery_owner_root_teardown_test.dart` | Actual HermesApp→NextGenHome→NgChatView, pending approval captured before same-value credential mutation, synchronous owner/epoch revocation and stale callback rejection, fresh exact deny, root replacement handler ownership, activity/draft/controller/scroll cleanup. |
| `test/session_archive_navigation_test.dart` | Actual NextGen chat/sidebar/Archived and REST/dashboard mutation snapshot, exact revision/generation/request ID/archive/unpin bytes, confirmation readback, rich metadata/canonical identity, late parent projection and duplicate-pending mutation fences. |
| `test/slash_command_controller_test.dart` | Shared parser/catalog/dropdown/execution/refusal cases retained; actual NextGen dispatch/fallback/local output, timeout/refusal no-prose, stale expansion/editor lease, catalogue failure/invalidation, model/resume owner filtering, disposal and durable draft reopen. |
| `test/timeline_spec_regressions_test.dart` | Actual NextGen controller/view reasoning/text/tool append identity across three receipt flags, including independent ordered R1/A/tool/R2 run assertions; authoritative canonical history must not discard an unproven received run merely because a later saved reply exists. |
| `test/workspace_home_progressive_test.dart` | Single actual NextGen session authority: server pins and Quick deadlines, trailing/coalesced refresh, machine-heavy raw offsets, held Chats→Crons source sharing, plus real Dashboard HTTP profile/query/offset decoding. |
| `test/workspace_sessions_progressive_test.dart` | Actual sidebar/Unassigned/Archived plus NgSessionsModel authority: source/classification/search/Quick reachability, preview/error/retry retention, rename/move/remove revision fences, scope/disposal/paused refresh, archived polling and project metadata authority. |

## Scope and retirement decisions

- Added helpers only: `test/support/ng_migration_d4_draft_chat.dart`, `ng_migration_d4_nav_fixture.dart`, `ng_migration_d4_wire_chat.dart`. These mount production controllers/views/scopes and substitute external HTTP/WS/platform boundaries, never emulate a removed Classic screen or its testing API.
- Classic duplicate Home/Chats lists map to one `NgSessionsModel` authority and actual sidebar. Old five-row layout caps map to NextGen bounded visible-fill assertions; progressive usability, source exclusion, retained rows and honest uncertainty remain required, not retired.
- Classic Upcoming/History chips map to actual Scheduled list → detail → exact stored run → back. Timezone, stale data, scope and retry obligations remain enabled even when the current product lacks them.
- Classic local Spaces CRUD layout is not restored. Its refusal/feedback/retry obligation is exercised through actual Projects create/rename; local migration remains non-destructive and profile-scoped.
- Classic parallel context-header widget is retired only as duplicate chrome: NextGen retains its owner-bound chat `AppBar` while outer workspace/tab chrome folds. The full geometry, owner identity, focused pane, context usage and keyboard-recovery assertions remain. No removed `ChatContextHeader` is falsely asserted as NextGen UI.
- Slash duplicate Classic widget cases map to retained same-file NextGen cases and named tests in existing `nextgen_slash_exec_test.dart`, `nextgen_slash_suggestions_test.dart`, `composer_review_regression_ng_test.dart`, `composer_recheck_regression_ng_test.dart` and `nextgen_model_picker_test.dart`. The detailed case-name mapping is in the local `voice-map.md` report. Shared parser/catalog/execution/refusal coverage was not retired.
- Central review rejected two initially weakened timeline mappings: merged `R1R2` is not equivalent to independent append runs; canonical-only replacement is not equivalent to canonical + unproven received content. Both original safety expectations were restored as active NextGen assertions.
- `TextField.enabled == null` means enabled by Flutter default; tests assert `enabled ?? true`, not an artificial explicit-true constructor field. Send operations pump the rebuilt enabled button before tapping and assert the actual wire call. These are fixture corrections, not behavioural weakening.

## Slash screen cases: explicit old → actual NextGen assertion map

| Removed Classic case(s) | Concrete NextGen assertion(s) |
|---|---|
| command with arguments; `/title A B` exact RPC | Same file: `arguments cross slash.exec exactly and output is a local card`. Also `nextgen_slash_exec_test.dart`: `/help runs through slash.exec with the exact params...` asserts exact `title Trip planning`. |
| picked command persisted as draft | Same file: `a picked NextGen command is persisted as the draft`; `nextgen_slash_suggestions_test.dart`: `tapping a row fills the composer, keeps focus...`. |
| prefill fills without send | Same file: `new typing wins over a delayed prefill response`; shared result-shape prefill case. `nextgen_slash_exec_test.dart`: `a prefill puts the text back in the composer...`. |
| timeout and post-write disconnect are delivery-unknown, never prose | Same file: `timeout preserves the command and never submits it as prose`; `nextgen_slash_exec_test.dart`: `a gateway error that is not a refusal shows, without a fallback...`; `nextgen_slash_exec_wire_test.dart`: `a gateway error shows without a fallback; a dropped socket is delivery unknown`. |
| catalogued unsupported/refusal hint/4001 reason shapes | Same file: `refusal detail remains local and cannot become a prompt` and `catalog failure plus gateway refusal stays local and never becomes prose`; shared refusal parsing cases remain. `nextgen_slash_exec_test.dart`: `a refusal from both stages keeps the draft...`. |
| transport 4001/non-command error keeps dropdown; `unsupported_session_field` is not refusal | Same file shared refusal/controller cases plus `a command execution failure does not poison its catalogue row`; `nextgen_slash_exec_unit_test.dart`: `refusals are #303's: the exact reason, or the legacy forms` and `the explicit dispatch redirect, and nothing broader`. |
| refused command dropdown learning; argument refusal must not hide bare command; 4018 execution failure must not poison | Shared `learned refusals` cases remain for the shared controller. Actual NextGen case `an argument refusal does not hide its bare catalogued command` and `a command execution failure does not poison its catalogue row` assert NextGen's scoped catalogue authority. |
| unknown command outside catalogue falls back to plain prompt | `nextgen_slash_exec_test.dart`: `unknown words and paths go out as prompts, unchanged` and `before the catalogue loads...uses Classic's fallback set`. |
| bare `/model`, `//model`, `/MODEL` remain local; model arguments not discarded | Same file: `/model stays local, while arguments are never discarded`; `nextgen_slash_exec_test.dart`: `/new, /reset, /stop and /model stay in the app`; `nextgen_slash_exec_unit_test.dart`: parser/local-route cases cover casefold and slash canonicalization. |
| `/sessions` filters/open owner, `/resume` cancel restores line, embedded resume notice | Same file actual resume picker: `resume lists only human chats and opens through its owner`, `cancelling resume restores its exact query and sends nothing`, and `embedded resume cannot pop its owning route and returns the command`. `/resume old` is a supported picker query in NextGen, so preservation is asserted instead of treating its argument as invalid. |
| fresh send directive exactly once/private expansion | Same file: `send directive submits expanded private text exactly once`; `nextgen_slash_exec_test.dart`: `a send directive from slash.exec shows its notice and is submitted once`. |
| refusal after catalogue timeout / catalogue failure never prose | Same file: `catalog failure plus gateway refusal stays local and never becomes prose` and `editing while a catalogue query is held runs neither draft`; `nextgen_slash_exec_test.dart`: slow-catalog fallback case. |
| model discovery failure preserves shortcut; later discovery cannot consume newer draft/route | Same file active case: `model inventory failure preserves the local shortcut for retry`; `/model` argument ownership case. Route disposal is asserted by `disposing during catalogue load never dispatches or prompts`; the NextGen model sheet opens before its inventory read, so the former pre-open Classic race has no equivalent phase. |
| new typing beats delayed prefill | Same file: `new typing wins over a delayed prefill response`. |
| two taps execute once | `nextgen_slash_exec_test.dart`: `a second tap while a command is being decided runs it once`; same file exact one-RPC assertions on normal dispatch. |
| old refusal cannot poison reconnected catalogue | Same file: `a reconnect invalidates the scoped NextGen catalogue`; shared memory-reset/held-old-catalog cases remain. `nextgen_slash_exec_wire_test.dart`: `-32601 is remembered for that socket only`. |
| delayed send directive cannot take newer composer ownership | Same file active case: `a delayed send directive cannot submit after a newer draft takes ownership`. |
| refused draft survives dispose/reopen | Same file: `a refused command draft survives route disposal and reopen`. |
| sessions shortcut cannot pop unrelated route | Same file: `embedded resume cannot pop its owning route and returns the command`, using the production modal picker and retaining the owning `NgChatView`. |
| dispose during held catalogue read never sends prose | Same file: `disposing during catalogue load never dispatches or prompts`. |

All original non-widget trigger, filtering, cache, failure, executable-set, refusal-memory, dropdown, wire-shape, result-shape, alias, invalidation and held-old-catalog tests remain in the assigned file.


## Product RED source/reproduction inventory

Run an entire named file with:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json --timeout 30s test/FILE.dart
```

- `activity_source_integration_test.dart`, `workspace_home_progressive_test.dart`, `workspace_sessions_progressive_test.dart`: `lib/nextgen/ui/sessions_sidebar.dart` refresh collects pages privately until completion, trusts page completion, retains first duplicate metadata and lacks local-rename revision protection. Active assertions retain partial usable rows, raw offsets, metadata freshness and exact no-duplicate held source reads.
- `audit207_recovery_composer_test.dart`: `NgChatController.stop/send/_isMine` and `NgChatView._send` expose preidentity Stop, stale turn identity, local draft and acknowledgement/terminal risks. Assertions retain exact interrupt and submit counts, draft/attachment content and no uncertain resend.
- `chat_composer_draft_test.dart` / `large_session_restore_test.dart`: REST `_sendRest` dispatch returns before authoritative admission; asynchronous refusal and stale history/reload must not lose the original draft or newer completed turn.
- `chat_hands_free_voice_test.dart`: actual consent, compact controls, speech ownership and root replacement remain required. The root replacement probe observed `_onHandsFreeRouteChanged` consulting `ModalRoute.of` on a deactivated context; this is an enabled product error, not caught/ignored away.
- `chat_recorded_voice_test.dart`: `_sendRecordedVoice` must retain recording until a matching canonical or REST receipt, including mismatched, HTTP/SSE-refused and tokenless completions.
- `completion_cue_player_test.dart`: REST terminal completion must invoke the selected cue; streaming and background/failed/interrupted paths must not cue.
- `crons_upcoming_history_test.dart`: `NgScheduledPage` must retain timezone provenance, capability guidance, operational retry, stale rows and visible lifecycle refresh, with immutable connection ownership.
- `chat_space_storage_ui_test.dart`: actual Projects mutation refusal must provide localized feedback, rollback and same-operation retry, not just dismiss the dialog or render a migration preview.
- `model_picker_classic_chat_test.dart`: REST-only model discovery must use the real compatible API transport and not invent ambient credential trust.
- `session_archive_navigation_test.dart`: confirmed late archive must update its still-owned parent after child disposal; failed and pending mutations must remain retryable/fenced. Mutation-snapshot request identity is retained.
- `slash_command_controller_test.dart`: late send directives must revalidate editor ownership; refused/local commands cannot become prose; model inventory failure must retain retry text; resume filtering must not leak machine sources.
- `timeline_spec_regressions_test.dart`: `NgAssistantItem.reasoning` aggregation must not erase append order around tools, and `_setRows` must not treat body similarity/later saved answer as proof to retire an unproven received projection.

RED expectations are intentionally enabled. Downstream assertions after a failing requirement are not represented as verified. A fixture exception is not automatically labelled a product bug; final results below retain that distinction.

## Verification and interruption accounting

All Flutter invocations used the shared slot runner; only one shard-owned Flutter verification process was active at a time. Raw reports and command manifests live under `build/ng-final-migration-4/` (gitignored). Counts must come from complete JSON terminal `done` events and distinguish visible, hidden, errors and skips.

- `iteration4-analysis.log`: all 25 owned tests plus three new helpers, `--no-pub --fatal-infos`: **No issues found**, actual wrapped analyze exit 0. This preceded the final fixture corrections; the final analysis gate is recorded separately below.
- Early scratch wrapper invocation failed in argparse before Flutter and was not counted as execution. The scratch verifier now supports intermixed arguments and propagates the wrapped exit code.
- Deliberate interruptions: `draft-first` (real filesystem future in widget fake-async); `nav-first` (virtual `pumpEventQueue` not advanced); `all25-first` (real loopback open awaited in fake-async); `wire-bounded` (`loadOlder` real I/O awaited outside `runAsync`); `all25-second` (a previously-created fake-zone opening future awaited from `runAsync`); `last9` (two remaining virtual `pumpEventQueue` waits in the background/visibility widget). Each raw stream is preserved as `*-interrupted.partial.jsonl`, **without terminal done and without a completed-batch claim**. All were explicit shard-owned `process_manage.kill`, not a tool timeout, shared-slot cancellation or assertion-result gate.
- The queued `final` large invocation was cancelled before acquiring a slot or launching Flutter in response to parent steering; its empty report contains no test evidence.
- After each deliberate stop the matching descendant Flutter process was checked absent. No unrelated process or shared-slot holder was killed. The interruption record contains the checks; slot holders from other worktrees were left untouched.
- The isolated-file verifier now has a real 120-second watchdog that begins **only after the runner prints slot acquired**, not while waiting. It terminates only its own process group and reports exit 124 on timeout; JSON without `done` remains incomplete. Flutter's per-test timeout flag is retained but was not relied upon to bound a widget fake-async deadlock.

### Final completed evidence

- `isolated-sessions-tests.jsonl`: complete isolated `workspace_sessions_progressive_test.dart`, **12 visible successes, 3 visible failures, 11 visible errors**, 1 hidden loading success, **zero skips**, terminal `done.success=false`; actual wrapped test exit 1. Slot stderr states `wait=222.6s`; Flutter itself completed in 4.040 seconds. The virtual-event-queue hang is fixed. Remaining failures are explicit content/classification/retry/progressive/owner assertions, not the former deadlock. This is the next smallest verified result after parent steering.
- Remaining files run as separate, serial, real-time-bounded commands, each with its own report and required terminal done; no further large batch is used. Their final counted disposition and final fatal-infos gate are recorded below. No green whole-shard test claim is made.
### Exhaustive final executed disposition

All **25** exact manifest files compiled and each completed a separate serial Flutter test command with a terminal `done` event. The source SHA-256 in the per-file ledger matches the final test source for every file. There are no excluded or unexecuted manifest files. This is not a project-wide/full-suite run.

Aggregate visible results: **216 successes, 7 failures, 90 errors, zero skips**. Hidden results: **25 loading successes**, zero loading failures/errors/skips. The streams contain 99 error events (multiple events can belong to one failed visible case). **4 files pass in full; 21 remain RED.** RED is not reported as a successful parity gate.

| Manifest file | Visible success | Visible failure | Visible error | Hidden success | Skips | done.success | Final raw report |
|---|---:|---:|---:|---:|---:|---|---|
| `test/activity_source_integration_test.dart` | 8 | 3 | 0 | 1 | 0 | `false` | `file-00-tests.jsonl` |
| `test/audit207_recovery_composer_test.dart` | 5 | 0 | 8 | 1 | 0 | `false` | `file-01-r2-tests.jsonl` |
| `test/chat_composer_draft_test.dart` | 4 | 0 | 3 | 1 | 0 | `false` | `file-02-tests.jsonl` |
| `test/chat_draft_activity_reload_test.dart` | 4 | 0 | 0 | 1 | 0 | `true` | `file-03-tests.jsonl` |
| `test/chat_hands_free_voice_test.dart` | 14 | 0 | 7 | 1 | 0 | `false` | `file-04-tests.jsonl` |
| `test/chat_late_rejection_route_test.dart` | 2 | 0 | 0 | 1 | 0 | `true` | `file-05-tests.jsonl` |
| `test/chat_recorded_voice_test.dart` | 0 | 0 | 9 | 1 | 0 | `false` | `file-06-tests.jsonl` |
| `test/chat_space_storage_ui_test.dart` | 4 | 0 | 4 | 1 | 0 | `false` | `file-07-r2-tests.jsonl` |
| `test/chats_crons_navigation_test.dart` | 4 | 0 | 2 | 1 | 0 | `false` | `file-08-tests.jsonl` |
| `test/classic_parallel_keyboard_test.dart` | 62 | 0 | 1 | 1 | 0 | `false` | `file-09-tests.jsonl` |
| `test/completion_cue_player_test.dart` | 5 | 0 | 1 | 1 | 0 | `false` | `file-10-tests.jsonl` |
| `test/crons_upcoming_history_test.dart` | 6 | 0 | 9 | 1 | 0 | `false` | `file-11-r2-tests.jsonl` |
| `test/fleet_primary_classic_test.dart` | 1 | 0 | 0 | 1 | 0 | `true` | `file-12-tests.jsonl` |
| `test/home_config_restore_test.dart` | 8 | 0 | 0 | 1 | 0 | `true` | `file-13-tests.jsonl` |
| `test/large_session_restore_test.dart` | 0 | 0 | 4 | 1 | 0 | `false` | `file-14-r2-tests.jsonl` |
| `test/model_picker_classic_chat_test.dart` | 6 | 0 | 1 | 1 | 0 | `false` | `file-15-r2-tests.jsonl` |
| `test/normal_gateway_persisted_turn_wire_test.dart` | 0 | 0 | 8 | 1 | 0 | `false` | `file-16-r2-tests.jsonl` |
| `test/normal_gateway_unknown_floor_route_test.dart` | 0 | 0 | 4 | 1 | 0 | `false` | `file-17-r2-tests.jsonl` |
| `test/prepared_image_composers_test.dart` | 3 | 0 | 1 | 1 | 0 | `false` | `file-18-tests.jsonl` |
| `test/recovery_owner_root_teardown_test.dart` | 0 | 0 | 2 | 1 | 0 | `false` | `file-19-tests.jsonl` |
| `test/session_archive_navigation_test.dart` | 2 | 0 | 4 | 1 | 0 | `false` | `file-20-tests.jsonl` |
| `test/slash_command_controller_test.dart` | 62 | 0 | 7 | 1 | 0 | `false` | `file-21-tests.jsonl` |
| `test/timeline_spec_regressions_test.dart` | 0 | 0 | 4 | 1 | 0 | `false` | `file-22-r2-tests.jsonl` |
| `test/workspace_home_progressive_test.dart` | 4 | 1 | 0 | 1 | 0 | `false` | `file-23-tests.jsonl` |
| `test/workspace_sessions_progressive_test.dart` | 12 | 3 | 11 | 1 | 0 | `false` | `isolated-sessions-tests.jsonl` |

- Final `flutter analyze --no-pub --fatal-infos` on **all 25 + all three new helpers**: **No issues found**, actual process exit **0**, `final-r2-analysis.log`. No ignore or analysis exclusion was introduced.
- `git diff --check`: required clean at final commit. No dependency/lockfile/production edits.
- Final reports/ledger: `per-file-results.json`, `final-aggregate.json`, the individual raw reports above and their exact `*-test-command.json` invocations, all under `build/ng-final-migration-4/`.
- The only complete earlier diagnostic batch was `nav-bounded` (10 visible successes, 5 failures, 1 error, two hidden loading successes, no skips, done false); it is **not** added again to these final totals.

### Remaining failure classification and handoff cautions

Do not classify every RED as an independent new product regression. The named behavioural assertions remain enabled, and the final reports also expose teardown/resource failures:

- Actual loopback wire tests complete, but several otherwise-valid content cases fail Flutter's pending-timer invariant. Recorded stacks include `WsClient._startHeartbeat`, `NextGenGateway.connected/_backoffWait`, and returned HTTP-connection timers. These virtual resource-ownership failures are not compile failures or an unfinished test process. Their exact raw stacks are retained; production gateway teardown and test fake-async HTTP lifetime must be reconciled by the integrating owner rather than ignored.
- The Scheduled root-navigation and slash reconnect cases also expose uncancelled `connected`/backoff timers. They remain enabled RED, not declared obsolete.
- The archive pending-mutation probes record `ScaffoldMessenger.showSnackBar` after the owning Scaffold has gone. This is preserved as a stale-route feedback/lifecycle error with its stack, not swallowed by the fixture.
- Real-platform recorder restoration was a fixture leak: the shard-owned chat fixture now supplies the existing `FakeRecorder`; no production recorder or existing support was changed. The final affected files were individually rerun. Timeline's HTTP fixture now explicitly supplies and asserts its deployment-token credential rather than failing before history decode for lack of auth.
- NextGen Projects has two visible Destination labels while migration preview is open; the assertion now scopes to the actual `SpaceMigrationPreview`, preserving the selected target rather than falsely requiring one app-global label. Rename popup transitions are pumped before asserting the real editor. API-only picker endpoint absence now produces an explicit required-wire assertion rather than `lastWhere` throwing.
- Previously killed large streams and the cancelled queued command remain diagnostic only. **Every final table row above has normal terminal done; none timed out or was killed.** No final real-time watchdog fired.

No release readiness, native/manual verification, all-feature operational parity or full-suite success is inferred from this migration. Parent owns production fixes and combined runtime/native/full-suite integration.
