# NextGen project admission intent repair

## Result and integration boundary

Based exactly on `8dc961e42b5246ae13b7a7d38bb51c1d125d1f3b`, on branch `fix/ng-project-admission-intent` in `/Volumes/Storage/Hermes/workspace/ares-ng-project-admission-intent`.

**The complete Projects file is green: 72 visible passes, zero nonpassing, zero skips and a successful terminal event.** All previous 67 expanded names/assertions remain enabled, with five additional real-wire controls. The original lost-create-ACK case still uses its real RPC timeout and individual 65-second test budget; no global shorter test timeout was added.

The complete new core preparation file has **11 visible passes**. Whole `flutter analyze --no-pub --fatal-infos` returns 0, `No issues found!`.

This is not whole-suite, APK, emulator/device or release readiness. The expanded 96-file selection has **1334 visible passes and 107 enabled nonpassing tests**. All 107 nonpassing `(file, expanded name)` keys also fail against exact base production with identical executed test bytes. Neither regression batch adds or recovers a failed key. Their 111 error events are not mislabeled as 111 distinct failed tests.

No notification/keyboard work or later parent commits were adopted. Main, chat_view, their private fixtures and the shared live peer are unchanged. Parent retains integration, independent review, whole-suite/build and APK ownership.

## Implementation

### One retained preparation lifecycle, before and after readiness

- `NormalGatewayChatOwner.reserveWhenReady` captures a synchronous, exclusive preparation intent in the existing retained owner before its first await. This is not a reservation, turn ID, active turn, WAL, receipt, allocation or emission. `reserve()` still refuses uninitialized owners and now also refuses while that owner has a pending readiness intent.
- After restoration, the exact pending capability can convert only through ordinary `reserve()`. The conversion checks the original owner (no redirect), generation, stored identity, current account and captured route's current authority. Restored write-ahead or emitted receipts therefore win. Failures and invalidated intents release only their own pending capability; they do not settle or cancel restored work.
- An actual binding change revokes **only pending, not-yet-admitted intent**, including A→B→A. This is a preparation-boundary invalidation, not a change to alias winner selection, reservation handoff, history, persisted receipts or terminal policy. The unchanged-canonical-alias positive control still obtains a legitimate reservation.
- The adapter exposes synchronous identity lookup for this preparation boundary, using the already-existing core `chatFor` that supports routes created before restoration. Its ordinary async `chatFor` still waits for readiness. The controller reads core-owned pending preparation for project availability; it does not add a controller busy bit or another admission reducer.
- `send` freezes allocation parameters at the gesture, before opening/subscribing/awaiting. It obtains the existing owner's preparation capability before yielding, then uses the immutable captured allocation and picked model. Route/account disposal between conversion and continuation cancels only the exact un-emitted reservation.
- Allocation no longer trims cwd transport bytes. Trailing-slash equivalence is only a comparison rule, not input normalization. Commands, project IDs, profile and cwd parameters are otherwise unchanged.

The adapter's uncertain-create set, proven pre-handler refusal classification, WAL-before-prompt boundary, native preparation, prepared-image identity/copy-only behavior, emission callbacks, admission ACK/terminal separation, canonical partial veto, receipt correlation, history and REST ownership policy are not rewritten.

### Advisory cwd fallback, not failed admission

The retained preparation boundary compares the captured requested cwd with the returned binding `info.cwd`, using the existing slash-equivalence rule. A mismatch retains the existing localized warning without refusing the successful send.

The warning is presentation-only, scoped to the captured controller/account and allocated stored identity. The public error getter prefers real errors; accepted owner projections can clear transient errors without erasing this warning. A different route does not inherit it, and an invalid account or different stored identity cannot display it. Actual binding projections retire stale warning storage. Equivalent trailing slashes do not warn. There is no new receipt, retry or completion authority in this field.

## Genuine RED → GREEN evidence

The exact-base production mutation restored all three owned library files from the original commit, with `git diff --exit-code -- lib` clean, while retaining the final Projects test bytes. Every run freezes library/test/pubspec/lock hashes before and after.

The base final-file run has seven nonpassing tests: all three requested genuine REDs, plus four new controls. The original first-tick assertion is unchanged: `send('pwd')` is immediately followed by `startIn('/wrong') == false`, without an intervening await, pump or artificial lock.

The unchanged physical diagnostic continues beyond the first-tick observation, releases actual held ready/create responses, and records this base failure:

```text
Expected: <false>
  Actual: <true>
first-tick capture; actual physical create cwd=/wrong
```

On the repair, that unchanged diagnostic passes and the real create retains the initial cwd, with one create and one prompt. The held-ready/held-create unchanged-owner positive control also passes.

The original fallback case still demands successful admission plus `error` containing `/fallback`. It fails with null on exact base production and passes on the repair. Equivalent-slash, Home, exact native raw/plain-local text, physical ticket/mTLS/profile and canonical validation controls remain enabled.

New real-wire cases cover first-tick double send, immediate disposal, account epoch revocation while ready is held, exact raw cwd whitespace/slash bytes, and warning survival/error priority/account/route isolation. Base account revocation raises the old uncaught closed-owner error; the repair returns false without create or prompt.

The new core controls hold actual pending-store loading, and write real persisted `write_ahead`/`emitted` markers through `NormalGatewayPendingStore` before releasing hydration. They verify the uncertain owner remains active and its freshly loaded persisted marker is unchanged. Further cases cover direct/duplicate admission, wrong and stale cancellation tokens, route/account/close/binding/alias replacement, failed restoration, unchanged-alias admission and retry after an un-emitted revoked gesture.

An additional enabled binding-ABA test was first run against the candidate without binding invalidation: 0 visible passes, 1 assertion RED. After final test bytes were frozen, removing only the pending-intent invalidation line reproduced that same assertion RED (`final-binding-aba-mutation-red`, report SHA-256 `93bbcaac47f8394184cbf2e67b6480f9a48c33ee408381ad5443f591ce819692`). Restoring that exact line restored the full final source freeze and the complete core file passed 11/11 again. These are labeled candidate/mutation REDs, not falsely called exact-base runs of an API that does not exist on the base.

Exploratory new-core fixture mistakes (missing resume port/import and an incorrect authored expectation that restored write-ahead was not possibly emitted) are retained in local reports and excluded from source-defect evidence. The final control explicitly preserves the existing conservative `_restore` behavior. No original assertion was weakened or removed.

## Complete executed selection

The main regression selection contains the complete parent's read-only `build/native-guidance-reconciled/selection.json` (79 files), unioned with all eleven prior Projects regression paths, plus the new preparation file. Projects runs separately so the 65-second lost-ACK case is never inadvertently shortened. A separate eleven-file supplement covers every remaining `normal_gateway_*` test plus shared attachment preparation, REST keepalive and REST approval.

The three final batches cover 96 distinct test files, including every existing normal-gateway file. File paths, complete commands, per-suite counts and every residual failed key are in [the evidence JSON](ng-project-admission-intent-evidence.json).

| Complete run | Starts / testDone | Visible pass | Nonpassing | Hidden pass | Error events | Exit / terminal |
|---|---:|---:|---:|---:|---:|---|
| Exact base, final Projects bytes | 73 / 73 | 65 | 7 | 1 | 7 | 1 / false |
| Final Projects | 73 / 73 | 72 | 0 | 1 | 0 | 0 / true |
| Exact base, 83-file main regression union | 1324 / 1324 | 1189 | 49 | 86 | 53 | 1 / false |
| Final, main union plus complete new core file (84 files) | 1336 / 1336 | 1200 | 49 | 87 | 53 | 1 / false |
| Exact base, 11-file supplement | 131 / 131 | 62 | 58 | 11 | 58 | 1 / false |
| Final, 11-file supplement | 131 / 131 | 62 | 58 | 11 | 58 | 1 / false |
| Final standalone preparation controls | 12 / 12 | 11 | 0 | 1 | 0 | 0 / true |
| Whole fatal-infos analysis | — | No issues | 0 | — | — | 0 |

Every completed test report has zero skips, zero unfinished tests and a terminal `done` event. There are **zero new regression failed keys** in either final regression batch. Standalone core results duplicate cases already present in the main union and are not added again to aggregate totals.

Examples within the final main union: normal application/session 47G; new preparation 11G; native context 16G; receipt-history coordination 4G; REST pane isolation 4G; REST reply retention 12G; older-read fence 2G; prepared-image recovery 13G. Prepared-image composers retains its same three base failures; it is not declared green. The supplement retains 58 old failures, including stale/unreconciled widget and REST approval fixtures, without changing them.

## Reproduction, freezes and artifacts

All Flutter invocations used:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter
```

Tests use `test --no-pub -j1 --reporter json`; analysis uses `analyze --no-pub --fatal-infos`. No pub install, version/config change, native build or provider fallback was performed. Initial generated package resolution was copied from the existing parent's pinned `.dart_tool` only if absent.

[The committed proof runner](ng-project-admission-intent-proof.py) takes a report name followed by Flutter arguments, retains separate stdout/stderr and the actual subprocess exit, enforces a bounded outer deadline, and hashes all tracked/untracked `lib/` and `test/` bytes plus pubspec/lock before/after each run. Example:

```sh
python3 docs/ng-project-admission-intent-proof.py projects-recheck \
  test --no-pub -j1 --reporter json test/nextgen_projects_test.dart
```

Complete exact commands for both unions are recorded as JSON argument arrays in the evidence. The local raw reports, summaries, per-run before/after manifests, both captured production patches and copied parent selection are under `build/project-admission/`. The production-only reverse/apply mutations ran serially after previous proofs stopped; no sources or tests were edited during any proof.

Committed complete hash maps: [exact-base production with final test bytes](ng-project-admission-intent-base-manifest.json), [final production and test bytes](ng-project-admission-intent-final-manifest.json). The base manifest is the supplement's final-byte baseline; the earlier main baseline differs only in the unused, newly authored preparation-test file, which has no API on base production and is not included in either base execution. Every test actually executed against base has exactly the same bytes in its final counterpart.

The canonical serialized full final freeze has SHA-256:

`fdebbf7ac8ac604b4eb89a7bd9e441dba2818a8f69e068a9dd572537bbef1ab7`

It matches before/after final main union, full Projects, standalone final preparation, supplement and whole analysis.

| Artifact | SHA-256 |
|---|---|
| Final Projects JSONL | `8590511253c0ef9752f37da710ab68f6a647bee2aac4ba5dfc9951768977029e` |
| Exact-base final Projects JSONL | `6bade7d4907fe4f501de2a4717f19647db6a797d02bf0c09232cf46a6101f449` |
| Final main union JSONL | `9f85acaccb263a2fa7f462620732b5a38c7b75d52b487b89cc4cf0e4c04fafa9` |
| Exact-base main union JSONL | `e8a46d38aeb836635dfac8add7d3839a1be2e7c5473b3fc6e98ef2e4b988bca5` |
| Final supplement JSONL | `ecd54b5ca2a27bd9ab7569fe5ab4e975835cef10bae5847ba831bdf38d728ad9` |
| Final Projects test source | `61533be44477c2afdc8e9357f93f9c44384e66f9b7d962f3d3edf9290efd388c` |
| New preparation test source | `10989bb583f94fe5348369d50d19ef7df4edc7a8e47e37bd28c3337f47431d07` |
| Unchanged private real-wire peer | `a05caf4df65b98bbe74d34d46af654691c06963b08a5933b6cb05bbf3d41cf3a` |

The manifests include exact library and remaining test hashes. No full readiness, offline inference, publication or APK claim is made.
