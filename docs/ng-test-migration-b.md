# NextGen test migration — shard B checkpoint

**Not complete / not release-ready.** Worktree `ares-ng-tests-b`, branch `fix/ng-test-migration-b`, base `57e5c1ea`. Eleven of the 57 owned test files now compile against actual NextGen widgets/services. Seven are green; four preserve reproducible product regressions and remain RED. The other 46 owned files are unchanged and still require semantic migration. They were not deleted or deemed obsolete.

Production was read-only. No skips, ignored diagnostics, exclusions, copied Classic implementations, dependencies/version changes, native/emulator/full-suite runs, publication or other worktrees were used. `flutter pub get` initialized this fresh worktree's package configuration; tracked dependency files did not change.

## Confirmed blockers — parent/product writer action needed

All below use production `NgChatView`, `NgChatController` and/or the real NextGen transport boundary, not removed Classic APIs. RED is deliberate, not a successful test gate. The complete four-file RED batch is recorded below.

### B1 — private/display-excluded rows and model-only context leak into REST exports

`android_prompt_export_test.dart` hydrates actual REST history through `NextGenGateway(restHttpClient: ...)`, verifies Bearer credentials at the HTTP boundary, opens the actual NextGen overflow menu and invokes native share (captured at its MethodChannel). All eight original public-content/redaction/immutability cases remain. Five fail:

- `display_kind: compaction` leaks the private assistant row.
- `display_content: null` leaks private user/assistant content instead of excluding it.
- Public replacement is used, but the user prompt's Android model-context wrapper remains in the export.
- Image-only input retains the model-context wrapper.
- Literal suffix inputs export three wrapper headers rather than the two legitimate literal headers.

Hidden/model-only/empty replacement exclusions pass. No output was pre-filtered by the fixture to make the product pass. The old `[Image]` placeholder maps to NextGen's `[image]`; this is only capitalization, and the no-wrapper/no-unsupported-content assertions remain unchanged.

```sh
env -u PYTHONPATH flutter test --no-pub -j1 --reporter json test/android_prompt_export_test.dart
```

### B2 — silently settled setup card is not dismissed

`setup_beat_card_test.dart`, `a silently settled card sends nothing and explains closure`: raise an actual `GatewayServerRequest`, remove it from `gateway.openRequests` without broadcasting a cancel (settled on another client), then tap the stale mounted card. No answer is sent, but `Pick a first build` remains visible, violating the previous dismissal/closed-feedback contract. `sendSetupBeat` returns `closed` without retiring its stale controller request. Eight other NextGen owner/profile/cancel/retry/close/reopen/write-instead cases pass.

```sh
env -u PYTHONPATH flutter test --no-pub -j1 --reporter json test/setup_beat_card_test.dart --plain-name 'a silently settled card sends nothing and explains closure'
```

The first reopened-card fixture only injected render history, which does not replay pre-existing requests. That harness error was corrected to use actual `chat.open()` + `session.resume`; it now passes. It is not reported as a product regression.

### B3 — missing timestamp provenance, invalid-row crashes, premature final timestamps

`message_timestamp_bubble_test.dart` now independently runs all source/locale/clock variants, each malformed value and each unfinished-state flag so one parser failure cannot mask another case:

- Observed `sent`/`received` metadata does not produce a timestamp (eight source/locale/clock variants).
- Recorded timestamps have no recorded-provenance tooltip (four variants). The clock assertion accounts only for intl's narrow no-break AM/PM space and NextGen's additional older-message date, not a behavior relaxation.
- Positive Infinity throws `Unsupported operation: Infinity or NaN toInt`; `1e30` throws `RangeError` in `_time`.
- All five prior unfinished/pending/interim/partial flags still render `ng-reply-time` instead of suppressing it.
- Eight recorded role/verbose/density/stability cases and eight safe malformed/missing cases pass.

```sh
env -u PYTHONPATH flutter test --no-pub -j1 --reporter json test/message_timestamp_bubble_test.dart
```

### B4 — generated image tool results have no public preview card

`generated_media_chat_screen_test.dart` preserves the original producer-correlated image tool event/raw saved JSON contract (the final reply is only `Done.`, without MEDIA or a file link). Both paths fail because no `MediaArtifactCard` is produced:

1. Real NextGen `prompt.submit` with exact session/text checks, followed by `message.start`, `tool.start`, `tool.complete`, `message.complete` on that runtime.
2. Separate cold history hydration through actual dashboard HTTP bytes; verifies history was read, no submit occurred and `image_generate` was correlated with its saved tool output before checking the card.

The exact host path, no automatic download, actual preview click, image popup and no-resubmit assertions are retained. Those downstream preview assertions cannot pass until the product supplies the card; they are not claimed as verified. The fixture uses a proxied dashboard explicitly; an earlier missing dashboard auth configuration caused a zero-read harness error and was corrected, not misreported as cold-history product failure.

```sh
env -u PYTHONPATH flutter test --no-pub -j1 --reporter json test/generated_media_chat_screen_test.dart
```

## Semantic replacement / retirement map

- `legal_and_safety_test.dart`: deleted standalone bubble → actual NextGen assistant report action; retains assistant-only behavior, exact HTTPS report destination and no private content in URL. URI safety tests unchanged.
- `session_discovery_consent_layouts_test.dart`: retired only the duplicate Classic loop. All six same-file NextGen contracts remain: connection/profile-scoped consent, no broad legacy-grant reuse, held persistence and authentication departure fences, stale hits and stale failure rejection. Real cookie-auth HTTP fixtures remain.
- `render_review_blockers_test.dart`: ported the formerly closed-partial→closed-final artifact cache test separately from the existing streaming-open→final test; retained final clipboard contents and added actual NextGen growing-revision assertions. Duplicate Classic in-flight widget delivery maps to the existing NextGen hidden-prompt/held-submit test. Shared activity/media widgets, frame bounds, renderer sanitization, no-stub controls and connection grants remain.
- `rich_render_test.dart`: unique script-removal/gesture/throttle transcript test uses actual NextGen gateway/files/controller. Directive isolation mounts actual NextGen owners using `renderConnectionKey`. Shared inspected-image card, Assets, table and parser security tests remain.
- `table_classic_screen_test.dart`: all five original pane widths mount NextGen, keeping exact viewport bounds and no-overflow checks; delegated table/selectability case unchanged. A local immutable demo corpus replaces import of another worker's still Classic-importing suite.
- `chat_density_bubble_test.dart`: old sender-label-only layout cases map to actual NextGen role-specific transcript content/identity and live density transition. Exact obsolete Classic bubble inset constants map to actual NextGen relative inset/available-width/conversation-height assertions. Five operational live transcript cases remain; no Classic sender-label design is reintroduced.
- `presence_parallel_panes_test.dart`: **all seven cases retained**, including four actual loopback HTTP/WebSocket cases, not merely presence mocks. Real NextGen gateways/panes retain newest-input-only socket ownership, keyboard input without pointer, immediate claim after 63-second idle and disposal withdrawal. The removed Classic hidden IndexedStack navigation case maps to an actual pushed NextGen destination: same mounted offstage chat, immediate withdrawal/no away flag, no hidden ticker reclaim, and reclaim only on returned-route input. The three existing NextGen fixture cases remain.
- `setup_beat_card_test.dart`: duplicated Classic owner/profile/cancel/retry/write-instead cases map to existing actual NextGen contracts; unique stale settlement, controller-recreated reopen and plugins-close empty response were explicitly ported. B2 remains red.
- `android_prompt_export_test.dart`: all eight safety cases retained through actual REST history hydration and NextGen export; B1 remains red.
- `message_timestamp_bubble_test.dart`: full original source/locale/clock/role/verbose/density/stability/invalid/unfinished contracts retained, separated into independent cases; B3 remains red.
- `generated_media_chat_screen_test.dart`: actual NextGen live and cold transport paths retain generated media producer correlation and preview/no-autofetch/no-resubmit assertions; B4 remains red.
- `test/support/ng_migration_b_chat.dart`: new shard-owned fixture mounts actual production NextGen controller/view. No Classic API shim. Render tests inject rows; transport tests explicitly open their supplied real gateway/client. Cleanup is registered before parsing intentionally hostile history.

## Verification

All commands used `env -u PYTHONPATH`. Tests used `flutter test --no-pub -j1 --reporter json`; no simultaneous test processes. JSON was parsed programmatically by visible/hidden/skipped result and required terminal done events.

| Report under `/Volumes/Storage/Hermes/scratch/` | Exact scope | Visible results | Terminal |
|---|---|---|---|
| `ares-ng-b-green-final.jsonl` | legal_and_safety, session_discovery_consent_layouts, render_review_blockers, rich_render, table_classic_screen, chat_density_bubble | 47 success, 0 error/failure/skip; 6 hidden loading successes | `done.success=true` |
| `ares-ng-b-presence-green.jsonl` | presence_parallel_panes, including real-time/wire cases | 7 success, 0 error/failure/skip; 1 hidden loading success | `done.success=true` |
| `ares-ng-b-red-final.jsonl` | setup_beat_card, android_prompt_export, message_timestamp_bubble, generated_media_chat_screen | 27 success, 27 error, 0 skip; 4 hidden loading successes, no compile/load failures | `done.success=false` |

`flutter analyze --no-pub --fatal-infos` on all eleven migrated files plus the new fixture: **No issues found**, `ares-ng-b-migrated-analysis-final.log`. The same command on **all 57 owned files plus fixture** still reports **559 issues**, `ares-ng-b-owned-analysis-final.log`. This remaining gate is not green and is not hidden with exclusions. Counts and per-file results: `ares-ng-b-summary.json` in the same scratch directory. `git diff --check` is required clean at commit.

Report SHA-256:

- `ares-ng-b-green-final.jsonl`: `7171e525dd4b400174852840d0d6eac9d81f3c90d7723b77630acd1a0ba26d22`.
- `ares-ng-b-presence-green.jsonl`: `2f00100c3954233c738a8b5a55c802099f2fc30bc0f49c0e207584d180c8ab82`.
- `ares-ng-b-red-final.jsonl`: `e6431d7e22059d1c11c8da1a13d1196cf8517ae85ea984310977ac7867caa938`.

## Per-file ownership checkpoint

`Unmigrated` means unchanged owned file; no assertion retirement or feature equivalence is claimed. These files need continuation, not deletion. This checkpoint does not claim the whole shard is finished.

| Owned file | Status / actual visible result |
|---|---|
| `test/active_scope_refresh_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/android_prompt_export_test.dart` | NextGen: 5 error, 3 success |
| `test/application_root_background_routing_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/audit207_recovery_composer_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_api_model_picker_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_background_report_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_composer_interaction_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_density_bubble_test.dart` | NextGen: 5 success |
| `test/chat_draft_activity_reload_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_expansion_lifecycle_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_hands_free_voice_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_history_widget_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_late_rejection_route_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_project_binding_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_recorded_voice_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_rename_navigation_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_space_storage_ui_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chat_turn_recovery_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/chats_crons_navigation_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/classic_intake_race_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/classic_parallel_keyboard_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/client_held_lost_ack_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/compact_accessible_workspace_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/composer_resume_hosts_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/crons_archive_scopes_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/delegated_task_timeline_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/duplicate_review_persisted_turn_wire_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/gateway_turn_legacy_turn_keepalive_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/generated_media_chat_screen_test.dart` | NextGen: 2 error |
| `test/home_config_restore_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/independent_core78_received_status_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/large_session_restore_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/legal_and_safety_test.dart` | NextGen: 3 success |
| `test/message_timestamp_bubble_test.dart` | NextGen: 19 error, 16 success |
| `test/more_pane_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/normal_gateway_alias_viewer_wire_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/normal_gateway_reasoning_pin_authority_widget_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/normal_gateway_stock_idle_settlement_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/normal_gateway_unknown_floor_wire_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/notification_session_page_cancellation_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/presence_parallel_panes_test.dart` | NextGen: 7 success |
| `test/rc_browser_blockers_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/recovery_owner_root_teardown_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/render_review_blockers_test.dart` | NextGen: 18 success |
| `test/rich_render_test.dart` | NextGen: 9 success |
| `test/server_profile_draft_isolation_regression_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/session_discovery_consent_layouts_test.dart` | NextGen: 6 success |
| `test/session_list_pinned_paging_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/setup_beat_card_test.dart` | NextGen: 1 error, 8 success |
| `test/spaces_screen_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/table_classic_screen_test.dart` | NextGen: 6 success |
| `test/theme_ui_colors_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/widget_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/workspace_entry_point_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/workspace_project_move_rows_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/workspace_screen_test.dart` | Unmigrated — unchanged, still requires semantic port |
| `test/workspace_terminal_review_test.dart` | Unmigrated — unchanged, still requires semantic port |

Parent owns production fixes and the combined full-suite/native/runtime gates. No release readiness is implied.
