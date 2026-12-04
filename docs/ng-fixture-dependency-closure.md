# Cross-test fixture dependency closure

## Scope

Test/support-only closure on `fix/ng-test-fixture-dependency-closure`, based on
`29fc3562`. No production, dependency/version, analyzer configuration, ignore,
exclusion, skip, native, emulator, publication, or other worktree changes.
ROOT37 and `mutation_observer_root_fixture` are unchanged. This is not a full
suite or final-build claim.

Changed test/support paths:

- `test/chat_draft_alias_handoff_test.dart`
- `test/late_identity_draft_test.dart`
- `test/support/ng_shared_draft_routes.dart` (new)
- `test/chat_dispose_stream_lifecycle_test.dart`
- `test/connection_prerequisite_read_failure_test.dart`
- `test/home_config_restore_test.dart`
- `test/gateway_turn_recovery_owner_detach_test.dart`
- `test/normal_gateway_presentation_authority_test.dart`
- `test/normal_gateway_unreconciled_wire_test.dart`
- `test/nextgen_voice_composer_test.dart`
- `test/support/ng_migration_d1_api.dart`

## Changes and boundaries

- Import the existing real non-UI `ng_migration_d1_wire.dart` transport helpers
  directly instead of importing a migrated test that no longer exports them.
  Preserve the existing owner, recovery, prompt-count, and wire assertions.
- Mount real `NgChatController` / `NgChatView` routes for dependent draft tests.
  The shared fixture explicitly lends the core receipt producer's real
  `ChatPresentationRegistry` to the real NextGen gateway. This checks core
  receipt-to-composer interoperability, **not** automatic receipt-recovery
  integration by `NextGenHome`. No replacement composer or synthetic draft
  writer is introduced. The known local draft key is set via the controller's
  actual session/draft identity, not a dummy compatibility field.
- Seed recoverable drafts through real writer leases, including account
  provenance required by NextGen hydration. Keep the blocked receipt-store
  queue, canonical/local identity assertions, explicit text/clear variants,
  physical persistence checks, and no-replay submission counts.
- Replace the removed widget draft-reader parameter with a held real
  preferences snapshot. Use separate real gateway registries to force physical
  hydration instead of accidentally reading the first registry's cached text;
  assert read-entry and read-return barriers. Deliver the newer edit through
  the still-mounted original text controller before releasing stale hydration.
- Pump the composer-enabled frame before tapping Send; wait for the actual
  controlled prompt transport entry. Reject with JSON-RPC `-32602` rather than
  pretending a missing old `onSent` callback is the NextGen admission contract.
  Text and clear intents still must survive delayed rejection and remount.
- Observe actual per-controller `GatewayChatClient` instances returned by
  `super.createRestChatClient()`. Retain a controller when only its view leaves,
  prove completion/error/stall/pre-header/non-200 settlement, and explicitly
  dispose controller/gateway ownership to close the underlying HTTP client.
  Add a sibling-controller disposal case proving distinct stream wrappers and
  preservation of the active pane's stream. Do not restore gateway-shared
  cancellation ownership; account HTTP closure and stream settlement are
  asserted separately.
- Reuse the actual migrated `NextGenHome` root helper for connection failures
  and await its real `NgScope.signOut` callback rather than the removed Classic
  popup callback. Model real `setString` preference writes in the platform
  fixture; do not manufacture success without storing the value.
- Match the voice controller override's new optional `heldPrompt` and
  `onRestFailure` parameters. Remove only the stale override annotation from
  the D1 support getter; no production API is reintroduced.

## Verification

All Flutter commands use this serialized verification wrapper:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Initial fresh whole-project `flutter analyze --fatal-infos`: exit **1**, **84**
issues. Final whole-project `flutter analyze --no-pub --fatal-infos`: exit **0**,
`No issues found!` (4.1 seconds).

Final focused command (the paths below are all in `test/`):

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json \
  test/chat_draft_alias_handoff_test.dart \
  test/late_identity_draft_test.dart \
  test/chat_dispose_stream_lifecycle_test.dart \
  test/connection_prerequisite_read_failure_test.dart \
  test/gateway_turn_recovery_owner_detach_test.dart \
  test/normal_gateway_presentation_authority_test.dart \
  test/normal_gateway_unreconciled_wire_test.dart \
  test/nextgen_voice_composer_test.dart \
  test/home_config_restore_test.dart
```

Result: exit **1**; terminal JSON `done` event present, `success: false`.
**97 visible tests executed: 95 passed, 2 behavioral failures, 0 skipped,
0 compile/load failures**. Nine hidden loading successes are excluded from
those test counts. JSON records are aggregated by suite ID, not the generic
widget-test source URL.

| File | Pass | Behavioral fail |
|---|---:|---:|
| chat_draft_alias_handoff_test.dart | 10 | 0 |
| late_identity_draft_test.dart | 20 | 0 |
| chat_dispose_stream_lifecycle_test.dart | 7 | 0 |
| connection_prerequisite_read_failure_test.dart | 24 | 2 |
| gateway_turn_recovery_owner_detach_test.dart | 2 | 0 |
| normal_gateway_presentation_authority_test.dart | 12 | 0 |
| normal_gateway_unreconciled_wire_test.dart | 8 | 0 |
| nextgen_voice_composer_test.dart | 4 | 0 |
| home_config_restore_test.dart | 8 | 0 |

`git diff --check` passes. Changed Dart files were formatted.

Local raw evidence (ignored build output, not publication):

- `build/ng-fixture-dependency-closure/initial-analysis.log`
- `build/ng-fixture-dependency-closure/full-analysis.log`
- `build/ng-fixture-dependency-closure/focused.jsonl`
- `build/ng-fixture-dependency-closure/summary.json`

Scratch originals are `/Users/sam.russell/.hermes/cache/scratch/` files
`ng-fixture-initial-analysis.log`, `ng-fixture-final-analysis.log`, and
`ng-fixture-final-focused.jsonl`.

## Enabled product REDs retained

Both failures are in `connection_prerequisite_read_failure_test.dart`:

1. `real NextGen sign-out shows safe feedback after credential read fails`
2. `real NextGen sign-out shows safe feedback after preference read fails`

Both reach the actual root sign-out/delete callback and fail the existing
`expect(uncaught, isNull)` requirement. Actual values are respectively sanitized
`CredentialStorageException` messages `Connection credentials could not be read
safely.` and `Saved connection metadata could not be read safely.` The root's
sign-out callback propagates deletion failures instead of consuming them and
showing safe UI feedback. Settings awaits that callback without a catch.
Metadata/secrets remain intact, the mutation barrier is released, and the
successor mutation assertions pass before the failure assertion.

The original safe-feedback expectation is retained, not removed or marked
expected-failure. A production owner must supply handled, sanitized feedback;
this test-only branch does not fix that path. These are separate from the
parent's ROOT37 failures, which were neither edited nor rerun here.
