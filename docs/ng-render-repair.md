# NextGen export/render/files repair

Branch `fix/ng-export-render-files`, base `b8dc473c`. All four requested product regressions are fixed and the original tests remain unchanged. This is focused production evidence, not full-suite/build/release approval.

## Outcome and retained contracts

- **B1 — REST public transcript/export:** the history decoder now reuses `isPublicDeliveryMessage`, `publicDeliveryContent` and `AndroidPromptContext.displayContent`. Hidden/model-only/compaction rows are excluded, explicit null/empty public content never falls back to physical content, and only the exact app-owned user suffix is removed. Public replacement, image-only placeholders, literal/slash suffix examples and raw-row immutability remain covered. The exporter itself and history/redaction transport contracts are unchanged.
- **B3 — timestamps:** `ChatMessageTime.recordedTime/fromRow` supplies bounded parsing and recorded-versus-observed provenance. Existing `isCompletedChatResponse` gates saved assistant timestamps, including every pending/interim/partial flag. Rows keep source metadata and locale/24-hour/full-date provenance tooltips; historical rendering never invents a local observation. Merged-summary tails use the same timestamp rules.
- **B4 — generated media:** decode the audited `image_generate` result before diagnostic output truncation. Saved tool rows use the retained producer/call-ID correlation helper; live completion rejects a conflicting producer name. Immutable references feed the existing lazy `MediaArtifactCard` and inline-preview ownership scope, deduplicated against prose deliveries. No byte fetch on render/reopen; exact host path reaches the real preview popup only on tap. No change to path, HTTPS/SSRF, credential-isolation or download helpers.
- **C-FILES — server-browser fallback:** Attach exposes the existing localized Browse server files action and retained `FilesScreen`, including draft and non-local backends. It creates no session and sends no prompt/write request. It captures the originating controller/gateway/profile/session/account epoch; reads and responses, reference insertion and stale callbacks are fenced. Client connections close on return **and** view disposal (Navigator teardown need not resolve a push future). Local-device connections do not offer this remote browser; the handler also refuses them. Native runtime/model routing and restricted zero-tool/no-cloud-fallback code are unchanged.

## Classic trace and merge boundaries

Read `docs/ng-test-migration-b.md` and `docs/ng-test-migration-c.md` completely. Traced `git show 6736b615^:lib/core/screens/chat_screen.dart`: old server-picker fallback around lines 5776–5806 used `FilesScreen`/`gatewayContextReference`; timestamp rendering around lines 13679–13814 used `ChatMessageTime.fromRow`, positive completion evidence and provenance tooltips. Reused the retained helpers instead of restoring Classic shell/bubbles.

Production changes are confined to:

1. `lib/nextgen/data/chat_controller.dart`: imports and additive `NgTool.deliveredFiles`/user+assistant `timeSource` fields; safe `_time`; `_itemsFrom` public/history projection, timestamps and tool-result extraction; **one live `tool.complete` hunk** extracting references before truncation and rejecting conflicting producer names. These decoder/model hunks are necessary: the view cannot recover privacy/provenance/raw output after decoding/truncation. No send/stop/recovery/request-state logic changed. Parent must reconcile these narrow hunks with the state worker's controller changes.
2. `lib/nextgen/ui/chat_view.dart`: Attach/server-browser action, disposal cleanup, browser read guard, timestamp presentation and assistant media rendering/preview refs. **No `_InputPanel` or request callback edits.**
3. New `test/ng_render_repair_test.dart`: actual server-browser datasource drops held responses/new reads across account mutation and closes on teardown; history producer extraction survives output truncation while rejecting hidden/conflicting tool results. Existing tests/support are read-only.

## Execution evidence

Every Flutter command ran serially through the shared two-slot wrapper:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...
```

Reports are in this worktree's ignored `build/ng-render-repair/`. A fresh package config initially prevented `--no-pub` execution; wrapped `flutter pub get` initialized it (`pub-get.log`) without tracked dependency/version changes. The subsequent behavioral RED ran **before production edits**.

| Report | Visible results | Hidden loading | Terminal |
|---|---|---|---|
| `red.jsonl` — original four files | 30 success, 28 error, 0 skip | 4 success | `done.success=false` |
| `green-attempt-1.jsonl` — original four files | 58 success, 0 error/skip | 4 success | `done.success=true` |
| `green-attempt-2.jsonl` — nine-file focused batch | 100 success, 1 error, 0 skip | 9 success | `done.success=false` |
| `green-final.jsonl` — nine-file focused batch | 101 success, 0 error/failure/skip | 9 success | `done.success=true` |
| `repair-final.jsonl` — new tests after lint-only null-aware syntax change | 2 success, 0 error/skip | 1 success | `done.success=true` |

The extra attempt-2 failure was a real newly exposed teardown leak: Navigator destruction did not resolve the pushed browser future, so its client stayed open. Added disposal cleanup, kept the assertion, reran to green. Initial targeted analysis found two style infos in the new test; null-aware map elements resolved them. `analyze-final.log`: **No issues found** for both changed production files plus the new test (`--no-pub --fatal-infos`).

Final nine-file batch (`flutter test --no-pub -j1 --reporter json`):

| File | RED success / error (when applicable) | Final visible success |
|---|---|---|
| `android_prompt_export_test.dart` | 3 / 5 | 8 |
| `message_timestamp_bubble_test.dart` | 16 / 19 | 35 |
| `generated_media_chat_screen_test.dart` | 0 / 2 | 2 |
| `session_files_navigation_test.dart` | 11 / 2 | 13 |
| `ng_render_repair_test.dart` | added safety coverage | 2 |
| `generated_media_test.dart` | retained producer/security helper coverage | 9 |
| `generated_url_download_test.dart` | retained URL/credential security coverage | 9 |
| `chat_message_time_test.dart` | retained parser/provenance coverage | 2 |
| `delivered_files_test.dart` | retained lazy delivery/reference coverage | 21 |

`build/ng-render-repair/summarize.py` parses suite/test events, excludes hidden loading records from visible counts, counts skips explicitly, writes `summary.json`, and asserts complete RED/final terminal events.

SHA-256:

- `red.jsonl`: `f88396e18a1872f4776aac60338b38fbc91f4dbe2d3771f84070af9c42d652b7`
- `green-final.jsonl`: `5b0abe98e1c326dcb772836732af4a7d179293e51ba693b74c74d2a535aaf22f`
- `repair-final.jsonl`: `1ea677532759d9ed779001bbe7f82b9a617a28db0a8c58991a5589ec5e401258`

## Remaining gates / blockers

No remaining blocker in this owned focused scope. No tests were weakened/skipped, and no dependencies/versions/native runtime/emulator/installed Hermes/other worktree were modified. No push/tag/release or full suite was run. Parent owns combined-tree conflict reconciliation, full suite, builds, native restricted-mode validation and final review. Do not interpret the focused pass as completion of the other migration workers' remaining files.
