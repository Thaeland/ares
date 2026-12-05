# Native client-context delivery repair

## Disposition and ownership

Exact base: `1c3a8c63b40cfbd167a819b1e41ae59b97222668`.
Branch: `fix/ng-native-client-context`.
Writable worktree: `ares-ng-native-client-context` only.

Native NextGen composition now delivers the existing published Android guidance
before persistence while local intent remains plain. This is a bounded protocol/
Flutter repair, not full-suite, full Classic parity, APK, emulator or phone proof.
No parent-combined/frozen/sibling tree, provider/default/fallback/configuration,
dependency/version, native or publication changes were made. No Antigravity or
nested agents. Fresh-checkout `flutter pub get --offline` exited 0 and package
files are unchanged. The keyboard/IME worker's layout and fixtures are untouched;
`chat_view.dart`, its composer/viewport regions and all presentation code are
unchanged. Configuration access below is read-only discovery, not settings change.

## Source and physical-wire defect independently confirmed

`AndroidPromptContext` explicitly defines app-owned guidance in ordinary user
text, not system metadata. Its stable v1 suffix identifies native Android delivery,
MEDIA/host paths, previews, Download and Share. The published helper bytes and
control/decoding rules remain unchanged.

Historical evidence:

- `8fded752` introduced this stock-app protocol contract; `5d5a024f` preserved
  controls and public exports, including configured whole-utterance voice stops.
- `e270db5d` intentionally removed WS framing, claiming `source: desktop` supplied
  a sufficient hint. The base WS `_androidPromptText` is a no-op. Canonical
  allocation actually uses `source: gui`; neither value proves replacement native
  app guidance. `client.capabilities` advertises only `server_requests`, not native
  device delivery metadata. No replacement source/wire contract was demonstrated.
- NextGen controller → retained `submitPrepared` → adapter `preparedSubmit` →
  physical `WsClient.submitPrompt` passed bare model text unchanged. REST already
  frames at `GatewayChatClient.buildUserContent`, and must not be framed twice.
- In `6a3da3612558de19530dbd4ad5b37408e6acaf58`, the four export cases changed
  physical expectations to bare text. Their peer captures raw `frame.params`, and
  `gateway.ready.payload` is legacy `{}`. These assertions really proved missing
  native guidance, not a display difference.

Git/source excerpts are retained in `published-contract-audit.txt` and
`export-wire-expectation-audit.txt` under the evidence directory. New tests reproduce
missing ordinary, literal-example and attachment-only framing through actual
loopback HTTP/WS peers in legacy and strict canonical modes. No synthetic `onSent`
or decoded replacement of captured physical frames is involved.

## Minimal proper outbound boundary

The executable production change is in `NgChatController` native preparation:

1. Keep composer/display/local metadata plain. Assemble attachment references and
   plain user text as before. Add the published guidance **before** image
   `PreparedImageStore.prepare` and retained-owner `submitPrepared` WAL capture.
2. Ordinary text uses `forModel`; blank attachment-only turns use
   `forAttachment('')` without inventing words. Slash and built-in bare controls
   remain exact. For ordinary candidates, a two-second `config.get(key: full)`
   reads the existing account's `voice.stop_phrases` and preserves configured
   whole-utterance stops. Optional discovery failure uses published built-in
   exclusions and ordinary guidance; unknown custom phrases cannot be inferred.
3. Existing captured account/socket/epoch/runtime ownership is checked immediately
   after that await and before WAL. No config cache or new lifecycle engine.
4. Existing schema-allowed `title_preview` carries plain user text when the model
   text is framed. Strict canonical field validation is unchanged; no invented
   device fields or replacement metadata are added.
5. Adopted image requests bypass framing and keep the exact journaled text,
   submission ID and references. This includes a pre-upgrade bare journal: its
   existing identity cannot safely acquire new text. Canonical manual restoration
   reuses identity and exact bytes; legacy copy-only restoration creates fresh
   explicit intent/ID and frames that new request once. Restoration alone emits
   nothing; uncertainty is not permission to replay.

WS executable transport behavior is unchanged; only the obsolete replacement-hint
comment is corrected. Generic core transport intentionally accepts already-prepared
text. The unchanged direct Desktop/runtime `android_prompt_admission_test.dart`
passes all three exact-bare/no-config-read tests. This is distinct from native
frontend composition, not permission to omit the note at the native boundary.

REST returns through its original branch before native WS preparation. Shared
REST retention, older generation guard, prepared-image store, pending marker,
retained reducer, ACK/idle/alias gates, account fences and UI are unchanged. The
full existing image same-ID/copy-only/refusal/uncertainty/WAL-fence cases still run.

### Literal text, durable source history and export

Composition never calls `userText` to make wrapping appear idempotent. A user's
literal complete v1 example gets one *additional* app-owned suffix; remote display
removes exactly that one and preserves the user's example. Local rows remain plain
with existing local provenance. Raw durable history intentionally preserves the
physical text, as stock ordinary-user-text persistence requires; only presented
history/export decode it, without source mutation.

The four actual SharePlus export cases again assert exact framed first/second
physical prompts while requiring export output to omit app-owned guidance. All
source scopes, outcomes, identical-body identity and publication veto assertions
remain. No text-equality adoption, manufactured receipt or inferred canonical ID.

## Source-backed fixture reconciliation

`WireChat.send` and `LiveTranscriptChat.send` drive the native composer; their
assertions now require exact `forModel(prompt)` against the still-raw captured
`params['text']`. Neither helper strips captures or substitutes decoded intent.
The transcript peer answers the existing read-only `config.get` protocol with an
empty config; strict validation/capture are unchanged.

Direct raw-wire expectations were individually corrected at native controller,
handoff, persisted-turn, stock-idle, received-status, viewer and export boundaries.
Local text/metadata assertions remain plain. Persisted-turn history copies the
observed physical prompt instead of inventing a bare saved row, strengthening
cold reload decoding. Formatting also mechanically reindented that file's existing
try/finally body; lifecycle, receipt-ID, paging, no-duplicate and reopen semantics
are unchanged. Real image-recovery tests additionally assert WAL prompt == raw
wire and exact one-time caption framing on original and explicitly restored sends.
Existing identity and uncertainty assertions are retained.

No blanket rewrite of every string expectation was made. Core owner/transport
fixtures intentionally supplying prepared text remain unchanged. No skips,
ignores, assertion disabling or capture decoding were introduced.

## Verification protocol and exact scope

Every Flutter command uses:

```text
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Tests use `--no-pub -j1 --reporter json --timeout 45s`. Bounded foreground/quiet
runs preserve separate JSON/stderr, actual exits and terminal `done` records.
`run.py` records full command arrays and hashes all 1,286 lib/test/pubspec inputs
before each run, then rejects source changes. Production-only base restoration
retained final test bytes; repairs were restored between, never during, runs.
The final new test hash exactly matches its BASE RED hash.

| Proof | Visible success | Visible error | Assertion failure | Hidden success | Exit |
|---|---:|---:|---:|---:|---:|
| Final new native bytes on exact-base production | 8 | 0 | 8 | 1 | 1 |
| Same native bytes on repaired production | 16 | 0 | 0 | 1 | 0 |
| Final-byte 53-file selection on exact-base production | 751 | 54 | 11 | 54 | 1 |
| Same 53-file selection on repaired production | 801 | 15 | 0 | 54 | 1 |
| Final-byte separate viewer on exact-base production | 0 | 4 | 0 | 1 | 1 |
| Same separate viewer on repaired production | 0 | 4 | 0 | 1 | 1 |
| Repaired selected existing REST/SSE cases | 9 | 0 | 0 | 1 | 0 |

All runs have **zero skipped and zero unfinished tests**, actual terminal events
and settled subprocesses. Hidden loading/teardown records are not visible passes.
Lifecycle teardown sometimes emits multiple error events for one failed test;
`summary.json` distinguishes event counts from unique failed names.

Exact `(suite path, test name)` comparison with final-test/base-production:
**50 main names recovered, 15 unchanged, zero new failures**; viewer retains four
unchanged names. This is one outbound feature repair, not 50 separately diagnosed
product defects: strengthened wire assertions explain many recoveries. New native
proof resolves eight assertion failures with eight passing controls retained.
Nineteen distinct unrelated failed names remain enabled across main + viewer.

Whole-project `flutter analyze --no-pub --fatal-infos`: **No issues found**, exit 0.
`git diff --check` passes. The final shell exit 0 comes from analysis running last;
actual main/viewer `.exit` files remain **1**, never labelled broad green.

### Required complete-file final proof

| File | Visible success | Error |
|---|---:|---:|
| `android_prompt_admission_test.dart` | 3 | 0 |
| `android_prompt_context_test.dart` | 9 | 0 |
| `chat_verbose_mode_test.dart` | 54 | 0 |
| `received_scope_outcome_export_test.dart` | 4 | 0 |
| `reasoning_visit_main81d_test.dart` | 23 | 0 |
| `normal_gateway_reasoning_pin_authority_widget_test.dart` | 0 | 4 |
| `normal_gateway_persisted_turn_wire_test.dart` | 8 | 0 |
| `duplicate_review_persisted_turn_wire_test.dart` | 10 | 0 |
| `prepared_image_recovery_test.dart` | 13 | 0 |
| `prepared_image_composers_test.dart` | 1 | 3 |
| `windows_clipboard_image_test.dart` | 22 | 0 |
| `ng_native_client_context_test.dart` | 16 | 0 |
| `ng_rest_reply_retention_test.dart` | 12 | 0 |
| `rest_chat_reply_retention_test.dart` | 47 | 0 |
| `ng_rest_older_read_fence_test.dart` | 2 | 0 |
| `ng_rest_pane_isolation_test.dart` | 4 | 0 |
| `context_composer_spacing_test.dart` | 8 | 0 |
| `local_runtime_integration_test.dart` | 13 | 0 |
| `deployment_token_transport_test.dart` | 5 | 0 |

Full verbose (54), real export (4), reasoning visit (23), persisted-turn, image and
REST files were executed; selected-name evidence is not substituted for them.
Separately, `verbose SSE retains|successful SSE survives` runs the requested nine
existing SSE cases. `selection.json` names all 53 complete main files, and the
summary gives every per-file count. Additional direct prepared-transport and
reasoning-authority files extend the original 51-file checkpoint; aggregates from
those different scopes are not compared as if identical.

### Intermediate RED remains evidence

The initial new-test fixture expected canonical publication while the peer still
reported an active turn, and demanded an empty rendered user bubble which the
existing public projector deliberately omits. Corrected only the new peer to emit
an owned terminal and the new blank-local assertion to forbid invented words,
retaining exact blank WAL/raw-wire assertions. Final test bytes were then rerun on
base, as shown above. Intermediate bare-wire assertion failures remain preserved,
not accepted as final proof. One unused new-test import caused initial fatal-infos
RED; final whole-project analysis was rerun after removal.

## Exact enabled unrelated RED and limitations

The earlier disclosed floor/viewer failures remain. Expanded image-composer and
reasoning-authority cases also fail against exact-base production: reasoning stops
at its missing real toggle; image composers at their original pre-submit widget
condition; floor lifecycle at source-qualified First prompt and floor wire at
duplicate users; viewer at original alias/timeline assertions. These are neither
blanket-labelled product defects nor dismissed as irrelevant fixture noise.
They are outside this outbound-boundary repair, and remain enabled.

- `test/normal_gateway_alias_viewer_wire_test.dart` — `already-open real task viewer survives idle alias convergence and parent hydration (1000.0) viewer=false`
- `test/normal_gateway_alias_viewer_wire_test.dart` — `already-open real task viewer survives idle alias convergence and parent hydration (1000.0) viewer=true`
- `test/normal_gateway_alias_viewer_wire_test.dart` — `already-open real task viewer survives idle alias convergence and parent hydration (400.0) viewer=false`
- `test/normal_gateway_alias_viewer_wire_test.dart` — `already-open real task viewer survives idle alias convergence and parent hydration (400.0) viewer=true`
- `test/normal_gateway_reasoning_pin_authority_widget_test.dart` — `actual NextGen reasoning pin survives import, owner binding and lazy eviction width=1000.0 open=false`
- `test/normal_gateway_reasoning_pin_authority_widget_test.dart` — `actual NextGen reasoning pin survives import, owner binding and lazy eviction width=1000.0 open=true`
- `test/normal_gateway_reasoning_pin_authority_widget_test.dart` — `actual NextGen reasoning pin survives import, owner binding and lazy eviction width=400.0 open=false`
- `test/normal_gateway_reasoning_pin_authority_widget_test.dart` — `actual NextGen reasoning pin survives import, owner binding and lazy eviction width=400.0 open=true`
- `test/normal_gateway_unknown_floor_lifecycle_test.dart` — `real create retains write-ahead receipt and both received/canonical provenance through route recreation`
- `test/normal_gateway_unknown_floor_lifecycle_test.dart` — `real create-malformed-count retains write-ahead receipt and both received/canonical provenance through route recreation`
- `test/normal_gateway_unknown_floor_lifecycle_test.dart` — `real create-malformed-messages retains write-ahead receipt and both received/canonical provenance through route recreation`
- `test/normal_gateway_unknown_floor_lifecycle_test.dart` — `real create-missing-fields retains write-ahead receipt and both received/canonical provenance through route recreation`
- `test/normal_gateway_unknown_floor_lifecycle_test.dart` — `real create-nonempty-history retains write-ahead receipt and both received/canonical provenance through route recreation`
- `test/normal_gateway_unknown_floor_lifecycle_test.dart` — `real resume-held-history retains write-ahead receipt and both received/canonical provenance through route recreation`
- `test/normal_gateway_unknown_floor_lifecycle_test.dart` — `real resume-unavailable-history retains write-ahead receipt and both received/canonical provenance through route recreation`
- `test/normal_gateway_unknown_floor_wire_test.dart` — `real NextGen local create and bind does not duplicate the first canonical turn`
- `test/prepared_image_composers_test.dart` — `nextgen-edited: real composer tap and stock submission identity`
- `test/prepared_image_composers_test.dart` — `nextgen-first: real composer tap and stock submission identity`
- `test/prepared_image_composers_test.dart` — `nextgen-restore: real composer tap and stock submission identity`

No full-suite, full Classic parity, server replacement-contract, APK, native
inference, emulator or physical-device readiness claim follows. Old bare image
journals cannot safely be reframed under their retained identity; new explicit
intent is framed. Custom voice stops require successful read-only discovery; on
failure only published built-in exclusions can be guaranteed. These limits are
not hidden behind invented metadata or persisted-request mutation.

## Reproduction and hashes

Git-ignored local evidence: `build/native-client-context-repair/`.

```text
python3 build/native-client-context-repair/run.py final-native native
python3 build/native-client-context-repair/run.py final-regressions
python3 build/native-client-context-repair/run.py final-viewer viewer
python3 build/native-client-context-repair/run.py final-sse-selected sse
python3 build/native-client-context-repair/run.py final-analyze analyze
python3 build/native-client-context-repair/summarize.py
```

Each `*.command.json` contains exact Flutter arguments/files. `*.inputs.json`
contains complete source hashes. `summary.json` contains exact names/comparisons,
counts, error events, exits, terminal records, unfinished lists and source/artifact
SHA-256. No source was edited during any proof.

Principal hashes:

```text
e16729111a5f30b691bc401e1578743673003bfa5571b80be72468bc9a796fe7  lib/core/utils/android_prompt_context.dart
d4fce7d9640c84202054591cb06434120de3025559fc3155cb19478b19515af0  lib/nextgen/data/chat_controller.dart
26028f747510b70adf882d2f69ba5a0b0a4ef0f5bc521c4c1c21134775b10701  lib/core/services/ws_client.dart
181963feace6ce264f792257ae22c943753f5dbb3040287d7f58224f3d3ce532  test/ng_native_client_context_test.dart
438ef2221463f07d33c88900c3be08d67322974919906eb7971964fc0bb9ae0b  test/received_scope_outcome_export_test.dart
f7203b06ddc332be77cf20e00dec8b16ba33a9f7c6524e2d0a97e6509182f465  test/normal_gateway_persisted_turn_wire_test.dart
cde4b04ef8ae1598483fc95acc2be6ac9dc3a533e875520c97debab8a34614af  test/prepared_image_recovery_test.dart
bc83b5ac136aec693c1a246549ecef9c160b89ffb4cd27a676dd03e0dff3d041  build/native-client-context-repair/final-bytes-base-native.jsonl
77244658369e1e45c89a8a5170efab6a893f87b9d1a30f7319e950a90c6823f7  build/native-client-context-repair/final-native.jsonl
94a432556a04f5d2ec5314f9a7fdcefaa582ca5a542bca29d9edab0cfa656373  build/native-client-context-repair/final-bytes-base-regressions.jsonl
bb6f75106c35ecb29afe23b87c7e29921d134dc195e5d71c10f7358a4dfa5b48  build/native-client-context-repair/final-regressions.jsonl
74f370653e6fbd5368c87f68ec8f6ae509779147c98490f37b8035ff2c491cf1  build/native-client-context-repair/final-bytes-base-viewer.jsonl
64b365f914ffe6fe8e21109a8c0b666a8c1667f66b0a900686d94181d86842b6  build/native-client-context-repair/final-viewer.jsonl
c3927c25baeb1b06a63cf2075719ca9235583c1c2ca1bba78d5acd103ea81378  build/native-client-context-repair/final-sse-selected.jsonl
925fc99d33bdb416a3f0c6ab2a9158b9a40f46ebe7c36b77799af1c9444d00d3  build/native-client-context-repair/final-analyze.stdout
```
