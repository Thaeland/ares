# Provider OAuth return-route restoration

## Scope and commits

Branch `fix/oauth-return-route`, based on `5bc6bcde` (the Nous/device-OAuth fix and its
verification document). The user-visible defect was that returning from external-provider
authorization landed on **New chat**, hiding the result of sign-in.

Implementation commits:

- `e5784db2ad58eadd74d5a418ccb382ab31ab230a` — scoped pending-flow persistence and
  warm/cold navigator restoration.
- `313f54fc50d1ef38e5f0399c712eaad4dea12584` — retain the same host session through
  transient poll/readback failures while Local Hermes changes endpoint during resume.

No push, tag, publish, production signing, real provider credential, or physical-phone claim.

## Implementation and ownership

- `ProviderOAuthFlowStore` uses the existing `SharedPreferences` session/profile state. Keys
  are scoped by saved-connection ID and normalized gateway profile. Records have a bounded
  expiry and contain only provider ID plus the temporary device-session display/poll fields:
  session ID, user code, verification URL, expiry and poll interval. They contain **no access
  token, refresh token, cookie, dashboard password, client certificate, or provider credential**.
- `ProviderOAuthScreen` saves the explicit provider intent before start, then replaces it with
  the minted host session. A restored catalog match resumes that exact session ID; it does not
  silently start a second authorization. Restored sessions poll immediately in the foreground,
  retain the original remaining TTL, and never poll in the background.
- Connected, cancellation, denial, expiry and host terminal failures clear the pending record.
  A transient poll or post-approval authenticated-catalog transport failure does **not** erase a
  persisted NextGen session. This is required when browser return coincides with the on-device
  runtime changing its loopback port: approval can be durable on the host while the first catalog
  readback fails against the old endpoint. The restored route can then replay the approved poll
  and complete readback. Legacy non-persistent screen constructions retain their prior cleanup.
- Intentional route removal and profile replacement retain their host-cancellation behavior.
  Removing the whole activity/widget tree is not treated as cancellation.
- `NextGenHome` cold initial routes are main content plus the same Provider sign-in route when
  a valid pending record exists. Warm resume has a post-frame, single-flight fallback which
  skips a still-mounted provider screen for the same account/profile. No ordinary chat route is
  persisted or rewritten, and the NextGen landing/new-chat behavior is unchanged when no OAuth
  flow is pending.
- More, Models and Cloud providers use the same store. Standalone provider tests without an
  `NgScope` retain their non-persistent construction. Restored completion invalidates model
  capabilities through the same scoped `DashboardClient`.
- Launcher and validated navigation deep links do not use Flutter named-route pushing and do not
  trigger a Navigator assertion. An explicit navigation deep link may still intentionally replace
  the provider route and cancel its flow.

## Genuine RED then GREEN

All Flutter commands used the cross-process slot wrapper with the complete executable, for
example:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- \
  flutter test --no-pub -j1 --reporter json <files>
```

Counts below exclude hidden loading records and require the terminal `done` event.

| Gate | Result |
|---|---|
| Initial return-route file on unmodified production code | **genuine RED: 0 passed / 5 failed**, 5 visible, 1 hidden, 0 unfinished, terminal failure. Every failure was the absent pending-route record after the real UI started a session. |
| Emulator-discovered transient approval-readback case on `e5784db2` | **genuine RED: 0/1**; pending set was empty immediately after the injected catalog transport failure. |
| Final `provider_oauth_return_route_test` | **6/6 visible passed**, 1 hidden, 0 skipped/error/unfinished, terminal success |
| Original five provider files plus the return-route file | **159/159 visible passed** = original **153/153** plus **6/6**, 6 hidden, 0 skipped/error/unfinished, terminal success |
| Documented nine-file regression selection | **201 passed / 14 failed**, 215 visible, 9 hidden, 0 skipped/unfinished, terminal failure as expected |
| Failed-name comparison with `docs/ng-mobile-full-integration-evidence.json` | **exact set equality** between the 11 composer failures plus 3 model-management failures and the 14 actual; **0 new, 0 missing** |
| Whole `flutter analyze --no-pub --fatal-infos` | **exit 0, No issues found** |

The six return-route cases cover warm resume, cold restart with the same session, Connected
clearing, cancellation clearing, launcher/navigation deep links without a Navigator assertion,
and transient approval-readback failure followed by cold restoration and Connected.

Raw ignored evidence is under `build/oauth-return-evidence/`: `red-return-route.json`,
`red-readback-race.json`, `green-return-route-2.json`, `final-provider-and-return-2.json`,
`regression-selection-2.json`, `final-analyze-2.log`, and JSON summaries.

An additional non-required navigation run had 24 passes and four existing standalone brand
golden assertions at `nextgen_brand_test.dart:345`. Those tests construct `NgMainPage` directly,
not the changed `NextGenHome`/provider restoration path. They were not added to or subtracted
from the required 14-failure comparison.

## Emulator proof

Device: shared Android API 35 emulator on `emulator-5580`; package only
`com.hermesagent.ares.localdebug` / **Ares Local Test**. `emulator-5554` was not touched and the
emulator was not killed. Every tap, text input, swipe and key event re-read top-resumed activity
immediately beforehand. A guard stopped one attempted tap when Ares unexpectedly dropped to the
launcher; that input was not delivered.

The final proof used dedicated HTTPS/adb-reverse port **28443**, not another worker's 18443
server or mapping. The installed APK was pulled and hash-checked before browser attribution,
again after Connected, and again after the cloud reply; every final check matched the candidate
below. A first streamed `-r` install was found to contain an older payload, so the final proof
used `adb install --no-incremental -r -d` and required byte-for-byte equality of the installed
`base.apk` and candidate.

### Exact method and intermediate failure

The shared emulator exhibited delayed input, UI Automator service collisions and repeated Local
Hermes worker recovery. To avoid bypassing foreground guards with repeated taps, the successful
cold-start setup seeded **only a pending provider intent** (`nous`, 15-minute TTL) in the app's
own preferences. It seeded no session ID, user code, URL or token. Ares then cold-restored the
Provider route and itself performed the real embedded-host start, producing the live device
session. Thus this is explicit cold-intent restoration proof, not a claim that the final run began
with a fresh Nous-row tap.

On the first candidate (`e5784db2`), the app-issued session and Chrome approval worked, but
launcher return again landed on **New chat**. Android reported no process death during that
browser trip. One post-return poll occurred without model readback, and the pending record was
gone. This motivated the transient readback regression and `313f54fc`; that failed candidate is
not the final APK.

For the final run:

1. Cold restore showed **Provider sign-in** with live **`NOUS-LOOP-42`**, Copy, Open provider and
   Cancel controls. Stub 28443 recorded one device request and pending polls.
2. The actual **Open provider in browser** button opened Chrome at
   `https://127.0.0.1:28443/device?user_code=NOUS-LOOP-42`. Chrome displayed the expected
   synthetic-CA `NET::ERR_CERT_AUTHORITY_INVALID` page; no real provider site was loaded.
3. Approval used only the stub's host-side `/approve` endpoint. Returning through the Ares
   launcher intent coincided with Local Hermes endpoint recovery.
4. `final-returned.png` / `.xml` show the same **Provider sign-in** route with **Connected**,
   **Nous Portal — Host reports credentials available; account identity unverified.**, and
   **Sign in again**. Vision independently confirmed that New chat, the user code, waiting,
   Open provider and Cancel were absent. The pending-key count after Connected was zero.
5. The explicitly opened model picker (`final-model-picker.png` / `.xml`) showed a Nous Portal
   filter and **NOUS PORTAL** rows including `anthropic/claude-fable-5.2` and
   `anthropic/claude-opus-5.5`. Sign-in did not silently select a chat model; Fable was selected
   explicitly.
6. A new chat sent **`NOUS_CLOUD_PROBE`**. `final-cloud-response-2.png` (cropped visual read) and
   `.xml` show the user bubble and normal assistant bubble **`NOUS-SCRIPTED-CLOUD-OK`**, with
   `anthropic/claude-fable-5.2` in the app bar. Final non-secret stub status: **1 device request,
   55 device polls, 2 model reads, 2 inference calls, 0 refreshes**. The two inference calls were
   route validation plus the visible chat.

The tracked stub was listening and returned these counters before cleanup. Its later SIGTERM was
an explicit post-proof cleanup, not a mid-proof death. Only reverse 28443, the synthetic CA and
this worker's loopback env overrides were removed; pre-proof config/auth/env were restored from
the app-private backup. The 18443 mapping/server was left alone.

## Final APK

Built from clean implementation commit
**`313f54fc50d1ef38e5f0399c712eaad4dea12584`** with the slot wrapper,
`flutter build apk --debug --no-pub --target-platform android-arm64
--dart-define=ARES_LOCAL_RUNTIME=true`, `ARES_LOCAL_RUNTIME=true`, and a private cache whose
inputs were reverified against the runtime lock. Build exit 0.

- Candidate: `build/apk-candidate/ares-313f54fc-localdebug.apk`
- Size: **188874076 bytes**
- SHA-256: **`04e7e2bb9e72664fea8ad2b387a7ae294f3bfeaf3ba1f90d88c43e6ec7610d60`**
- Installed `base.apk`: same size and SHA-256, verified by pulling it back from emulator-5580.
- Badging: `com.hermesagent.ares.localdebug`, **Ares Local Test**, 5005 /
  `5.0.5-local-debug`, launchable `com.hermesagent.hermes_android.MainActivity`, ARM64-v8a.
- `apksigner verify --verbose --print-certs`: exit 0, v2 verified, one Android Debug signer,
  certificate SHA-256 `2e1c94446d3c1d33f843ca3b5425c6dfd1383bbd5fc3408d0c3039278715eff7`.
- `zipalign -c -P 16 -v 4`: exit 0, Verification successful.
- Embedded runtime archive is Stored, **17565698 bytes**, SHA-256
  `0635e913cbece3bf6fdc27d99a9cb375a7e6146e0fccadb6ad23cadfa7618d9a`, exactly matching
  the lock. GGUF ZIP entries: **0**.

## Honest limits

- The final emulator run used a seeded pending provider intent to cold-open the flow because of
  shared-emulator input/recovery instability. The host session, browser launch, approval,
  launcher return, Connected readback, model selection and cloud reply were then performed by
  the installed app/runtime. Fresh-row start and actual process-death restoration are covered by
  widget tests, not claimed as a separate final emulator run.
- This is scripted OAuth and scripted inference, not a real Nous account, real provider network,
  token-refresh proof, physical-device test, release/Play build or production-signature check.
- No separate remote-account emulator OAuth proof was performed. Account/profile scoping and
  legacy REST behavior are guarded by implementation ownership and the provider/regression
  suites.
- Denial/expiry emulator screenshots were not recaptured in this run; those terminal paths remain
  covered by the real-HTTP provider tests. The known 14 regression failures remain enabled and
  unchanged.
