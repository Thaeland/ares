# Compact error-details owner repair

## Outcome and remaining boundary

The new dialog lifetime exposed a real defect at base
`2f928ec41d4336ad9490d10d537b68186b8593d1` on branch
`fix/ng-error-details-owner`. With the **same final focused test/helper bytes**,
base has **4 visible passes / 24 visible errors**; the repair has **28 passes /
0 errors**. Both streams are complete. In particular, stale Dismiss/Retry really
cleared a replacement failure, and invoking those controls after the originating
view disposed really produced `setState() called after dispose()`.

This repairs the error-details card's actions and the view-owned continuations.
It is **not a claim that every independent recovery destination is now
revocable**: the existing shared `showNgModelSheet(context, capturedOwner)` has
no failure-lease port. Launching it from this card is fenced and uses the
captured owner, but a picker opened while current can subsequently outlive this
view/failure and its own selections do not consult this lease. Full follow-through
revocation needs an approved guard/ownership port in
`lib/nextgen/ui/model_sheet.dart` (including its asynchronous inventory, model
confirmation and selection boundaries). That shared file is outside this
worker's permitted ownership and was not changed. This boundary was found by
source inspection; it is not presented as an execution-proven picker repair.

No full-suite, build, APK, emulator, native inference or phone-readiness claim.
Parent retains those gates and integration ownership.

## Exact owned changes

Production changes are confined to `lib/nextgen/ui/chat_view.dart`:

- A new private `_ErrorDetailsLifetime` helper immediately before `NgChatView`
  owns the dialog's listener cleanup. Route teardown, not resolution of the
  `showDialog` future, releases it.
- `_errorBar` constructs its expanded content **before** the route builder runs.
  The retained card captures the controller, gateway, existing owner-visit
  generation, account-mutation epoch, stored/runtime IDs, turn-start object,
  last user item, raw `FailureSurface` and original New-chat callback.
- Each installed recovery action rechecks that captured authority before work.
  Dismiss/Retry touch the captured owner only; stale actions do not mutate or
  pop anything. A consumed Retry cannot be replayed through the retained card.
- Raw surface identity, not equal message text, fences a new identical failure.
  A dialog-owned listener makes observed failure replacement sticky, including
  failure A→B→A. Untyped warnings have no raw failure identity, so the next
  controller notification conservatively revokes their old dialog actions;
  unchanged untyped warnings remain actionable. A silent reassignment of the
  exact same untyped string with no notification/turn change cannot be identified
  by this public controller API; exact authority for that unsupported observation
  would require an owner-provided failure token, not a text-derived receipt.
- The Close control checks that its own route context is mounted and current;
  a retained Close callback cannot pop a newer route.
- `_compressChat`, `_switchToSuggested` and `_retry` accept an optional captured
  validity predicate. The recovery continuations recheck it after their awaits
  before another view-side action, notice, confirmation, retry or draft fallback.
  Existing nongated callers retain their existing policy.

No outer build/composer/context/viewport/padding/parallel-region change was made.
No controller/core/stock/shared-widget/model policy was changed, and no new
controller generation was added. The existing `_breakdownGeneration` changes
on a same-State owner rebind, so it supplies an already-available A→B→A visit
fence without touching the proven layout or the other writers' regions.

New files:

- `test/ng_error_details_owner_test.dart`
- `test/support/error_details_wire.dart`
- this document and `docs/ng-error-details-owner-evidence.json`

Both complete keyboard files and their original private wire helper are unchanged.
All original keyboard assertions and expanded cases remain enabled.

## Focused proof and limits

The test mounts the actual compact `NgChatView`, opens details by a visible tap,
and keeps its actual State across A→B and A→B→A replacements. A and B use distinct
real HTTP/WS gateways, connection IDs and profile queries. Tests retain the old
visible card and exercise Dismiss/Retry after rebind, account mutation, view
removal, a same-message/new-object failure, observed failure ABA, an untyped
same-message notification and a new turn. They assert replacement errors/raw
failure objects and draft contents are preserved, and no stale wire action is
accepted. The root Navigator/dialog deliberately survives view disposal.

Additional controls exercise Edit, New chat, Choose model, Compress and suggested
model switch. Compress/suggested-switch cases complete the actual card's
confirmation dialog after rebinding; they do not stop at merely opening it.
A retained Close callback is tested underneath an unrelated newer dialog.

Held model-switch cases capture the actual mounted card's production
`onSwitchTo` callback and await **its terminal Future** after releasing the real
server's held model mutation. This separate callback-boundary probe bypasses
only the card's confirmation UI, which is covered by the control tests. It
prevents a server-entry event or an early pump from masquerading as completed
view-side handling. Base demonstrably performs B history work or retries A's
new failure in these orders; the fixed callback does not.

Unchanged-owner controls retain readable/selectable diagnostics, copy the exact
diagnostic text through the platform clipboard channel, dismiss successfully,
and perform exactly one physical retry. The retry peer observes canonical
`session.mutate` rewind with revision/generation/row fences, followed by physical
`prompt.submit` to `runtime-alpha`; its raw text is exactly
`AndroidPromptContext.forModel('History owner-a alpha')`. A newer composer draft
is preserved. An unchanged held model switch also still retries successfully.

The peer uses actual loopback HTTP history, ticket-subprotocol WebSocket auth,
explicit profile checks and canonical request validation. Unknown HTTP/RPC
requests fail. There is no gateway-call override, fake runtime assignment,
synthetic `onSent`, fake receipt, or decoded-intent replacement for captured
wire text. Transports are drained with real ping round trips and closed before
widget-binding invariant checks. Failure-card setup deliberately assigns explicit
error/raw failure state: those dismissal/scope cases are UI-authority evidence,
not evidence that a native turn executed or failed.

## Complete verification

`hidden success` counts framework loading/teardown pseudo-tests, not user passes.
All reports below have zero skips, zero hidden errors/failures, zero visible
`failure` results, zero unfinished starts and exactly one terminal `done` event.
All source/test manifests are identical before/after each individual run.

| Frozen proof | Visible pass | Visible error | Hidden success | Exit | Terminal success |
|---|---:|---:|---:|---:|---|
| Base, final focused bytes (`base-focused-v2`) | 4 | 24 | 1 | 1 | false |
| Repair, same focused bytes (`final-focused-v2`) | 28 | 0 | 1 | 0 | true |
| Base, both complete keyboard files (`base-keyboard`) | 166 | 0 | 2 | 0 | true |
| Final repair, both complete keyboard files (`final-keyboard-v2`) | 166 | 0 | 2 | 0 | true |
| Base, 30-file regression scope (`base-regression`) | 229 | 80 | 33 | 1 | false |
| Final repair, same 30 files (`final-regression-v2`) | 229 | 80 | 33 | 1 | false |

Within the 30-file reports, the original **22-file keyboard regression scope is
216 passes / 20 errors / 25 hidden successes on both base and final**. Its full
file list is the `regression` scope's first 22 paths in the committed JSON and
is reproduced in `docs/ng-parallel-ime-parity.md`.

The additional complete files are:

```text
test/failure_card_switch_note_test.dart
test/classic_failure_switch_retry_test.dart
test/audit207_recovery_composer_test.dart
test/chat_turn_recovery_test.dart
test/gateway_turn_recovery_owner_detach_test.dart
test/chat_retained_recovery_history_test.dart
test/completion_channel_scope_test.dart
test/recovery_owner_root_teardown_test.dart
```

Mechanical multiset comparison of **file + exact test name + result + hidden +
skipped** finds **zero introduced and zero removed result keys** across the
whole 30-file regression, not just the original 22. All 80 unrelated errors
remain enabled. This is explicitly a RED regression shard with no new failures,
not a green full suite. The committed JSON retains all failed keys.

Whole-project `flutter analyze --no-pub --fatal-infos` on final source:
exit **0**, `No issues found!`. `git diff --check` passes. No tests were skipped,
filtered by name, retired or weakened.

## Commands, frozen inputs and artifacts

Every Flutter invocation, including the initial offline package-metadata setup,
used:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter pub get --offline

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/ng_error_details_owner_test.dart

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/nextgen_parallel_keyboard_test.dart test/classic_parallel_keyboard_test.dart

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter analyze --no-pub --fatal-infos
```

The 30-file test command has the same test prefix and all 30 explicit paths in
`runs.base-regression.command` and `runs.final-regression-v2.command` of the
committed evidence. Each subprocess had an external 600-second bound; actual
exit codes, not the wrapper script's own exit, are reported above.

Before each run, the runner hashed every file under `lib/` and `test/`, plus
`pubspec.yaml` and `pubspec.lock`; it repeated and compared that manifest after
the process exited. No source/test edits occurred during proof. Base runs restore
only `chat_view.dart` to the exact base; the saved repair patch is reapplied only
after the baseline process has stopped. The focused base/final manifests differ
**only** in `lib/nextgen/ui/chat_view.dart`, proving the final 28-case test/helper
bytes are identical for RED and GREEN.

The broader base reports preceded the final focused-test strengthening. Their
all-tree manifests therefore also differ from final in the *untargeted*
`test/ng_error_details_owner_test.dart`; that file is not imported by the
keyboard/30-file scope. Every selected keyboard/regression test, imported helper
and other production input is byte-identical, except the intended production
repair. The evidence records this distinction rather than hiding it.

Raw JSON, separate stderr, actual `.exit`, source `.before.json`/`.after.json`,
parsed errors and summaries remain under ignored `build/error-owner-proof/` in
this owned worktree. The committed evidence contains raw-artifact SHA-256s,
commands, exact counts/failed keys/comparisons and the full final source/test
hash manifest. Its SHA-256 is:

`405bf3db13d9b700581973562706a9d29f628fc4478492ed7122fc65aedf3fa8`

Final key input SHA-256s:

```text
33b784c88c3ef143e52502123d184c2085b3935b36511e3ef051db9d4ff3a8a4  lib/nextgen/ui/chat_view.dart
70e7a4b17e7c0ce6021ee11228ee45269c47f02beb70efe517f8cee3debdade2  test/ng_error_details_owner_test.dart
f4c1765d7c2931b5ef2f8bac98d5c43a5ffbe2c38aeb46838153cad9731936dc  test/support/error_details_wire.dart
315c3514b3246080f6be200b181720bf5be30a0550d547b0f03a4b871c51ac79  test/nextgen_parallel_keyboard_test.dart
5f66f9282eda0d062cac4504e19dc13a068056514dc601973ce6b00366e093f0  test/classic_parallel_keyboard_test.dart
01569755fbc92128ba94f96ea203e1e346d18c187fd6d2787a29fa2f9d78e3a3  test/support/parallel_keyboard_wire.dart
```

Early setup attempts are not acceptance evidence. The fresh worktree initially
lacked package metadata; offline get resolved that without dependency/version
changes. The first dual-gateway fixture also needed distinct connection IDs,
explicit canonical revision/generation responses, and real transport draining
before teardown. Those setup failures were corrected before final-byte RED/GREEN
and are retained separately rather than counted as product regressions. An early
held-response assertion was strengthened to await the actual installed callback's
terminal Future; only the final v2 focused reports above are credited.

## Reusable review rule

A modal recovery card must own immutable content and revocable callback authority
independently of the originating State's lifetime. Equal error strings are not a
failure token. Test same-State rebind, owner/failure ABA, raw-object replacement,
account mutation and originating-view disposal, and keep unchanged-owner action
and diagnostics controls. For held protocol work, await the actual consumer's
terminal Future, not merely server entry or a pump. A follow-up route needs an
explicit authority port of its own; pinning its original controller prevents
retargeting but does not by itself prove failure-lease revocation.
