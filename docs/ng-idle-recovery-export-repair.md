# Retained-owner idle recovery and source-scoped export repair

Base: `224234c3cef84fbf968461a831904fb65f91f41d`.
Branch: `fix/ng-idle-recovery-export`.
Writable tree: `/Volumes/Storage/Hermes/workspace/ares-ng-idle-recovery-export` only.

## Root causes and bounded corrections

### Admission wait was conflated with the retained terminal future

`WsClient.submitPrompt` reports a correlated admission ACK through `onAccepted`,
but its returned future can remain pending until terminal transport evidence.
The application owner used that future's pending flag as its immutable resume
observation fence. Consequently even a newly requested, authenticated idle resume
and history read after ACK was classified as pre-admission forever. Both
`unknownFloor=false/true` idle-recovery/next-turn cases reproduced on the base.

The adapter now captures a one-use application-owner acceptance callback after
choosing the authenticated binding. It checks the captured application generation,
turn, actual physical emission, active submission, account ownership, socket
identity/epoch and runtime binding. Acceptance clears only the admission wait.
It neither resolves the terminal future nor settles an outcome. Already-requested
recovery is unblocked; ACK alone must not start unsolicited reconciliation of a
healthy live turn. Later attach/lifecycle recovery can issue its own fresh read.
The existing pre-wait observation fence, terminal reducer and receipt persistence
remain authoritative. No new busy/WAL engine, invented ID or success-on-idle.

Added real-loopback tests retain a pre-ACK error/completed resume until after ACK,
then require a fresh read and uncertain—not successful—settlement. Another test
requires ACK alone to issue no resume/history flight, then checks receipt-only
output remains running until an actual owned terminal. Its deliberately eager
ACK-recovery mutant fails, rather than relying on a happy-path mock.

An initial eager-ACK reconciliation candidate regressed nine existing alias/
persisted-turn cases. The checkpoint evidence is retained. The final conditional
scheduling correction fixes that mistake without changing those assertions.

### Quiet rendering is not the full explicit export projection

The original export cases fail at a rendered failed-body finder before exercising
share. Shared `lib/core/utils/chat_conversation_projection.dart` rejects negative
finality before considering positive completion. The stock presenter correctly
uses that projection for quiet visibility. Failed prose must not be promoted to
quiet conversation merely to satisfy a finder.

The original two cases now explicitly enable verbose inspection. Two additional
quiet-view cases require the failed body to stay hidden while its warning remains.
Both modes still test actual SharePlus output, exact bodies, source headings,
failed/completed scope association, retained object/key identity across identical
text in a new turn, and canonical partial-history vetoes. Source finders use real
NextGen keyed cells instead of the retired Classic section widget.

Classic evidence: `6736b615e002b7923e8cff5369182fdd3b42846d^`,
`lib/core/screens/chat_screen.dart:3772-3811`, `_exportConversation`, explicitly
iterates `_normalDisplaySections(verbose: true)` and serializes source-local
outcomes, reasoning and tool metadata. This is an explicit export gesture, not
permission to change quiet UI visibility.

NextGen export previously serialized the flat `NgItem` list, attaching received
outcome text only when it reached an assistant item. That placed the failed or
completed outcome *after* its preceding local prompt instead of at the shared
section's outcome anchor; it also omitted the canonical/received section structure
and made diagnostic inclusion depend on the reading preference. The real-export
RED reaches the exact order assertion (`164` is not less than `91`), not merely a
missing rendered-body finder.

Export now obtains a fresh full public projection from the retained owner's
snapshot using the existing shared section builder. Canonical publication and
export share the existing partial-row veto. There is no retained export cache,
correspondence by text, receipt adoption or mutation of raw owner/history facts.
Non-stock export remains on the existing path.

The existing typed outcome switch is preserved; it now accepts the shared
section's `ReceivedLifecycleOutcome` directly rather than requiring a projected
assistant item. Failed/completed labels remain attached to their exact shared
section identities, including outcomes anchored to a preceding local prompt.
No outcome is inferred from body text or a translated label.

### Viewer verification is separate from an interrupted batch

The old interrupted report is preserved under `interrupted-original-viewer.*`;
it is not evidence of assertion failure or success. A separate bounded standalone
run reproduced an actual mount timeout. Its fixture awaited root-zone transport
work from a fake-zone mount without pumping that boundary. The owned helper now
supports the correct pump/await sequence and closes physical transports before
binding invariants, with a fake voice input to avoid native dependencies.

The standalone four-case viewer file now reaches enabled assertions. It is not
green: two cases find duplicate child anchors after alias convergence; two find
no real `DelegatedTaskTimeline` on opening the viewer. These failures also occur
with final fixtures against exact-base production. They are retained, not skipped
or dismissed as stale fixtures. No task-viewer production repair was folded into
this bounded idle/export pass.

## Verification protocol and scope

All Flutter pub get, test and analysis commands use:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Fresh-tree dependency setup used `flutter pub get --offline` without dependency,
version, native or installed-provider changes. Tests use `--no-pub -j1 --reporter
json --timeout 45s`, with stderr separate and actual subprocess exit propagated.
`build/idle-recovery-export/run_proof.py` stores exact command arrays, selected
paths, full source-input SHA-256 manifests and before/after source-freeze checks.
`selection.json` names all 47 main files plus the independent viewer file. This
includes the parent's 44-file scope and three additional core/floor files; no
file is silently excluded after failure.

Final-test/exact-base-production mutation runs preserve all final test bytes,
restore only the five changed production files to base and verify an empty
production diff before execution. The repair is restored before final proof.
The scheduling-specific mutant changes only the ACK recovery guard.

Commands, from this worktree:

```sh
python3 build/idle-recovery-export/run_proof.py ack-probe-mutant
# Restore conditional recovery guard, then temporarily restore production base.
python3 build/idle-recovery-export/run_proof.py final-bytes-base
python3 build/idle-recovery-export/run_proof.py base-viewer
# Restore repair; freeze lib/test/pubspec bytes throughout both commands.
python3 build/idle-recovery-export/run_proof.py final-regressions
python3 build/idle-recovery-export/run_proof.py final-viewer
python3 build/idle-recovery-export/summarize.py
```

`final-regressions` additionally invokes whole-project
`flutter analyze --no-pub --fatal-infos` through the same shared slots.
Each `*.command.json` contains the full underlying Flutter command and ordered
file list, not an abbreviated shell claim. JSON summaries distinguish visible,
hidden, skipped, error and unfinished records and retain the terminal `done`.

Parent combined/full-project integration remains parent-owned. No full-suite,
APK, native, emulator, phone, publication or readiness claim follows from this
focused pass. Original WS/presentation, frozen main and parent-combined trees
were not edited. REST retention/send/history code and image admission fencing
were not changed.
## Final evidence on frozen repaired bytes

The four requested original failures are resolved. The parent's exact 44 paths
are all present in the completed 47-file run: **748 visible successes, zero
errors, 45 hidden successes, zero skips** in that subset. This is a per-file
subset of a completed RED batch, not a claim that the entire batch is green.

| Run | Visible pass | Visible error | Hidden success | Skip | Unfinished | Terminal success | Actual test exit |
|---|---:|---:|---:|---:|---:|---|---:|
| `exact-base-targets` | 72 | 4 | 4 | 0 | 0 | false | 1 |
| `final-bytes-base` | 73 | 16 | 6 | 0 | 0 | false | 1 |
| `ack-probe-mutant` | 0 | 1 | 1 | 0 | 0 | false | 1 |
| `base-viewer` | 0 | 4 | 1 | 0 | 0 | false | 1 |
| `final-regressions` | 770 | 8 | 48 | 0 | 0 | false | 1 |
| `final-viewer` | 0 | 4 | 1 | 0 | 0 | false | 1 |

Whole-project fatal-infos analysis: **exit 0**, source frozen. All final and
mutation runner checks report source frozen; `proof-validation.json` verifies
1,284 source-input hashes, identical final main/viewer bytes, identical test bytes
in final and mutation runs, exact-base production restoration for all five changed
production files, and an ACK mutant changing only the core scheduling guard.

Failed-name comparison: **4 original names resolved, 12 unchanged, zero new**;
final-test/base-production mutation: **8 names resolved, zero newly failing**.
The additional ACK-guard mutant is independently RED (one assertion), then that
exact test is GREEN in the final complete verbose file.

### Remaining enabled failures (also RED on exact-base production)

- `normal_gateway_alias_viewer_wire_test.dart` — `already-open real task viewer survives idle alias convergence and parent hydration (1000.0) viewer=false`
- `normal_gateway_alias_viewer_wire_test.dart` — `already-open real task viewer survives idle alias convergence and parent hydration (1000.0) viewer=true`
- `normal_gateway_alias_viewer_wire_test.dart` — `already-open real task viewer survives idle alias convergence and parent hydration (400.0) viewer=false`
- `normal_gateway_alias_viewer_wire_test.dart` — `already-open real task viewer survives idle alias convergence and parent hydration (400.0) viewer=true`
- `normal_gateway_unknown_floor_lifecycle_test.dart` — `real create retains write-ahead receipt and both received/canonical provenance through route recreation`
- `normal_gateway_unknown_floor_lifecycle_test.dart` — `real create-malformed-count retains write-ahead receipt and both received/canonical provenance through route recreation`
- `normal_gateway_unknown_floor_lifecycle_test.dart` — `real create-malformed-messages retains write-ahead receipt and both received/canonical provenance through route recreation`
- `normal_gateway_unknown_floor_lifecycle_test.dart` — `real create-missing-fields retains write-ahead receipt and both received/canonical provenance through route recreation`
- `normal_gateway_unknown_floor_lifecycle_test.dart` — `real create-nonempty-history retains write-ahead receipt and both received/canonical provenance through route recreation`
- `normal_gateway_unknown_floor_lifecycle_test.dart` — `real resume-held-history retains write-ahead receipt and both received/canonical provenance through route recreation`
- `normal_gateway_unknown_floor_lifecycle_test.dart` — `real resume-unavailable-history retains write-ahead receipt and both received/canonical provenance through route recreation`
- `normal_gateway_unknown_floor_wire_test.dart` — `real NextGen local create and bind does not duplicate the first canonical turn`

The seven lifecycle cases stop at their source-qualified `First prompt` finder;
the floor-wire case stops at `.single` with too many user items. These two
additional test files are unmodified and reproduced against exact-base production.
They are not evidence of new regressions, but neither are they accepted parity
proof. The held-history lifecycle teardown also reports closed-stream errors.
Viewer failures are described above; none are excluded from verification.
No remaining failure is silently reclassified as a successful test.

### SHA-256: final source/test bytes

| Path | SHA-256 |
|---|---|
| `lib/core/services/normal_gateway_application_session.dart` | `fd058b1a04da2e21536fd8da484c84854f7c6b55ffb8aa527277be3fc689e56e` |
| `lib/nextgen/data/chat_controller.dart` | `68fe15adbfec44015404f5cb4821801b67c228e72040bb7f3bf5ff54762396bb` |
| `lib/nextgen/data/stock_owner_adapter.dart` | `fd2529d27ead6c531937196f742bd160392d33d2aeaec9c0e7168e8cc9e9483e` |
| `lib/nextgen/data/stock_owner_presenter.dart` | `42e73a4b525c02eab84984109246b58e6a19a13e88431a979bd11ecc4abe3699` |
| `lib/nextgen/ui/chat_view.dart` | `2a85addd0b12264db20b73bbccd963dc98fd2263377466ef5a2aa978d49c6d12` |
| `test/chat_verbose_mode_test.dart` | `bd39c8212b1a1ca3b711477693779b99ff9f4bce01090210bc4664d04dce1a9d` |
| `test/received_scope_outcome_export_test.dart` | `977f4837ef75664443fd8bcbf7ebd736e958ec54c44b87aa29dc01a313f38fd9` |
| `test/normal_gateway_alias_viewer_wire_test.dart` | `cfe348f3868a04dac1593a3102dd9f47d7435cba1e7342cb189c93f61b14a38a` |
| `test/support/live_transcript_wire_peer.dart` | `cf3490c64094f2e9f5f89103fd34ebe7c5935344e268b0970efc3a5fe48d5ad6` |

### SHA-256: principal reports and evidence

| Artifact under `build/idle-recovery-export/` | SHA-256 |
|---|---|
| `exact-base-targets.jsonl` | `73b5c92e2ef5309142ce4dbe93567f133aef0480e19d8dbac2bfd5c31506c5dd` |
| `final-bytes-base.jsonl` | `0bb0f0bdd833d8165987a9a16a0c89d7430613032c279edbcb93ab8298e7474d` |
| `ack-probe-mutant.jsonl` | `616c96cea15ee91db1f20cfd0326275a7b2e7a27126a16a03db7d092fe8397f2` |
| `base-viewer.jsonl` | `b822421ee3d429444ae9cbc5aadea406311cdce702382cf51adb18d2da75f0a0` |
| `final-regressions.jsonl` | `0ac612b8f3f69fee98845e7798761bb35f1504d4c2b875c2c094320cbfe8f2a4` |
| `final-viewer.jsonl` | `ebc0e67050e42aea6a87032b18676d2a206144cb6e3258c598e9ba2c5d2df0e6` |
| `final-analyze.stdout` | `73c062f5c273b6dabe435640d92cb60ef19dad21c1226a7a5b883b23b242e2be` |
| `final-analyze.stderr` | `879fe3fb8fc77b883ba1b2570c6b51fcd1f782de0199fdc653fd4676b331c35d` |
| `selection.json` | `c09e0b42d7b1a2aaaf7091f9803bd9030e9bb87bb7d88ea150e76108f5ba221d` |
| `parent-scope-check.json` | `1e72ebdcb1b5e364d7c573b34257557943f721950d9c237515a97b41cf85adaa` |
| `proof-validation.json` | `2503b3cab6bca9f4b32245cce9d03824cfc12d5ddc456276d201e53607b650ba` |
| `production.patch` | `98aadd1df6a73f0520fe12a2dccd0c968fdab8192442ca9057e336b35e772290` |

`summary.json` contains all other artifact hashes, complete per-file counts and
exact failed-name comparisons. Earlier checkpoint/fixture/timeout/interrupted
reports are retained with distinct names; they are not substituted for final
source proof. Build artifacts remain local in this worktree (Git-ignored); the
repair, enabled tests and this evidence index are committed.
