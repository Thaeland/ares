# NextGen sign-out safe-feedback repair

## Scope

Branch `fix/ng-signout-safe-feedback`, base `e61f7773`. Bounded repair of the
credential-read and preference-read sign-out failures. No changes to shared
stock adapters, core transaction machinery, gateways, dependencies, versions,
analyzer rules, skips, or original test assertions.

## Production boundary

`NgSettingsPage._signOut` awaits `NgScope.signOut`, which calls the real
`NextGenHome._signOut`. The root now attempts the owned `deleteConnection`
transaction before closing voice clients, disposing retained profile owners,
stopping a local runtime, contacting remote sign-out, removing composer drafts,
or navigating/reloading the shell.

If deletion fails, the root consumes the callback error and displays the existing
localized `the_connection_could_not_be_deleted_safely` message. It neither
interpolates the exception nor reports success. The saved accounts and current
screen remain available so the user can retry sign-out. There is no automatic
reset, recovery deletion, or retry. Successful deletion retains the existing
cleanup path; successful retained-profile sign-out is covered below.

Added held-read regressions for both failure sources: while A's sign-out read is
held, switch to B, start a real tracked chat, then release the failure. Assert the
newer gateway, running chat and aggregate busy indicator survive; credentials,
account metadata, persisted drafts for both accounts and a non-connection history
sentinel survive; no native mutation BEGIN occurred and A's barrier is released.
Drafts are saved/read through actual composer writer leases. The fixture now
implements physical `setBool` persistence for their written markers (not synthetic
successful acknowledgments).

## Reproduction and verification

All Flutter commands used:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Original whole-file RED, before production/test edits:

```sh
flutter test --no-pub -j1 --reporter json test/connection_prerequisite_read_failure_test.dart
```

Exit **1**, terminal `done.success=false`: **26 visible tests**, **24 success**,
**2 behavioral failures**, **0 skipped**, **0 compile/load failures**. One hidden
loading success excluded. The unchanged original tests fail `expect(uncaught,
isNull)` with respectively `Connection credentials could not be read safely.`
and `Saved connection metadata could not be read safely.`
Evidence: `/Users/sam.russell/.hermes/cache/scratch/ng-signout-red.jsonl`.

Extended RED before production fix: **28 visible**, **24 success**, **4 behavioral
failures**, **0 skipped**, **0 compile/load failures**; one hidden loading success,
terminal `done.success=false`, exit **1**. Both original failures and both added
newer-owner failure cases reproduced. The later draft-fixture strengthening is
included in the final GREEN below, not this earlier extended RED.
Evidence: `/Users/sam.russell/.hermes/cache/scratch/ng-signout-extended-red.jsonl`.

Final focused GREEN:

```sh
flutter test --no-pub -j1 --reporter json \
  test/connection_prerequisite_read_failure_test.dart \
  test/home_config_restore_test.dart \
  test/server_profile_nextgen_turn_preservation_regression_test.dart
```

Exit **0**, terminal `done.success=true`: **39 visible tests**, **39 success**,
**0 failures**, **0 skipped**, **0 compile/load failures**. Three hidden loading
successes excluded. Counts derived from actual JSON `testDone` records, grouped
by suite ID:

| File | Visible success |
| --- | ---: |
| connection_prerequisite_read_failure_test.dart | 28 |
| home_config_restore_test.dart | 8 |
| server_profile_nextgen_turn_preservation_regression_test.dart | 3 |

Evidence: `/Users/sam.russell/.hermes/cache/scratch/ng-signout-focused.jsonl`.
An earlier single-file GREEN also completed with 28 visible successes and one
hidden loading success (`ng-signout-green.jsonl`).

Final whole-project `flutter analyze --no-pub --fatal-infos`: exit **0**, no
issues (`/Users/sam.russell/.hermes/cache/scratch/ng-signout-analysis.log`). Changed
Dart files formatted; `git diff --check` passes. No full suite, native build,
emulator, physical-device, provider or release acceptance is claimed.

## Local verification setup issues

The fresh worktree initially lacked `.dart_tool`. Initial no-pub attempts failed
before behavioral execution: missing test dependency configuration, missing
package graph, then stale cache paths from the primary `ares` checkout. No pub
resolution or dependency/version changes were made. Copied only ignored package
configuration/graph and plugin manifest from the already provisioned
`ares-nextgen-local-combined` checkout into this owned worktree; other checkouts
were read-only. With that existing configuration the original whole-file RED
above reproduced. An intermediate added-test compile failure (wrong event import
and unsupported `copyWith(id:)`) and a draft-fixture missing `setBool` failure
were corrected before the final focused GREEN. Those attempts are not counted
as passing test evidence.
