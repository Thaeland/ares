# NextGen More capability parity — bounded pass

Base: `c95ce392557b1ed53a9b7dbf12ba097c8452daaa`  
Branch: `fix/ng-more-capability-parity`

## Scope and source rationale

This pass repairs the More entrypoint's capability/availability cluster, not the
whole Classic-to-NextGen migration. No APK, emulator, native/runtime installation,
dependency/version, account/config/provider mutation or publication was performed.
The owned changes do not touch chat controllers, retained-turn/WAL/receipt policy,
image transport, REST retention, approvals or core recovery.

Authoritative Classic intent was inspected with `git show 512ccbd3:<path>`:

- `lib/core/widgets/more_pane.dart`, `buildMoreSections`: Dashboard-backed actions
  remain discoverable but disabled with the existing localized explanation when
  the connection cannot serve them; device Settings remains independent.
- That same source explicitly says `providerIds` is only a **model catalog hint**,
  not an account-capability inventory. Empty, partial and alias-only discovery
  must not hide provider usage; OpenAI routes with canonical `openai`, even for
  catalog alias `openai-codex`. Keeping reviewed provider destination IDs is
  therefore intentional, not a replacement for discovery.
- `lib/core/screens/workspace_screen.dart`, `_detectProviders`: read actual
  `DashboardClient.getModelOptions()`, lazily and single-flight, without changing
  any remote setting. Its historical silent failure/unguarded cleanup was not
  copied. Current positive receipt/finality policy remains untouched.
- Current primary called services are `DashboardClient.getModelOptions`,
  `NextGenGateway`'s immutable connection/profile and `ConnectionMutationBarrier`.
  Real existing administration/usage pages retain their navigation and section
  intent. `MoreCapabilities` is view-entrypoint catalog state, not a fabricated
  capability registry or a new remote API.

## Repair

- Stateful More subscribes only while mounted to catalog state keyed by the
  exact gateway object. The read begins on entering More, coalesces concurrent
  visits and caches accepted success for that gateway lifetime. Failures remain
  unknown, visible, and explicitly retryable; a new visit may also retry.
- The catalog request uses the existing authenticated/scoped DashboardClient.
  A missing `providers` field is failure, not an empty/unsupported inventory.
  Recognized catalog hints are actually displayed; unknown slugs never become
  invented routes. The supported usage destinations stay available on catalog
  failure, absence, or alias-only results.
- Account mutation and disposed-owner checks follow the HTTP await and protect
  both success and error publication. Each view binding has a generation:
  retained callbacks are rejected after A→B→A replacement, account revocation,
  or disposal. Old listener ownership cannot update the replacement view.
- Real Dashboard-backed routes are disabled on REST/API-only and blank-host
  connections, with the existing localized explanation. No dashboard probes,
  unrelated-port discovery, fallback connection, or automatic remote write is
  introduced. A local-device gateway's configured DashboardClient remains the
  authority; this is not a remote fallback or a denial of its local capabilities.
- Assets now explains its saved-chat scope with the existing localized subtitle.
  Settings stays at its actual root destination. No preference loader or new
  preference namespace is introduced; existing scoped preference behavior is
  preserved and covered by the selected profile/model/settings regressions.

## Test-seam corrections (not product masking)

- More HTTP fixtures explicitly use the existing proxied-auth contract, rather
  than accidentally executing HTML session-token scraping against JSON responses.
- `_menu` in `workspace_screen_test.dart` now ensures the actual target is visible
  before tapping: an already-built ListView child can still be off-screen. This
  repairs the Cron read-and-return test without changing its assertions.
- The Models-page More-navigation test now expects exactly one GET to the actual
  `/proxy/api/model/options?profile=research+%26+development`, rather than forbidding
  the discovery this pass restores. It still asserts the real NextGen model page
  and loaded default model; no model-admin read or write is allowed before entry.
- No retained-send fixture was changed: new tests exercise HTTP/catalog/navigation,
  not a fake `onSent` or a `gateway.call` substitute for real retained WS sends.
  Unrelated enabled RED tests were not skipped or weakened.

## Reproducible evidence

Every Flutter pub-get/analyze/test invocation used:

```text
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Fresh offline `pub get` exited 0. Tests used `--no-pub -j1 --reporter json`, separate
stderr and persisted actual exits. Whole-project `analyze --no-pub --fatal-infos`
exited 0: **No issues found**. `git diff --check` passed.

Reports are local under `build/more-capability-parity/`; `summary.json` contains
failed names, stream hashes and terminal events. `summarize.py` reconstructs the
counts from actual testDone records, distinguishing visible, hidden, skipped,
behavioral failures, error events and unfinished starts. Hidden loader/teardown
successes below are **not** user-test passes. Every listed stream has a terminal
`done`; all skipped counts and unfinished counts are zero; no compile-load failure
is present in these acceptance streams.

| Stream | Suites | Visible passes | Visible errors | Visible failures | Hidden successes | Error events | Exit |
|---|---:|---:|---:|---:|---:|---:|---:|
| base | 2 | 89 | 36 | 0 | 2 | 36 | 1 |
| regression-base | 26 | 279 | 4 | 0 | 28 | 6 | 1 |
| proof-ui-red | 3 | 115 | 39 | 0 | 3 | 39 | 1 |
| proof-ownership-red | 1 | 4 | 0 | 3 | 1 | 3 | 1 |
| proof-navigation-red | 1 | 0 | 1 | 0 | 1 | 1 | 1 |
| proof-navigation-green | 1 | 1 | 0 | 0 | 1 | 0 | 0 |
| proof-capabilities-green | 1 | 7 | 0 | 0 | 1 | 0 | 0 |
| proof-targeted | 3 | 117 | 18 | 0 | 3 | 18 | 1 |
| proof-regression | 26 | 279 | 4 | 0 | 28 | 6 | 1 |

`base` is the **actual untouched exact base**, both original complete files, not
an inference from the older `dddb095c` candidate. `regression-base` uses base More
production and the original 26 regression files, before the Models expectation
was changed. Its unrelated archive failures reproduce the exact-base product.

`proof-ui-red` uses final test bytes against the base More implementation (three
full files: Workspace, More, Models). `proof-ownership-red` removes only the two
post-await catalog owner fences: held revoked success, revoked error and disposed
owner tests all fail. `proof-navigation-red` removes only view-generation checks:
the A→B→A test actually opens a stale ProviderScreen and fails `findsNothing`.
Restoring exact production bytes makes that test green; source SHA-256 values
were rechecked after restoration. No source/test edits occurred during a run.

The final targeted run contains the original two full files plus the new seven
catalog tests. It removes **18 exact-base failing names**, adds **zero new failing
names**, and preserves all 18 remaining targeted failures. The 26-file regression
run has exactly the same four failing names as its baseline, with no new failures.
There is no claim that either broader run is green.

The regression scope includes real settings/licenses, notification layout,
presentation, profile isolation/navigation/switcher wire/parent regression,
provider usage and administration contracts, Models controller/page/switching,
selected-profile routing, files/session/archive navigation, scoped mobile push,
projects-root/background-work/desktop-network/chat-density/project settings,
plus all explicitly required `ng_rest_pane_isolation`, `deployment_token_transport`,
`local_runtime_integration`, and `nextgen_model_switch` files.

## Remaining enabled gates — exact names

Targeted (all present in the original exact-base failed-name set):

- `chat row preserves server project label and owner instead of inventing membership`
- `folderless project cannot create an unfiled chat and explains refusal`
- `REST-only Projects explains unsupported gateway without hanging forever`
- `returning to chats refreshes the current history authority`
- `Assets opens exact source chat and remains reachable after returning`
- `global New retains Quick and Project choices with 0 projects`
- `global New retains Quick and Project choices with 1 projects`
- `global New retains Quick and Project choices with 2 projects`
- `dismissing New choice sheet creates and submits nothing`
- `global New refuses a folderless project instead of silently opening unassigned`
- `shared text requires review then applies Summarize without sending`
- `shared text can be reviewed directly into a selected Project`
- `shared file requires safe-area confirmation before becoming composer attachment`
- `Activity opens only an existing owner; deleted chat=false`
- `Activity opens only an existing owner; deleted chat=true`
- `actionable Inbox excludes running/completed work and opens blocked owner`
- `launcher Quick Chat retains its lifecycle record after real session binding`
- `profile-unqualified legacy parallel entry refuses cross-profile history`

Regression (unchanged from base):

- `archive failure remains retryable without success feedback`
- `late archive after chat disposal updates the parent projection`
- `a pending chat archive cannot be duplicated from the sidebar`
- `confirmed sidebar archive fences an older list response`

The parallel test's current fixture has **no named profile**, despite its
cross-profile refusal assertion. It remains enabled RED; this pass does not
change REST/session/parallel history policy or silently “fix” its expected result.
The remaining Assets source-chat case is a chat/session-navigation obligation,
not evidence that the newly repaired Assets menu subtitle or REST gate failed.
Other failures belong to session/project/new/share/activity/archive/launcher
families outside this coherent pass. Whole combined-suite acceptance, remaining
meaningful Classic parity, APK build and physical phone validation remain gates.

## Final source/test SHA-256

```text
c874ca41b6e949e7eda6cc54db2cbeda542fcb6e84f8d9927a6e057c33b9e99c  lib/nextgen/ui/more_page.dart
28775e4fe2913ca4cbe3e43e3f09d7c4259f3855b63cbc5b560e4b94f4fd320d  lib/nextgen/data/more_capabilities.dart
af0e781537ae9885dc418be85a9b3f6d57f70583f0a31c99108d0ae85e91cf22  test/workspace_screen_test.dart
2e3fab0d171b46741cd3d9bdfdfdd4ae101640471783b2f20b2244b5f177644e  test/more_pane_test.dart
39f339a5fdc1dace5b2a40e784bdd3e99bbe04cd9fc53efa064acefa0951c8b9  test/more_capabilities_test.dart
51239ccbe9bc3ad236ddf0d3fc1e2274ec8ae736e8b70b06034c49d03bc11040  test/nextgen_models_page_test.dart
```
