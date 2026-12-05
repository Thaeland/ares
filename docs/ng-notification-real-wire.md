# Notification wiring on the real retained-owner protocol

## Outcome and boundaries

This is a bounded notification repair, **not NextGen parity, full-suite, native
inference, emulator, APK, publication or readiness acceptance**.

- Original source: `8e87f482999e405fc0ae77a79fa2262d4261ece3`.
- Reviewed native-guidance dependency fast-forwarded without conflicts:
  `6d36ff478d462cdcef1c3037796d462e9bc70148`.
- Production edits in this change are **only**
  `NgMainPage._notifyRequest`. No gateway/controller/core/stock-owner/shared
  transport helper, navigation, allocation, approval-engine, dependency,
  provider/default/fallback, native or configuration changes were made here.
- All **22 original named cases and their behavioral assertions remain enabled**.
  Five added cases cover ACK/unknown nonfinality, completed/failed exactly-once
  delivery, and mounted same-ID approval/clarify replacement without a frame.
- Final complete wiring file: **24 visible passes, 3 errors**, one hidden loading
  success, no failures/skips/unfinished tests; terminal `success:false`, exit 1.
- Exact final tests with native dependency but **base notification production**:
  **21 passes, 6 errors**. The repair removes exactly three failed names and
  introduces none. The remaining three original obligations are still RED.
- Explicit 20-file regression selection: **233 visible passes, 30 errors**, 22
  hidden successes, no failures/skips/unfinished tests; terminal false, exit 1.
  Baseline on the same native dependency has the **same exact 30 (file,name)
  failures**, not merely the same total. This is not a broad-green claim.
- Whole `flutter analyze --no-pub --fatal-infos`: exit 0.
- Debug Dart/asset bundle build: exit 0. This is **not an APK/native build**.

The machine-readable [evidence](ng-notification-real-wire-evidence.json) contains
commands, exact failed keys, per-file counts, source hashes, raw log hashes,
full local manifest-summary hashes and explicit introduced/repaired comparisons.
Raw streams, separate stderr and full before/after source manifests remain under
`build/notification-wire-proof/` in this worktree. Intermediate evidence was not
overwritten or deleted.

## What changed

### Real protocol prerequisites

The old `D6Gateway` supplied an unconnected `WsClient`, fake `gateway.call`
resume/submit answers and synthetic events. All 22 original failures stopped at
`expect(chat.runtimeId, isNotNull)` before exercising their downstream contract.

The migrated harness mounts the actual `NgMainPage` and `NgChatView` using a real
`NextGenGateway` socket and loopback HTTP history. It restores `notif-session`,
asserts exact `runtime-notif-session`, ticket consumption, physical resume and no
strict-authority refusals. Sends originate from the real composer and Send
button; the physical peer records the submission ID, exact runtime and exact
`AndroidPromptContext.forModel('Run once')` bytes. Local user text stays plain.
There is no manual runtime assignment, fake `onSent`, fake admission RPC,
text-matched receipt adoption, unknown replay or ACK-as-completion.

`notification_wire_peer.dart` is a notification-private extension of the
security/protocol mechanics in `LiveTranscriptPeer`: single-use WS tickets in
the subprotocol, no query credential, the real `gateway.ready` authority frame,
`strictAuthorityFrame`, explicit supported operations and real HTTP history.
It uses the public `liveTranscriptTestWidgets` finalization API unchanged.
The existing shared peer cannot accept client responses to raw server requests:
its request handler casts a missing `method` to `String`. Rather than editing a
shared helper owned by another worker, this private peer adds a validated
response branch and physical response recording. Every positive request answer
must traverse the real socket and name a request the server actually issued.
Unsupported operations are errors, never generic `ok` responses.

The private RPC hook explicitly supports the native worker's read-only
`config.get {'key':'full'}` operation with an empty voice configuration. Raw
wire capture is not stripped or decoded. The native suffix repair is inherited
from the reviewed dependency, not implemented or credited here.

Runtime state is maintained per physical runtime: resume reports running while
that runtime has admitted work, then idle only after terminal evidence. An early
migration incorrectly returned idle during background reconciliation; its RED
proofs are retained but **not** evidence about downstream notification behavior.
Successful completion fixtures send exact-ID `message.complete` plus `turn.end`;
failure fixtures send exact owned `turn.error`. Unknown completion plus idle is
separately tested and must not claim a ready response. ACK alone stays active.

`notification_fault_gateway.dart` decorates **only physically received request
response dispatch**, for the original refused/throw cases. A gate can reject or
throw before dispatch; a positive gate still must call the original raw socket
response. It cannot manufacture a successful response, connection, runtime,
resume or submission. Those tests retain their original attempt-count and
pending/retry assertions; the peer, not the gate, supplies response observations.

Transports close in the public widget wrapper's `finally`, before binding timer
invariants. Cleanup is idempotent. The disposal cases deliberately keep the
socket open while sending late physical frames, then close it before returning.
Reused-ID fixtures wait for real delivery using root-zone I/O plus
`tester.idle()` without a rendering frame; tests hit the existing card rather
than invoking its callback directly.

### Independently reproduced product repair

Three exact-base notification-method failures are repaired:

1. `background approval redacts command and retains actions`: private description
   was copied into the platform body.
2. `secret request redacts private input in background`: private environment name
   and secret prompt escaped in the title/body.
3. `a request withdrawn before notification is never posted`: same-batch raw
   withdrawal arrived after immediate notification initiation.

`_notifyRequest` now coalesces one event-loop batch, then rechecks captured page,
gateway, lifecycle, original account mutation, immutable raw request identity
and outstanding-request authority before posting. The post-await cancellation
check uses the same captured authority. Private request fields stay in the
in-app card; platform title/body use existing localized generic attention text.
Approval actions and scoped payload identity are preserved. No competing
notifier or replay/approval engine was added.

The harness advances fake time to execute that event-loop boundary; no timer
invariant or exception is suppressed. All original privacy/request/finality
assertions are retained. There are no skipped cases or direct invocations of
Main's notification callbacks.

## Enabled residuals and ownership recommendation

The following exact original wiring names remain RED on both base and final
notification production:

- `a NextGen turn settling in the background posts a notification`
- `a failed NextGen turn posts the failure notification`
- `cached NextGen settlement listeners remain session scoped`

The first two reach a real terminal (the successful case additionally verifies
closed running state, nonfailure/nonunknown outcome and actual received `Done`
text) and one platform alert, but the retained owner's generic notification body
is empty instead of the original response/error summary. The cached case gets
two alerts but generic titles instead of `Alpha` and `Beta`.

Source explanation: `NgMainPage._turnFinished` deliberately returns for a
retained stock owner. `NormalGatewayApplicationSession._settle` owns completion
notification emission, using its own captured title and generic terminal alert
rather than Main's current response/error formatting. The adapter disables
attention and auxiliary ownership, **not completion ownership**. Enabling Main's
completion path would create a second notifier; it is not an acceptable repair.
The controller's mutable display title is also not proof that the retained
owner's captured title changed.

Recommendation: a separately owned core/adapter design should supply an
immutable scoped completion-notification presentation port (including captured
title and positively owned final/error summary) while retaining exactly one
terminal producer and existing account/socket/runtime/finality fences. Do not
weaken these three tests or fix them with a competing Main notifier. That scope
was explicitly not writable in this task.

The other 30 regression failures remain enabled and byte-unchanged. They are
listed exactly in the evidence JSON under `comparisons.regression.remaining`,
including root authority and notification-tap families; unchanged failure keys
are evidence of no detected new regression in this selection, not a complete
classification or proof of their correctness. `turn_notification_service_test`
itself has 36 visible passes; the native-guidance dependency's new family has
16 visible passes. Runtime, core, owner, auth and REST-pane selected families
also finish completely; per-file counts are in the evidence.

## Reproduction and proof custody

All Flutter commands use the required shared-slot wrapper. Start in this exact
worktree. The initial no-pub invocation could not launch tests because this fresh
worktree lacked `.dart_tool/package_config.json`; it is preserved as
`original.jsonl`/`original.stderr`, exit 1, **not counted as behavioral RED**.
`flutter pub get --offline --enforce-lockfile` then completed with exit 0. No
tracked dependency/lock/configuration files changed.

Original full-file source-8e87 proof after metadata setup:
`original-ready.jsonl` — 23 starts/done, 22 visible errors, one hidden loading
success, no skips/unfinished tests, terminal false, exit 1. Its direct command
predated the automated full-manifest runner; custody is the explicit exact-base
`git restore`/clean tracked-file check and absence of tracked lib/test writes
while it ran, not an invented before/after manifest. The evidence records that
limitation and the original Git test bytes' SHA-256.

For all later proofs the runner records every tracked/untracked nonignored input
hash before and after execution and fails with exit 125 on drift:

```sh
python3 tool/ng_notification_wire_proof.py repro-wiring test \
  test/chat_turn_notification_wiring_test.dart \
  --reporter json --no-pub -j1 --timeout 25s
python3 tool/ng_notification_wire_proof.py repro-analyze analyze \
  --no-pub --fatal-infos
python3 tool/ng_notification_wire_proof.py repro-bundle build bundle \
  --debug --no-pub
```

The runner executes each via:

```sh
env -u PYTHONPATH python3 \
  /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

The full explicit regression command is preserved in the evidence JSON and
`native-final-regression.summary.json`; no glob or entire-suite substitution was
used. Reparse the preserved streams with:

```sh
python3 tool/ng_notification_wire_proof.py native-final-notification --parse
python3 tool/ng_notification_proof_report.py
```

Final selected source/test bytes match the frozen proof manifests. The
base-production comparison differs from final only in Main for the exact wiring
proof. The regression baseline also predates a private peer response-validation
change; that helper is not imported by any of the 20 selected regression files.
The native source/dependency and every selected regression test remain identical.
Documentation and the postprocessing report helper were added after execution;
they do not change imported test/product inputs.

Verified bundle artifact: `build/flutter_assets/kernel_blob.bin`, 127,611,384
bytes, SHA-256
`9888bb78e7dc897803ee5f9ad4086de23c13fdb33105f01f318e94d02a247598`.
The bundle and raw logs are local ignored artifacts, not committed binaries.
Parent owns integration, the full union/full suite and any subsequent APK proof.
