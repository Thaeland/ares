# Phone browser OAuth / PKCE

Experimental **localdebug / emulator-only** verification of the merged on-phone Hermes build.
No real provider account, credential, token refresh, or billable inference was used. Nothing was
pushed, tagged, published, or release-signed.

## Merged source

The packaged source is **`0474ed5e6d57f28d3d06984e405620cf5d8f6af8`** on
`candidate/nextgen-transcript-combined`. It sits on the merge
`43dacb68` (phone browser PKCE plus device-code return restoration) and the test-stub alignment
`8a3b1fc1`. `0474ed5e` is the only later production change: a dropped browser-OAuth status poll no
longer cancels the live host session.

The runtime pin is Hermes fork **`dc723f2eb5654229d6c9c0cbd9a4ce9f709bfcc9`**. The stored archive is
**17,568,899 bytes**, **3,400 files**, SHA-256
`c4f7eb3e75c77bce8a9c1bb98839596127c1b086ac5bceac84d6ba76307c6ccc`. The fork was not rewritten.

On an embedded Android account, a catalog row whose flow is `pkce` opens a dedicated route. That
route owns its `DashboardClient`, opens the provider in an Android Custom Tab, and accepts either
the app callback or a pasted redirect URL/code. Provider tokens stay in Hermes. Route memory holds
only the temporary code/callback and does not persist it.

## Final APK

| Field | Verified value |
|---|---|
| File | `build/apk-candidate/ares-0474ed5e-localdebug.apk` |
| Bytes | **188904612** |
| SHA-256 | **`f7fea2c015fe6b1e9b00aa213a2eaf9a8f5fa064007145830ef762b3fd780cf6`** |
| Package / label | `com.hermesagent.ares.localdebug` / **Ares Local Test** |
| Version / ABI | 5005 / `5.0.5-local-debug` / arm64-v8a only |
| Signature | `apksigner verify` exit 0, v2, Android Debug SHA-256 `2e1c94446d3c1d33f843ca3b5425c6dfd1383bbd5fc3408d0c3039278715eff7` |
| ZIP alignment | `zipalign -c -P 16 -v 4` exit 0 |
| ELF | **91 objects, 277 PT_LOAD segments, 0 below 16 KB** |
| Runtime | Stored archive matches the lock and manifest commit `dc723f2e…` |
| GGUF / fixture | **0 GGUF entries**. No `ares-oauth-fixture` member or fixture-provider content in the runtime archive |
| Installed hash | emulator-5580 `base.apk` byte-identical to this candidate |

The documentation commit after `0474ed5e` does not change packaged sources.

## Emulator

Device `emulator-5580`, API 35. Only this package was installed, launched, or force-stopped.
Input was refused unless `com.hermesagent.ares.localdebug` was top-resumed. The emulator was not
killed. Ports **52408/52409** were this run's PKCE fixture; **30443** was the Nous stub. Pre-existing
`65422`, `65423`, and `18443` mappings were left in place.

The first installed candidate, before `0474ed5e`, completed a PKCE token exchange and then showed
**Could not check sign-in status. Start again.** Retry then showed **Could not start secure provider
sign-in.** A widget test reproduced that as one host cancel. After the fix, the same Custom Tab
flow on this APK returned to Provider sign-in with **Connected. Model list refreshed.**
[Automatic return](oauth-merged-images/browser-connected.png).

Paste fallback, without opening the browser, put the scripted loopback redirect into the obscured
field (109 characters, counter **16,275 remaining**) and completed with the same Connected message.
[Paste return](oauth-merged-images/browser-paste-connected.png). The fixture recorded **3 token
exchanges** and, on a later chat, **1 completion**.

A fresh chat on `fixture-cloud` sent **PKCE_CLOUD_PROBE** and showed one assistant bubble
**PHONE-OAUTH-OK.** with **Last 63.1 tok/s**. No duplicate and no outcome-unconfirmed banner.
[Fixture reply](oauth-merged-images/fixture-cloud-reply.png).

Nous device-code on this same APK showed **NOUS-LOOP-42**, accepted Copy, opened the browser, and
after stub approval plus the launcher intent returned to the same Provider sign-in screen:
**Connected**, **Host reports credentials available; account identity unverified.**, **Sign in again.**
[Nous return](oauth-merged-images/nous-connected.png). The picker then showed **NOUS PORTAL** rows
including `anthropic/claude-fable-5.2` and `anthropic/claude-opus-5.5`.
[Nous models](oauth-merged-images/nous-models.png). That stub recorded **1 device request, 16 polls,
0 model reads, 0 inference calls**. The visible rows were not a new stub model fetch during this
pass. An earlier pass of the pre-fix candidate did record **12 model reads** and a chat reply
**NOUS-SCRIPTED-CLOUD-OK**.

Qwen on this APK answered **Reply with only LOCAL-OK.** with **LOCAL-OK.**, context **49%**, and
**Last 0.2 tok/s**. The cropped screenshot shows the speed value intact and no unconfirmed warning.
[Local reply](oauth-merged-images/qwen-local-reply.png). The on-device GGUF remained
**639446688 bytes**, SHA-256 `9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031`.

Package logcat in the sampled tail had **0 FATAL EXCEPTION** and **0 Fatal signal**. Cleanup
force-stopped only this package, stopped both fixtures, removed only this run's reverses, and
restored the pre-proof Hermes home except three python symlinks whose targets are outside the app
directory and already point at the installed runtime. `config.yaml` has no fixture provider and
`.env` has no portal override. Plugins left installed: `ares_phone` only.

## Limits

Scripted IdP and scripted inference only. No real Nous or third-party account, token refresh,
billable request, physical phone, release signature, or Play-policy claim. The known 14 Flutter
failures remain enabled. Combined evidence is in
[`ng-oauth-merged-apk.md`](ng-oauth-merged-apk.md).
