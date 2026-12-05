# Experimental Android on-device Hermes integration

## Outcome and scope

Validated the **actual Ares NextGen UI**, not the standalone proof application, on `emulator-5580` (ARM64 Android API 35). Package `com.hermesagent.ares.localdebug`, label **Ares Local Test**, debug certificate only. Core integration is `2869cdff`; exercised runtime fixes are `d1205dfd`, `97ed2de5`, and `796bce5152e09a0e31aa5e9129b6a1bc57ca26bb`. This documentation is a subsequent checkpoint; use `git rev-parse HEAD` for its commit. No push, tag, version bump, production signing or physical-phone install.

**Parent-only interim artifact:** this branch intentionally retains Classic. Parent must combine the NextGen-only branch and spacing changes, review, rebuild and rehash before supplying any APK to the user.

Actual final reviewed APK:

- `/Volumes/Storage/Hermes/workspace/ares-local-debug-integration/build/app/outputs/flutter-apk/app-debug.apk`
- `311433073` bytes; SHA-256 `e623e970b289294639e845175f39b805c0edf2f81006836c07826249dadc98ce`
- Installed `base.apk` SHA-256 read back matches exactly (`installed-apk-sha256.txt`).
- APK native libraries advertise **only arm64-v8a**; no GGUF entries. Debug certificate SHA-256 `2e1c94446d3c1d33f843ca3b5425c6dfd1383bbd5fc3408d0c3039278715eff7`.

## Reproduce the build using verified read-only caches

From the target Ares worktree, with Flutter 3.44.0 / Dart 3.12.0, Android SDK 36/build-tools 36.0.0, project Gradle 9.9.2, JDK 25 and host CPython 3.14:

```sh
export JAVA_HOME=/Volumes/Storage/Hermes/gradle-home/jdks/eclipse_adoptium-25-aarch64-os_x.2/jdk-25.0.3+9/Contents/Home
export ARES_LOCAL_RUNTIME_CACHE=/Volumes/Storage/Hermes/workspace/ares-mobile-native-wheels/build/local-runtime
# Optional explicit preparer invocation; Gradle also invokes this automatically.
env -u PYTHONPATH python3.14 -m tools.local_runtime.prepare_local_runtime_inputs \
  --cache-dir "$ARES_LOCAL_RUNTIME_CACHE" --output build/local-runtime/staged

env -u PYTHONPATH ARES_LOCAL_RUNTIME=true \
  GRADLE_OPTS=-Dorg.gradle.workers.max=4 \
  flutter build apk --debug --no-pub --target-platform android-arm64 \
  --dart-define=ARES_LOCAL_RUNTIME=true
```

For a fresh parent worktree first run `env -u PYTHONPATH flutter pub get`. Existing verified voice inputs are prepared by `scripts/prepare_voice_inputs.py` as in the normal build. Never copy another worktree's Gradle intermediates to bypass verification.

The cache is an **input only**, not modified. Preparer checks sizes/hashes against `android/local-runtime/runtime-artifacts.lock.json`, copies three Android cp314 wheels from `wheels/`, JNI from `llama-jni/arm64-v8a/libares_llama.so`, and snapshot from `probe-assets/hermes-mobile-runtime.tgz` (also accepts `assets/local-runtime/`). It stages licences and generates `build/local-runtime/staged/prepared-manifest.json`. No model is staged into APK assets. `ARES_LOCAL_RUNTIME_PYTHON` / Gradle `localRuntimeBuildPython` can override the host Python path. A snapshot can alternatively be generated from a read-only local fork via `ARES_LOCAL_HERMES_REPO`; its result must still match the pin. The successful build used the cached snapshot, not an edited fork.

Pins:

- **Current pin (runtime refresh, see `docs/ng-runtime-refresh-apk.md`):** local private Hermes fork `de9a4a4936e3b32d5c32757630347ad2d8db3359` (branch `feat/ares-generation-speed`: `6dcc8d3f` → `aade03df` → `de9a4a49`, atop `838c44a941ce2cbbfb93cb51265d9e40d0e4e585`), upstream base `13bed071c448c7b2d63a89cc1db1eae2005aaf35`; **not a published/latest-main claim**.
- Current snapshot: `17551102` bytes, SHA-256 `8994e1c8574d66a988e904db58244e427d41220b8899ca3c3440cc7f5ff88a9a`, `3394` files (includes core `locales/<lang>.yaml`).
- Previous refresh: fork `aade03df06f1d2310f51ef0c2e03d797e0d92ff1`, `15969250` bytes, SHA-256 `a9d422c0f34cb3bf2b410be0e78365af6462c3fc45cba540deb2e955b4fe8c2c`, `3376` files (no locale catalogs).
- Historical (this document's original run): fork `838c44a941ce2cbbfb93cb51265d9e40d0e4e585`, snapshot SHA-256 `7c9a2aef4a8740230b35e9b8d5b580a5331669877e5e129c0d11ed2ff68e5a8f` (`3374` files); verified inside that APK.
- Host JNI SHA-256 `b40adfcbbc56e87070c4d5ca9daf2adf6c77af9da1d14ea64087ccaa1edfe18f`; llama.cpp `1579b02545274244eb159d204218d8dfab37baf0`.
- Public model `Qwen/Qwen3-0.6B-GGUF`, revision `23749fefcc72300e3a2ad315e1317431b06b590a`, `Qwen3-0.6B-Q8_0.gguf`, `639446688` bytes, SHA-256 `9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031`.

Both native environment and Dart define must agree. Release/profile, Play and Automotive combinations are rejected/disabled for this opt-in lane. Normal remote-only builds do not depend on the runtime module. Explicit secondary-ABI exclusions address Flutter widening transitive-AAR filters; they apply only to this local debug build.

## Real UI procedure and observations

Installed only the unique localdebug APK on `emulator-5580` using `adb -s emulator-5580 install -r ...`. No emulator reset, global networking mutation, other-package installation/removal or physical phone claim.

1. NextGen first-run connection page: scroll below remote sign-in controls, choose **Run Hermes on this device**. No remote test or sign-in required. The pre-consent screen showed no model installed.
2. Press **Download model (~639 MB)**. This run performed the **actual pinned Hugging Face HTTP download**, not cache seeding. Captured progress at 55%, then native size/SHA verification and atomic publication. Independently rehashed the app-private downloaded GGUF on device; exact pinned digest matches. HTTP pause/resume/cancel/truncation/Range/hash behaviours also exercised by real ServerSocket JVM tests.
3. Press **Start Local Hermes** then **Use this device**. Native service starts CPython, extracts the verified source, loads actual JNI Qwen3 with **2048 context / 2 threads**, starts the offline-guarded Hermes dashboard, and Flutter verifies authenticated model readiness before saving/binding the stable device account.
4. Existing Ares NextGen chat created a real durable session. Prompt `Remember the code ALBATROSS-7. Reply with only that code.` returned a model-generated fenced Python comment `# ALBATROSS-7` (11 tokens), not a tool execution. Follow-up after cold package force-stop/relaunch recalled the same code. Worker PID changed `13958` → `14817`; later reviewed APK worker `17850` also resumed that transcript and generated the same remembered code in response to `Say the remembered code once.`
5. Settings → Connections & models → Local Hermes exposes Start/Stop/Use without remote credentials. UI Stop closed the old endpoint; Use restarted and rebound the existing transcript. Settings captures show the same device label across port change (`40807` → `41239`), with stable identity/provenance additionally covered by credential/account tests. Reviewed build repeated Stop → Use successfully.
6. At handoff, force-stopped **only** `com.hermesagent.ares.localdebug`; its worker `pidof` is empty. No active native/Flutter build client remains. Idle Gradle daemons were not globally stopped.

Measured post-chat reviewed worker sample: TOTAL PSS `1246340 KB`, TOTAL RSS `692196 KB`, swap PSS `580096 KB` (`final-worker-meminfo.txt`). This is a swapped **emulator sample, not a peak or phone-performance claim**. Startup/model loading and turns can take tens of seconds under memory pressure. The measured 2048-context path works; RAM requirements remain substantially larger than model download size.

## Confirmed defects fixed during this run

- Actual first native Start failed because `AssetManager.openFd` was used for the aapt-compressed JSON manifest. Stream assets instead; native Start then completed. The real failing UI is retained as `07-start-result.png`; subsequent successful starts exercise the fix.
- New-chat greeting advertised server tools in a local zero-tool profile. A held widget regression failed on that text before the fix; local greeting now uses the existing localized experimental notice. Remote greeting is unchanged.
- Secondary ABI libraries from transitive AARs were still packaged despite the default NDK filter. Local-only JNI packaging exclusions now yield an ARM64-only APK; checked from its ZIP, not inferred from command flags.
- Parent review confirmed native `stopRuntime` is unconditional, increments generation immediately and queues work on a single native control executor. Unawaited Dart compensation could consequently stop a newer startup. Dart now drains queued explicit/compensating stops before permitting a new start, and fences stale native status/reply generations separately from controller operation generations.
- Two held-future review regressions were actually RED: start2 escaped pending compensation (`2` native starts vs expected `1`), and Stop during a held secure write returned a stale SavedConnection. Both now pass. Owner-switch and stale-status regressions also pass. Account save checks ownership inside the serialized credential/metadata transaction and rolls back a cancelled guarded write; callers recheck owner/generation before selection.
- Public `/api/health` is liveness only. New authenticated `/api/local-runtime/ready` checks the loaded native model using the session credential returned by the private service. Missing/old token gets 401. Actual reviewed Ares resumed and bound via this path.

## Test commands and evidence

All paths below are under `/Volumes/Storage/Hermes/workspace/ares-local-debug-integration/`.

- `env -u PYTHONPATH python3.14 -m unittest discover -s python_tests -v`: **27 passed** (21 proof tooling/server + 6 app wrapper/preparer); `build/local-runtime/integration-evidence/python-all-tests.log`.
- `env -u PYTHONPATH flutter test --no-pub -j1 test/local_runtime_integration_test.dart test/nextgen_brand_test.dart test/secure_connection_storage_test.dart test/saved_connection_transaction_order_test.dart test/connection_list_transactions_test.dart test/connection_mutation_observer_transaction_test.dart test/connection_manager_test.dart --reporter expanded`: **187 passed**, including **13 local-runtime cases**; `build/local-runtime/integration-evidence/flutter-final-tests.log`.
- `env -u PYTHONPATH flutter analyze --no-pub`: **no issues**; `build/local-runtime/integration-evidence/flutter-analyze.log`.
- From `android/`, same JDK/cache environment: `env -u PYTHONPATH ARES_LOCAL_RUNTIME=true ./gradlew --max-workers=4 -Pdart-defines=QVJFU19MT0NBTF9SVU5USU1FPXRydWU= :local-runtime-android:testDebugUnitTest`: **13 passed**, including 8 real-HTTP downloader tests and 5 UID/catalogue/path/preflight/range tests. XML: `build/local-runtime-android/test-results/testDebugUnitTest/TEST-com.hermesagent.ares.localruntime.LocalModelDownloaderTest.xml` and `TEST-com.hermesagent.ares.localruntime.LocalRuntimeSecurityAndCatalogTest.xml`.
- Normal remote-only `env -u PYTHONPATH ARES_LOCAL_RUNTIME=false ./gradlew --max-workers=4 -Pdart-defines= :app:testDebugUnitTest`: **115 passed**; XML under `build/app/test-results/testDebugUnitTest/`, complete exact paths in `build/local-runtime/integration-evidence/summary.json`.
- Earlier 8 proof instrumentation cases are historical A5/A6 evidence, **not rerun or relabelled as this app's instrumentation**. This run's real app handshake, download, chat and restart proof used Ares UI via explicit-serial adb, screenshots/XML and HTTP readbacks.

Evidence root: `/Volumes/Storage/Hermes/workspace/ares-local-debug-integration/build/local-runtime/integration-evidence/`.

Key handles: `01-onboarding-local.{png,xml}`, `02-before-consent.{png,xml}`, `04-download-state.png` (actual progress; uiautomator could not become idle during animation, so stale XML was discarded), `05-downloaded.{png,xml}`, `16-turn1-completion.{png,xml}`, `18-restored-session.{png,xml}`, `20-real-followup-after-restart.{png,xml}`, **`36-reviewed-real-chat.{png,xml}`**, `37-reviewed-account-identity.{png,xml}`, `39-reviewed-stopped.{png,xml}`, `41-reviewed-ui-rebound-ready.{png,xml}`. `parent-review-red.log` records the two actual failures; final tests cover the fixes. `reviewed-unauthenticated-http.json` shows 200 minimal health and 401 on readiness/status/model/config/root. `downloaded-model-sha256.txt`, `apk-content-audit.json`, `apk-signature.txt`, `installed-apk-sha256.txt`, `build-debug-reviewed.log`, `native-slot-release.txt`, `summary.json` provide machine-readable/output-backed checks.

## Source boundaries and remaining gates

Production integration lives in optional `android/local-runtime-android/` (private service/bridge/downloader/catalogue, JNI alias, small Python startup/llama/ASGI wrapper), `LocalRuntimeHost.kt`/MainActivity hooks, `local_runtime_platform.dart`, minimal NextGen setup/settings/home/chat hooks, stable ConnectionManager identity/secure credential transaction, and backup exclusions. Build preparer/locks/licence notices are tracked; generated wheels, source archive, JNI binaries, GGUF, APKs and evidence remain ignored build outputs. Local Hermes fork source was not changed.

This is **foreground-only experimental basic text chat**, explicit zero tools/non-thinking and no cloud fallback, with one pinned model. No catalogue/search/arbitrary HF browser, source updater, cloud-provider setup, general tools/PTY, reliable tool-calling, physical-device thermal/LMK validation, iOS/macOS/Windows runtime packaging, background daemon guarantee or production security claim. Broader Ares model/voice/settings controls still exist but have not all been adapted to the restricted local profile; unsupported controls can fail rather than offer full parity. Failed-rollback secure storage or native process failures remain fail-closed errors requiring retry, not a promise of successful recovery in every OS failure mode. Full release/Play/Automotive/other-ABI artifact builds were not rerun here; their opt-in guards and normal remote-only JVM regression lane were checked. Parent owns final combined-branch review/build/install/hash and user delivery.
