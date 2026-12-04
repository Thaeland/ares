# NextGen prepared-image transport regression repair

## Scope and provenance

- **Worktree:** `/Volumes/Storage/Hermes/workspace/ares-ng-prepared-image-fix`
- **Branch:** `fix/ng-prepared-image-transport`
- **Base commit:** `4094023808587952c02df6cc9e3aa94b5ab4926e`
- **Target failures (both pre-existing on pre-controller base `89dcde05`, not new regressions):**
  1. `test/prepared_image_recovery_test.dart`: `'NextGen sends retained identity and correct image transport (canonical=true)'`
  2. `test/prepared_image_recovery_test.dart`: `'NextGen sends retained identity and correct image transport (canonical=false)'`

No changes were made to `normal_gateway_application_session.dart`, controller history regions, dependencies/versions, provider/model configuration, installed Hermes, or any other worktree.

## Exact root cause

Two distinct layers caused these two tests to fail:

1. **Pre-existing fixture classification as REST-only (present on base `89dcde05`) plus obsolete fake-gateway seam after retained-owner wiring:**
   - The shared `fixture` `SavedConnection` in `test/prepared_image_recovery_test.dart` (`host: '127.0.0.1', port: 1, apiKey: 'synthetic-secret', gatewayProfile: 'fixture'`) has no `singleLogin`, `hasDashboardAuth`, or `desktopGatewayUrl`.
   - Commit `2c57fb714a` introduced `NextGenGateway.isRestOnlyConnection`, which classifies that connection as REST-only (`gateway.isRestOnly == true`). `NgChatController.send()` therefore entered `_sendRest(...)` immediately, bypassing `PreparedImageStore`, `image.attach_bytes`, and `prompt.submit`, and returning `true` instead of `false`.
   - After retained stock-owner controller wiring (`retainedStockOwnerActive => !gateway.isRestOnly`), WS submissions also execute through `NgStockOwnerAdapter._submit` -> `WsClient.submitPrompt` (for real socket-write `onSent`, WAL-before-emission, canonical wire translation, and `beforeLegacy`/`onReceipt` hooks) and bind runtimes via `WsClient.resumeSessionDetails`. The old `_Gateway` subclass overrode only `call()` and `sessionAuthority`, bypassing `WsClient`.

2. **Real production defects in `NgChatController.send()` (stock-owner rich-submit path) exposed on real loopback HTTP/WS:**
   - **False admission success on rejected receipt / post-write pre-ACK failure:** When `WsClient.submitPrompt` writes `prompt.submit`, its `onSent` callback marks `wireEmitted = true` in `NormalGatewayApplicationSession.submitPrepared`. If `attempt.receipt(receipt, session)` then throws `PreparedImageException` (for an unverified/mismatched receipt) or the RPC fails before ACK, `submitPrepared` catches the error because `wireEmitted == true`, transitions the turn to `reconciling`, triggers `requestRecovery()`, and resolves normally without rethrowing. Previously, `chat_controller.dart` ran `.then((_) { if (!ack.isCompleted) ack.complete(<String, dynamic>{}); })`, silently converting the rejected receipt into admission success (`send()` returned `true`, skipped `recoverInComposer` cleanup, and left `item.failure == null`).
   - **Untruthful `running` state after post-write send failure:** `catch (e)` in `send()` unconditionally set `running = false`, even when the retained owner still held an active `reconciling` turn (`stockChat.snapshot.hasActiveTurn == true`).
   - **Missing socket/runtime/target fencing across WAL and `beforeLegacy`:** For prepared-image sends (`attempt != null`), `maySubmit` checked only `gateway.draftAccountCurrent` and `fleetTarget`, without re-validating across WAL persistence and `beforeLegacy` that the upload's `ConnectionMutationBarrier` epoch, exact `WsClient` socket/epoch, bound runtime ID, and `PreparedImageTarget` key remained unchanged.

## Shared-file hunks

- **`lib/nextgen/data/stock_owner_adapter.dart` (+9/-4):**
  - `preparedSubmit` (lines 117–142) and `_submit` (lines 318–354): added optional `bool Function()? maySend` (wired as `extraMaySend`), evaluated in `_submit`'s `maySend()` predicate before `_binding`, after `_binding`, and inside `WsClient.submitPrompt`'s `maySend` (which `WsClient` checks before the initial write and again after `beforeLegacy()`). No change to existing callers, allocation, resume, ingress, or history paths.
- **`lib/nextgen/data/chat_controller.dart` (+69/-14, rich-submit block of `send()` only; no history-region edits):**
  - Lines 3486–3596: added `samePreparedOwner()` (checking `gateway.draftAccountCurrent`, `fleetTarget`, and when `attempt != null` the captured `ConnectionMutationBarrier` epoch, exact `WsClient` instance/epoch, runtime binding, and `PreparedImageTarget` key) for both `submitPrepared(maySubmit: ...)` and `_stock.preparedSubmit(maySend: ...)`; wrapped `onReceipt` and `ownedSubmit` so any pre-ACK error (`PreparedImageException`, RPC error, or closed socket) completes `ack` with that exact error before rethrowing to `submitPrepared`; replaced `.then((_) => ack.complete({}))` with `ack.completeError(StateError(...))` if `submitPrepared` exits without an ACK.
  - Lines 3652–3655: changed `catch (e)` to set `running = stockChat?.snapshot.hasActiveTurn ?? false;` (clearing `turnStartedAt` only when `!running`), keeping `chat.running` truthful while the retained owner reconciles an emitted turn.

## Fixture rationale (`test/prepared_image_recovery_test.dart`)

- Preserved the original `fixture` `SavedConnection` and all 10 other existing tests untouched.
- Replaced the obsolete `_Gateway` `call()`-only fake with `_LoopbackGateway`, a real loopback HTTP/WS protocol peer serving `/api/auth/ws-ticket`, `/messages`, and `/api/ws` with `gateway.ready` (`session_authority: true` when `canonical == true`).
- Asserts WS subprotocol ticket auth (`hermes-gateway-ticket.fixture`) with an empty query string (no query-token auth), and runs `strictAuthorityFrame(frame)` on every incoming WS frame when `canonical == true` so the pinned canonical contract is enforced at the real wire boundary.
- Retains every original behavioural assertion in both `canonical=true` and `canonical=false` cases (retained `submission_id`, `copyOnly`, picker file cleanup, `restore` fencing, `retryLast()` non-replay, exact canonical payload/single upload/retirement vs. legacy re-upload/new `submission_id`/no `attachments`/retained copy-only entry). Because an unverified receipt after a real wire write enters retained-owner recovery (`reconciling`), the test waits for `!chat.running` (confirming server idle via `session.resume` + history) before testing `retryLast()` and the user's explicit restored resend.
- Added one focused regression test (`'NextGen fences prepared image send on mutation during WAL and blocks replay while emitted turn is active'`) proving WAL-before-emission mutation fencing (zero wire frames sent after account mutation during `write_ahead`) and no automatic or manual replay while the emitted turn remains active on the server.

## Verification reports (RED -> GREEN)

Every Flutter command ran through `env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...`. Test runs used `--no-pub -j1 --reporter json`, separate stderr, preserved real exit codes, and verified terminal `done` events. Source was frozen during each run.

| Stage | Command / Scope | Visible counts | Terminal `done` / Exit | Report path & SHA-256 |
| --- | --- | --- | --- | --- |
| RED 1 (original unmodified file) | `test/prepared_image_recovery_test.dart` | 10 passed, 2 failed, 0 errors, 1 hidden, 0 skipped | `success=false`, exit `1` | `build/prepared-image-repair/red-prepared-image-recovery.jsonl` (`34d646ca1cf2e93507f542faa1ce64b0b3f665f2bc4fc2244a6b69d8bd7ecb1a`) |
| RED 2 (real loopback WS fixture before production fix) | `test/prepared_image_recovery_test.dart` | 10 passed, 2 failed (`Expected: false, Actual: <true>`), 0 errors, 1 hidden, 0 skipped | `success=false`, exit `1` | `build/prepared-image-repair/red-loopback-before-prod-fix.jsonl` (`92c8c9c1251cfd693da3769beb62779ccae133d01c96f55a4e935092bd5e9f6b`) |
| GREEN (final bytes) | `test/prepared_image_recovery_test.dart` | **13 passed, 0 failed, 0 errors**, 1 hidden, 0 skipped | `success=true`, exit `0` | `build/prepared-image-repair/green-prepared-image-recovery-final.jsonl` (`6e6e407370fa2c0a5cf2a1c6d88690b6c5d02225a543bb513eb699f6f1b583fd`) |
| GREEN regressions (12 files: image, composer, stock owner/controller, model switch, local runtime, deployment token, WS server requests, REST isolation/parity/held-prompt) | 12-file batch | **142 passed, 0 failed, 0 errors**, 12 hidden, 0 skipped | `success=true`, exit `0` | `build/prepared-image-repair/regressions-12-green-final.jsonl` (`d81a8ad3b12874297bb92caab642f0ab6116f3e8bee7d1b45af9742e9a618a5a`) |
| Broader 13-file check (including out-of-scope mock-only `composer_review_regression_ng_test.dart`) | 13-file batch | 154 passed, 0 failed, 7 errors (all 7 in untouched `composer_review_regression_ng_test.dart`), 13 hidden, 0 skipped | `success=false`, exit `1` | `build/prepared-image-repair/regressions-final.jsonl` (`dee5925327e3d6dbacab18d624967e1fd0f38a1bfbc2d677a0b7afad80f8f8f0`) |
| Scoped `--fatal-infos` analysis | 3 modified Dart files | No issues found | exit `0` | `build/prepared-image-repair/analyze-scoped-final.txt` (`4e47634633cbab19fb51747f679fe467a40eb44b59b3d095292c8f13462e4fba`) |
| Whole-project `--fatal-infos` analysis | Whole repo | No issues found | exit `0` | `build/prepared-image-repair/analyze-whole-final.txt` (`179bc9552d792dbdab17ce0bf4b39f7c73aaaf718cdb7643c79ec41878a6bdf2`) |

Per-file counts in the 12-file GREEN regression batch (`regressions-12-green-final.jsonl`):
- `test/prepared_image_recovery_test.dart`: 13 passed
- `test/windows_clipboard_image_test.dart`: 22 passed
- `test/ng_stock_owner_adapter_test.dart`: 18 passed
- `test/ng_stock_controller_integration_test.dart`: 7 passed
- `test/nextgen_model_switch_test.dart`: 10 passed
- `test/composer_recheck_regression_ng_test.dart`: 27 passed
- `test/local_runtime_integration_test.dart`: 13 passed
- `test/deployment_token_transport_test.dart`: 5 passed
- `test/ws_server_requests_test.dart`: 9 passed
- `test/ng_rest_pane_isolation_test.dart`: 4 passed
- `test/nextgen_legacy_rest_parity_test.dart`: 4 passed
- `test/client_held_rest_refusal_test.dart`: 10 passed

## Limitations and non-claims

- This repair is strictly bounded to the two `prepared_image_recovery_test.dart` transport failures and their underlying `NgChatController` / `NgStockOwnerAdapter` prepared-submit defects.
- Out-of-scope mock-only suites that still override `NextGenGateway.call()` without a loopback WS peer were observed but intentionally left untouched: `test/prepared_image_composers_test.dart` (baseline observed: 1 passed, 3 errors, `build/prepared-image-repair/baseline-prepared-image-composers.jsonl`) and `test/composer_review_regression_ng_test.dart` (12 passed, 7 errors in the 13-file run).
- The loopback server in `test/prepared_image_recovery_test.dart` is a protocol fixture only; it does not prove full NextGen parity, native runtime builds, offline model inference, emulator/physical-phone behavior, or final APK readiness.
