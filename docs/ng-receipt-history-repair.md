# NextGen Stock Receipt / History Repair

- **Worktree / branch:** `/Volumes/Storage/Hermes/workspace/ares-ng-receipt-history` on `fix/ng-receipt-history-acceptance`
- **Base commit:** `40940238` (`Record source-bound repair delta and unresolved baseline acceptance gates`)
- **Verified frozen Dart source commit:** `31cc1396b4ef85802d7850b0952a1c4a8b14cda1`
- **Scope:** Resolve the 16 baseline errors across `test/normal_gateway_persisted_turn_wire_test.dart` (8), `test/normal_gateway_stock_idle_settlement_test.dart` (1), `test/independent_core78_stock_received_status_test.dart` (4), and `test/duplicate_review_persisted_turn_wire_test.dart` (3), preserving all core policies and prior green suites. The 2 failures in `test/prepared_image_recovery_test.dart` remain out of scope (owned by another worker).

## Exact Root Causes and Fixes

### 1. Core settled-history refresh vs adapter multi-page receipt-context coordination (Product)
- **Root cause:** In `lib/core/services/normal_gateway_application_session.dart`, `_settle()` called `_notify()` and then unconditionally started `_refreshSettledHistory(owned)` (an offset-0 `limit: 50` read) even when a subscriber had already begun a newer fenced read synchronously or when `NgStockOwnerAdapter` scheduled its own offset-0 + multi-page `refreshHistory(chat)` on terminal settlement. This produced redundant offset-0 reads, risked invalidating an immediate subscriber's multi-page fence, left `_hasOlder` unsynchronized with automatic settled refreshes, and did not abort superseded reads immediately after offset-0 I/O before fetching offset-60.
- **Fix:**
  - `lib/core/services/normal_gateway_application_session.dart`: Track `_issuedHistoryRead` per `NormalGatewayChatOwner` in `beginHistoryRead` so `_settle()` does not start a competing `_refreshSettledHistory` when a synchronous subscriber already began a newer fenced read during `_notify()`. Added an optional backward-compatible `NormalGatewaySettledHistoryRefresh? settledHistoryRefresh` constructor parameter (default `null`, leaving Desktop/existing callers unchanged) and check `persistedTurnContextKey(_history) != null` so recovery-settled long turns still fetch bounded receipt context once.
  - `lib/nextgen/data/stock_owner_adapter.dart`: Wired `settledHistoryRefresh: refreshHistory`, removed the fragile `_historySubscriptions` / `_confirmationPending` / `scheduleMicrotask` workaround, checked `if (!read.isCurrent) return false;` immediately after both the offset-0 GET and each offset-60+ context GET (preventing extra offset-60 fetches when fenced by a newer turn or alias observation), and exposed reentrancy-safe `hasOlder` / `historyRefreshRevision` updates.

### 2. Failed automatic context page triggering `loadOlder()` retry spin (Product)
- **Root cause:** When an older receipt-context page (offset 60) failed (503) during `refreshHistory`, `page` still held the 60-row offset-0 page, so `_hasOlder[chat]` became `true`. Syncing `hasOlder = true` into `NgChatController` caused `NgChatView`'s top-of-list scroll check to auto-invoke `chat.loadOlder()` repeatedly against the failing offset-60 endpoint (and `loadOlder()`'s stock branch lacked a `catch` handler, unlike the non-stock branch).
- **Fix:**
  - `lib/nextgen/data/stock_owner_adapter.dart`: Track `contextFailed` in the context loop and set `_hasOlder[chat] = !contextFailed && page.length >= 60`, keeping failed automatic context bounded until an explicit manual Refresh (`resync()` / `reloadTranscript()`).
  - `lib/nextgen/data/chat_controller.dart`: Sync `hasOlder` in `_showStock` when `_stock.historyRefreshRevision` advances, and guard `loadOlder()`'s stock fetch with `catch (_) {}` matching the non-stock path.

### 3. Per-scope received outcomes dropped on assistant items across later turns (Product)
- **Root cause:** `chat_display_items.dart:_receivedOutcomeAnchors` attaches each `ReceivedScopeOutcome` once to the first visible item of its turn (the `user` row when a user prompt is present). `lib/nextgen/data/stock_owner_presenter.dart` only applied `section.outcomes[identity]` to `NgAssistantItem`, so received assistant replies always received `outcome == null`. As a result, a failed first receipt never rendered its `Turn failed` badge after a later successful identical-body turn (breaking CORE78 `known-status`), and `item.open = state.hasActiveTurn && outcome == null` erroneously reopened earlier settled received items while a subsequent turn ran.
- **Fix:**
  - `lib/nextgen/data/stock_owner_presenter.dart`: Resolve each received assistant/reasoning/tool item's `ReceivedScopeOutcome` directly from `state.receivedOutcomes` by exact scope identity (`_normal_projection_id`, timeline `run.scope`, or exact `GatewayToolActivity` object identity via `Map.identity()`), never text equality. Earlier failed/unknown/completed received items keep their immutable object identity, `open == false`, and localized outcome badges across later turns.

### 4. Short-turn persisted-receipt wire fixture missing mandatory lifecycle terminal (Fixture, producer-verified)
- **Producer evidence (read-only inspection of `/Volumes/Storage/Hermes/workspace/hermes-ares-runtime`):**
  - `tui_gateway/prompt_turn.py:894,1216-1223,1240`: `_absorb_turn_result` calls `_commit_turn_history` to commit rows to SQLite **before** `_complete_turn_payload` invokes `agent/persisted_turn_receipt.py:persisted_turn_receipt` (lines 15–17, 40–65, which only addresses rows carrying `_DB_PERSISTED_MARKER`), before `_emit("message.complete", sid, payload)`, and before `session["running"] = False` in `finally`.
  - Stock `tui_gateway` does not emit `turn.end` to WS clients (`turn.end` is internal `compute_host.py`/`host_supervisor.py` IPC); instead, stock clients settle via `session.resume` (`running=false`) plus already-committed SQLite history rows above `_floor`.
  - `NormalGatewayApplicationSession` enforces that `message.complete` alone is not lifecycle settlement (`test/normal_gateway_terminal_ownership_test.dart`): settling ahead of lagging HTTP persistence requires an owned correlated `turn.end`.
  - Git history (`git show 6fde2ba1 -- test/normal_gateway_persisted_turn_wire_test.dart`) confirms the original pre-migration test explicitly emitted `turn.end` (`{'status': 'completed'}, turnId: 'wire-1'`) right after `message.complete` so `longTurn=false` could test lagging HTTP persistence after `!running`. Commit `6fde2ba1` dropped `turn.end` when migrating to the old non-stock controller.
- **Fix:** Restored `peer.event('turn.end', {'status': 'completed'}, turnId: 'wire-1')` in `test/normal_gateway_persisted_turn_wire_test.dart` without weakening core terminal policy or inventing a product terminal.

### 5. Core auto-history scheduling and widget teardown timers in migrated fixtures (Fixture)
- **Root cause (auto-history scheduling):**
  - Core's settled history refresh publishes canonical rows alongside uncorrelated received copies immediately after settlement (without text-equality adoption).
  - Pre-migration tests (`git show a2d7c6f6`) already asserted both independent canonical and received copies in `normal_gateway_stock_idle_settlement_test.dart` and `independent_core78_stock_received_status_test.dart` (2 received + 1 canonical = 3), and checked `turnId` survival in `duplicate_review_persisted_turn_wire_test.dart` (`newSettlesBeforeRead=true`).
  - Commit `a2d7c6f6` had rewritten those intermediate assertions for the old non-stock controller (which did not auto-refresh history on settlement and mutated received objects in place rather than replacing them with canonical rows on confirmed `persisted_turn`).
- **Root cause (pending teardown timers):**
  - Flutter's `_verifyInvariants` (`!timersPending`) runs at the end of the `testWidgets` body **before** `addTearDown`. `normal_gateway_persisted_turn_wire_test.dart` (all 4 `longTurn=true` cases) and `duplicate_review_persisted_turn_wire_test.dart` (`held route Refresh...`) left live `NextGenGateway` HTTP/WS transport timers open until `addTearDown`.
- **Fix:**
  - `test/normal_gateway_stock_idle_settlement_test.dart` and `test/independent_core78_stock_received_status_test.dart`: Assert both the uncorrelated received items (`receivedUnconfirmed == true`) and independent canonical rows (`receivedUnconfirmed == false`) right after settlement, preserving all original semantic, identity, badge, resync, and export assertions.
  - `test/duplicate_review_persisted_turn_wire_test.dart`: In `review: new turn fences held context`, verify that when `newSettlesBeforeRead == true`, Turn 2's explicit `persisted_turn` confirmed and replaced its received projection with canonical `'New answer'` (`receivedUnconfirmed == false`), and releasing the held older read preserves `same(retained)` with `error == null`; when `newSettlesBeforeRead == false`, `same(reply)` and `'New live partial'` remain intact.
  - Explicitly close real loopback transports/controllers/widget trees before `_verifyInvariants` (using idempotent `try/finally` / `h.close()` helpers matching `normal_gateway_alias_handoff_wire_test.dart` and `composer_recheck_regression_ng_test.dart`).

### New Adverse-Schedule Regressions
Added `test/ng_receipt_history_coordination_test.dart` (4 tests):
1. Core settlement does not start a competing offset-0 read when a subscriber already began a fenced read during `_notify()`.
2. Adapter settled refresh uses a single offset-0 flight and fences superseded reads before issuing offset-60 while honoring a newer alias `partial: true` veto.
3. Failed automatic context bounds `hasOlder` to `false` until manual reload retries once and confirms the receipt.
4. Presenter preserves immutable `NgAssistantItem` identity, `open == false`, and `ReceivedLifecycleOutcome.failed` across a live follow-up turn and a later successful identical-body turn.

## Preserved Policy
- No text-equality receipt adoption or hiding of unconfirmed received copies.
- No forged canonical IDs, synthetic emission, or alternate WAL/state engine.
- No promoting RPC ACK, `message.complete`, or idle snapshots to success.
- Latest history reads cannot erase uncorrelated received output; per-scope failed/unknown outcomes survive later turns.
- Alias-shared admission veto, newer alias presentation vetoes, profile/account/generation fences, real local-device ticket auth, and REST/SSE isolation remain intact.

## Verification Evidence (Frozen Source `31cc1396b4ef85802d7850b0952a1c4a8b14cda1`)

Every Flutter command ran through `env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...`. Test runs used `--no-pub -j1 --reporter json` with separate stderr, real exit propagation, and verified terminal `done` records (visible unskipped `testDone` counts; hidden loading records reported separately).

| Gate | Command / Scope | Actual Result | Log & SHA-256 |
| --- | --- | --- | --- |
| Offline pub get | `flutter pub get --offline` | Exit `0` | Synchronous run |
| Initial RED (base `40940238`) | 4 target files | **7 passed, 16 errors**, 4 hidden, `done.success=false`, exit `1` | `~/.hermes/cache/scratch/ng-receipt-history-red.jsonl` (`e0a24dba5825f9b90d5ab46d31ed20b2736515397eec08d5b7fe716702a8ff59`) |
| Whole-project analyzer | `flutter analyze --no-pub --fatal-infos` | **No issues found!**, exit `0` | `~/.hermes/cache/scratch/ng-receipt-history-analyze-final.txt` (`e6b5dc85ac7c5fedafc60652da516896a5fe7ca4385fb89b203664909f3cbf4d`) |
| 30-file retained acceptance suite | 4 target files + `ng_receipt_history_coordination_test.dart` + retained core history/presentation/terminal/alias/observation/outcome/owner-context + adapter/controller/model/composer/auth/WS-requests/local-runtime/REST/notification/remote-answered | **355 passed, 0 failed, 0 errors, 0 skipped**, 30 hidden, `done.success=true`, exit `0` | `~/.hermes/cache/scratch/ng-receipt-history-suite30-final.jsonl` (`b32898cb79eeda35126b291c5aa3b3ed5d5240cd96c9578a588b9925d0a999de`) |
| Out-of-scope baseline comparison | `test/prepared_image_recovery_test.dart` (unchanged; owned by other worker) | **10 passed, 2 failed**, 1 hidden, `done.success=false`, exit `1` | `~/.hermes/cache/scratch/ng-receipt-history-prepared-check.jsonl` (`b22d22d73d180b24fec91d4fc6195a340bb1264a0add1ff770f74511fc0eb8ae`) |

### Per-file counts in the 30-file frozen green suite (`355 passed`)
- `ng_receipt_history_coordination_test.dart`: 4 passed (new)
- `normal_gateway_persisted_turn_wire_test.dart`: 8 passed (recovered from 8 errors)
- `normal_gateway_stock_idle_settlement_test.dart`: 1 passed (recovered from 1 error)
- `independent_core78_stock_received_status_test.dart`: 4 passed (recovered from 4 errors)
- `duplicate_review_persisted_turn_wire_test.dart`: 10 passed (recovered from 7 passed / 3 errors)
- `ng_stock_controller_integration_test.dart`: 7 passed
- `ng_stock_owner_adapter_test.dart`: 18 passed
- `normal_gateway_binding_observation_test.dart`: 7 passed
- `normal_gateway_application_session_test.dart`: 47 passed
- `normal_gateway_response_presentation_test.dart`: 50 passed
- `normal_gateway_history_presentation_owner_test.dart`: 11 passed
- `normal_gateway_terminal_ownership_test.dart`: 11 passed
- `normal_gateway_alias_authority_wire_test.dart`: 9 passed
- `normal_gateway_alias_handoff_wire_test.dart`: 7 passed
- `normal_gateway_alias_received_history_test.dart`: 22 passed
- `normal_gateway_alias_retirement_test.dart`: 22 passed
- `normal_gateway_operational_activity_test.dart`: 17 passed
- `normal_gateway_submission_epoch_test.dart`: 2 passed
- `normal_gateway_epoch_boundary_test.dart`: 6 passed
- `normal_gateway_remote_answered_request_test.dart`: 4 passed
- `received_scope_outcome_test.dart`: 9 passed
- `duplicate_review_owner_context_test.dart`: 4 passed
- `deployment_token_transport_test.dart`: 5 passed
- `ws_server_requests_test.dart`: 9 passed
- `local_runtime_integration_test.dart`: 13 passed
- `ng_rest_pane_isolation_test.dart`: 4 passed
- `nextgen_notification_approval_root_test.dart`: 1 passed
- `nextgen_remote_answered_request_test.dart`: 6 passed
- `composer_recheck_regression_ng_test.dart`: 27 passed
- `nextgen_model_switch_test.dart`: 10 passed

### Comparison against base `40940238` (27-file representative suite)
- Base `40940238`: 325 passed, 16 errors, 2 failures (18 failed names).
- Current `31cc1396`: 341 passed, 0 errors, 2 failures across the same 27 files (**16/16 scope errors recovered**, **0 new failed names**).
- Remaining 2 failed names match `40940238` identically and belong to the separate prepared-image worker:
  - `NextGen sends retained identity and correct image transport (canonical=false)`
  - `NextGen sends retained identity and correct image transport (canonical=true)`

## Remaining Limitations
- `test/prepared_image_recovery_test.dart` retains its 2 pre-existing failures (out of scope for this repair; owned by another worker).
- No combined/full repository test suite, native Android/iOS build, debug APK build, emulator run, physical-device verification, or provider probe was run. No APK-ready or full-parity claim is made here.
