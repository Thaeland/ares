# Merged OAuth APK

Final localdebug candidate for the combined on-phone Hermes tree: device-code return restoration,
phone browser PKCE, and the poll-drop fix. Emulator only. No push, tag, publication, real provider
account, or production signature.

## Identity

| Item | Value |
|---|---|
| Packaged commit | `0474ed5e6d57f28d3d06984e405620cf5d8f6af8` |
| Merge | `43dacb68056e32c944da20023b75cd19636a9fc3` |
| Runtime fork | `dc723f2eb5654229d6c9c0cbd9a4ce9f709bfcc9` |
| Runtime archive | 17,568,899 bytes, 3,400 files, SHA-256 `c4f7eb3e75c77bce8a9c1bb98839596127c1b086ac5bceac84d6ba76307c6ccc` |
| APK | `build/apk-candidate/ares-0474ed5e-localdebug.apk` |
| APK bytes / SHA-256 | **188904612** / **`f7fea2c015fe6b1e9b00aa213a2eaf9a8f5fa064007145830ef762b3fd780cf6`** |
| Package | `com.hermesagent.ares.localdebug`, **Ares Local Test**, 5005 / `5.0.5-local-debug`, arm64-v8a |
| Signature / ZIP / ELF | apksigner exit 0, debug cert `2e1c9444…eff7`; zipalign 16 KB exit 0; **91/91** ELF objects and **277/277** PT_LOAD segments at least 16 KB |
| Archive contents | stored, lock match, manifest commit `dc723f2e…`, **0 GGUF**, no fixture-provider members |
| Installed readback | `base.apk` on emulator-5580 matches the candidate byte for byte |

`0474ed5e` keeps the browser PKCE session when a status poll throws. The failing widget asserted
`cancels == 0` and got `1` on the previous code. The provider selection then passed.

## Tests

Flutter used the shared slot wrapper, `--no-pub -j1 --reporter json`, and real exit codes.

| Gate | Result |
|---|---|
| Six OAuth/provider files after the fix: `provider_oauth_test`, `provider_oauth_return_route_test`, `phone_browser_oauth_test`, `hermes_deeplink_test`, `provider_oauth_l10n_test`, `provider_oauth_loopback_test` | **166/166 visible passed**, 6 hidden, 0 skipped/error/unfinished, terminal success, exit 0 |
| Same six files before the added poll test | **165/165**, exit 0 |
| 44-file selection (those six plus the retained 38) before the added test | **44 suites, 858 visible = 844 passed + 14 failed**, 48 hidden, 0 skipped, 14 error events, 0 unfinished, terminal `done`, exit 1 |
| Failed names versus the known 14 | **0 new, 0 missing** |
| `flutter analyze --no-pub --fatal-infos` after the fix | **exit 0, No issues found** |

The 14 names are the existing composer-review, context-meter, attachment-keyboard, tiny-IME,
named-endpoint, api_url/user-defined, and missing-mTLS cases. They stay enabled. This is not the
whole Flutter repository suite. The 44-file total was not re-added after the one new passing test.

## Emulator observations

Shared API 35 `emulator-5580`. Foreground guards. No emulator kill.

- **Nous.** Final APK: `NOUS-LOOP-42`, Copy tapped, browser opened, stub `/approve`, launcher return
  stayed on **Provider sign-in** with **Connected** and unverified host credentials. Picker showed
  Nous Portal `claude-fable-5.2` and `claude-opus-5.5`. Stub counters: 1 device request, 16 polls,
  0 model reads, 0 refreshes, 0 inference. The earlier pre-fix candidate additionally completed a
  chat as **NOUS-SCRIPTED-CLOUD-OK** (2 inference calls, 12 model reads).
- **Browser PKCE.** Pre-fix UI treated a successful token exchange as a terminal poll failure.
  Final APK: Custom Tab return and paste fallback each ended on **Connected. Model list refreshed.**
  Fixture: 3 token exchanges, 1 chat completion.
- **Cloud reply on the final APK.** `PKCE_CLOUD_PROBE` -> **PHONE-OAUTH-OK.**, **Last 63.1 tok/s**,
  one user bubble and one assistant bubble.
- **Qwen.** `Reply with only LOCAL-OK.` -> **LOCAL-OK.**, **Last 0.2 tok/s**, context 49%. Cropped
  vision showed the speed value fully and no outcome-unconfirmed warning.

Screenshots: [`oauth-merged-images/`](oauth-merged-images/). Detail:
[`ng-phone-browser-oauth.md`](ng-phone-browser-oauth.md).

## Limits

Synthetic providers and synthetic replies only. No real account, refresh, or billable call. No
physical-phone, thermal, or Play-policy claim. The 14 known Flutter failures remain. Other adb
reverses (`65422`, `65423`, `18443`) belonged to other work and were not removed.
