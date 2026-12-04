# NextGen-only migration: implementation and verification record

**Branch:** `feat/nextgen-only` · **original base:** `512ccbd326f4870ac916c5778250efd67eea7a24`
**Continuation input:** `6081380093e28162d1bd8301685993cd670c3e2d` (includes `7b6ebbad`).

**Not release-ready.** The production Classic shell was removed in `6736b615`, but that is not proof of complete parity. The focused migration tests pass; a substantial set of older shared/authority tests still imports removed screens and prevents a clean project-wide gate. Do not build/install this branch as the completed migration until these gates and the combined runtime/native review pass.

This replaces the initial planned-state audit. `V` means a named automated test exercises the stated behavior, not a device/manual pass. `I` means implemented/retained, but no complete operational parity proof in this continuation. `B` is an explicit blocker or unresolved parity gap. A visible control alone is not operational proof.

## Settings inventory

Old paths below refer to the removed Classic `SettingsScreen`/Home entrypoints. Current shared settings are reached through `NgSettingsPage` → `SettingsScreen`, unless specified.

| Setting / old entry | Current implementation and actual evidence | State |
|---|---|---|
| Interface mode, setup chooser, `nextgen_enabled` | Root uses NextGen unconditionally. Saved false, absent key with existing accounts, explicit NextGen selection, account/secrets preservation: `nextgen_only_migration_test.dart`. Old key can remain in storage; it no longer selects an interface. | V |
| Language / General | Shared locale preference and root localization retained. Settings inventory, translated ordering, RTL/large-text category layout: `settings_redesign_test.dart`. Actual language switching across every secondary window not proved here. | I |
| Theme mode and palette / Home and Appearance | `NextGenPreferences.migrateFromClassic` maps old palette/theme only when NextGen values are absent; original keys retained. Every palette mapping and idempotency: `nextgen_only_migration_test.dart`. Pre-connect Appearance: `nextgen_backup_restore_parity_test.dart`. | V |
| Text size / Appearance | Shared store/root scaler retained. Persistence across remount: `settings_redesign_test.dart`. Quick Entry native rendering remains a combined gate. | V / I |
| Imported themes, fonts, direction, bubble opacity, reactions, hearts, pet, radio, tour / Presentation | Shared presentation root/reading controls retained. Actual NextGen imported-theme surfaces/composer/transcript and popout contrast: `imported_theme_surfaces_test.dart`. Other presentation interactions need individual operational evidence. | V / I |
| Inline embeds / Presentation | Ask/Always/Off, host allowlist, HTTPS, redirects, body/decoded-size caps and settings persistence: `inline_embeds_test.dart`, `inline_embeds_recheck_test.dart`, on actual NextGen assistant transcript. User-bubble Markdown differences are not claimed as equivalent (see gaps). | V / B |
| Chat density / Chat | Shared `ChatDensityStore`, visible setting, live NextGen bubble geometry: `nextgen_settings_behavior_parity_test.dart`. | V |
| Verbose mode / Chat | Live notifier expands thinking/tools and displays token metadata: `nextgen_settings_behavior_parity_test.dart`. | V |
| Session source filters / Chat | Existing profile-scoped exclusions feed NextGen session listing: `nextgen_settings_behavior_parity_test.dart`. | V |
| Reopen last chat / NextGen Chat | Existing NextGen preference/launch selection retained; upgrade precedence tested in `nextgen_only_migration_test.dart`. Full cold/warm session lifecycle gate remains. | I |
| Reply voice / Voice | Shared voice picker and NgReadAloud configuration retained. Platform inventory gates: `settings_platform_gating_test.dart`. Physical speech output not exercised. | I |
| Hands-free / Voice and composer | Toggle persists; actual NextGen controls and consent revocation when disabled: `nextgen_hands_free_parity_test.dart`. Device microphone/foreground/profile transitions require broader suites/manual review. | V / I |
| Auto-speak / Voice | Shared preference and NextGen read-aloud consumer retained; platform inventory tested, actual audio not verified here. | I |
| Barge-in / Voice | Shared preference and NgReadAloud/barge-in integration retained; platform inventory tested, live speech interruption not verified here. | I |
| Wake word, voice engine / Voice | NextGen engine/wake panels retained, no interface branch. Parked build excludes prohibited audio UI/side effects in `test_automotive`. Non-parked wake hardware remains pending. | I |
| Local notifications, sounds, mute, per-kind, recent/test / Notifications | Shared stores/settings/notification service retained. Settings persistence/category inventory tested. Native notification delivery/actions still require combined authority and OS gates. | I |
| Mobile push / Notifications | `main.dart` revalidates `isRouteCurrent` before opening and fences async hints against account/signature changes. Entry routing tested in `nextgen_push_and_routing_parity_test.dart`; do not equate that with all approval-owner root suites passing. | I |
| Background work / Device | Root observes `nextGenOngoingActivities`, merges activities into ongoing notifications. Publication of running chats is tested in `nextgen_push_and_routing_parity_test.dart`; Android foreground-service/native delivery is pending. | V / I |
| Keep awake / Device | Shared controller and NextGen active-turn signal retained. Operational wakelock not exercised here. | I |
| Desktop integration / Device | Shared tray, close-to-tray, hotkey and Quick Entry services retained. Actual desktop lifecycle/native windows remain pending. | I |
| Keyboard shortcuts / Device | Shared stores/shortcuts retained; platform settings gates and actual NextGen composer geometry exercised. Whole-app keyboard/navigation authority not yet fully migrated. | I |
| Connections / Home and Settings | REST setup and legacy edit/API-key/dashboard controls reachable: `nextgen_legacy_rest_parity_test.dart`. Mutating every credential/proxy control end-to-end is not implied by reachability. | V / I |
| Models / Settings and More | `NgModelsPage` retains defaults, fallbacks, auxiliary models, effort, usage and OAuth links. Shared inventory tested; operational provider mutations remain an independent gate. | I |
| Model-picker visibility / Settings | Unified `models.picker` entry retained; no Classic/NextGen settings scope. Inventory tested; detailed picker suite migration remains in backlog. | I |
| Provider OAuth / Settings and More | Shared `ProviderOAuthScreen` retained. No live provider authorization performed. | I |
| Privacy / Security | Shared privacy action retained; Play test confirms privacy link and absence of updater controls. | V |
| Encrypted backup / Settings and Home restore | NextGen preference export/import, Classic-only backup theme migration and first-run Restore/Appearance entrypoints: `nextgen_backup_restore_parity_test.dart`. File-picker/crypto rollback and every startup failure suite still need final coverage. | V / I |
| About, licenses, updater / About | Shared About/license registration retained. Native/Play/parked inventory gates tested; license presentation/full updater workflow not executed here. | I |

## Feature and transport inventory

| Old feature / entry | Current path and actual evidence | State |
|---|---|---|
| Legacy non-single-login REST/API-only accounts / Home → Chat | `NextGenGateway.sessionApi` and REST chat client use health + Bearer API key, sessions/history and SSE. `nextgen_legacy_rest_parity_test.dart` exercises real HTTP boundaries, not a fake Classic screen. | V |
| Multiple accounts/profiles | `ConnectionManager`, profile switcher, parked NextGen gateway runtimes retained. Startup precedence/data preservation tested. Parallel pending-roster/profile replacement and same-ID mutation revocation tested in `parallel_workspace_entrypoints_test.dart`. Whole-root notification/profile authority remains blocked by unmigrated suites. | V / B |
| Attachments, drop, clipboard, large paste, capture / Chat | Shared draft/preview/capture services retained. `desktop_capture_test.dart` proves capture becomes a draft, sends nothing, cleans the private folder, rejects unsafe output and hides unsupported capture. Other Classic-only attachment/wire suites remain unresolved, not deleted. | V / B |
| History, edit, rewind, regenerate, fork/branch / Chat and History | Actual NextGen edit confirmation/cancel, exactly one truncating submit, narrow history entry and branch confirmation: `history_branch_confirm_widget_test.dart`. Durable-history lookup, live interruption, no-stop feedback and stale archived-row removal: `history_rewind_review_probes_test.dart`. All older wire/owner regressions still need migration. | V / B |
| Failure/orphan/prepared-image/composer recovery / Chat | Shared services retained. `composer_orphan_recall_test.dart`: only exact terminal absence permits recovery; clear/replacement/account ABA fences; provenance rejects foreign account/alias/unscoped sources. `new_chat_draft_carry_test.dart`: per-chat/new-chat isolation and restart persistence. Broader retained-recovery/receipt tests remain blocked. | V / B |
| Approvals, clarify, sudo, secret, vault, setup, catalog / Chat | Actual NextGen request handling/shared cards retained. No permission bypass or test-only Classic implementation introduced. Root/security test compile failures are a release blocker, not obsolete layout tests. | B |
| Slash/snippets/references/emoji/context/reasoning / Chat | Existing NextGen/shared integrations retained. Composer layout and recall exercised; all slash/control/wire cases not fully migrated. | I |
| Transcript export/share and archive / Chat actions | `nextgen_chat_actions_parity_test.dart` executes direct export and archive. Shared secure history/import paths retain redaction checks in `foreign_import_widget_test.dart`. Native share and older Android export regression migration remain pending. | V / I |
| Dictation/read aloud/wake/live voice / Chat | Shared voice controller and NextGen engines retained; real hardware not used. Parked build tests verify prohibited audio UI/side effects remain absent. | I |
| Recorded clips: record/review/transcribe / Chat | Actual NextGen VoiceRecordingControls tested through record/review/transcribe in `nextgen_chat_actions_parity_test.dart`. Physical recording/playback remains pending. | V / I |
| Hands-free conversation loop / Chat | Actual controls and disabling consent tested in `nextgen_hands_free_parity_test.dart`. | V / I |
| Pin/rename/archive/delete/search/sort/project move / Chats | Sidebar shared/session services retained. Local pin fallback and Move-to-project entry tested in `nextgen_chat_actions_parity_test.dart`. AI search rewriting is not implemented by current `SessionSearchAccess`; see blockers. | V / B |
| Unassigned chats / Classic More | No equivalent reachable unassigned-chat browser found in NextGen More/Projects. Do not infer this from presence of project move controls. | B |
| Legacy Spaces / old SessionList | `NgProjectsPage` supplies profile-scoped ChatSpaceStore to ProjectsPane; migration preview tested in `nextgen_more_and_navigation_parity_test.dart`. Separate obsolete Spaces screen not restored. | V |
| Provider usage analytics / Classic More | OpenRouter/OpenAI/Claude/DeepSeek routes present; actual entrypoints tested in `nextgen_more_and_navigation_parity_test.dart`. Live provider data not queried. | V / I |
| Open authenticated dashboard / Classic More | More link tested in `nextgen_more_and_navigation_parity_test.dart`; live browser auth remains pending. | V / I |
| Cron editor/runs and schedule / Classic Crons/More | Shared editors and NextGen scheduled view retained. Cron run delegates to owner callback rather than removed ChatScreen: `nextgen_more_and_navigation_parity_test.dart`. Cron browser scope/refresh suites remain unresolved. | V / B |
| Memory/graph, skills, capabilities, tools/MCP, browser vault, policy, YAML | Shared screens/services retained through More/Capabilities/Config. No complete operational proof for every admin operation in this continuation. | I |
| Fleet/SSH/managed SSH/updates/webapp, profiles/bundle/transfer, workers, host ops, Kanban, bots | Shared implementations retained; Bot chat uses NextGen, no Classic fallback. Actual external host mutations intentionally not performed. | I |
| Terminal/files/assets/projects/root/git | Shared owner-bound services/screens and NextGen entrypoints retained. Individual old shared/authority suites must still migrate. | I / B |
| Parallel Workspace / Classic workspace | Actual NextGen phone/wide gateway **and REST** paths exercised in `parallel_workspace_entrypoints_test.dart`, including history, drafts, two panes, per-profile reads and same-ID mutation revocation. This continuation fixed roster/resume-picker use of dashboard API for REST-only connections. | V |
| Popout / desktop windows | NextGen-only popout retained; imported-theme popout surfaces tested. Native popout smoke runner was not launched. | I |
| Deep links/share/Quick Chat / old Home/Workspace | `nextgen_push_and_routing_parity_test.dart` proves pushed routes pop, `/projects` targets Projects, unknown `/open` prefill survives and ongoing activity is published. All cold/warm OS entrypoint and notification authority gates remain. | V / B |
| Desktop tray/Quick Entry/toasts/shortcuts/accessibility | Shared implementations retained. Large-text/RTL settings and desktop/phone composer geometry tested. Native OS actions and full root/navigation authority not proved. | I / B |
| Parked automotive and Play policy | Real opt-in suites pass with `ARES_PARKED_AUTOMOTIVE=true` and `ARES_PLAY_BUILD=true`. No native/vehicle build performed. | V |

## Retention and removal

`6736b615` removed Classic Home/Workspace/Chat/parallel screens, obsolete SessionList/Spaces/ModelManagement screens, Classic pane/shell/chooser widgets and mutable interface routing. Main, Cron, Bots and Popout production consumers now use NextGen. Shared core stores, models, networking, backup, certificates, history/composer, notification authority, platform integrations and administration screens remain. This continuation does not restore deleted production UI or introduce fake Classic testing APIs.

Eleven unused chooser/Classic-only settings localization keys were removed from **all 14 ARBs**, with generated localizations regenerated. Historical release notes/translations remain historical; credential/REST terminology was not blindly renamed. `README.md` now labels this as an unshipped NextGen-only branch and removes active setup-switch guidance.

## Reviewed retirement/replacement mapping

No entire shared/security test file was deleted to obtain green analysis. The eleven inherited dirty files were reviewed; removed duplicate Classic branches map as follows. Same-file coverage below mounts actual NextGen widgets/services, not copied Classic code.

| File | Retired portion | Retained/replacement contract |
|---|---|---|
| `composer_orphan_recall_test.dart` | Duplicate ChatScreen harness | Same-file NextGen recall, terminal-absence proof, undo/source retention, account ABA/provenance and cold-restart cases. Removed dead Classic boolean/throw harness. |
| `desktop_capture_test.dart` | Duplicate Classic attach-sheet integration | Same-file NextGen capture-as-draft/no-send and unsupported capability, plus shared private-folder/path validation, permission and cleanup cases. |
| `desktop_composer_layout_test.dart` | Classic-only pill geometry and list/detail pane cases | Same-file 20 NextGen Windows/macOS/Android cases at two text scales, docked/sidebar widths and idle/draft/running states. An inherited narrow-width regression was observed RED and corrected, not hidden by weakening assertions. |
| `foreign_import_widget_test.dart` | Duplicate Classic owner/client harness | Same-file NextGen host import pagination/filter, redacted previews, confirmation before mutation, immutable destination profile, idempotent reopen and unsupported state. Dead Classic branches removed. |
| `history_branch_confirm_widget_test.dart` | Duplicate Classic edit/history integration | Same-file NextGen cancellation/no-send, one confirmed truncating submit and narrow More-history branch confirmation. |
| `history_rewind_review_probes_test.dart` | Classic transport harness, duplicate optimistic-removal case | Unique Classic P1/P1b/P4 contracts were **not dropped**: new actual NextGen live-interrupt, non-stopping-turn feedback and full durable-history confirmation cases replace them. Existing P3 checks archived rows leave the view and exact wire row identity. |
| `imported_theme_surfaces_test.dart` | Duplicate Classic ChatScreen composer/transcript | Same-file actual NextGen imported-theme composer/transcript/popout contrast plus shared token/widget contrast matrix. Classic-named shared theme-token tests remain intentionally: they still exercise retained code. |
| `inline_embeds_test.dart` | Duplicate Classic transcript harness | Same-file actual NextGen Ask/Always/Off network-consent tests and retained provider matching/HTTPS/body/image caps. |
| `inline_embeds_recheck_test.dart` | Duplicate Classic transcript/settings harness and Classic-specific colored user-Markdown assertions | Same-file actual NextGen assistant consent, hostile-host isolation, cross-host redirects, caps, link contrast and settings reset. NextGen literal user bubbles do not provide equivalent user-Markdown embeds; this is recorded as a parity gap below, not counted as a migrated capability. |
| `new_chat_draft_carry_test.dart` | Duplicate Classic ChatScreen harness | Same-file NextGen per-chat/new-chat draft isolation, cleared draft, restart and account/profile exclusion. Removed dead Classic boolean/throw harness. |
| `parallel_workspace_entrypoints_test.dart` | Classic WorkspaceScreen harness | Replaced with actual NextGen **REST-only and gateway**, phone and wide integration; profile-replaced pending roster and same-ID account mutation continue to revoke the owner/panes. |
| `certificate_file_picker_test.dart` | Obsolete Home/Add/Classic entry sequence (no assertions retired) | Real NextGen connect screen → retained REST editor; all 16 security/import/rollback/password/disposal cases retained and passing. Isolated the actual connect screen from unrelated process-global application route state. |
| `bots_review_regression_test.dart` | Removed `classicChatBuilder` injection in standalone-bot case | Actual standalone BotChatPage now creates a NextGen gateway scoped to researchbot without changing the saved work profile; adjacent real roster test still asserts canonical stored session identity and ambient-scope case remains. All 28 cases pass. |

## Bugs found by execution (RED → GREEN)

- **Silent refused rewind:** the migrated Classic P1b contract failed on NextGen: no submit occurred, but the user received no explanation. Actual widget test RED in `ares-ng-rewind-red.jsonl`; NextGen now displays localized `rewind_turn_busy` only for the still-mounted same controller while it remains running. It neither retries nor sends automatically. GREEN: `ares-ng-regressions-green.jsonl`.
- **Narrow model-pill cap:** inherited `7b6ebbad` conditionally removed the free-width Spacer. Phone geometry assertions failed for default/long model names at both text scales in `ares-ng-dirty-tests.jsonl`. Restored the half-free-width constraint without changing tests. GREEN: `ares-ng-regressions-green.jsonl`.
- **Staged certificate feedback:** after migrating the real REST editor fixture, `new unprotected half retires an earlier password retry` still failed because the staged PEM filename was not rendered. The shared editor now displays the selected staged certificate name; password retirement, debounce cancellation, crypto/file ownership and disposal assertions were not weakened. RED: `ares-ng-reviewed-final.jsonl`; GREEN: `ares-ng-reviewed-green.jsonl` (all 16 certificate cases).
- **Parallel legacy REST roster:** adding NextGen REST coverage in place of the retired Classic REST harness found an empty roster (dashboard adapter used for an API-only account). RED: `ares-ng-parallel-rest.jsonl`. Both workspace roster and pane resume picker now use `sessionApi`; dashboard-only source/preference methods are type-guarded. Unknown REST subagent preference remains unknown, preserving server admission. GREEN: `ares-ng-parallel-rest-green.jsonl`.

## Open completion gates

1. Migrate the remaining Classic-importing shared/security/authority tests. They are **not** blanket-obsolete: root alias/background/navigation authority, approvals, received/retained recovery, legacy permission guidance, lifecycle, browser/cron scope and other meaningful assertions remain. Project-wide fatal-infos analysis is not clean.
2. Restore an equivalent reachable **Unassigned chats** view, or explicitly obtain product approval to drop it. No approval to drop it is assumed.
3. Resolve **AI session-search mode** parity. The retained access service explicitly offers literal server search, not AI rewriting; the existence of an enum/persisted AI mode is not working feature parity.
4. Resolve user-message Markdown/inline-embed parity or explicitly approve literal-only user bubbles. Assistant embed security parity is tested; user embed equivalence is not claimed.
5. Finish operational owner/profile/credentials/backup/notification revalidation coverage. Passing inventory tests and a subset of root routes are not substitutes for the remaining security suites.
6. Parent integrates local Android runtime work and spacing commit `15efaae1` after this tree stops. Neither was cherry-picked here. Combined analysis/full suite, native builds, local-runtime tests, physical/manual parity and debug side-by-side APK installation remain parent-owned and unperformed here.
7. No dependency, version, release, tag or external publication change. No emulator/native build access was used.

## Verification reports

Commands use `env -u PYTHONPATH`; Flutter test execution is serial (`-j1`). JSON counts distinguish visible test cases from hidden loading/teardown pseudo-tests, and require a terminal `done` event. Raw reports are local artifacts, not committed fixture output. Immutable copies and counted summaries are in `build/nextgen-only-verification/` (gitignored).

Focused execution before the final full run:

| Report basename | Exact scope / flags | Actual visible result |
|---|---|---|
| `ares-ng-parity-batch.jsonl` | `flutter test --no-pub -j1 --reporter json` with `nextgen_only_migration`, seven `nextgen_*_parity`, `settings_redesign`, `settings_platform_gating` files | 48 success, 0 failure/error/skip; done success |
| `ares-ng-regressions-green.jsonl` | `flutter test --no-pub -j1 --reporter json test/history_rewind_review_probes_test.dart test/desktop_composer_layout_test.dart` | 24 success, 0 failure/error/skip; done success |
| `ares-ng-parallel-rest-green.jsonl` | `flutter test --no-pub -j1 --reporter json test/parallel_workspace_entrypoints_test.dart` | 5 success, 0 failure/error/skip; done success |
| `ares-ng-automotive.jsonl` | `flutter test --no-pub -j1 --reporter json --dart-define=ARES_PARKED_AUTOMOTIVE=true test_automotive` | 10 success, 0 failure/error/skip; done success |
| `ares-ng-play-correct.jsonl` | `flutter test --no-pub -j1 --reporter json --dart-define=ARES_PLAY_BUILD=true test_play` | 2 success, 0 failure/error/skip; done success |

An initial Play invocation used the wrong define (`ARES_DISTRIBUTION=play`) and failed the suite guard; it is not represented as a product regression. The corrected invocation above passed. Earlier report files preserve RED evidence rather than invented baseline output.

### Final checkpoint gates and interrupted full-run correction

After the last source/test edit:

- `env -u PYTHONPATH flutter test --no-pub -j1 --reporter json` with the 13 reviewed files in the mapping (all except shared support) → `ares-ng-reviewed-green.jsonl`: **169 visible successes, zero failures/errors/skips**, 13 hidden loading successes, terminal `done.success=true`.
- The exact 10-file migration/settings command from the first table was repeated → `ares-ng-parity-final.jsonl`: **48 visible successes, zero failures/errors/skips**, 10 hidden loading successes, terminal `done.success=true`.
- `env -u PYTHONPATH flutter analyze --no-pub --fatal-infos lib tool test_play test_automotive` plus the 13 reviewed test files and `test/support/parallel_workspace_fixture.dart` → `ares-ng-focused-analysis-final.log`: **No issues found**. This includes production, Play/Automotive and tools, but is **not** the project-wide analysis gate.
- `env -u PYTHONPATH flutter analyze --no-pub --fatal-infos` → `ares-ng-analysis-final.log`: **1767 issues across 170 test files**, all diagnostic paths under `test/`. This is a hard blocker; no new ignore/exclusion file was added.
- `env -u PYTHONPATH flutter gen-l10n` and `env -u PYTHONPATH dart run tool/check_l10n_placeholders.dart` succeeded. Final placeholder report: `ares-ng-l10n-final.log`.
- `env -u PYTHONPATH git diff --check` is required clean at commit.

**The full-suite attempt did not complete and did not pass.** The command was `env -u PYTHONPATH flutter test --no-pub -j1 --reporter json`, owned by tracked process `proc_ec68986248c0` / PID 63817. It was deliberately terminated after exposing obsolete entrypoint fixtures and many missing-Classic compile failures, before the final certificate/bot fixture fixes. The process manager emitted `FULL_EXIT=0` while terminating the process; that notice is **not** successful suite evidence. The JSON contains no terminal `done` event and one unresolved loading case (`test/search_mtls_test.dart`). It was not overwritten by a second full run.

Frozen report: `build/nextgen-only-verification/ares-ng-full-interrupted.partial.jsonl`:

- 1088 `testStart`, 1087 `testDone`, 50 error events.
- Visible completed records: **943 success, 50 error, 1 skipped**; hidden completed records: 93 success.
- Of the 50 error results, 32 are suite-loading failures, 17 are behavioral/fixture failures (16 certificate entrypoint cases and one removed BotChatPage Classic seam), and one is an interrupted Windows presence probe accompanied by the Flutter harness error `Cannot close sink while adding stream`. The 17 fixture cases now pass in the 169-case final focused run; the 32 observed loading failures and the larger static migration backlog are **not repaired by that focused result**. The interrupted presence probe is not classified as a product regression without a completed rerun.
- SHA-256: `15a4b2d6ade016ea066833cd59dfa16ead1436308b9442480b579d11f3e66a28`.

Final focused report SHA-256:

- reviewed: `7c5d97ff3784f5ee69fe68634ab39e25dba2f6fa179a02b5d25b2af35c900171`;
- parity: `09fe2a86373d198eaf19eaf617ccc9c1188bd1e9bc4881e26faa7238607eeace`.

A completed full suite **after all edits stop** remains outstanding. This checkpoint intentionally reports that failure rather than calling an interrupted run green. Parent must not infer release readiness, final APK verification, or completion of all requested Classic parity from this commit. Composer horizontal input padding remains `(12, 12, 12, 6)` here; no contrary edit or cherry-pick of the parent's `(16, 12, 16, 6)` spacing change was made.
