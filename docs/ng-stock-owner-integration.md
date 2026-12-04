# NextGen retained stock-owner integration

## Status: phase 1 exercised; phase 2 not integrated

Base: `e61f7773076aef4d32c2cd42e3cf1177f46ca35e`.
Branch: `feat/ng-stock-owner-transport-adapter`.

This is a real, opt-in HTTP/WS transport adapter around the existing
`NormalGatewayApplicationSession`, **not completion of the NextGen UI migration**.
`NgChatController` and its existing product path are unchanged. Nothing enables
this adapter automatically for existing controllers.

## Verified audit findings (unchanged product controller)

- `chat_controller.dart:_setRows` clears `items` before rebuilding from history.
  `_reconcile` calls it after an idle resume/latest read, so lagging history can
  replace received output.
- The controller's completion path does not consume `persisted_turn`; the
  retained core already validates whole-turn row addresses and fenced coverage.
- `lastTurnFailed` / `lastTurnInterrupted` are single controller-wide flags,
  including resets on recovered idle. They are not per-received-scope outcomes.
- The controller does not reserve through `NormalGatewayApplicationSession` or
  use `NormalGatewayPendingStore`. Distinct aliases therefore lack the retained
  owner's shared synchronous admission and write-ahead receipt authority.

These findings are reasons to wire the existing core in phase 2, not permission
to reimplement its policies in this adapter.

## Phase 1 changes

- Added `lib/nextgen/data/stock_owner_adapter.dart`, `NgStockOwnerAdapter`.
  `gateway.stockOwner()` retains one adapter/core per gateway's immutable
  account/profile lifetime. The adapter factory also returns the same instance
  for repeated construction against that gateway.
- Injected real allocation, submit, resume, steering and latest-history ports
  into the retained core, with `client: null`. No Desktop client, second socket,
  `fromConnection` or query-secret authentication fallback is constructed.
- Added the one missing core port, `NormalGatewayAllocate`. It is used only for
  an unbound new session; the default Desktop ensure/binding path is unchanged.
  Explicit, typed `message_count: 0` plus `messages: []` on a successful actual
  create is the only allocation-time empty-history proof. Missing/malformed
  fields do not prove emptiness. An uncertain create is not repeated.
- Reused the existing application controller's exact hashed scope function via
  `normalScopeFor`, retaining the existing pending-store namespace. No new WAL,
  prompt journal, activity index or presentation store was introduced.
- `chatFor` awaits core `ready` before exposing admission. Stored aliases join
  the same owner; runtime identities are attached through the existing gateway
  mapping. Known durable sessions resume only, never fall back to create.
- Submission uses the **existing `WsClient.submitPrompt`** on the gateway's
  exact socket. Its real `onSent` executes at the channel write, before ACK.
  Consequently `NextGenGateway.call` needs no fabricated emission callback or
  changed override signature. The existing WS canonical revision/generation
  machinery remains in charge. A turn-identity/socket/account check fences the
  transport's post-await send. Lost ACK after write retains uncertain WAL.
- Exactly one raw ingress subscription forwards original `StreamEvent` objects
  from `gateway.events` to `core.receiveEvent(chat.localSessionId, event)`.
  The submit callback does not forward events. Envelope, turn ID, sequence and
  execution-generation metadata are not rewritten. Old-turn rejection remains
  core policy, not a new adapter reducer.
- Real physical latest-history reads capture the core fence **before** I/O;
  out-of-order HTTP replies are rejected by the core. Lagging history cannot
  erase received scope output. Complete `persisted_turn` addresses retire that
  presentation only after full canonical coverage.
- Forwarded gateway connection state and lifecycle recovery policy. Account
  mutation and gateway disposal synchronously close/fence the core and remove
  adapter subscriptions/listeners. The adapter never disposes a borrowed live
  gateway/socket/history client. It adds no completion/notification observer.
- REST-only gateways refuse this WS adapter. Existing per-controller REST/SSE
  clients, cancellation ownership and product routing are unchanged.

## Tests and actual results

All Flutter invocations used:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Tests used `--no-pub -j1 --reporter json` after the initial RED invocation.
Counts below are visible, unskipped `testDone` records; hidden loading records
are excluded. Every reported run has a terminal `done` event.

| Verification | Result |
| --- | --- |
| New `test/ng_stock_owner_adapter_test.dart` | 18 passed |
| New adapter + unchanged deployment-token, WS-server-request and local-runtime integration regressions | 45 passed, 4 hidden loading records, terminal success |
| Unchanged fully-green core files (17 files) on final implementation | 253 passed, 17 hidden loading records, terminal success |
| All 27 unchanged `normal_gateway*test.dart` files on phase-1 changes | 274 passed, 66 errors, 27 hidden loading records, terminal failure |
| The same 27 files on clean base `e61f7773`, temporarily stashing phase-1 changes | **Identical 274 passed / 66 errors**; failed test-name sets match exactly, no new failures |
| Scoped analyzer, five changed/new Dart files, `--fatal-infos` | No issues found |

The broader 27-file run is **not green**. Its pre-existing failing NextGen
migration tests remain enabled and unchanged for phase 2. No failure was
removed, skipped or relabelled as success. The fully-green 17-file set includes
all core application-session, response-presentation, history-owner,
terminal-ownership, alias-authority/handoff/retirement/received-history,
operational-activity, epoch/submission, remote-answered, policy and relevant
wire tests. Remaining passing cases in mixed red widget files account for the
difference between the 253 and 274 passing counts.

The 18 new tests exercise real `NextGenGateway`, retained core, persistence and
loopback HTTP/WS: alias admission, WAL ACK before wire, written-before-ACK,
lost-ACK uncertainty, fresh allocation and baseline provenance, durable-only
resume, lagging/fenced and physically out-of-order history, exact persistence
coverage, one raw ingress/old-turn rejection, per-scope outcomes across later
failure, restore-before-admission, local-device ticket authentication, account
mutation, same-account profile isolation, lifecycle/reconnect cleanup,
canonical create/cwd shape and REST refusal.

The loopback peer is a **protocol fixture**, not an agent or provider. Its
chosen test text proves transport/reducer behavior only; it is not evidence of
offline model inference or a physical-device response.

Local execution logs (outside the repository):

- `~/.hermes/cache/scratch/ng-stock-adapter-red.jsonl` — expected initial missing-adapter compile RED.
- `~/.hermes/cache/scratch/ng-stock-adapter-auth-final2.jsonl` — 45-test successful final focused batch.
- `~/.hermes/cache/scratch/ng-stock-core-green-final.jsonl` — 253-test green core batch.
- `~/.hermes/cache/scratch/ng-stock-core-regressions.jsonl` — 27-file phase-1 comparison.
- `~/.hermes/cache/scratch/ng-stock-core-base.jsonl` — identical clean-base comparison.
- `~/.hermes/cache/scratch/ng-stock-adapter-analyze-final.txt` — fatal-infos clean.

Initial fixture debugging exposed that a same-host `desktopGatewayUrl` uses
`dashboardPortOverride` to select an ephemeral dashboard port; the fixture now
sets that explicitly. Earlier attempts received only unauthenticated 400/401
responses from the default local dashboard rather than the fixture. No provider
request or installed-runtime modification was performed.

## Phase 2: parent-owned, pending

1. Wire `NgChatController` presentation and all admission paths to this retained
   owner: aliases, `reserve`/cancel/`submitPrepared`, snapshots, transcript/paging
   fences, activity, mounted/unmounted routes and cold restoration.
2. Stop the existing controller's independent WS ingress/terminal and
   completion/notification ownership when using the retained owner. Never run
   both presentation/admission reducers on the same submitted turn.
3. Preserve rich prepared-submit parameters/images, submission receipts,
   command/control/approval actions, and existing model/provider/composer
   behavior when making that switch. This phase exercises the narrow text
   transport; it does not claim every UI action already delegates through it.
4. Keep legacy REST per-controller SSE and its held-prompt behavior isolated.
5. Resolve the base's enabled NextGen migration failures against actual owner
   wiring, then run parent-owned combined/final suites, native/APK builds and
   device/offline acceptance gates. None were performed in phase 1.

Architecture assessment: **9/10 for this narrow boundary**. Transport details
point inward to the existing policy; no business rule moved into NextGen.
A future small cleanup could extract the shared pure scope function from the
existing application controller into a dedicated core value module, rather than
exposing it through a static method. That is not required to wire phase 2.
