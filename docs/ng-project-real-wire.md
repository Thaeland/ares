# NextGen project allocation: real-wire checkpoint

## Outcome and scope

The full `test/nextgen_projects_test.dart` now uses an authenticated loopback HTTP/WebSocket peer for project reads, actual session creation, stored-session resume and prompt admission. All original 59 expanded test names remain enabled; eight additional tests are enabled. No production file was edited by this work.

**This is not a green project/full-suite readiness claim.** Final project proof has **64 visible passes and three enabled nonpassing tests** (two independent defects). The separate 11-file regression batch has **149 visible passes and eight enabled nonpassing tests**. Whole-project `flutter analyze --no-pub --fatal-infos` passes with no issues.

Started at `8e87f482999e405fc0ae77a79fa2262d4261ece3`. After the pre-native proof finished, preserved the owned changes with a path-scoped stash, fast-forwarded to the parent's accepted native-guidance dependency `6d36ff478d462cdcef1c3037796d462e9bc70148`, and restored the stash without conflicts. No controller/core/adapter/shared-peer edits were made here. The native dependency is not this component's implementation.

## Fixture migration

- Replaced the dummy `connected()` socket, synthetic connected state and overridden `gateway.call()` with the real `NextGenGateway`/`WsClient` path. `wireCalls` is only a view of physically received raw JSON-RPC frames, not a fake gateway call ledger.
- Added private `test/support/project_wire_peer.dart`. Its ticket/subprotocol mechanics follow the public `LiveTranscriptPeer` pattern; the separate peer is necessary for held ready/create ACKs and exact error-code/lost-ACK controls. Neither the shared live peer nor D6 helpers were modified.
- Tickets are minted by HTTP POST and consumed once from `hermes-gateway-ticket.*` WebSocket subprotocols. Ticket reuse and absent-ticket upgrades are rejected. No URL contains a ticket. The original password/cookie/prefix/profile/mTLS test remains and now explicitly pins the actual dashboard port, rejects query auth, and checks ticket consumption.
- Canonical frames pass the existing pinned strict contract validator. The explicit legacy allocation control admits only its small closed field set and `source: desktop`. Unknown RPCs receive method-not-found errors, never generic success. Native `config.get` explicitly serves only read-only `key: full` with empty custom stop phrases.
- Each acknowledged allocation returns distinct runtime/stored identifiers, idle state, cwd information and an explicit zero-message baseline. Resume validates the stored identifier and returns its runtime; prompt submission validates that runtime and echoes the correlated submission ID. Tests do not assign runtime IDs, synthesize `onSent`, fabricate receipts or bypass retained-owner admission.
- The Markdown history fixture is served through actual HTTP with the data envelope, durable row IDs and explicit persisted assistant finality. The five existing chat-attachment platform variants now reach and verify their full Markdown preview assertions.
- Widget wrappers close transports inside the test body, including failure cleanup, before binding timer checks. Root-zone network work is pumped without using timeouts as successful allocations.
- Lost create ACK coverage now withholds the real wire response until the client's actual RPC timeout; its test budget is 65 seconds. It still requires `send == false`, immutable cwd and no duplicate create/prompt after retry. Internal errors, proven pre-handler refusal, disposal and named-profile denial remain distinct.

All original behavioural obligations remain: local draft preservation; exact cwd and `cwd_explicit`; Home omits both fields; trailing-slash matching; folderless refusal; same repository/controller route; stored-ID resume; no assign/config write; held reads; connection/profile replacement; narrow large-text locales; rich Markdown on every original platform. Added controls cover real held connection/create acknowledgements, immutable routing identifiers, proven-refusal retry, trailing-slash actual cwd, raw native guidance with plain local text, stale callbacks through A→B→A, ticket/contract rejection and named-profile denial.

## Enabled product REDs: source-backed handoff

### 1. First-tick project authority is not reserved before `_owner()` yields

Both tests stay enabled:

1. `creation locks picks before connection wait and throughout held create`
2. `physical create records first-tick cwd theft while connection ACK is held`

The original test still calls `chat.send('pwd')` and immediately asserts `chat.startIn('/wrong') == false`, with **no intervening await, pump, prelock or fake busy flag**. It actually returns true.

The added diagnostic measures the same first-tick call before yielding, then drives a physically held connection-ready ACK and held create ACK to completion. The actual raw create contains **`cwd: /wrong`**, and only one create and one prompt are emitted. Its final error is:

```text
Expected: <false>
  Actual: <true>
first-tick capture; actual physical create cwd=/wrong
```

The unchanged-owner positive control holds both ACKs without stealing the selection and proves the original cwd remains visible/immutable after admission, with exactly one routed allocation/prompt.

Called-source evidence on the accepted dependency:

- `chat_controller.dart:3516–3519`: `send` awaits `_owner()` before calling the retained owner's synchronous `reserve()`.
- `chat_controller.dart:802–812`: `_owner()` awaits adapter `chatFor` and publishes/subscribes afterward.
- `stock_owner_adapter.dart:158–173`: `chatFor` intentionally awaits restoration readiness before returning the owner.
- `normal_gateway_application_session.dart:1925–1963`: existing `reserve()` is synchronous, rejects uninitialized/active owners, creates the reservation and moves to `preparing`; `cancelPreparation` requires the exact token and phase.
- `chat_controller.dart:3554`: allocation is configured after that wait from `_stockAllocationParams`, which reads the mutable project selection and can override the initially captured owner cwd.

**Recommendation for the parent's narrowly owned core/controller pass:** integrate synchronous selection/allocation intent with the existing core reservation lifecycle and capture the initial allocation parameters at the gesture. Do not add a parallel controller busy flag, fabricate a reservation, or bypass restoration: simply moving `reserve()` earlier cannot work while it rejects uninitialized owners. Preserve exact-token cancellation, alias/account/disposal authority and the adapter's uncertain-create fence. A cached-owner-only fast path cannot fix a brand-new first `_owner()` call. Release creation retry authority only for proven pre-handler refusals, not internal errors, lost ACKs or disposal.

### 2. Actual cwd fallback no longer produces the original visible warning

`gateway cwd mismatch is visible but equivalent trailing slash is not` remains enabled. A real create with requested `/missing` and returned `info.cwd: /fallback` admits, but `chat.error` is null rather than containing `/fallback`.

The legacy `_ensureSession` path compares requested vs actual cwd (`chat_controller.dart:3175–3182`). The retained path calls `prepareSession` and applies binding info without the corresponding cwd comparison; its nearby model mismatch check does not cover cwd. Repair at the retained allocation/binding boundary using captured requested cwd, slash-equivalence and current owner authority. This work did not edit that shared source. The separate equivalent-trailing-slash positive control passes, so blanket cwd warnings cannot satisfy the intended policy. The original test's send-success expectation was retained verbatim; any stronger refusal policy needs an explicitly reviewed product decision, not a silent assertion rewrite here.

### Native guidance dependency

Before adoption, the added physical raw-prompt assertion independently failed on bare text. After adopting the accepted dependency and adding explicit read-only config handling, the exact `AndroidPromptContext.forModel(...)` raw assertion and local plain-text assertion pass. The dependency's complete 16-test native-client-context file also passes in the final regression batch. Captured frames are never stripped and relabelled as raw.

## Proof and failed-name accounting

Every completed report below has a terminal JSON `done` event, zero skips and zero unfinished tests. Actual subprocess exits are propagated, never masked by a later command.

| Run | Starts / testDone | Visible pass | Nonpassing tests | Hidden pass | Error events | Actual exit |
|---|---:|---:|---:|---:|---:|---:|
| Original file / exact `8e87` production | 60 / 60 | 41 | 18 (12 error-result + 6 failure-result) | 1 | 18 | 1 |
| Original file / accepted `6d36` production | 60 / 60 | 42 | 17 (11 error-result + 6 failure-result) | 1 | 18 | 1 |
| Final full migrated file / accepted `6d36` production | 68 / 68 | 64 | 3 | 1 | 3 | 1 |
| Final complete 11-file regressions | 168 / 168 | 149 | 8 | 11 | 8 | 1 |
| Whole fatal-infos analysis | — | No issues | 0 | — | — | 0 |

The brief's “12 RED” is not silently treated as the complete failed-name total: the exact initial run has 12 error-result tests **plus six failure-result tests**. On the accepted dependency, 15 formerly nonpassing original names recover, two original names remain nonpassing, and the only added nonpassing name is the physical diagnostic for the same first-tick race. No original test name is removed. Full names/delta and commands are in [`ng-project-real-wire-evidence.json`](ng-project-real-wire-evidence.json).

Final regression paths are explicit and complete:

| Path (`test/`) | Visible pass | Nonpassing |
|---|---:|---:|
| `nextgen_brand_test.dart` (UI) | 17 | 4 |
| `nextgen_models_controller_test.dart` | 49 | 0 |
| `nextgen_models_page_test.dart` | 26 | 0 |
| `server_profile_nextgen_turn_preservation_regression_test.dart` | 0 | 3 |
| `local_runtime_integration_test.dart` | 13 | 0 |
| `deployment_token_transport_test.dart` (auth) | 5 | 0 |
| `nextgen_pane_resume_test.dart` | 2 | 1 |
| `ng_rest_pane_isolation_test.dart` | 4 | 0 |
| `ng_rest_reply_retention_test.dart` | 12 | 0 |
| `nextgen_only_migration_test.dart` | 5 | 0 |
| `ng_native_client_context_test.dart` | 16 | 0 |

The eight nonpassing regression names are listed in the JSON evidence. These paths are unmodified by this component; all eight names also failed in the pre-native regression run (the final batch adds the dependency's 16 passing native tests). They are not excluded, declared green or assigned a new root cause here. Integration, broader suite repair and device/build gates remain with the parent.

## Reproduction and source freeze

Working directory: `/Volumes/Storage/Hermes/workspace/ares-ng-project-real-wire`.

Every Flutter invocation used this prefix:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter
```

Target command (original exact bases and final migrated full file):

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/nextgen_projects_test.dart
```

Final regression command uses the same prefix and `test --no-pub -j1 --reporter json` followed by all eleven paths in the table, with no name filters/exclusions. Final analysis uses `analyze --no-pub --fatal-infos`. Formatting proof: `dart format --output=none --set-exit-if-changed test/nextgen_projects_test.dart test/support/project_wire_peer.dart` returns 0.

`build/project-real-wire/verify.py` runs the final complete target, complete regression batch and whole analysis serially, each with a 1200-second outer subprocess bound, separate stdout/stderr and actual exits. It hashes every tracked `lib/` and `test/` file plus the new peer and pubspec/lock before and after verification, rejecting any mutation. The manifests match byte-for-byte:

```text
freeze-before.json / freeze-after.json
218b72a8f5a6caa41049cd12f1555fb1293aaf225bd395ed4dd3e8c74fe3bed2

test/nextgen_projects_test.dart
48933d044100936d9d6f55fa6d38ca420de0657c4c16007b6d4241c80c32050e

test/support/project_wire_peer.dart
a05caf4df65b98bbe74d34d46af654691c06963b08a5933b6cb05bbf3d41cf3a
```

These are the accepted-dependency final source-freeze hashes; all library bytes and all eleven regression test files also match that accepted dependency exactly. Additional hashes are recorded in the JSON evidence. Local reports live under `build/project-real-wire/`; the pre-native final reports were retained under `pre-native/` before the accepted-dependency rerun. Exploratory filtered probes are not counted as final-file proof.

Initial local setup lacked `.dart_tool` package resolution; the first launch failed before loading tests and is retained as `base.jsonl`/`base.stderr`, not counted as RED tests. Copied only generated pinned `package_config.json` and `package_graph.json` from the parent source's existing `.dart_tool` into this worktree; no dependency resolution, dependency/version edit, provider/config change or native build was performed. No production write means the final tests already run against exact accepted-base production; there is no owned product patch requiring a separate revert mutation.

No APK, emulator, device, offline inference, publication or full-suite gate was run or claimed by this component.
