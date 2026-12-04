# Shard C NextGen test migration

Scope: manifest `ares-ng-migration-c.json`, base `57e5c1ea`, branch `fix/ng-test-migration-c`. Production is read-only. This is an in-progress migration, not a completed parity gate.

## Verified coverage mapping

| Owned file | NextGen equivalent and retained assertions | Verification |
|---|---|---|
| `test/table_preview_test.dart` | Removed only the duplicate Classic loop. The same 20 NextGen width × brightness × RTL/2x cases still mount `NgChatView` and assert viewport bounds, minimum column width, Markdown formatting, real link recognizers and no rendering exception. Screenshot opt-in retained for NextGen. | `ng-c-render-table.jsonl` |
| `test/render_offthread_page_test.dart` | All eight cases retained. Replaced Classic `MessageBubble`/`ChatScreen` with actual `NgChatController` history and `NgChatView`. Retains streaming no-per-token parsing/cache identity; stored 20KB background parsing; 74KB widget background parse; both truncated history/stream fixtures and complete-file notices; contribution-slot identity. | `ng-c-render-table.jsonl` |
| `test/delivered_files_test.dart` | Every parser and widget case retained; production NextGen history renders deliveries. Lazy download, exact requested path, preview bytes, image no-eager-request, MEDIA/Markdown deduplication, quoted/user/streaming inertness preserved. | `ng-c-deliveries.jsonl` |
| `test/session_files_navigation_test.dart` | Duplicate Classic/NextGen loop collapsed to NextGen. All original unique contracts retained, including the two formerly Classic-only server-browser fallbacks, now RED. Eleven NextGen cases pass: runtime replacement audio revocation (held and playing), owner/profile downloads/disposal, expanded-tree refresh, resize/draft identity, exact reference grammar, guarded save conflict hash/readback, directory change, restricted file and stock gateway read-only/refused-save behavior. | `ng-c-session-files.jsonl` |

Shared additions are confined to `test/support/ng_migration_c_chat.dart`: real NextGen view/controller mount and transport/files substitution, not a Classic compatibility shim.

## Production blockers: focused RED reproductions

### C-FILES-1: server file browser lost for non-local backend and draft

Command (serial, no native process):

```
env -u PYTHONPATH flutter test --no-pub -j1 --reporter json test/session_files_navigation_test.dart
```

`ng-c-session-files.jsonl`: terminal `done.success=false`; 11 visible successes, 2 visible errors, no skips, one hidden loading success. Both failures are `Found 0 widgets with text "Browse server files"` after opening the real NextGen Attach sheet:

- `NextGen: non-local backend keeps the server file browser`
- `NextGen: a draft chat keeps the server file browser`

The old unique tests require actually opening `FilesScreen`, no `SessionFilesView`, no premature-session warning, and no `prompt.submit`, `session.create`, or unguarded `/api/fs/write-text`. They remain runnable RED; no `skip`, exclusion, or weakened visibility-only substitute was added.

Trace: `NgChatView._attach` (`lib/nextgen/ui/chat_view.dart`) offers Photos, Camera, native Files, capture, snippets and status. It has no server-browser fallback for a not-yet-started session or non-local terminal backend. Production must supply an owner-bound equivalent; tests must then run through it, not delete this contract.

## Execution evidence

Raw reports are under `/Users/sam.russell/.hermes/cache/scratch/` (resolves to `/Volumes/Storage/Hermes/scratch/`).

- `ng-c-render-table.jsonl`: 28 visible successes, 2 hidden loading successes, zero errors/failures/skips, terminal `done.success=true`.
- `ng-c-deliveries.jsonl`: 21 visible successes, 1 hidden loading success, no failures/errors/skips; terminal `done.success=true`.
- Targeted `flutter analyze --no-pub --fatal-infos` for each migrated file and the new support file succeeds; logs `ng-c-render-analysis.log`, `ng-c-deliveries-analysis.log`, `ng-c-session-files-analysis.log`.
- Fresh worktree needed `env -u PYTHONPATH flutter pub get`; initial analysis before package resolution failed and was not counted as source evidence. No dependency/version edits intended.

Remaining manifest files are not declared migrated by these results. Parent must not infer a full shard or project-wide pass.

## Additional ownership and recovery results

| Owned file | Preserved operational contract | Result |
|---|---|---|
| `test/chat_approval_route_ownership_test.dart` | Both old stacked-chat variants now mount two actual `NgChatView`/`NgChatController` owners on a shared gateway. Incoming approval binds only the immutable target runtime; Deny returns the exact payload once, including a stale same-frame button callback and server cancellation inside the transport callback. No prior/target route is popped. The third shared `GatewayApprovalDialog` test still holds a response below a newer prompt and asserts it removes only its own route. | All 3 pass. |
| `test/chat_clarify_batch_test.dart` | Retired the fake Classic application session, not its safety contracts. Actual NextGen inline batch sends all qid/answer pairs together once (different presentation from Classic one-modal-per-question). Retains cancellation of an older batch below an approval, all questions answered, same-frame cancellation and later unrelated requests. Outstanding batch resumption after an approval stays required; a new stale-callback request-ownership probe is added. | 3 pass, 2 RED. |
| `test/rest_legacy_turn_keepalive_test.dart` | Mounts `NextGenHome`, not just a controller: actual REST SSE send publishes app-wide `nextGenOngoingActivities`, and completion/disconnect release it. Exact POST path, Bearer credential, one-send/no-replay assertions added. Disconnect recovery of the original composer prompt remains required. | Normal completion passes. Disconnect releases activity but loses the composer draft: RED. |

### C-CLARIFY-1: an unrelated approval strands the outstanding batch

`a newer approval does not strand unanswered batch questions` in `chat_clarify_batch_test.dart`:

1. Open real NextGen batch `r1` with q1/q2; choose One B without sending yet.
2. Receive/answer separate approval `approval-1`.
3. Gateway still contains open `r1`, but neither question is rendered again. RED: `Found 0 widgets with text "First question?"`.

Original Classic coverage required finishing the remaining batch questions after a nested approval. NextGen's whole-batch presentation is explicitly mapped, but losing unanswered questions is not treated as an obsolete layout detail. Trace: `NgChatController._onServerRequest` assigns a single `request`; `_answer` clears it without restoring another still-open request.

### C-CLARIFY-2: stale clarify callback answers the WRONG request (safety blocker)

`a stale clarify callback cannot answer a newer approval` in `chat_clarify_batch_test.dart` reproduces a same-frame ownership violation, without disposing a widget or manually mutating the controller:

1. Capture the still-mounted real batch Answer button after selecting One B and Two A.
2. Deliver newer `approval-1` and `tester.idle()` to drain the request stream **without a rendering frame**.
3. Invoke the older Answer callback while its panel is still mounted.
4. Actual recorded response: `('approval-1', {'answer': 'One B'})`. Expected: no response from the obsolete callback; the newer approval remains open.

Trace: `_InputPanelState` calls `widget.chat.answerClarify(...)` without a captured request ID. `NgChatController.answerClarify` and `_answer` operate on whichever `request` is current, rather than validating the originating method/ID. Production must bind and revalidate the request identity and kind; do not just catch the UI error or weaken the test.

### C-REST-1: SSE disconnect drops the original composer draft

`mid-turn SSE disconnect releases the REST turn registration` in `rest_legacy_turn_keepalive_test.dart` sends through the real NextGen root and REST client. Exact one POST is recorded. The mid-stream ClientException releases the global ongoing activity (that assertion passes), but the composer is empty instead of `Interrupted REST turn`. The former Classic unique no-draft-loss assertion remains RED. Trace: `NgChatController._sendRest.onError` sets `error` and finishes the turn, while `NgChatView` has already cleared the composer on successful initial dispatch. No auto-retry is permitted as a recovery fix.

## Final checkpoint (partial shard; NOT complete)

All commands used `env -u PYTHONPATH`; final test commands also explicitly set `TMPDIR=/Users/sam.russell/.hermes/cache/scratch`. Only one shard-C test process ran at a time, `--no-pub -j1 --reporter json`. No full suite, emulator, native build, production change, dependency/version edit, push, tag or release was performed.

- `ng-c-focused-analysis-final.log`: fatal-infos analysis of all seven migrated test files plus the new support file: **No issues found**.
- `ng-c-green-final.jsonl`: the four completed green files (table, renderer, delivered files, approval ownership): **52 visible successes**, 4 hidden loading successes, **zero failures/errors/skips**, terminal **`done.success=true`**. SHA-256 `3c32a8d13d9ef3341fa09fc90d967609b05e5780cb166a960ab32d968c12fd0c`.
- `ng-c-red-final.jsonl`: clarify, REST keepalive, session-files contracts: **15 visible successes, 5 visible errors**, 3 hidden loading successes, **zero skips**, terminal **`done.success=false`**. SHA-256 `a935f865f8ddfd3be4d18932d04868e5581ca80cccb31cc03156284b62cadc12`.
- An early root keepalive fixture attempt hung waiting for send before pumping the rebuilt enabled NextGen Send button. It was terminated at the command timeout; that partial stream is not pass evidence. The corrected fixture uses bounded pumps, starts an actual new chat in the root, and final execution above completed normally.
- Verified green chunks: `b280fb27` (renderer/table/deliveries and isolated NextGen support) and `9e96b7ee` (approval ownership).

The shard is incomplete: seven owned test files have been migrated, four pass in full, three contain five explicit production RED probes. The other 49 manifest entries are unchanged and still require migration/revalidation; no claim is made that the identified production bugs explain every unmigrated file.

## Exhaustive manifest disposition

| Manifest-owned path | Disposition |
|---|---|
| `test/activity_pane_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/api_only_permission_guidance_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/application_root_navigation_authority_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/audit207_recovery_stop_wire_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_approval_route_ownership_test.dart` | GREEN — 3 request/route safety cases; synchronous NextGen inline equivalence and shared async modal race retained. |
| `test/chat_clarify_batch_test.dart` | MIGRATED/RED — 3 passes, 2 owner/retention repros; no ignored cases. |
| `test/chat_composer_keyboard_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_density_chat_screen_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_draft_hydration_outage_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_foldable_layout_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_history_request_start_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_large_paste_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_mid_turn_send_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_quick_actions_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_release_l10n_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_rename_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_sse_retention_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/chat_verbose_mode_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/classic_bubble_regenerate_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/classic_kanban_dock_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/classic_resume_fresh_chat_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/client_held_recovery_resume_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/completion_cue_player_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/composer_review_regression_classic_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/crons_upcoming_history_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/delivered_files_test.dart` | GREEN — all 21 parser and operational NextGen lazy-delivery cases retained. |
| `test/fallback_models_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/gateway_wake_owner_classic_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/hermes_deeplink_platform_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/home_pane_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/independent_core78_stock_received_status_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/late_identity_sse_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/media_tags_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/model_management_screen_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/normal_gateway_alias_handoff_wire_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/normal_gateway_fresh_chat_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/normal_gateway_review_regression_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/normal_gateway_unknown_floor_lifecycle_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/normal_gateway_unreconciled_widget_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/periodic_refresh_scope_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/quality_active_authority_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/reasoning_visit_main81d_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/render_offthread_page_test.dart` | GREEN — all 8 renderer/notice cases retained through NextGen/shared production widgets. |
| `test/rest_legacy_turn_keepalive_test.dart` | MIGRATED/RED — 1 pass, 1 draft-loss repro; global root activity exercised. |
| `test/selected_profile_model_routing_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/session_archive_navigation_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/session_files_navigation_test.dart` | MIGRATED/RED — 11 passes, 2 server-browser fallback repros; shared audio/hash/owner/write safety retained. |
| `test/session_list_search_rename_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/slash_command_controller_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/support/completed_stock_turn.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/table_preview_test.dart` | GREEN — 20 actual NextGen geometry/accessibility-theme cases; duplicate Classic loop mapped above. |
| `test/timeline_spec_regressions_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/workspace_archive_review_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/workspace_home_progressive_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/workspace_project_move_test.dart` | PENDING — unchanged; not declared equivalent or retired. |
| `test/workspace_sessions_progressive_test.dart` | PENDING — unchanged; not declared equivalent or retired. |

