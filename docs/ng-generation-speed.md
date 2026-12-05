# Measured generation-rate status

## Status and limitation

**Implemented: a default-visible, coloured last-measured API-response rate beside Context, with jointly expanded weighted session/per-model averages. Genuine live/current streaming TPS is not implemented.** The header deliberately says `Last … tok/s`; it must not be presented as live inference speed or as completion of the unrestricted “current TPS” request.

Producer commit: **`6dcc8d3f59ad07edb12229a07d7d5a6bfc842e45`**, on `feat/ares-generation-speed` in `/Volumes/Storage/Hermes/workspace/hermes-ares-generation-speed`, based on `838c44a941ce2cbbfb93cb51265d9e40d0e4e585`. No push/publication or installed-runtime change was made.

The Android runtime archive/catalog remains pinned to **838c44a9**. Existing APK/native build artifacts do **not** contain the producer change. A parent-owned runtime archive/provenance refresh and fresh verification are required before claiming this feature works in a shipped/local-phone artifact. No Kotlin/JNI/C++/ABI/build/emulator work was performed here.

## Client behaviour

- The shared context header retains the full-width track and its 16px edges. The new numeric label is right-aligned in the header, not beside/narrowing the gauge. Composer padding/layout is unchanged by the metrics feature.
- Bands: red below 5; orange from 5 to below 15; green from 15 to below 40; blue at 40 or above. Tooltips/semantics include the band name and timing provenance; colour is not the only signal. Missing measurement is a neutral `— tok/s`, not zero. A provider-confirmed zero output over valid elapsed time is a real zero.
- The existing context toggle opens **both** context categories and throughput details. `Session avg` and provider/model rows use total measured output tokens divided by total measured duration, never an arithmetic mean of rates. Expansion remains view state across usage updates.
- Snapshots are consumed from public, authenticated gateway events by a separate display-only inherited boundary. It does not change the controller, owner adapter, send/admission/finality/replay engine, usage parser or shared wire fixtures.
- An optional one-shot `session.stats` read is made only when the real server advertises `generation_speed_stats: true`. Old/REST-only servers remain unknown, with no speculative new RPC. Existing rolling `avg_tps` is **not** reused or relabelled; the older optional diagnostic remains separate.
- Cumulative snapshots replace earlier snapshots only at a newer persisted revision. Controller/visit generation, stored/runtime alias mapping, socket, profile and account-mutation epoch fence observations and late reads. Disposal cancels subscriptions. There is no metrics timer or process-global text/session cache. A transaction leaves the old view unknown until an authoritative owner/gateway binding re-establishes its scope.

Owned production edits are `lib/core/widgets/composer_context_status.dart`, new `lib/core/composer/generation_speed.dart`, `lib/core/widgets/generation_speed.dart`, `lib/nextgen/ui/generation_speed_scope.dart`, and the non-layout outer wrapper/import in `chat_view.dart`. Reserved controller/adapter/core-preparation files were not edited.

## Producer and timing provenance

The optional fork captures the actual returned response identity and monotonic elapsed API/middleware-boundary duration in `agent/turn_api_call.py`. `agent/turn_usage.py` consumes the response once, using canonical **provider-reported output** tokens only. Missing output usage is not a fabricated zero. It never tokenizes text, counts chunks/characters/words, or makes a model/network request to estimate tokens.

Lifetime numeric snapshots are queued through the existing usage-delta persistence into an additive `generation_speed TEXT` session column; worker receipts carry the same optional field. Model replacement/reopen hydrates the existing row before adding new measured calls. Provider/model attribution uses response-reported serving identifiers when available, otherwise the actual request route, not a later selector. Snapshots retain all measured calls beyond ten and up to 256 distinct routes. No prompt, credential or private tool data is stored.

The existing canonical usage/completion/status projections and embedded usage ticker transport this additive field. Strict Python models and generated TypeScript/OpenRPC contracts describe it. Other clients can ignore it. The old rolling `avg_tps` and its deque remain unchanged.

**Meaning:** output tokens / completed API-response elapsed time. This includes prompt processing, network/SDK/middleware overhead and waits inside that boundary; time between calls is excluded. It is not a hardware decode benchmark. Historical calls without timing, MoA fan-out and paths outside the instrumented loop cannot be reconstructed; the UI explicitly labels coverage `measured calls` and warns that earlier/unsupported calls may be absent.

### Actual phone route and missing live dependency

The Ares Python route was traced, not assumed:

1. `android/local-runtime-android/src/main/python/ares_local_runtime/runtime_service.py` starts `LocalLlamaHttpServer`, configures the custom loopback provider with zero CLI tools, imports `hermes_cli.web_server`, and wraps its app with `MobileHermesAsgiApp`.
2. `mobile_asgi.py` authenticates/tickets and forwards `/api/ws` to the upstream Hermes handler; it does not itself count generated tokens.
3. `local_llama_server.py` reads actual `step['completion_tokens']` from `backend.next_delta()`, but its current OpenAI-compatible SSE emits usage only on the **terminal** chunk. Nonterminal text chunks do not carry token usage to the Hermes observer.
4. The fork's response accounting seam consequently has trustworthy token counts only after the response completes.

A true live implementation needs an additive **pure-Python numeric stream observation bridge** from those cumulative native step counts/timings through the OpenAI stream handler and existing scoped usage transport, with call identity, monotonic ordering, cancellation and ownership fencing. No new native ABI is demonstrated as necessary, but that bridge is **not implemented or verified here**. Receiving text chunks must not be substituted for it. Completion-only measurements are intentionally labelled `Last` until that work exists.

## Verification

Ares starting base: `8719439688b47d8148d7e5dfe06a7cc3014cf1eb`.
The approved keyboard commit `114315ff474f02c7e6c19b5b01361794a367871c` was adopted without conflicts as **`7c3ff0709880308d39ba43ecac25732875009657`** before the final proof. The metrics commit should be cherry-picked independently by the parent, which already owns the keyboard change. No error-bar callback or later project-repair changes were adopted/edited.

### Final frozen client proof

Exact selected paths: [`ng-generation-speed-test-manifest.json`](ng-generation-speed-test-manifest.json). Raw output directory: `/Users/sam.russell/.hermes/cache/scratch/generation-speed-proof/`.

| Batch | Complete files | Visible pass | Hidden pass | Errors | Skips | Unfinished | Actual exit |
|---|---:|---:|---:|---:|---:|---:|---:|
| Full keyboard matrix, after TPS UI | 2 | **166** | 2 | **0** | 0 | 0 | 0 |
| New feature | 4 | **15** | 6 | **0** | 0 | 0 | 0 |
| Relevant 1 | 40 | 417 | 40 | 52 | 0 | 0 | 1 |
| Relevant 2 | 40 | 503 | 42 | 42 | 0 | 0 | 1 |
| Relevant 3 | 33 | 438 | 33 | 73 | 0 | 0 | 1 |

All batches have an actual terminal `done` event; none is a partial stream. Across 119 full files this is **1539 visible successes, 123 hidden successes, 167 errors, zero skips/unfinished**. This is **not** a green full suite. The complete 29 initially failing files were rerun, unfiltered, against the keyboard-dependent base production source. The remaining **167 exact `(file, test name)` failed keys match that base**, with no introduced/resolved keys. They remain enabled. The intentional expanded-throughput section required refreshing only the context-spacing golden; all track/inset/RTL/2x assertions remain intact.

After the broad run, two **test-only** assertions were strengthened: unequal durations now discriminate weighted totals from mean TPS, and the loopback test performs/validates actual `session.resume` rather than assigning a runtime ID. The complete four feature files were rerun at their final bytes: **15 visible + 6 hidden successes, zero errors/skips/unfinished, terminal success, exit 0**. The same final files fail on base production. No production source changed after the broad freeze. Final whole-project `flutter analyze --no-pub --fatal-infos`: **exit 0, no issues**.

The new tests cover parsing/missing/invalid timing, real observed zero, band boundaries, weighted totals, session/model attribution, replay/stale snapshots, A→B→A late reads, authoritative aliases, account mutation/disposal, joint expansion/state retention, light/dark, large rates/long model names and 320px/2x layout. The HTTP/WebSocket native-widget test consumes the exact Python producer capture and validates real connection/resume plus scoped usage events; it does not override `gateway.call`/`onSent`. Counters are explicitly **synthetic protocol-fixture inputs, not real inference**.

Commands actually used:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/generation_speed_proof.py

# The runner executes these exact forms, with the manifest split into 40/40/33 relevant files:
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/nextgen_parallel_keyboard_test.dart test/classic_parallel_keyboard_test.dart

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 test/generation_speed_test.dart test/generation_speed_widget_test.dart test/generation_speed_loopback_test.dart test/generation_speed_scope_test.dart --reporter json

env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter analyze --no-pub --fatal-infos
```

The earlier `proc_1c044fd59820` run was interrupted with SIGTERM / actual exit **-15** and is **INCOMPLETE**, not an accepted layout failure or pass. Its raw files remain in `generation-speed-proof-interrupted`; the bounded complete reruns above supersede it. The golden's old/new mismatch feedback remains in `generation-speed-golden-failures`. No production source edits occurred during an accepted proof.

### Python / cross-language evidence

The project-local fork venv ran the canonical runner: **162 passed, zero failed, 11 full files, exit 0**. This includes the 14 new producer/API-seam/SQLite/contract tests, queued usage contracts, generated contracts, canonical wire contracts and schema parity/init tests. Exact command is in the fork's `website/docs/developer-guide/generation-speed.md`; raw log is `/Users/sam.russell/.hermes/cache/scratch/generation-speed-python-final.log`. Final new producer tests fail on the original fork base because the feature module is absent.

`env -u PYTHONPATH .venv/bin/python -m scripts.capture_generation_speed_fixture` exited 0 and its actual serialized output matched `test/fixtures/generation_speed_producer.json`. This is a serialization/host-integration capture with labelled fixture counters, not a model speed benchmark. No physical-device/native inference was run.

### Artifacts

- [`ng-generation-speed-evidence.json`](ng-generation-speed-evidence.json): actual exits, terminal events, visible/hidden/skipped/error accounting and every retained base-failure key.
- [`ng-generation-speed-source-test-sha256.json`](ng-generation-speed-source-test-sha256.json): final 594 source/test/golden input hashes. The broad frozen run's original hashes remain in the raw directory; only the two explicitly supplemented test files differ.
- [`ng-generation-speed-producer-sha256.json`](ng-generation-speed-producer-sha256.json): exact producer file hashes and capture match.
- Actual Flutter renders: [`fixture-light.png`](generation-speed-images/fixture-light.png), [`fixture-dark.png`](generation-speed-images/fixture-dark.png). Both are explicitly labelled fixture values; Geist was loaded for legible text and dark captures have an opaque background. Visual inspection found readable rates/rows and no clipping. Flutter test icon glyphs are not a physical-device icon/font proof.

No full-suite/APK readiness, live TPS, native packaging, publication or installed-runtime deployment is claimed.
