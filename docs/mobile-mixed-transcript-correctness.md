# Mixed local → cloud transcript correctness

Base Ares: `46f334866563d76428ae3c324099955172d3c80c`.
Base embedded Hermes: `8f4fe1c4a6ab8ac95a46bb191355b0a98901aa2b`.
Required Hermes fix: **`7a91fd8698d92bfe50fc0afc90603ee745f802fc`** (separate small fork commit).

This is a real legacy `/api/ws` producer fix plus an exact Flutter wire replay. No real cloud account,
remote account, installed Hermes configuration, or APK was changed. Both model endpoints were scripted
loopback OpenAI-compatible servers; the terminal tool and approval flow were real.

## Real mixed-wire capture

`python_tests/_mixed_transcript_wire_driver.py` starts the actual integrated Hermes standalone server,
runs a text-only `ares-local` turn, calls the same legacy `config.set` model switch used by Ares, approves
a real `python3 -c 'print(2**10)'` terminal call, and reads the real session-history endpoint after each
stage. `python_tests/test_mixed_transcript_wire.py` asserts the observed contract.

Before the fork fix:

- The local turn streamed and completed `qwen3-0.6b-q8_0 text response`. Its own complete
  `persisted_turn` addressed rows `[1, 2]`, with user row `1` and final assistant row `2`.
- History then contained exactly local user row `1` and local assistant row `2`.
- `config.set` returned `scope: session`, `value: stub-cloud`, and no confirmation requirement. The
  switch added durable user/pivot row `3` with `display_kind: model_switch` and emitted updated
  `session.info` (`stub-cloud` / `custom:host-stub`). The diagnostic's history GETs were explicit; the
  server did not initiate a client history refresh or replay the local stream.
- Runtime session ID, stored session ID, session key, and agent session ID were unchanged. Thus a new
  agent/session alias is **not** the cause.
- The cloud turn produced user row `4`, assistant tool-call row `5`, terminal result row `6`, and final
  assistant row `7` (`finish_reason: stop`). Its real streamed final delta was
  `"\n\n\n\nTool result: 1024"`; `message.complete.text` was trimmed to `Tool result: 1024` and had
  `status: complete`.
- Despite that committed suffix and a subsequent idle resume, **`message.complete.persisted_turn` was
  absent**. The completion text describes only the final response; it does not span the local history
  or the tool rounds.

The missing receipt has two client effects. Without a persisted-turn claim, the retained owner's
received projection cannot be retired when canonical rows arrive, so the presenter shows canonical and
received material together. The ID-less lifecycle gate also cannot accept the whitespace-normalized
completion under the deliberately strict no-receipt rule, so recovery settles unknown and displays the
outcome-unconfirmed banner.

## Root cause and server contract

`tui_gateway/prompt_turn.py`'s `_persisted_turn_receipt` passed the raw pre-turn `st.history` to
`agent.persisted_turn_receipt`. A model switch inserts its own durable pivot into that history
(`tui_gateway/server.py`, `_append_model_switch_marker`), but that pivot is not in the agent result's
model-history prefix. In the captured submission, the in-memory pivot was also retagged with the new
prompt's row ID. The generic receipt builder therefore saw the current user anchor in the alleged old
history and returned no receipt; independently, the extra pivot made the prefix-length check fail.

The fork fix filters **only** `_is_model_switch_marker` rows at this legacy caller before validating the
unchanged prefix. It does not ignore personality rows, arbitrary user rows, changed non-pivot identities,
compression, missing tail IDs, or partial receipts. The new prompt/tool/final suffix still needs exact
committed row IDs. After the fix, the same real cloud completion carries:

```json
{
  "row_ids": [4, 5, 6, 7],
  "complete": true,
  "user_row_id": 4,
  "user_row_ids": [4],
  "final_assistant_row_id": 7
}
```

Older local rows and switch row `3` are deliberately not borrowed into this receipt. A focused fork
control proves that a changed non-pivot prefix still yields `complete: false`.

## Client handling and compatibility

No Ares production Dart change was needed or made. In particular, the previous
`normal_gateway_application_session.dart` receipt gates remain unchanged: no receipt is synthesized from
idle state, SQLite contents, equal prose, or tool success, and the no-receipt whitespace fallback was not
relaxed. On the fixed receipt, the existing validated `persisted_turn` handover removes exactly the cloud
received scope, leaving one local user/answer and one cloud user/final/tool turn.

An old server that omits the receipt still requires an honest unconfirmed state; Ares must not text-match
its rows into a fabricated success. Consequently the runtime archive must be rebuilt with fork commit
`7a91fd86…` for the on-device fix. This source/test change does not claim that an old packaged server is
repaired.

## RED → GREEN and regression evidence

All Flutter invocations used the shared slot wrapper, `--no-pub -j1 --reporter json`, real process exit
codes, and terminal JSON `done` checks. Counts exclude hidden loading/teardown records.

- **Real-wire RED on unmodified `8f4fe1c4`:** 4 tests, 3 passed / 1 failed; the exact failure was
  `persisted_turn: None != [4, 5, 6, 7] complete receipt`. The local receipt, real tool completion,
  history, and identity controls passed.
- **Real-wire GREEN on `7a91fd86`:** 4/4 passed, exit 0.
- **Fork focused RED:** the model-switch pivot test failed while the non-pivot control passed.
  **GREEN:** new receipt test 2/2; expanded model-switch/submit selection 24/24, exit 0.
- **Flutter exact mixed replay:** 2 visible, 2 passed, 1 hidden, 0 skipped/errors/unfinished, terminal
  success, exit 0. This includes the previous fresh-cloud case and the new local → switch → cloud-tool
  case. The mixed case asserts one copy of each user/assistant body, one tool, no unconfirmed state after
  settlement, explicit reload, foreground resync, and actual socket reconnect, with exactly two physical
  prompt submissions.
- **Previous retained-owner 8-file selection:** 142 visible, 142 passed, 8 hidden, 0
  skipped/errors/unfinished, terminal success, exit 0.
- **Requested keyboard, generation-speed/live, phone, local-full, local-background-work, transcript,
  context-meter and known-failure selection:** 28 files/suites, 438 visible = **424 passed + 14 failed**,
  30 hidden, 0 skipped/unfinished, 14 error events, terminal done, exit 1. Mechanical comparison against
  `ng-mobile-a5356e88-final-evidence.json`: **0 new failed names, 0 missing known failures**.
- Whole `flutter analyze --no-pub --fatal-infos`: **No issues found**, exit 0.
- Additional full Ares `python_tests` discovery: **108 run, 107 passed, 1 failed**, exit 1. All four new
  mixed-wire tests passed. The unrelated existing `PythonCliSelfTestTests.test_selftest_spawns_the_launcher_from_the_runtime_and_records_result`
  failed because the available isolated interpreter lacks `azure.identity` (`ModuleNotFoundError`); this
  environment failure is not counted as a pass or attributed to the receipt change.

The requested Flutter sweep is targeted, not the entire repository suite. No physical device, real cloud
inference/account, new APK, or emulator visual pass is claimed here.
