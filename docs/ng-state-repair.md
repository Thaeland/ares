# NextGen request/held-queue/REST recovery repair

Worktree: `ares-ng-state-repair`; branch: `fix/ng-request-queue-recovery`;
base: `b8dc473c`. This is a focused product repair, not the complete migration
or a release gate. The migration A/B/C reports remain partial.

## Reproduced and repaired

- Refused asynchronous REST auto-drain no longer removes its held head before
  the transport settles. The original row/order survive parked; no automatic
  replay follows refusal or uncertain delivery. Both scheduled and explicit
  local dispatch share the same guarded path.
- Held prompts use `ComposerDraftStore`'s retained queue, scoped by connection,
  profile and session. Reopen restores parked. An owner lease prevents a
  superseded controller's disposal from overwriting a newer queue. Dispatch
  persists uncertainty before touching the wire; uncertainty survives edits,
  Stop and reopen. Resume and ordinary row sends cannot readmit uncertainty.
  REST has no admission-reconciliation API here: uncertain rows remain protected,
  not silently retried. Cancellation releases the dispatch lock without
  pretending the interrupted prompt was never admitted.
- The retained-store extension keeps an optional command display line separate
  from model-facing text, in the existing string/object queue representation.
  The original `readHeldPromptEntries` API and record shape remain compatible.
  This avoids exposing private directive text when restoring command rows.
- Input answers validate the captured immutable request object/raw responder,
  kind, session, current account and open gateway request. Stale clarify,
  approval, secret, login and setup callbacks cannot answer a replacement.
  Response retirement precedes synchronous responder invocation; failures keep
  the exact still-open request. Outstanding requests resume after an intervening
  approval; clarify selections/free text are retained, but secrets are not.
- REST SSE failure restores the original raw composer text only through the
  original controller/view/writer and unchanged cleared revision. Newer typing
  is never overwritten. Global turn activity still settles and no replay occurs.
- A silently settled setup card retires on tap without sending, and closure
  feedback is surfaced outside the removed card.

## Verification

All Flutter commands were wrapped in:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Tests used `--no-pub -j1 --reporter json`; the final batch also uses
`--timeout 30s`. Only one test process of this worker ran at a time.

Reports are local under `build/ng-state-repair/` (not tracked):

| Report | Actual result |
|---|---|
| `red.jsonl` | Original four complete files: 15 visible success, 6 visible error, 4 hidden loading success; no skips; terminal `done.success=false`. |
| `green-attempt3.jsonl` | Original four complete files, before adding probes: 21 visible success, 4 hidden loading success; no errors/skips; terminal `done.success=true`. |
| `green-verified-head.jsonl` | Final 13-file focused batch: 139 visible success, 13 hidden loading success, zero errors/failures/skips; terminal `done.success=true`. |
| `verified-head-summary.json` | Programmatically parsed final counts, terminal event and report SHA-256. |
| `analyze-complete-green.log` | Fatal-infos analysis of all three production files and four target test files: **No issues found**. |

Final test report SHA-256:
`8ba663927fe7d3ddcda920d250682a1ec9ef9167cd7c466300c5eccb018b2252`.

Final complete-file visible counts:

- `client_held_rest_refusal_test.dart`: 10 (five original, five additional).
- `chat_clarify_batch_test.dart`: 7 (five original, two additional).
- `rest_legacy_turn_keepalive_test.dart`: 3 (two original, newer-draft probe).
- `setup_beat_card_test.dart`: 9, unchanged test file.
- Read-only related regressions: approval route ownership 3, NextGen REST parity
  4, NextGen controller 23, slash exec 20, composer recheck 27, composer review
  19, held uncertainty 6, composer store races 3, composer store 5.

No preserved assertion was weakened; no skip or exclusion was added. Additional
probes cover same-kind stale approval, same-ID/different-raw clarify replacement,
newer REST draft, interrupted held admission across reopen, profile/session
isolation, cancellation lock release, superseded controller persistence, and
public/model command-text separation.

A fresh worktree required wrapped `flutter pub get`; tracked dependency files
were unchanged. An intermediate new Stop probe deadlocked by awaiting root-zone
subscription cancellation without pumping; its partial `green.jsonl` is **not**
a pass. The probe now starts cancellation, pumps joined work, then awaits it.
Final complete execution above supersedes the intermediate compile/lint and
fixture failures. `git diff --check` is clean.

## Exact integration ownership

Production changes:

- `lib/nextgen/data/chat_controller.dart`: queue persistence/dispatch lifecycle,
  request ownership/pending recovery, REST error callback and cancellation.
- `lib/core/services/composer_draft_store.dart`: backward-compatible optional
  display field in the existing held store; no second persistence format.
- `lib/nextgen/ui/chat_view.dart`: only `_send`'s ordinary composer send,
  setup-card `onAnswer`, new `_setupAnswer` callback factory near `_queuedByKey`,
  the queue row's `deliveryUncertain` flag, and `_InputPanelState` draft/answer
  callbacks. Renderer, attachment, timestamp and export regions are untouched.
  These are the hunks to reconcile with the separate renderer worker.

Only the three identified test files above were augmented; setup and every
unrelated test/support file remain read-only.

No outstanding failure remains in the six originally reproduced behaviors or
this focused batch. Broader shard migration, the full suite, native builds,
emulator/manual verification and final combined review remain the parent's
responsibility. No version/dependency change, push, tag, release, native build,
emulator or full-suite run was performed.
