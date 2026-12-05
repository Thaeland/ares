# Parallel workspace IME parity over real wire

## Scope and dependency

Base: `8e87f482999e405fc0ae77a79fa2262d4261ece3`.
The original two complete files were first executed at that exact base, unchanged.
After that proof stopped, the parent-approved native preparation dependency
`6d36ff478d462cdcef1c3037796d462e9bc70148` was cherry-picked without conflicts as
`cff834d50b6a306992b8e055a6c77bc2c786b1e9`. The final-byte RED comparison is against
that dependency **with base production layout**, not against an older native-send
implementation. Native guidance is not attributed to this layout repair.

This change owns only:

- `lib/nextgen/ui/chat_view.dart`: keyboard-room import; bottom-strip height
  constraint; error-strip presentation and full recovery-card expansion;
  connection-banner layout; vertical composer/container padding under warnings.
- `lib/core/workspace/parallel_workspace.dart`: outer toolbar folding calculation.
- Both complete keyboard test files, one new private keyboard-wire helper, and
  this evidence documentation.

No pane/controller/protocol/history/REST/send implementation, main entrypoint,
shared fixture, semantic transcript renderer/export, context meter or metrics
wiring changed. The outer `chat_view` inherited/build wrapper is untouched.
The context bar remains full-width with its existing 16px edges, and the editor's
16px content inset is unchanged. All dependency/version/native/emulator/build/APK
and publication work is outside this change. New generation-speed metrics must
be integrated separately and rerun these keyboard tests.

## What was reproduced and repaired

The stale healthy fixture really did introduce attachment errors: it returned an
unconnected `WsClient` and overrode `gateway.call`, neither of which attaches the
retained owner. It was not evidence that every observed overflow was fixture-only.

The new private peer runs actual loopback HTTP roster/history and a physical
WebSocket. A minted ticket is consumed once through the ticket subprotocol;
query-string authentication is rejected. This is a protocol test peer, not a
production login/security deployment proof. The peer validates canonical frames,
explicit stored/runtime targets and scoped HTTP profile queries. Known optional
RPCs have explicit responses (context-breakdown is explicitly unsupported);
unknown HTTP/RPC requests fail the test, including late teardown requests.
There is no generic success response, fake runtime assignment, gateway override,
synthetic `onSent`, or decoded-intent replacement for raw captures.

Setup waits for actual roster completion before opening the snapshot picker,
and verifies history, physical resume, runtime identity and null error **before
healthy typing**. The nested cases now open a real controller, and status usage
arrives through the real socket. Offstage lookup is used only to verify the
second pane's attachment; the original visible/hit-test/focus assertions remain.
Real transports close before widget binding invariants.

The final test bytes reproduce 55 failures on the native-dependent base layout:

- 36 initial resume-refusal layout cases;
- 16 actual disconnect layout cases (socket closed by peer, ticket reconnects
  return controlled HTTP 503; the visible warning and Retry remain checked);
- 2 full error-details accessibility cases;
- 1 original healthy tight-space toolbar fold/restore case.

The original exact-base run had 39 failures (19 NextGen-named, 20 Classic-named).
After valid real-wire setup, 38 of those fail names no longer fail; the original
healthy fold assertion remains RED until the layout repair. The two files are
not retired or filtered because one is Classic-named.

The repair:

1. Includes the workspace toolbar itself when deciding whether to fold it.
2. Lets a visible attachment error use the complete remaining strip height,
   rather than reserving 15% of that already-tight body for the transcript.
3. Presents a compact, still-visible error row while typing or in a short pane.
   Its complete text remains semantic content; tapping it opens the **original**
   scrollable failure/recovery/diagnostics card. Tests open Details, read the
   full diagnostic text, close it, and recheck the warning and composer.
4. Keeps a disconnected warning readable through its complete semantic/tooltip
   text with a hit-testable Retry, without letting wrapped banner prose consume
   the editor's entire viewport.
5. Reclaims vertical decorative composer padding only when an IME and a real
   warning compete for space. Horizontal padding and the editor inset do not
   change.

No exception collection was removed or suppressed. Every original viewport,
IME inset, scale, long-draft internal-scroll, control geometry and hit-test
assertion remains enabled. Focus and end-caret checks are additional. The stacked
beta case additionally verifies a physical `prompt.submit` to `runtime-beta`,
exact raw `AndroidPromptContext.forModel('steer this please')` bytes and unwrapped
local user text. Its queued ACK must leave the turn running, not prove completion.
Closing the IME restores both panes and retains beta's focus/identity.

## Verified results

`hidden success` includes framework loading/teardown pseudo-tests, not user passes.
All streams below are complete JSON, parse without discarded lines and contain
one terminal `done` event. All have zero skips and zero unfinished test starts.

| Proof | Visible pass | Visible error | Hidden success | Exit | Terminal success |
|---|---:|---:|---:|---:|---|
| Exact-base original two complete files | 45 | 39 | 2 | 1 | false |
| Final test/helper bytes, native dependency + base layout | 111 | 55 | 2 | 1 | false |
| Same final bytes + repaired layout | 166 | 0 | 2 | 0 | true |
| 22 regression files, native dependency + base layout | 216 | 20 | 25 | 1 | false |
| Same 22 regression files + repaired layout | 216 | 20 | 25 | 1 | false |

There are zero visible/hidden `failure` results and zero hidden errors in these
five reports. The regression fail-name sets are **exactly identical**: 20 retained,
0 introduced, 0 removed. They remain enabled, including the Android whole-reply
selection regression and existing workspace/pane/presence/composer/canonical-wire
failures. This is not a green regression shard or a full-product readiness claim.
Exact names, source/test hashes, full regression command/manifests and mechanical
set comparisons are committed in [ng-parallel-ime-evidence.json](ng-parallel-ime-evidence.json).
Its SHA-256 is `225d98cb82da5f954161278448ef8417cfd9f74feb9af755b61320204bfe6b23`.

Whole-project `flutter analyze --no-pub --fatal-infos`: exit **0**,
`No issues found!` (17.5s). No full-suite, release build or physical-device claim.

## Commands and frozen-byte proof

Every Flutter operation used the shared cross-process slot wrapper, including
the prerequisite offline package-metadata initialization:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter pub get --offline

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/nextgen_parallel_keyboard_test.dart test/classic_parallel_keyboard_test.dart

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter analyze --no-pub --fatal-infos
```

The offline get exited 0 and did not change dependency or lockfile versions.
Before that initialization, the fresh worktree had two test invocations that
could not load package metadata; those empty attempts are not counted as tests.
Intermediate fixture compilation/setup attempts and one timed-out fixture run
are not acceptance proofs. The final listed proofs are complete reruns, not
aggregated successful subsets. Delays retained from the original geometry helper
are not the attachment prerequisite; the bounded condition checks prove setup.

The 22-file regression command uses the same prefix and these complete files,
with no name filters or exclusions:

```text
test/context_composer_spacing_test.dart
test/composer_review_regression_ng_test.dart
test/composer_keyboard_matrix_test.dart
test/desktop_composer_layout_test.dart
test/nextgen_dock_keyboard_test.dart
test/nextgen_parallel_chat_panes_test.dart
test/classic_parallel_chat_panes_test.dart
test/parallel_workspace_entrypoints_test.dart
test/parallel_workspace_entry_host_test.dart
test/workspace_layout_shell_test.dart
test/compact_accessible_workspace_test.dart
test/ng_rest_pane_isolation_test.dart
test/nextgen_pane_resume_test.dart
test/nextgen_full_selection_test.dart
test/workspace_profiles_navigation_test.dart
test/workspace_project_metadata_test.dart
test/local_runtime_integration_test.dart
test/canonical_wire_nextgen_capture_test.dart
test/ng_native_client_context_test.dart
test/presence_parallel_panes_test.dart
test/gateway_headers_test.dart
test/selected_profile_model_routing_test.dart
```

Final-byte baseline proofs reverse only the saved two-production-file layout
patch, run while source/tests are frozen, then reapply that exact patch. Final
helper/test hashes match RED and GREEN. Regression manifests independently hash
all tested files and production layout before/after each run and verify equality.
No sibling worktree or transcript was used as evidence.

Complete raw reports and their `.stderr`, `.exit`, `.sha256` or `.manifest.json`
companions are retained under this worktree's ignored `build/ime-proof/` directory;
`diagnostics.json` contains full failed-test diagnostics. These are real execution
artifacts, not synthesized output. The committed JSON consolidates the evidence
so integration does not depend on parsing an assistant summary.

### Final source/test SHA-256

```text
315c3514b3246080f6be200b181720bf5be30a0550d547b0f03a4b871c51ac79  test/nextgen_parallel_keyboard_test.dart
5f66f9282eda0d062cac4504e19dc13a068056514dc601973ce6b00366e093f0  test/classic_parallel_keyboard_test.dart
01569755fbc92128ba94f96ea203e1e346d18c187fd6d2787a29fa2f9d78e3a3  test/support/parallel_keyboard_wire.dart
bdcabc46e403bc181a3c3a6991f891098230ce0b0c40bdc53a107a73d7d563a6  lib/nextgen/ui/chat_view.dart
07c36d51a92a56453a5a501ddebd7c5c02e591060426a767357b651cba6330cf  lib/core/workspace/parallel_workspace.dart
```

### Raw report SHA-256

```text
f4325aab56dede209144cfccd2b63bfed7a2842b10ebdcd35c488839c4fb2d3f  build/ime-proof/original.jsonl
722c0cdbf84f788479ecd8b592c506bafe3b0cd406fa34b619125a927a78e1ee  build/ime-proof/final-byte-red.jsonl
7fbc0826ae56bb1add4fc8745ba63a9c537aecc6d339c559a66b6b00aeea5651  build/ime-proof/final-byte-green.jsonl
ec8977c8a12e4fb6eefe707ba88e4523c3560e8df692f6a83654b84f285b913b  build/ime-proof/regressions-base.jsonl
1ddb72b72a0e9e7265d827e0caad0e93633c44b3ec3185aec1fd4ebafbcb419e  build/ime-proof/regressions-green.jsonl
ab54c7aafe8844b04450a4bd51c435f575ad694f05ce76457da7a25e7b0e5a15  build/ime-proof/analyze.log
```

## Integration limits and reusable lessons

- Apply the layout/test commit over the accepted native dependency; do not
  cherry-pick its local dependency ancestor again if the parent already has it.
- Rerun the complete keyboard matrix after context-generation-speed metrics
  integration. This change intentionally does not touch that worker's shared
  context widgets, metric state, controller preparation or outer inherited wiring.
- A roster picker snapshots its items when opened. Wait for the real roster,
  not an arbitrary pump budget, before selecting a row from a physical peer.
- Separate initial resume refusal from disconnection. A refused reconnect can
  briefly set then lose a controller error during normal retained history work;
  a controlled ticket outage exercises the actual persistent connection banner
  without modifying owner/lifecycle policy to manufacture the desired state.
- Preserve whole-file failing tests while classifying prerequisites. Correct
  real-wire setup can remove stale healthy errors while leaving genuine geometry
  failures in the exact same original named cases.
