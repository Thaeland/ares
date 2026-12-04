# Live transcript wire and reasoning repair

## Disposition

Bounded repair on `fix/ng-live-transcript-wire-parity`, based on exact
`0c74600b42e0e28490f3c9b6cc771afcbc1b7327`, exclusively in
`/Volumes/Storage/Hermes/workspace/ares-ng-live-transcript-wire`.
**Not full parity / not APK-ready:** two live idle-recovery cases remain RED,
plus the eight independently owned REST/SSE retention/order cases. Supplemental
export verification adds two base-reproduced RED cases; the interrupted alias-viewer
gate remains unverified (details below).

The frozen candidate, original presentation worktree and their evidence were not
modified. No Antigravity account, nested agent, installed Hermes configuration,
provider/default/fallback, dependency/version, native/emulator or publication
change was used. No test was deleted, skipped or blanket-succeeded.

## Repairs and source evidence

- Replace the owned verbose gateway override seam with the new reusable
  `test/support/live_transcript_wire_peer.dart`. Both owned families now use real
  loopback HTTP history, one-use ticket-subprotocol WS authentication, canonical
  `strictAuthorityFrame` validation and the production `NextGenGateway` /
  `WsClient.submitPrompt` / retained owner. Verbose sends additionally assert the
  real owner's `wireEmitted` and exactly one physically observed prompt. Admission
  acknowledgements echo actual client submission/session identifiers; ACKs are not
  manufactured terminal outcomes. Unexpected RPCs return errors rather than success.
- Restore the canonical `partial:true` publication veto in `_NgStockPresenter`.
  `quietVisible:false` alone did not protect `controller.items` / exports. Both
  parent-reported alias regressions reproduce against base production, then pass
  with the restored boundary. Raw owner/history rows remain untouched; permitted
  received reasoning, tools, incomplete diagnostics, failure badges and source-local
  scope identities remain separate from canonical history.
- Stop displaying execution after a received failure while durable receipt storage
  still owns the admission lock. `_showStock` and its send-error projection use
  `responseFailure`; the core's admission/recovery state is unchanged. Held and
  rejected WAL receipt tests still explicitly reject another physical submission.
- A closed received outcome now stops its tool spinner even if no individual
  `tool.complete` arrived. It does not label the tool successful or create a receipt.
- Surface the existing localized unknown-outcome warning for an actual settled
  terminal whose completion is unknown; do not turn idle/ACK into successful finality.
- Bound the tool timestamp's horizontal layout with a Flexible/ellipsis at narrow
  width and 2x text scaling. The real source-backed reasoning visit reached a
  previously concealed 15-pixel overflow in `_ToolRow`; the final small-width cases
  retain their no-exception assertions. Underlying timestamp metadata is unchanged.

Core admission, receipt reducers, WAL, rich-image ACK/account/socket/runtime fencing
and REST `_sendRest` / `_replaceWithHistory` were not changed.

## Fixture prerequisites, not relaxed assertions

`BackgroundReport.fromMessage` classifies the saved fixture's explicit
`async_delegation_complete` as a report (`lib/core/models/background_report.dart:38–40`).
Classic `512ccbd3:lib/core/screens/chat_screen.dart:12590–12603` keys report expansion
by identity and sets `initiallyExpanded` to the visit map value **or false**. Its
visit-owned map is declared at line 989 and reset at line 3017. Therefore the saved
`Internal report body` test now performs an explicit expansion gesture before its
body assertion, then still checks collapse, re-expansion and tool-body privacy.
A short live operational background notice is different: its collapsed preview can
match its entire short string. That case checks exact selectable-body presence and
absence rather than treating preview text as an expanded private body.

The retained presenter uses separate source-local reasoning/tool/prose cells, not
one fake assistant containing all three. Reasoning visits now locate their real
reasoning and tool identities separately, preserving controller object/key identity,
route/State/composer/draft ownership, raw final text, manual expansion, account/profile
reset and no-resend assertions. Quiet trace-only cells are asserted absent instead
of requiring a hidden cell's disclosure to exist. A tall real user prompt supplies
quiet-mode lazy-eviction geometry because partial assistant prose is deliberately
hidden there. Physical wire prompt equality is still asserted.

`GatewayReasoningUpdate.fromGatewayEvent` and `ChatTimeline.reasoning` distinguish
append from authoritative replacement. A delta after a tool boundary intentionally
creates another source-local reasoning pin; the same-run update fixtures now send
an explicit `reasoning.available` snapshot. The separate two-pin/source-order tests
still use deltas around the tool boundary and assert independent choices and order.
Disclosure indices use rendered chronology, not newest-first element traversal in
a reverse list. Lazy restoration follows changing physical scroll extent within a
bounded loop, retaining exact body/eviction assertions. Transport owners close in
`finally` before widget-binding timer invariants, not only in late addTearDown.

The entire SSE test tail, including its eight RED cases, is byte-identical to base:
SHA-256 `21225dd9665009f7406b733b438a6627a8ae8e220d95990aaef848b772b59ba5`.

## Reproducible proof

All Flutter operations, including fresh offline package resolution, used:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter pub get --offline
```

The original target RED command, before any source/test edits:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/chat_verbose_mode_test.dart test/reasoning_visit_main81d_test.dart
```

The **same full command** below produced `final-bytes-base-mutation.jsonl` with all
three modified production files restored exactly to base (verified by empty git
diff), and then `final-regressions.jsonl` after restoring `production.patch`.
Final test/helper bytes are identical in these two runs. Separate stderr and input
SHA-256 manifests are retained. No source edits occurred during either run.

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json --timeout 30s \
  test/chat_verbose_mode_test.dart test/reasoning_visit_main81d_test.dart \
  test/chat_background_report_test.dart test/chat_presentation_state_test.dart \
  test/ng_receipt_history_coordination_test.dart test/normal_gateway_response_presentation_test.dart \
  test/independent_core78_stock_received_status_test.dart test/duplicate_review_persisted_turn_wire_test.dart \
  test/prepared_image_recovery_test.dart test/theme_ui_colors_test.dart \
  test/local_runtime_integration_test.dart test/deployment_token_transport_test.dart \
  test/ng_rest_pane_isolation_test.dart test/nextgen_notification_approval_root_test.dart

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter analyze --no-pub --fatal-infos
```

Every completed proof below has terminal `done`, zero skipped and zero unfinished
tests. Counts distinguish visible tests from hidden loading/teardown records. Final
and mutation shell processes propagate the actual nonzero test exit, not analyze's
later success. Earlier wrapper exit 0 accompanied explicit `TEST_EXIT=1`; these are
recorded accurately in `run-status.json`, not presented as green exits.

| Report | Visible pass | Visible error | Hidden success | Actual test exit |
|---|---:|---:|---:|---:|
| Original exact-base targets | 21 | 53 | 3 | 1 |
| Final-byte tests against base production / mutation | 342 | 26 | 15 | 1 |
| Final mandatory 14-file regression batch | 358 | 10 | 15 | 1 |
| Whole-project fatal-infos analysis | No issues | — | — | 0 |

By `(suite path, exact name)`, the original target failures plus the two independently
reproduced alias regressions resolve **45 names**, retain **10**, introduce **zero**.
The final-byte base mutation resolves **16 production-sensitive failures**, with zero
new final failed names. These include failure/WAL presentation, stopped tool scopes,
unknown terminal warning, small-width tool overflow and both alias publication vetoes.

Final mandatory per-file visible results:

| Test file (without `_test.dart`) | Pass | Error |
|---|---:|---:|
| chat_verbose_mode | 41 | 10 |
| reasoning_visit_main81d | 23 | 0 |
| chat_background_report | 120 | 0 |
| chat_presentation_state | 8 | 0 |
| ng_receipt_history_coordination | 4 | 0 |
| normal_gateway_response_presentation | 50 | 0 |
| independent_core78_stock_received_status | 4 | 0 |
| duplicate_review_persisted_turn_wire | 10 | 0 |
| prepared_image_recovery | 13 | 0 |
| theme_ui_colors | 62 | 0 |
| local_runtime_integration | 13 | 0 |
| deployment_token_transport | 5 | 0 |
| ng_rest_pane_isolation | 4 | 0 |
| nextgen_notification_approval_root | 1 | 0 |

## Remaining enabled failures

All ten are unchanged original failed names in `chat_verbose_mode_test.dart`:

- `idle recovery and next turn cannot revive interrupted content: unknownFloor=false`
- `idle recovery and next turn cannot revive interrupted content: unknownFloor=true`
- `verbose SSE retains text-tool-text source order through stale success and refresh`
- `successful SSE survives empty history and a rejected later send`
- `successful SSE survives previous history and a rejected later send`
- `successful SSE survives user-only history and a rejected later send`
- `successful SSE survives failed history and a rejected later send`
- `successful SSE survives untyped history and a rejected later send`
- `successful SSE survives partial history and a rejected later send`
- `successful SSE survives commentary history and a rejected later send`

The first two now reach actual physical sends, HTTP reads and WS resume. With a known
floor the uncertainty notice is absent (`error == null`); after initial history failure
the older confirmed answer is absent. They are **not** marked stale fixtures or
silently completed by ACK/idle. Resolving these still requires following the retained
owner's recovery/observation scheduling without weakening its fence. The other eight
remain exclusively the other worker's REST retention scope. Full Classic parity,
full-project tests, APK/native/phone readiness and publication are unproven.

## Supplemental alias/export gate

The initial eight-file supplemental runner `proc_abec4121cafe` was stopped after
stalling in `normal_gateway_alias_viewer_wire_test.dart`. Its exit **143/SIGTERM**
is **INTERRUPTED**, not green or a behavioral assertion failure. Its exact stream
and stderr are retained as `interrupted-alias-viewer.*`; no partial pass count from
that stream is accepted as completion evidence. Only this owned runner was stopped;
no parent or sibling runner was terminated.

A fresh reduced seven-file batch on frozen final source completed with terminal
`done`: **73 visible pass / 2 visible errors / 7 hidden successes**, zero skipped or
unfinished, actual process/test exit 1 (`final-alias-regressions.jsonl`). The two
errors are both export cases, reproduced on exact base production in
`exact-base-export.jsonl` (0 visible pass / 2 errors / 1 hidden success, terminal
done, no unfinished, exit 1):

- `received_scope_outcome_export_test.dart` — `RECEIVED-OUTCOME real NextGen export preserves exact failed/completed scope association at 400.0`
- `received_scope_outcome_export_test.dart` — `RECEIVED-OUTCOME real NextGen export preserves exact failed/completed scope association at 1000.0`

Both fail the rendered exact-body finder at line 150 (expected two, actual zero),
not the underlying earlier source-association assertions. They were **not changed**
outside this worker's fixture ownership, and are not claimed proven. Thus there are
two additional base-reproduced supplemental RED names beyond the ten mandatory
batch failures. The alias-viewer file itself remains **unverified**, not passed.
All three production files were restored byte-for-byte to the final input manifest
after that explicit baseline probe.

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json --timeout 30s \
  test/normal_gateway_alias_authority_wire_test.dart \
  test/normal_gateway_alias_received_history_test.dart \
  test/normal_gateway_alias_retirement_test.dart \
  test/normal_gateway_alias_handoff_wire_test.dart \
  test/received_scope_outcome_test.dart test/received_scope_outcome_export_test.dart \
  test/duplicate_review_owner_context_test.dart

# Explicit base-production reproduction of the two supplemental errors:
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json --timeout 30s test/received_scope_outcome_export_test.dart
```

## Evidence custody

Local Git-ignored evidence is retained under `build/live-transcript-wire-repair/`.
`summary.json` is generated by `summarize.py`, including exact per-file counts,
terminal events, unfinished lists, resolved/unchanged/new names, source hashes and
artifact hashes. `run-status.json` records actual process outcomes. An early protocol
probe was interrupted after exposing new real presentation failures; an intermediate
batch also caught an invalid test-only getter. Both remain labeled intermediate and
are not final evidence. The complete final reruns above replace neither errors nor
unfinished records with plausible results.

### SHA-256 anchors

```text
1b13ed38dca96bbb296c1a2afe017e23f6aab073c8d27f641712fc6e1802e450  lib/nextgen/data/chat_controller.dart
19a4ae2d598797fd4b8f1e15b8af9944c489733ec51bba88822fee19d8756e6e  lib/nextgen/data/stock_owner_presenter.dart
5c9de347fa533e5cfbecd3af1302e2761978445cdcd59f8c53ef8ed3fa349a5a  lib/nextgen/ui/chat_view.dart
7d89dcb8fc49a898372cfe8030d0a4edc5d6c1af1beeec3997853ccfc4536485  test/chat_verbose_mode_test.dart
45a78afb927b1de40ffd162ecc29a9aba16d93e0a7a0427771a73e00f6bb2a24  test/reasoning_visit_main81d_test.dart
3a6120349a425e38a9e9884fcfd2459702827bd814999e525593bb6d8c205e93  test/support/live_transcript_wire_peer.dart
372e5ecd1fdd371b56d1b3fcbc18ac6335369e7685702bd0e21dfd452008a4c5  exact-base.jsonl
e35c85b9319483a04ec8f6114bd8c8c42e4e6a7034f54ab7fc255310130d3b3d  final-bytes-base-mutation.jsonl
a047ca0a3f70a6730cdaa60855fb144153167fcfd72e6081ed3147447796549f  final-regressions.jsonl
678ef4eb651ab2f916828044af2427cd8bef7037ac57166dd38035dca17fc939  final-alias-regressions.jsonl
cc50c18da795a7c44d0b1b3ff425bdc14b3980166e8071cc8627c4258454769d  exact-base-export.jsonl
559a642749ff31c122513935ce6366d872776c9f79a951564dc7ecebed438a8d  final-analyze.stdout
879fe3fb8fc77b883ba1b2570c6b51fcd1f782de0199fdc653fd4676b331c35d  final-analyze.stderr
```

Report names above are relative to `build/live-transcript-wire-repair/`.
