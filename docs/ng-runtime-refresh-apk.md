# Embedded runtime refresh to aade03df + localdebug APK smoke (emulator only)

> **Superseded pin.** The current pin is fork `de9a4a49` — see [§2](#2-de9a4a49-refresh-standalone-generation-speed-and-context-labels-current-pin), which fixes the two FAIL rows below (Current never shown; averages not hydrated after cold restart) and the raw context-category keys. The aade03df record below is kept unchanged as history.

Scope: experimental Android ARM64 local-debug lane (`com.hermesagent.ares.localdebug`, label **Ares Local Test**). Emulator evidence only — **no physical-phone verification**. Fork remains unpublished; no push/tag/release.

## Result summary

| Gate | Result |
|---|---|
| Runtime archive rebuilt from `aade03df06f1d2310f51ef0c2e03d797e0d92ff1` | PASS, deterministic (two runs byte-identical) |
| Tooling reproduces old pin `838c44a9` byte-exactly (`7c9a2aef…`) | PASS |
| Python tests | 28/28 OK |
| Flutter tests (3 files) | exit 0, terminal done success; 28 visible pass, 3 hidden, 0 skip/error/unfinished |
| `flutter analyze --no-pub --fatal-infos` | exit 0, No issues |
| Debug APK build | exit 0 |
| Badging / apksigner / zipalign 16 KB / ELF 16 KB / archive sha / no GGUF | PASS |
| Emulator: NextGen-only, local runtime, chat reply, Last tok/s, session avg + per-model, Stop | PASS |
| Emulator: **Current … tok/s during generation** | **FAIL — never displayed** (root cause below) |
| Emulator: session averages after cold restart | **FAIL — persisted server-side but not displayed** (same root cause) |

## Runtime archive

Producer: `/Volumes/Storage/Hermes/workspace/hermes-ares-generation-speed` (read-only), branch `feat/ares-generation-speed`, `aade03df06f1d2310f51ef0c2e03d797e0d92ff1`, directly atop pinned `838c44a941ce2cbbfb93cb51265d9e40d0e4e585` (`6dcc8d3f` completed-rate persistence, `aade03df` live native counter bridge). aade03df is **not** on `mobile-runtime/android-portability`, so lock/catalog/notice now record branch `feat/ares-generation-speed`.

Commands (from this worktree; outputs under ignored `build/runtime-refresh/`):

```sh
git -C $PRODUCER archive --format=tar <commit> | tar -x -C build/runtime-refresh/src-<commit>
env -u PYTHONPATH python3.14 -m tools.local_runtime.probe_lock bundle-hermes-worktree \
  --source-dir build/runtime-refresh/src-<commit> \
  --output-archive build/runtime-refresh/<run>/hermes-mobile-runtime.tgz \
  --manifest-out build/runtime-refresh/<run>/hermes-mobile-runtime.manifest.json \
  --commit <commit> --branch <branch>
python3 build/runtime-refresh/gzip_header_mtime.py <archive> <mtime>   # rewrite 4-byte gzip MTIME only
```

Gzip-header quirk: `tarfile.open(..., "w:gz")` embeds the output **filename** (FNAME) and the **current time** (MTIME) in the gzip header, so successive runs differ even when the tar payload is identical. Proof of tooling equivalence:

- 838c44a9 rebuild: inner (uncompressed) tar SHA-256 `284dd5ac2cf88a1dce71b30f54e917e2969f01abaa58601c4f1961c28e2cd4d0` identical to the pinned archive; written under the name `hermes-mobile-runtime.tgz` and with MTIME set to the original's `1796380333`, the archive is byte-identical to the pinned `7c9a2aef4a8740230b35e9b8d5b580a5331669877e5e129c0d11ed2ff68e5a8f` (15963862 bytes).
- aade03df: named `hermes-mobile-runtime.tgz`, MTIME normalized to `0`; two independent runs identical.

New pin:

| Field | Value |
|---|---|
| fork_commit | `aade03df06f1d2310f51ef0c2e03d797e0d92ff1` |
| fork_branch | `feat/ares-generation-speed` |
| archive_bytes | `15969250` |
| archive_sha256 | `a9d422c0f34cb3bf2b410be0e78365af6462c3fc45cba540deb2e955b4fe8c2c` |
| file_count | `3376` (838c44a9: 3374; added `agent/generation_live.py`, `agent/generation_speed.py`) |
| inner tar sha256 | `adcf46f6ccf500fa835416d5fb60118588c47cb3de216d1e60b62aa819152ed1` |

Every file changed 838c44a9→aade03df under the runtime package filter is in the archive with byte-identical content; excluded changes are non-runtime (`apps/shared` TS/OpenRPC contract, `scripts/`, `tests/`, `website/`).

Because the shared read-only cache (`ares-mobile-native-wheels/build/local-runtime`) cannot hold the new archive, a refresh cache was assembled in ignored `build/runtime-refresh/cache/` (copies of the three locked wheels and the locked JNI plus the new archive). The preparer re-verifies all of them against the lock. Note: `prepare_local_runtime_inputs.py --hermes-repo` calls `bundle_hermes_worktree(worktree_dir=..., manifest_out=...)`, which does not match that function's signature (`source_dir`, `output_archive`, `commit`, `branch`); that fallback is broken and was not used/changed here.

Unchanged: llama JNI (`b40adfcb…`, packaged stripped `1123835f…` = preflight), native wheels, dependency versions, app ID, model pin (Qwen3 0.6B Q8_0 rev `23749fef…`, sha `9465e63a…`), signing.

## Tests

Source-hash freeze (tracked + untracked-unignored files, 2494): before tests `108dd654…`, after tests `84b03c89…`. The only differences are `docs/local-runtime/debug-integration.md` and `docs/ng-generation-speed.md`, which were edited (docs only) while the Flutter run was in progress. Before/after the APK build: `84b03c89…` unchanged.

- `env -u PYTHONPATH python3.14 -m unittest discover -s python_tests -v` → exit 0, **28 tests OK** (incl. `test_live_generation_speed`, `test_local_llama_server`, `test_ares_local_runtime` committed-lock validation, probe_lock tests).
- Flutter attempt 1 → **INCOMPLETE, not a result**: exit 1, zero JSON events, stderr `Error: cannot run without a dependency on either "package:flutter_test" or "package:test"`. Cause: fresh worktree had no `.dart_tool/package_config.json`. Fixed with `env -u PYTHONPATH python3 …/ares-flutter-slots.py -- flutter pub get --offline --enforce-lockfile` (exit 0, no tracked change).
- Flutter attempt 2: `env -u PYTHONPATH python3 …/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/local_runtime_integration_test.dart test/generation_live_test.dart test/generation_live_scope_test.dart` → **exit 0**, terminal `done` success=true, **28 visible passed, 3 hidden, 0 skipped, 0 failed/error, 0 error events, 0 unfinished**.
- `… flutter analyze --no-pub --fatal-infos` → exit 0, `No issues found!`.

## APK

Build, preflight-identical environment except the cache path:

```sh
JAVA_HOME=/Volumes/Storage/Hermes/gradle-home/jdks/eclipse_adoptium-25-aarch64-os_x.2/jdk-25.0.3+9/Contents/Home \
GRADLE_USER_HOME=/Volumes/Storage/Hermes/gradle-home ARES_LOCAL_RUNTIME=true \
ARES_LOCAL_RUNTIME_CACHE=$PWD/build/runtime-refresh/cache \
GRADLE_OPTS="-Dorg.gradle.workers.max=2 -Dorg.gradle.parallel=false -Dorg.gradle.jvmargs=-Xmx2048m" \
JAVA_TOOL_OPTIONS=-XX:ActiveProcessorCount=2 CMAKE_BUILD_PARALLEL_LEVEL=2 \
env -u PYTHONPATH python3 …/ares-flutter-slots.py -- flutter build apk --debug --no-pub \
  --target-platform android-arm64 --dart-define=ARES_LOCAL_RUNTIME=true
```

exit 0; assembleDebug 88.7 s. Built from tree = commit `13ad36977e5e946bb9873488169b3f604de54e66`.

- Candidate: `build/apk-candidate/ares-13ad3697-localdebug.apk` (not committed)
- **229656097 bytes**, SHA-256 **`a51c979d426eabb37997834ab03b66dfee6bdf35a842f590b0e47c6fe1da3e04`**
- aapt: package `com.hermesagent.ares.localdebug`, versionCode 5005 / `5.0.5-local-debug`, label `Ares Local Test`, debuggable, launchable `com.hermesagent.hermes_android.MainActivity`, native-code `arm64-v8a` only; lib set identical to the preflight APK.
- apksigner: Verifies (v2), Android Debug cert SHA-256 `2e1c94446d3c1d33f843ca3b5425c6dfd1383bbd5fc3408d0c3039278715eff7`. (First invocation failed with "Unable to locate a Java Runtime" because JAVA_HOME was unset; rerun with the preflight JDK exit 0.)
- `zipalign -c -P 16 -v 4` → exit 0, Verification successful.
- ELF audit incl. nested Chaquopy `.imy`: 87 ELF objects, 0 below 16 KB PT_LOAD alignment.
- `assets/local-runtime/hermes-mobile-runtime.tgz`: Stored (uncompressed in zip), 15969250 bytes, SHA-256 `a9d422c0…` = lock. Packaged manifest commit aade03df.
- GGUF entries: 0.

## Emulator smoke (emulator-5580 only)

Device: `emulator-5580` = AVD `MedScriptAudit35` (sdk_gphone64_arm64, API 35, 2.41 GiB RAM). **This AVD was concurrently in use by another project's session** (`com.samrusselltech.medscript` was top-resumed before launch and again during the run). My first Send tap (≈15:10) landed while that app/Chrome was foreground: the Ares prompt was not sent, and the tap went to the other session's foreground UI (Chrome welcome screen, then the MedScript Settings screen with "Microsoft sign-in cancelled" were captured just after). All later inputs went through a guard that refuses input unless Ares is top-resumed. Nothing else about other packages was changed.

- `adb install -r` → Success; installed `base.apk` SHA-256 = candidate. The GGUF was already in app data from the earlier install (639446688 bytes; on-device `sha256sum` = `9465e63a…`), so no push was needed.
- Launch → auto-start Local Hermes → NextGen home (Ares header, New chat / Open a chat, Recent). No Classic chooser; Settings has no interface switch. On-device extraction `files/local-hermes/snapshots/aade03df…/source/agent/generation_live.py` present; bundle manifest sha `a9d422c0…`. Local Hermes page: `aade03df (feat/ares-generation-speed, local fork)`, upstream `13bed071`, 2048 tokens.
- Foreground-only lifecycle: while Ares was backgrounded by the other session the runtime went to Stopped and `:local_hermes` was frozen by ActivityManager (`freezing 24799 …:local_hermes` 15:08:05; only the main process was unfrozen at 15:10:11). The chat then showed "Reconnecting… Connection refused … :40265" indefinitely; chat **Retry did not recover**. Settings → Local Hermes → **Use this device** restarted and rebound (≈30 s). Not fixed here (app lifecycle, out of scope).
- Context row bounds `[50,1912][1030,2040]` on a 1080-px-wide screen (with the keyboard up: `[50,1092][1030,1220]`). It spans the composer width with 50 px margins; in the expanded view the progress bar spans the card width.

Turns (new chat `20261205_151604_1a264d`; values from UI semantics + DB):

| Turn | Prompt | Output | During generation (right label) | After |
|---|---|---|---|---|
| 1 | Write eight short lines about the sea. | `MEDIA:/media/sea-eight-lines.md` (model followed the client's file-delivery guidance; 8 tokens; 999 input) | `— tok/s · Not reported` (grey) | **`Last 0.4 tok/s · Very slow`**, red |
| 2 | Count from 1 to 60 in words… | "1. one … 6. six" (23 tokens) | `Last 0.4 tok/s` (previous) | **`Last 1.1 tok/s · Very slow`**, red |
| 3 | Lighthouse story ≥150 words | 130 tokens, 1251 input, API latency 119.7 s; first chunk ≈15:22:46–51, completion 15:23:35 (≈45 s decode ≈ 2.9 tok/s decode-only) | **`Last 1.1 tok/s`, red, the entire turn** — 30 UI dumps + 118.8 s full-frame screen recording; **no frame shows Current** | **`Last 1.1 tok/s · Very slow`**, red (130/119.7 s) |

Expanded context after turn 3: `Session avg · 1.0 tok/s`; `custom / qwen3-0.6b-q8_0 · 1.0 tok/s`; `3 measured calls · 161 output tokens · 161.0s API time…`; `Last completed response; not live…`. The percentage was green at 49%/56% and orange-brown at 67%. The category rows render raw keys `gateway.context.category.system_prompt 967` / `gateway.context.category.conversation 625` (localisation gap, pre-existing UI, not changed).

Cold restart (`am force-stop com.hermesagent.ares.localdebug`, both PIDs gone, relaunch): transcript fully restored (all three turns). **Session averages not displayed**: the label shows `— tok/s · Not reported`, and the expanded view shows `Session avg · — tok/s` and "Measured speed not reported by this server." Server-side they **are** persisted: `sessions.generation_speed` = `{"revision":3,"models":[{"provider":"custom","model":"qwen3-0.6b-q8_0","output_tokens":161,"duration_s":160.993,"calls":3}],"latest":{"output_tokens":130,"duration_s":119.72,…}}`.

Settings → Local Hermes → **Stop Local Hermes**: status Stopped, button changes to Start Local Hermes; the bound dashboard port 39269 now refuses connections (`nc: connect: Connection refused`). The remaining UID-10224 listener (44481) belongs to the main app process (Dart VM service of the debug build: "missing or invalid authentication code"), not the runtime. Final state: package force-stopped.

Logcat (uid 10224 since install, `build/apk-smoke/logcat-since-install.txt`): no FATAL or crash. E-level lines: 124 `AresLlamaJNI` model-load progress dots; 69 `libsigchain` lines (two "Setting SIGSEGV to SIG_DFL" reports with stacks from `_posixsubprocess` fork in the Python runtime); 3 `FrameTracker` IME-animation timeouts; 4 `audit` rate-limit lines. Python `errors.log`: `agent.relay_runtime: Hermes Relay runtime initialization failed` (WARNING).

## Root cause: Current never appears on device (and averages are not hydrated after restart)

1. The embedded runtime serves the **standalone dashboard**. `web.app.state.session_authority` is only assigned when the gateway runner hosts the web app (`gateway/run_api.py:111`), so `tui_gateway/ws.py::_authority_connection` returns `None` and `/api/ws` uses legacy `server.dispatch`. Device `agent.log` confirms the legacy prompt path: `tui_gateway.server: tui prompt accepted … agent_session_id=20261205_151604_1a264d` … `tui turn finished … duration=120.5s` (not `gateway/run_turn_runner.TurnRunner`).
2. `tui_gateway/ws.py:668` adds `generation_speed_stats` / `generation_speed_live` to `gateway.ready` **only if `authority_connection is not None`**.
3. Ares `lib/nextgen/ui/generation_speed_scope.dart` makes the binding `session.stats` read (with `generation_live`) only when `generation_speed_stats == true`, and sets `_liveReady` only when `generation_speed_live == true` and that read returns a live watermark. Otherwise every update goes through `accept(raw, allowLive: false)`, which drops `live`. Completed snapshots still arrive in `message.complete` usage, so **Last works but Current cannot**. The same missing binding read means nothing hydrates persisted averages after a cold start until the next completed call.
4. The producer side otherwise looks wired: the phone `local_llama_server.py` (packaged, verified in `app.imy`) emits `ares_generation` from the JNI's per-step `completion_tokens`, and the legacy ticker (`tui_gateway/server.py::_start_usage_ticker` → `_get_usage` → `status_bar_extras` → `snapshot_for` → `live_snapshot`) would carry `generation_speed.live` in `session.usage`. aade03df also installs `_generation_live_callback` only in `gateway/run_turn_runner.py` (authority path). The producer's `scripts/probe_generation_live_wire.py` / `capture_live_generation_fixture.py` set that callback directly on a seeded session and therefore did not exercise this standalone-dashboard path.

This was established from code and device logs; the `gateway.ready` frame was not captured on the wire (it lives inside the app's authenticated loopback socket, and no credential was extracted). It is not a packaging defect. Possible fixes, neither in scope here: (a) Hermes fork — advertise the generation-speed capabilities and serve `session.stats` with a live watermark on the legacy/standalone WS path (or give the embedded dashboard a session authority); (b) Ares client — accept live observations and hydrate averages on servers without the authority capability. No fix was applied.

## Evidence (ignored build outputs, not committed)

`build/apk-refresh-evidence/` (prepare/pub-get/test JSON/analyze/build/badging/signature/zipalign/ELF logs, source-hash JSONs), `build/runtime-refresh/` (sources, both 838/aade runs, cache, gzip helper), `build/apk-candidate/` (APK, `.sha256`, `receipt.json`), `build/apk-smoke/` (all screenshots/UI XML, stream captures, `turn3.mp4`, DB copies, device logs, logcat). Committed screenshots: `docs/apk-smoke/` (downscaled).

## 2. de9a4a49 refresh: standalone generation speed and context labels (current pin)

Emulator evidence only (`emulator-5580`, shared AVD) — **no physical-phone verification**. Nothing pushed, tagged or published.

### Result summary

| Gate | Result |
|---|---|
| Hermes fork commit `de9a4a4936e3b32d5c32757630347ad2d8db3359` (one commit atop `aade03df`) | done |
| Fork RED→GREEN `tests/tui_gateway/test_standalone_generation_speed.py` | RED 3/3 failed on aade03df; GREEN 3/3 |
| Fork selection (generation speed/live, usage contracts, tui_gateway contracts, canonical wire, ws, protocol, dashboard ws auth, tui_gateway server; 19 files) | 645 passed, 0 failed |
| Fork full `tests/tui_gateway/` (446 files) | 3472 passed, 14 skipped, 12 failed — the identical 12 also fail on untouched aade03df (profile-list caches ×3 files, history guards); 0 new |
| Ares bundler RED→GREEN (`test_bundle_hermes_worktree_ships_core_locale_catalogs`) | RED (archive held only `run_agent.py`); GREEN |
| Ares wire RED→GREEN (`python_tests/test_standalone_runtime_wire.py`, real phone stack, synthetic backend) | RED on aade03df source (ready flags `None`, `session.stats` −32601) and with old bundler (`'gateway.context.category.system_prompt' != 'System prompt'`); GREEN 6/6 on de9a4a49 |
| Ares Python suite | 35/35 OK with `ARES_HERMES_SOURCE`/`ARES_HERMES_PYTHON` set (0 skipped); without them 29 pass + 6 skipped (skip ≠ pass) |
| Flutter (7 files: `local_runtime_integration_test` + `generation_live*` + `generation_speed*`) | exit 0, terminal done success, 43 visible pass, 9 hidden, 0 skip/fail/error, 0 unfinished |
| `flutter analyze --no-pub --fatal-infos` | exit 0, No issues |
| Deterministic archive (two runs, gzip MTIME 0) | byte-identical |
| Debug APK + badging/apksigner/zipalign 16 KB/ELF 16 KB/archive sha/no GGUF | PASS |
| Emulator: **Current … tok/s during generation** | **PASS** (red, `Current 0.0` → `0.7 tok/s`) |
| Emulator: `Last` after; expanded context translated labels, session avg, per-model row | **PASS** |
| Emulator: force-stop + cold restart shows persisted averages | **PASS** |

### Root causes and fixes

1. **Current / restart hydration (Hermes fork `de9a4a49`).** On the standalone dashboard (no session authority) the legacy dispatcher had no `session.stats` and `gateway.ready` omitted `generation_speed_stats`/`generation_speed_live`, so `NgGenerationSpeedBoundary` never made its binding read: live observations were dropped (`allowLive: false`) and nothing hydrated averages after a cold start. Fix: `tui_gateway/methods_session_stats.py` adds a legacy `session.stats` scoped to sessions **attached to the calling transport** (foreign/detached → the same `4001 session not found` as an unknown id); it returns `session.usage` plus `generation_speed` from the resident agent, else the persisted session row, and with `generation_live: true` always a `live` observation or idle watermark. `ws.py` advertises both flags on the legacy path only when that method is registered; `session_authority` is **not** advertised. Live frames needed no producer change: the legacy turn's usage ticker (`prompt_turn._start_usage_ticker → _get_usage → status_bar_extras → snapshot_for → live_snapshot`) already carries `generation_speed.live` from `observe_chunk` on the phone server's `ares_generation` SSE extension (proved on the aade03df source by the wire driver: sample `output_tokens: 4` before `message.complete`). Contract (`SessionStatsLegacyParams/Result`) regenerated with `scripts/gen_gateway_contracts.py`.
2. **Raw `gateway.context.category.*` labels (Ares bundler).** `agent.i18n.t()` reads `<source>/locales/<lang>.yaml`; `probe_lock.bundle_hermes_worktree` only walked Python package directories, so the archive had no `locales/` and every server-rendered label fell back to its key. Fix: bundle core-surface catalogs `locales/<lang>.yaml` (17 files); TUI/desktop surfaces (`*.tui.yaml`, `_keys.*.json`) and nested files stay out. Consequence: the bundler no longer reproduces the 838c44a9/aade03df archives byte-exactly (those archives lack locales by construction).
3. **Client:** no Dart change. `generation_speed_loopback_test` already drives a ready frame with exactly `{generation_speed_stats, generation_speed_live}` and no `session_authority` over real HTTP/WS and renders `Current …`; `lib/nextgen/ui/generation_speed_scope.dart` untouched.

### Runtime archive

`git archive de9a4a49 | tar -x` → `probe_lock bundle-hermes-worktree --commit de9a4a49… --branch feat/ares-generation-speed` → `gzip_header_mtime.py <archive> 0` (same tooling as §1). Runs `de9a-r1`/`de9a-r2` byte-identical.

| Field | Value |
|---|---|
| fork_commit | `de9a4a4936e3b32d5c32757630347ad2d8db3359` |
| archive_bytes | `17551102` |
| archive_sha256 | `8994e1c8574d66a988e904db58244e427d41220b8899ca3c3440cc7f5ff88a9a` |
| file_count | `3394` (aade03df: 3376; +17 `locales/<lang>.yaml`, +`tui_gateway/methods_session_stats.py`) |
| inner tar sha256 | `6fddb71033f5aebbda5b8d04f840c3afa87de63a31af26a797b21aede2a3bf1b` |
| changed vs aade03df | `agent/generation_speed.py`, `tui_gateway/contracts/sessions.py`, `tui_gateway/methods_session.py`, `tui_gateway/ws.py`; none removed |

(`--manifest-out` records the pre-MTIME-rewrite sha; the build-output manifests were corrected to the final sha.) Lock, `LocalRuntimeCatalog.kt` (`HERMES_FORK_COMMIT/SHORT`), notice, `debug-integration.md` and `local_runtime_integration_test.dart` updated. JNI, wheels, model pin, dependencies, app ID and signing unchanged.

### APK

Same command/environment as §1 (from commit `b335fe76`). Two packaging notes: (a) the preparer searches its previous staged output first, so the stale aade03df archive in ignored `build/local-runtime/staged/assets/local-runtime/` made `prepareLocalRuntimeInputs` fail closed (`Size mismatch … expected 17551102 bytes, got 15969250`, build exit 1) — removed that staged copy only; (b) the next incremental package left 16038394 unreferenced bytes (the replaced entry); removed ignored `build/app/outputs/apk` + `intermediates/incremental/packageDebug` and rebuilt (69138 unreferenced bytes, same as the 13ad3697 APK).

- Candidate: `build/apk-candidate/ares-b335fe76-localdebug.apk` (not committed): **231238041 bytes**, SHA-256 **`606dd6f999cc8338ff8069f9d782dd523cba1685450ae4956900a564ba0ba272`**
- aapt: `com.hermesagent.ares.localdebug`, 5005 / `5.0.5-local-debug`, label `Ares Local Test`, native-code `arm64-v8a`.
- apksigner (JAVA_HOME = preflight JDK): exit 0, Verifies (v2), cert SHA-256 `2e1c94446d3c1d33f843ca3b5425c6dfd1383bbd5fc3408d0c3039278715eff7`.
- `zipalign -c -P 16 -v 4`: exit 0, Verification successful. ELF incl. nested `.imy`: 87 objects, 0 below 16 KB.
- `assets/local-runtime/hermes-mobile-runtime.tgz`: Stored, 17551102 bytes, SHA-256 `8994e1c8…` = lock; packaged manifest commit `de9a4a49…`, file_count 3394. GGUF entries: 0. Size delta vs 13ad3697 APK: +1581944 bytes (archive + notice).

### Emulator (emulator-5580, shared AVD)

All input went through a guard that re-reads `dumpsys activity activities` and refuses unless `com.hermesagent.ares.localdebug` is top-resumed. `com.samrusselltech.medscript` (another session) was top-resumed before launch and took the foreground once mid-run (16:16); I stopped all input, waited ~5 min watching read-only, then brought Ares back with `am start` on its own component (no input to the other app). As in §1, backgrounding stopped the runtime ("Reconnecting… Connection refused … :43128"); Settings → Connections & models → Local Hermes → **Use this device** restarted it (lifecycle, out of scope).

- `adb install -r` → Success; installed `base.apk` SHA-256 = candidate. Existing on-device GGUF reused (`files/local-models/Qwen3-0.6B-Q8_0.gguf`, 639446688 bytes); no push.
- Snapshot `files/local-hermes/snapshots/de9a4a49…/source/` with `.verified_sha256` = `8994e1c8…`, `locales/en.yaml` (263041 bytes) and `tui_gateway/methods_session_stats.py` present. Local Hermes page: `de9a4a49 (feat/ares-generation-speed, local fork)`, upstream `13bed071`, 2048 tokens.

Turns (values from UI semantics/screenshots + device `agent.log`):

| Turn | Prompt / server | During generation | After |
|---|---|---|---|
| 1 (new chat `20261205_160513_dcdf43`) | lighthouse story; `in=1006 out=85 latency=33.4s` | `— tok/s · Not reported` in every sample (uiautomator ~5 s cadence); f008 at 34.3 s still "reflecting…" with no text — the decode window before completion at ~35 s was too short to sample. **Not counted as a pass or a fail.** | `Last 2.6 tok/s · Very slow` |
| 2 (same chat) | storm continuation; `in=1191 out=75 latency=156.9s` | `Last 2.6` → **`— tok/s`** at turn start (client accepted the new live observation, no sample yet); screencaps 0.9 s + 150 s screenrecord ended at ~16:13:56 while still "waiting on qwen3… 60s"; decode ran after capture. Not counted. | `Last 0.5 tok/s` |
| 3 (new chat `20261205_162136_24880a`) | 40 animals; call #1 `out=256` `finish_reason=length` 16:21:37→16:27:17; continuation `in=1307 out=215 latency=160.8s`; turn 501.1 s | 674 screencaps (~0.7 s) + 3 screenrecord segments. Context row: t 5.7–90.5 s `~47% — tok/s` (grey); **91.0 s `Current 0.0 tok/s` (red)**, 93.1 s `0.1`, 102.9 s `0.2`, 111.7 s `0.3`, 122.3 s `0.4`, 163.3 s `0.5`, 182.6 s `0.6`, 253.3–340.5 s **`Current 0.7 tok/s` (red)**; 341.1 s onward `— tok/s` (grey; continuation call in prefill). Full-res frame s0371: `~47%` green, `Current 0.7 tok/s` red, header `Working · 252s`; no reply text rendered yet in that frame. | **`Last 1.3 tok/s · Very slow`** (215/160.8 s) |

Rates are cumulative native tokens / local-server elapsed including prefill, which dominates on this emulator; they are not decode speed and not phone performance.

Expanded context after turn 3: `74%`, `Last 1.3 tok/s` (dark orange per vision), **`System prompt 967`**, **`Conversation 692`** (translated; §1 showed raw keys), **`Session avg · 1.3 tok/s`**, **`custom / qwen3-0.6b-q8_0 · 1.3 tok/s`**, `1 measured calls · 215 output tokens · 160.7s API time…`. The length-truncated call #1 is not among the measured calls (pre-existing completed-call accounting, unchanged). The turn also rendered `MEDIA` cards (`animal38.jpg`…`animal40.jpg`) and "Turn ended — outcome unconfirmed" — model/client behaviour outside this change.

Cold restart: `am force-stop` (PIDs 5330, 5385 → none), relaunch, open the turn-3 chat without sending: row **`Last 1.3 tok/s · Very slow`** (red per vision); expanded **`Session avg · 1.3 tok/s`**, **`custom / qwen3-0.6b-q8_0 · 1.3 tok/s`**, `1 measured calls · 215 output tokens · 160.7s API time`; no "Measured speed not reported". Context percentage `—` and "No context breakdown was reported." (no agent before the next turn). Final state: package force-stopped. Logcat uid 10224: no `FATAL EXCEPTION`.

Committed screenshots (downscaled): `docs/apk-smoke/12-de9a-local-hermes-pin.png`, `13-de9a-current-0.7-during-generation.png`, `14-de9a-last-expanded-translated-labels.png`, `15-de9a-cold-restart-averages-hydrated.png`, `16-de9a-turn3-context-row-segments.png`. Ignored evidence: `build/apk-refresh2-evidence/` (test JSON, analyze, build logs, apksigner, zipalign, badging), `build/apk-smoke2/` (all frames, recordings, UI dumps, device logs, logcat), `build/runtime-refresh/de9a-r1|r2`, `src-de9a`.

## 3. Final localdebug APK at e53805e0 (resume recovery + de9a4a49 runtime)

Source: `e53805e03d3133b5c6b0820fc5685989afd1ebe0` (parent merge of the resume-recovery fix `cf22a55a` onto `eb6da008`; Dart only, see `docs/ng-local-runtime-resume.md`). Runtime pin unchanged (`de9a4a49`, archive `8994e1c8…`). Emulator evidence only — **no physical-phone verification**. Nothing pushed, tagged or published.

### APK

Built as in §2 from a clean tree. Removed first (all git-ignored): `build/app/outputs/apk`, `build/app/outputs/flutter-apk`, `build/app/intermediates/incremental/packageDebug`, and the staged `build/local-runtime/staged/assets/local-runtime/hermes-mobile-runtime.{tgz,manifest.json}`. Build exit 0; tree still clean at `e53805e0`.

- `build/apk-candidate/ares-e53805e0-localdebug.apk` (not committed): **231235921 bytes**, SHA-256 **`76e767144d968d7d24e0b411b0553005461e41b93f3b90e337f6df8948de3c89`**
- aapt: `com.hermesagent.ares.localdebug`, 5005 / `5.0.5-local-debug`, label `Ares Local Test`, native-code `arm64-v8a`.
- apksigner (JAVA_HOME = preflight JDK 25): exit 0, `Verifies`, v2 true; cert SHA-256 `2e1c94446d3c1d33f843ca3b5425c6dfd1383bbd5fc3408d0c3039278715eff7` (unchanged).
- `zipalign -c -P 16 -v 4`: exit 0, Verification successful. ELF incl. nested `.imy`: 87, 0 below 16 KB. Unreferenced bytes 69138 (same as §1/§2, i.e. no dead entries).
- `assets/local-runtime/hermes-mobile-runtime.tgz`: Stored, 17551102 bytes, SHA-256 `8994e1c8574d66a988e904db58244e427d41220b8899ca3c3440cc7f5ff88a9a` = lock; packaged manifest commit `de9a4a49…`. GGUF entries: 0.

### Emulator (emulator-5580, shared AVD)

Every tap/text/key went through the dumpsys top-resumed guard; activity launches used `am start` on Ares's own component only. `com.samrusselltech.medscript` (other session) was top-resumed at install time; nothing was sent to it.

- `adb install -r` → Success; installed `base.apk` SHA-256 = candidate. Existing GGUF reused (`files/local-models/Qwen3-0.6B-Q8_0.gguf`, 639446688 bytes).
- Cold launch 16:43:09: `Starting Local Hermes on this device…` → NextGen home by 16:43:29.

**(a) Prompt + Current/Last.** New chat, "Name five fruits and describe each in one sentence." (session `20261205_164431_1becea`; server `in=1001 out=89 latency=33.3s`, turn 34.5 s). 117 screencaps; full-res keyframes: ~6–30.6 s `— tok/s` (grey, prefill); **31.0 s `Current 0.2 tok/s` (red)**, 32.5 s 0.7, 33.2 s 1.0, 34.2 s 1.3, 35.0 s 1.6, 36.3 s 2.0, 37.2 s 2.3, **38.2–38.9 s `Current 2.5 tok/s`**; **39.4 s `Last 2.7 tok/s`** (red; = 89/33.3).

**(b) Resume without Settings — PASS, twice.**

| | Cycle 1 | Cycle 2 |
|---|---|---|
| Home (guarded keyevent 3) | 16:53:45 | 16:59:24 |
| ActivityManager `freezing 32063 …:local_hermes` | 16:53:57 | 16:59:36 |
| Runtime stopped (evidence) | llama listener 43659 gone; worker frozen (Hermes listener frozen during uvicorn shutdown) | both runtime listeners (Hermes 36331, llama 34403) gone before freeze |
| `am start` own activity | 16:56:46 | 16:59:47 |
| t+0 UI | header `Connecting…`; banner `Connecting… Starting Local Hermes…` + Retry; transient `Live updates are unavailable: The gateway connection dropped. Try again.` | same |
| Model reload (logcat) | 16:56:50.7 (`load_ms=2156`) | 16:59:53.3 |
| `ws accepted` / agent built | 16:56:51.3 / 16:56:51.5 (llama 34403) | 16:59:54.2 / 16:59:54.5 (llama 45899) |
| UI connected (header `qwen3-0.6b-q8_0`, banner gone, row `Last …` hydrated) | ≤ t+5 s | ≤ t+4 s; stable to t+71 s |

`127.0.0.1:42699` (uid 10224) stayed listening through both cycles — a process-lifetime listener in `:local_hermes`, not the runtime. No Settings visit in either cycle.

After cycle 1, same chat: "Now name three vegetables in one line." → server resumed the **same stored session** (`20261205_164431_1becea`, `in=1184 out=28 latency=29.1s`, `status=complete`, turn 29.4 s). Row: prefill `— tok/s`; **28.2 s `Current 0.3 tok/s` (red)**, 29.3 s `Current 0.7`; **30.0 s `Last 1.0 tok/s`**. The reply bubble rendered as a `to-vegetables.md` media card with `• Pineapple: …` text (poor 0.6B output; vision did not recognise it as a vegetable reply).

**(c) Retry.** Neither resume ended in an error, so no error-path Retry was needed. In cycle 2 I tapped the banner Retry at t+4 s while recovery was finishing: exactly one model load, one `ws accepted`, one agent build — no double start, no error.

**(d) Force-stop + cold start — PASS.** `am force-stop` (31958, 32063 → none), launch 17:01:28 → home (Recent lists the chat) by 17:01:53; opened the chat without sending: both turns present (fruits reply, vegetables prompt + reply, 4:58 PM); row `Last 1.0 tok/s` (red); expanded **`Session avg · 1.9 tok/s`**, **`custom / qwen3-0.6b-q8_0 · 1.9 tok/s`**, **`2 measured calls · 117 output tokens · 62.3s API time`** (= 89+28 tokens, 33.3+29.1 s, spanning the resume). "No context breakdown was reported." until the next turn (as in §2).

Logcat (uid 10224, from 16:43): 1440 lines, 0 `FATAL EXCEPTION` / `Fatal signal`. Final state: Ares force-stopped.

Screenshots (downscaled): `docs/apk-smoke/17-e538-current-2.5-turnA.png`, `18-e538-resume-starting-local-hermes.png`, `19-e538-resume-reconnected-no-settings.png`, `20-e538-cold-restart-averages.png`. Ignored evidence: `build/apk-smoke3/` (frames, UI dumps, logcat, device logs), `build/apk-refresh2-evidence/*e538*`.
