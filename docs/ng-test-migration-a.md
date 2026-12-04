# NextGen test migration shard A

Base: `57e5c1eafa392bd05e630c04581a9c5c7523b197`.
Ownership: `/Volumes/Storage/Hermes/scratch/ares-ng-migration-a.json`.
Production is read-only. This is an incomplete shard, not a release gate.

## Blocking product regressions: REST held prompts

`test/client_held_rest_refusal_test.dart` now mounts actual `NgChatView` +
`NgChatController` + `NextGenGateway` and the real `GatewayChatClient` against
controlled HTTP/SSE responses. No Classic implementation or replacement send
callback is introduced. Queue admission uses the public controller operation;
REST sends and completions still use the production transport. The fixture
explicitly disposes both controller and gateway on close/reopen, as their
owning shell would.

Reproduction:

```
env -u PYTHONPATH flutter test --no-pub -j1 --reporter json test/client_held_rest_refusal_test.dart
```

Report: `/Volumes/Storage/Hermes/scratch/ares-ng-a-held-final-red.jsonl`.
Completed terminal `done.success=false`; **3 visible successes, 2 visible
errors**, 1 hidden loading success, no skipped cases.

1. **Refused auto-drain drops the prompt.** `a refused NextGen REST drain keeps
   the held prompt parked`: start an SSE turn, queue `keep me`, complete the
   first turn, return HTTP 503 for the second completion POST. The second POST
   is observed exactly once with `keep me`, but `client-held-queue` disappears
   instead of retaining the prompt paused. `NgChatController._scheduleLocalDrain`
   removes `next` before calling `send` (chat_controller.dart:2487-2488).
   `_sendRest` returns true before the HTTP result, and its `onError` only calls
   `_finishTurn(failed: true)` (3268-3272), which can pause remaining entries but
   cannot restore the already removed head. The same issue is apparent in
   `sendQueuedNow` (3164-3166). Preserve prompt identity/order and do not
   automatically retry refused/uncertain admissions.
2. **Queued prompt not restored on reopen.** `a NextGen held prompt is restored
   parked and is not sent on reopen`: queue `remember me` while the first turn
   runs, unmount/dispose controller and gateway, reopen the same connection and
   stored session using fresh actual NextGen instances. No queue bar/retained
   prompt returns. `NgChatController.queued` is an in-memory list (841) and no
   NextGen persistence path for these entries was found. Restore parked and do
   not dispatch automatically; preserve owner/profile isolation.

Both were meaningful pre-existing Classic safety cases, not layout assertions.
They remain RED intentionally; no skip, ignore, exclusion or weaker expectation
was added. Three sibling cases already pass: single completion drains once,
FIFO drains two prompts, and newer composer typing survives auto-drain.

## Replacement mapping

| Owned file | Replacement / retained intent | State |
|---|---|---|
| `test/client_held_rest_refusal_test.dart` | All five original cases retained against actual NextGen view/controller/REST transport. Old composer key maps to `ng-composer-field`; old dedicated queue button admission maps to public `NgChatController.enqueue`. Old label strings map to the actual `ClientHeldQueueBar.count`, `parked`, and ordered rows; wire counts and content assertions remain. | 3 GREEN / 2 product RED |

Fixture added: `test/support/ng_migration_a_chat.dart`. Uses only supported
NextGen APIs, fake platform voice recorder/dictation adapters, real localization,
theme and scope, and idempotent controller/gateway cleanup.

The other **56 owned manifest files remain pending** and retain their original
contents. No full-shard pass is claimed.

## Verification

- `env -u PYTHONPATH flutter analyze --no-pub --fatal-infos test/client_held_rest_refusal_test.dart test/support/ng_migration_a_chat.dart`:
  **No issues found**. Report `/Volumes/Storage/Hermes/scratch/ares-ng-a-held-analysis.log`.
- Complete five-case file execution after the final code edit: **3 visible
  success, 2 visible errors, zero skips**, 1 hidden loading success;
  `done.success=false`. Both errors assert that the actual queued texts are
  empty where `['keep me']` / `['remember me']` must survive; they are not
  compile failures or merely changed label strings.
- Final RED report SHA-256:
  `29d6d6df5f0c430090d328a176e3b557cd901a767652034f4c786d2037f3efd9`.
- Explicit three-case green-only diagnostic command:
  `env -u PYTHONPATH flutter test --no-pub -j1 --reporter json test/client_held_rest_refusal_test.dart --name 'a completed NextGen turn|two NextGen held prompts|typing during a NextGen turn'`.
  Report `/Volumes/Storage/Hermes/scratch/ares-ng-a-held-green-subset.jsonl`:
  **3 visible successes**, 1 hidden loading success, no failures/skips,
  `done.success=true`. This is deliberately **not** represented as a whole-file
  or whole-shard green result; both failing cases remain enabled.
- `flutter pub get` was necessary because this fresh worktree had no package
  configuration. No dependency or lockfile changes resulted.
- `env -u PYTHONPATH git diff --check` clean before commit.
- No production changes, full-suite run, native/emulator build, dependency/version
  change, skip, ignore or exclusion was introduced.
