# NextGen completed-feature parity checkpoint

Branch: `feat/ng-parity-completion`, input `57e5c1eafa392bd05e630c04581a9c5c7523b197`.
This is a focused implementation checkpoint, **not a release or complete all-profile parity claim**. The handoff supplies the exact resulting commit hash. No Classic shell has been restored. The shared `nextgen-only-parity.md` and every pre-existing test file were left unchanged.

## Reference and operational results

Implementation was traced against the real Classic sources in **`6736b615^`**, not reconstructed from the audit's feature names:

- `workspace_screen.dart` `_loadWorkspaceSessionsData` / `readProjects`, and `workspace_sessions_screen.dart` `filterWorkspaceSessions`: Unassigned subtracts confirmed server project membership, excludes archived/machine chats, and must not classify unknown membership as an empty claim map. `__no_project__` Home membership is not filing.
- `session_list_screen.dart` `_setSearchMode`, `_showAiModelSelector`, `_ensureAiRewriter`, `_runServerSearch`: explicitly chosen configured model, REST `/v1/search/rewrite` on the captured connection's `baseUrl` + `gatewayPrefix`, then dashboard full-text search with the effective query. No agent/session/tool/memory invocation is added.
- `chat_screen.dart` message Markdown and `_openLink`: user Markdown images use the same shared `externalEmbed` consent/security path as assistant images; fenced code retains shared copy/wrap controls. Bare provider-link previews were assistant-only in Classic and remain so. Web-only explicit link handling is reused rather than enabling file/app intents.

### Unassigned chats

**Working:** More → **Unassigned** toolbar action (inbox icon, localized “Unassigned chats” tooltip) opens the actual NextGen browser. It reads `gateway.projects(...).repository.overview(refresh: true)` and `gateway.sessionApi` using the captured gateway/profile. It supports local title/preview/id/model search, newest-first ordering, refresh, opening the original stored session through the existing owner callback, and bounded pagination with an explicit Load more continuation. Each action reads at most ten 100-row windows; offsets count raw rows, not visible filtered rows. Existing chat/sidebar mutation controls remain unchanged.

Unknown/failed project membership displays the actual failure, not a misleading list of every chat. Successful later retry restores the list. Server `__no_project__` rows remain eligible. Archived, cron, kanban and other shared machine-source rows are excluded. Scope replacement keys a fresh browser; account-transaction revocation clears the old projection immediately and invalidates pending reads/selection.

Three new operational widget tests cover the reachable More action, real dashboard pagination/profile query, filed/Home/archive/machine projection, stored-id selection, metadata failure/retry/search, and pending account replacement. An intermediate list-row insertion changed the old More fixture's scroll coordinates and exposed a missed dashboard tap; moving the action to the toolbar preserves the existing menu's geometry. The original More suite now passes without editing its assertions.

### AI session search

**Working for the default remote profile:** the actual NextGen search-mode menu offers AI + full-text and a configured-provider/model picker (retaining model visibility filtering and the inexpensive-model recommendation). Opening/cancelling the picker authorizes no rewrite. Selecting a model persists and physically reads back the model and scoped mode grant. Switching mode/disposal/account/profile/query generation invalidates in-flight work before another search can dispatch.

A saved explicit AI grant now performs an actual HTTP rewrite with **only** `{query, provider, model}` and the captured REST API key/mTLS identity, followed by the existing authenticated dashboard search using the rewritten query. The sidebar displays the effective query with the retained localized `ai_searched_for` label. On-device mode and missing model selection make no rewrite/search requests. No embedding request, agent turn, conversation-content upload or automatic provider fallback is introduced.

The retained rewriter now refuses redirects and limits streamed response bodies to **64 KiB**. Authentication failures, invalid payloads and NextGen 404/405/501 unsupported responses are explicit errors; an unsupported endpoint is not passed off as working AI. The shared service keeps its old optional compatibility behavior for other callers. Transient outages retain Classic's original-query full-text fallback; the effective-query display reflects that literal query.

**Explicit limitations / blockers:**

- The Classic REST rewrite call carried `gatewayPrefix` but **no verified server-profile selector**. Dashboard model options/search are profile-aware, which is not evidence that the separate `/v1/search/rewrite` endpoint executes under that named profile. NextGen intentionally disables AI for non-default named profiles rather than spending the default profile's provider credentials. Full named-profile AI parity remains blocked until upstream profile-scoped rewrite routing is verified/implemented. Literal server search and on-device search remain available. `default`/absent profile can use the retained endpoint.
- The incoming runtime's actual enrollment marker was read from commit `9f609545`: `singleLogin` + `signInMethod == 'local_device'`. This checkpoint gates AI on that marker without importing/cherry-picking the runtime work. Actual NextGen UI tests prove the AI option is disabled and persisted AI consent causes **zero** model-options/rewrite/search requests for that local provenance. The restricted local runtime is not silently redirected to a remote/cloud model. Final combined-runtime behavior is still parent-owned.
- No live provider/model call was made in verification: HTTP tests control the transport and assert the actual NextGen request payloads and ordering. A remote account without a working/authenticated rewrite endpoint receives the explicit server/auth failure; availability is not fabricated.

Twelve new AI/search cases cover actual picker cancel/selection, restored AI consent and effective query, no-consent/no-model behavior, local disabled capability, named-profile restriction, 401/404/500 handling, pending mode/profile/account revocation, and redirect/body limits.

### User Markdown / inline images

**Working:** actual NextGen user bubbles now render Markdown with selection, headings, emphasis, links, lists/tables/inline code and retained shared fenced-code copy/wrap controls. Link/body/code styles use `onUserBubble` ink; assistant-page accent ink is not reused on a colored user bubble. Pending-text treatment, density, attachments, timestamps, edit/restore actions and long-press raw-text copy remain intact. No composer/context padding change was made.

Remote Markdown images reuse `externalEmbed`, `EmbedGate` and `CappedHttpsImage`, not `Image.network`: Ask/Always/Off and per-host grants, HTTPS-only download, cross-host redirect consent, streamed body limit, decoded-size limit, and credential-free image transport remain enforced. Host paths/app intents stay inert. Ordinary links use the retained `openMarkdownWebLink` web-only handler; file paths, JavaScript, app intents and user-info URLs are not launched. No bare-link provider-preview fetching was added to user messages.

Eight new actual-transcript cases cover Markdown presence, Ask's zero-fetch state and one-image Load, Off links/no fetch, allowlist + cross-host redirects + plain HTTP rejection, 8 MiB streaming/40 MP decoded-image refusal, web-only explicit link handling, and light/dark bubble/link contrast (at least 4.5:1). Test network fixtures clear Flutter's global image cache between cases; otherwise an already-cached image can incorrectly appear to prove a new consent/cap scenario without performing its HTTP read. Image error painting is allowed a real async turn before asserting the fallback.

## RED → GREEN evidence

All reports are local ignored artifacts under `build/ng-completed-verification/`.

- `initial-red.jsonl`: the three original new behavior tests compiled and ran before implementation; all three failed (missing reachable Unassigned, no AI rewrite request from saved AI mode, no user Markdown). Terminal `done.success=false`.
- `security-red.jsonl`: actual HTTP rewrite request had `followRedirects=true`, observed RED before rewriter hardening. This intermediate run also includes test-fixture failures (incomplete reading-preference JSON, shared image cache and fallback-label expectations); those are **not** represented as product bugs. Complete valid reading state and isolated cache are used in the final probes.
- `links-red.jsonl`: the real user Markdown callback launched forbidden URI schemes/user-info URLs before switching to Classic's retained web-only link handler. Terminal `done.success=false`; the final operational test passes.

Initial and security RED command: `env -u PYTHONPATH flutter test --no-pub -j1 --reporter json test/ng_completed_feature_parity_test.dart`.
Link RED command adds `--plain-name 'user Markdown retains Classic web-only explicit link handling'`.

Final exact focused command:

```sh
env -u PYTHONPATH flutter test --no-pub -j1 --reporter json \
  test/ng_completed_feature_parity_test.dart \
  test/ai_search_query_rewriter_test.dart \
  test/inline_embeds_test.dart \
  test/inline_embeds_recheck_test.dart \
  test/nextgen_more_and_navigation_parity_test.dart \
  test/nextgen_settings_behavior_parity_test.dart \
  test/session_search_preferences_test.dart \
  test/session_search_client_test.dart \
  test/session_search_redirect_test.dart \
  test/imported_theme_surfaces_test.dart
```

`focused-final.jsonl`: **127 visible successes**, 10 hidden loading successes, **zero failures/errors/skips or warning prints**, terminal **`done.success=true`**. New tests: **23** (3 Unassigned, 12 AI/search, 8 user-Markdown/embed). Existing files: rewriter 7, embeds 13 + 22, More 3, settings behavior 4, search preferences 9, search client 11, search redirects 1, imported-theme surfaces 34.

```sh
env -u PYTHONPATH flutter analyze --no-pub --fatal-infos \
  lib test/ng_completed_feature_parity_test.dart \
  test/support/ng_completed_embed_network.dart
```

`analysis.log`: **No issues found** (production and all new test/support code). `git diff --check` passed. `env -u PYTHONPATH flutter pub get` was needed to initialize this worktree's ignored package configuration; no dependency/lock/version change resulted. No existing test was changed or skipped.

Final report SHA-256: `0a0a5c3cfcd177c112669a6b27882faa01873300348d0f7b76924d1dd827badb`.

## Parent-owned remaining gates

- Integrate runtime `9f609545` and spacing `15efaae1`; neither was cherry-picked here. Resolve any overlap by preserving the runtime local marker gate and these behaviors, not restoring Classic.
- Verify/implement upstream named-profile rewrite authority before claiming full remote all-profile AI parity.
- Run the final combined full suite, complete migrated authority suites, native builds/emulator/manual/physical verification and read-only combined review. None was run by this worker.
- No push, tag, release, dependency/version change, installed Hermes mutation, native/emulator access, or other-worktree change was performed. The shared parity report remains unchanged by design.
