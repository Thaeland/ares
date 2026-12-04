# NextGen retained stock-owner integration

## Status: Phase 2 repair closes regression delta; baseline acceptance remains RED

Latest source: `8e4f9af6775889ebaef2c1b29f5f41fc898543f7` on
`fix/ng-stock-controller-contract-repair`, following core seam commit `fd8342b7`.
See **Phase 2 repair — actual verified outcome** below. The original checkpoint
and Phase 1 evidence remain historical, not current acceptance claims. The
repair has not been merged into the parent combined tree and is not APK-ready.

## Historical Phase 1 adapter checkpoint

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

## Phase 2: original handoff requirements (historical)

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

## Phase 2 original checkpoint (historical `f27e7295`)

Branch: `feat/ng-stock-owner-controller-wiring`; base: `89dcde05`.
Verified Dart source: `4ad709d4` (subsequent documentation-only commit does not
change that source). **This checkpoint must not be treated as completed Phase 2,
merged as a release-ready migration, or used to claim a final debug APK.**

### Actual product changes

- The WS `NgChatController.open/send` path now obtains the retained adapter and
  awaits restoration before shared `reserve`. Reservation precedes allocation,
  attachment preparation and ordinary-text WAL. The controller uses
  `submitPrepared`, not its former independent WS prompt write. The socket's
  actual `onSent` remains the emission boundary. ACK resolves the UI send;
  the application retains the terminal future after route disposal.
- A narrow core `prepareSession(reservation)` port reuses the existing allocation
  implementation and generation checks. A presentation-only `localMetadata`
  parameter defaults to an empty map; no new WAL or alternate journal exists.
  Rich prepared submit forwards submission IDs, prompt params, explicit image
  payloads and prepared-image legacy/receipt hooks. Display text stays distinct
  from model text, and hidden intent metadata remains local.
- `stock_owner_presenter.dart` projects core canonical/context rows and received
  timeline sections. It does not infer receipt correspondence from text. Only
  canonical user rows expose durable rewind IDs. Received assistant identities
  and per-scope outcome facts are cached across later snapshots. The view shows
  localized received/outcome badges and identifies unconfirmed output on export.
- WS raw turn bodies and terminals no longer enter the controller's old
  `_deliver`/`_finishTurn` reducer. Existing session/model/control/todo/subagent
  metadata and original request/approval/setup queues remain on their existing
  auxiliary paths. Core completion notifications/cues are not duplicated by the
  mounted/parked root observers. Attention and auxiliary notification ownership
  explicitly stays with those existing raw-request adapters, using
  backward-compatible core constructor defaults for other callers.
- Latest reads start their core fence before physical offset-zero I/O. Receipt
  context uses `persistedTurnContextKey`, at most eight 60-row pages and the same
  fence. A failed context read does not turn into an empty baseline or an
  automatic retry loop. Older paging remains presentation-only. Accepted rewind
  ACKs invoke the existing core `applyAcceptedRewind` port; command history
  reloads use the same stock history boundary.
- Transport resume now preserves a read-only raw snapshot alongside its existing
  typed result, so model/revision/todo metadata is not silently lost. Canonical
  generation/replay handling still belongs to `WsClient`. No local-device auth,
  single-use ticket or zero-tool runtime policy was changed.
- Route disposal unsubscribes snapshots without closing the application owner.
  Gateway disposal closes owners/listeners. Gateway activity includes retained
  turns even without a controller. App/parked lifecycle and background-work
  preference changes reach the core. REST still owns per-controller SSE clients.

### Verified results, including RED

Every Flutter invocation used the required shared-slot wrapper. Test invocations
used `--no-pub -j1 --reporter json`, with separate stderr and propagated real exit
codes. Source was frozen during each run. No original test assertion was removed,
weakened, skipped or changed; representative fixtures are unchanged.

| Verification | Actual result |
| --- | --- |
| Initial new-controller tests + four representative files, before product edits | 4 passed, 19 errors, 2 failures; 5 hidden loading records; terminal failure |
| New focused product tests on final source | 5 passed; 1 enabled remote-running contract failure |
| Existing phase-1 adapter tests on final source | 18 passed |
| Deployment-token / WS server requests / local runtime integration / REST pane isolation | 5 / 9 / 13 / 4 passed respectively |
| Real NextGen notification-action root / remote-answered request regressions | 1 / 6 passed respectively |
| Eleven fully-green retained core files in this selected batch | 201 passed |
| `duplicate_review_persisted_turn_wire_test.dart` | 6 passed, 4 errors |
| `normal_gateway_persisted_turn_wire_test.dart` | 8 errors |
| `normal_gateway_stock_idle_settlement_test.dart` | 1 error |
| `independent_core78_stock_received_status_test.dart` | 4 errors |
| Final selected 27-file batch on `4ad709d4` | **305 passed, 25 errors, 12 failures**; 27 hidden loading records; terminal failure / exit 1 |
| Same selection excluding the new Phase-2 file, exact base `89dcde05` | **315 passed, 19 errors, 2 failures**; 26 hidden loading records; terminal failure / exit 1 |
| Final scoped fatal-infos analysis (10 files) | Clean / exit 0 |
| Final whole-project fatal-infos analysis | Clean / exit 0 |

The comparison was run in this same owned worktree by temporarily restoring only
the changed product files from the exact base, then restoring HEAD using an EXIT
trap. No other worktree, dependency/version change, provider probe, native build,
emulator or physical-device run was used.

`ng-stock-owner-phase2-verification.json` contains machine-derived per-file
counts, exact failed-name sets, terminal `done` events and comparison provenance.
There are **19 newly failing names and 3 recovered names** versus base, not an
identical-base RED result. Five final errors are timer-only; other RED cases have
real assertion/runtime failures. Timer-only failures cannot be counted as green,
but neither can they substitute for diagnosing the behavioral failures.

Logs are outside the repository under `~/.hermes/cache/scratch/`:

- `ng-controller-red.jsonl` / `.stderr` — initial RED.
- `ng-controller-base-comparison.jsonl` / `.stderr` — exact-base selection.
- `ng-controller-4ad709d4-final.jsonl` / `.stderr` — final source selection.
- `ng-controller-scoped-final.txt` / `.stderr` — scoped fatal-infos result.
- `ng-controller-whole-4ad709d4.txt` / `.stderr` — whole-project result.

### Original checkpoint blockers (historical; repair disposition below)

1. **Idle resume has no core adoption/observation port.** The adapter can perform
   a real resume and recover a previously admitted/WAL-restored turn, but the
   retained core exposes no public fenced operation to observe a pre-existing
   remote running turn on an otherwise idle owner. `reserve` sees idle;
   `_event` rejects bodies without an active emitted admission. The new enabled
   `BLOCKER: preexisting remote running binding must veto local admission` test
   fails at `chat.running == true`. This is a genuine missing core boundary,
   not permission to forge `onSent`, synthesize a local pending marker, or add a
   second busy/admission model in the controller. It needs a narrowly designed,
   core-owned fenced remote-binding observation/adoption port and regressions
   before this product path can be accepted.
2. **Lifecycle settlement and delayed persistence remain incompatible in the
   short-turn representative fixture.** It emits only `message.complete`, reports
   resumed idle, and deliberately publishes the persisted rows *after* awaiting
   `!running`. The retained core requires a fresh saved response alongside the
   owned successful completion on that recovery path. Without a correlated
   `turn.end`, this creates a real circular wait. The four short-turn variants
   remain RED at the wait. Do not invent a lifecycle terminal, treat the RPC ACK
   as completion, or weaken the retained core policy to make them green. Resolve
   the contract at its owner before changing either policy or fixture.
3. **Automatic core history is observable.** `_settle` can call
   `_refreshSettledHistory` itself. The stock-idle and CORE78 fixtures publish
   canonical rows before completion but initially expect only received copies;
   the integrated snapshot truth already contains independent canonical and
   uncorrelated received copies. The original assertions remain unchanged and
   RED. Separately, two adverse-order variants still expect the same received
   object after an automatic canonical receipt handoff. Decide the intended
   lifecycle/confirmation scheduling contract without text-equality adoption.
4. **Rich parity has new RED, not merely unrelated baseline failures.** The model
   switch file has ten failures/errors, the composer recheck file three errors,
   and the alias-handoff file four errors; their exact new names are recorded in
   the JSON report. Several old unit fixtures override `gateway.call` but do not
   provide the real `WsClient` submit/resume boundary now required for truthful
   emission; that does not prove all product behavior is correct. Rebuild those
   fixtures at the transport boundary and exercise selected-model mismatch,
   regenerate/deep-truncate, image intake and route handoff in the actual product.
   The two prepared-image failures also occur on base and remain enabled.
5. **Receipt-context retry still over-fetches in one adverse-order regression.**
   `review: failed automatic context is bounded and manual Refresh retries`
   observes three offset-60 reads where it expects two. It is not an infinite
   loop, but must be fixed rather than reclassified as a passing bounded test.
6. Input/output diagnostics in `GatewayToolActivity` are narrower than the old
   NextGen tool card's raw payloads; rich tool diagnostic parity still needs an
   explicit presentation seam, not revival of the old WS turn reducer.
7. Parent-owned combined/full-suite, native/APK and physical-phone/offline gates
   have not been run. No final APK or migration-complete claim is justified.

Architecture assessment for this **unfinished product checkpoint: 6/10**. Policy
still points inward and no alternate engine was added, but the idle remote-owner
boundary and demonstrated parity regressions prevent a higher acceptance score.
The next work must close those boundaries and make the enabled gates green, not
rename the adapter or fall back to the retired controller policy.

## Phase 2 repair — actual verified outcome

Only `/Volumes/Storage/Hermes/workspace/ares-ng-stock-controller-repair` was
changed for this pass. Original and parent worktrees were not edited. The parent
combined tree remains outside this repair; no integration/publication/native
build/emulator/device/provider gate is claimed.

### Closed contracts

- **Core-owned remote observation:** `beginBindingObservation` captures authority
  before physical resume. Observation checks retained owner/account lifetime,
  admission generation, stored identity, monotonic read generation and the
  adapter's captured socket/profile lifetime predicate. Received work is bound to
  the exact resumed runtime and execution generation. Busy observation vetoes
  aliases without setting a local turn ID, `wireEmitted`, successful terminal or
  WAL. Older idle observations cannot clear a newer local reservation. Observed
  steer/interrupt uses the server generation; ACK cannot settle it. An idle
  observation releases received work with an explicitly **unknown** outcome.
  Existing Desktop defaults remain unchanged.
- **Rich actual-wire fixtures:** model and composer tests now dispatch through a
  real loopback `NextGenGateway`/`WsClient` plus HTTP. The test-only peer retains
  the existing scenarios, error replies and user-facing assertions; no production
  emission hook was added. Selected-model mismatch is rejected before prompt
  emission. A real closed socket is a transport uncertainty, not an owner refusal:
  model retry retains its request ID and confirmation token.
- **Short-turn producer contract:** read-only inspection of
  `hermes-ares-runtime/tui_gateway/prompt_turn.py:1185–1190` proves that an unmuted
  ordinary prompt emits `message.start` before running the body. Three
  alias-handoff fixtures omitted it. They now emit that real lifecycle event
  before their existing completion, retaining all original assertions. No event
  is synthesized by product code; ACK/idle has not been promoted to success.
- **Receipt-context circuit:** the existing single-owner in-flight history read
  and read fence remain authoritative. Paging availability is now derived from
  the physical latest page, not the total accumulated canonical/context rows.
  A short latest page cannot trigger a redundant offset-60 read merely because
  retained older context exceeds one page. The original exact-count/manual retry
  regression passes without weakening its assertion.
- **Diagnostics presentation:** bounded read-only input/output/summary metadata
  is captured by the existing core tool ingress under its exact activity
  identity, then projected by the small presenter. At most 512 activity entries,
  each diagnostic field bounded to 16,000 characters plus a truncation marker,
  are retained in memory. There
  is no second turn reducer or diagnostic persistence journal. A new product-wire
  regression verifies the displayed identity, input, output, summary and duration
  and the snapshot's read-only boundary.
- The normal send still reserves before preparation/WAL, restores before admission
  and uses the actual socket-write `onSent`. Local-device ticket/zero-tool policy,
  raw-identity request/approval queues and per-controller REST/SSE are unchanged.

### Frozen-source verification

All final executions below ran against source commit `8e4f9af6` using the shared
slot wrapper, `--no-pub -j1 --reporter json`, separate stderr and real propagated
exit codes. No source changed during any verification process. Final subsequent
changes are documentation/evidence only.

| Gate | Actual result |
| --- | --- |
| Same 27-file checkpoint selection | **325 passed, 16 errors, 2 failures**; 27 hidden loading records; `done.success=false`, exit **1** |
| Exact base `89dcde05` (same existing 26 files; no new integration file) | **315 passed, 19 errors, 2 failures**; 26 hidden loading records; `done.success=false`, exit **1** |
| Exact failed-name comparison against base | **0 new failed names; 3 recovered base names** |
| Original `f27e7295` regression names | **All 19 recovered**, including the enabled remote-running blocker |
| New product integration file (included in 27-file selection) | **7 passed** |
| New core observation file (separate from original selection) | **7 passed** |
| Separate final new-core + product run | **14 passed**, 2 hidden loading records; `done.success=true`, exit **0** |
| Model / composer / alias-handoff files | **10 / 27 / 7 passed** |
| Adapter / deployment-token / WS-request / local-runtime / REST isolation | **18 / 5 / 9 / 13 / 4 passed** |
| Notification-action root / remote-answered request | **1 / 6 passed** |
| Scoped fatal-infos analysis (10 changed/new files) | No issues; exit **0** |
| Whole-project fatal-infos analysis | No issues; exit **0** |

The final 27-file result is **not green**. Its remaining exact 18 failed names
are all present on the verified base. The four original representative files are
still enabled: duplicate-review has 7 passes / 3 errors; persisted-turn has 8
errors; idle-settlement has 1 error; CORE78 has 4 errors. The 2 prepared-image
failures also remain base failures. These are not skipped, reclassified as PASS,
or erased by the repaired regression delta. Canonical history can coexist with
uncorrelated received output; baseline lifecycle/identity/scheduling assertions
remain unresolved acceptance work for the parent, not permission for text-match
adoption or weakening core terminal policy.

`ng-stock-owner-phase2-verification.json` preserves the earlier checkpoint and
adds source-bound repair evidence: exact failed-name sets, per-file counts,
terminal done events, real exits and SHA-256 hashes of the logs. Final local logs:

- `~/.hermes/cache/scratch/ng-repair-comparison-final.jsonl` / `.stderr`
- `~/.hermes/cache/scratch/ng-repair-core-product-final.jsonl` / `.stderr`
- `~/.hermes/cache/scratch/ng-repair-scoped-final.txt` / `.stderr`
- `~/.hermes/cache/scratch/ng-repair-whole-final.txt` / `.stderr`

Earlier repair runs exposed genuine assertions, compile/lint issues and fixture
teardown timers; only the terminal final runs above are acceptance evidence.
The composer fixtures now explicitly close their real transport before widget
invariant verification; no pending timer was relabelled as a pass.

### Remaining gates and architecture assessment

The narrowly authorized repair closes its **no-new-failed-names** gate and its
new core/product tests. It does **not** complete overall migration acceptance.
The parent still owns combined/full-suite testing, resolving enabled baseline
RED, final review, native/debug-APK builds, phone runtime and offline gates.
No final debug APK was built or declared ready.

Architecture assessment: **8/10 for the repaired boundary**. Admission, receipt
and terminal policy remain in the retained core; transport and presentation point
inward. Remaining baseline acceptance RED and broad device/rich-feature coverage
prevent a migration-complete or 10/10 claim.
