# Embedded runtime refresh to aade03df + localdebug APK smoke (emulator only)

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
