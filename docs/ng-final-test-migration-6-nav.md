# NextGen final test migration 6 — navigation shard

Scope remained limited to the six assigned tests. Production, existing support,
other groups, dependencies, and shared documents stayed read-only. No Classic
shim, rename-only port, skip, ignore, exclusion, visibility-only substitute,
native build, emulator, pub operation, git staging, or commit was used.

## Final execution summary

Every file reached its own terminal JSON `done` through the required slot
wrapper with `flutter test --no-pub -j1 --reporter json --timeout 30s`.

| File | Current cases | Success | Observed product RED | Explicit prerequisite | Terminal log |
|---|---:|---:|---:|---:|---|
| `browser_refresh_authority_test.dart` | 5 | 2 | 3 | 0 | `nav-browser-final2.jsonl` |
| `composer_resume_hosts_test.dart` | 4 | 4 | 0 | 0 | `nav-composer-final4.jsonl` |
| `quick_chat_lifecycle_test.dart` | 8 | 7 | 1 | 0 | `nav-quick-final.jsonl` |
| `session_list_archive_menu_test.dart` | 23 | 8 | 15 | 0 | `nav-archive-final4.jsonl` |
| `workspace_project_move_rows_test.dart` | 12 | 10 | 2 | 0 | `nav-project-final2.jsonl` |
| `workspace_terminal_review_test.dart` | 7 | 5 | 0 | 2 | `nav-terminal-final4.jsonl` |
| **Total** | **59** | **36** | **21** | **2** | **0 skipped** |

The terminal events and times were:

- browser: `done=false`, 2654 ms
- composer: `done=true`, 7324 ms
- quick chat: `done=false`, 5757 ms
- archive/menu: `done=false`, 5813 ms
- project move: `done=false`, 4740 ms
- terminal: `done=false`, 8453 ms

Focused fatal-info analysis is clean:

```text
[Ares verification slot 1; wait=0.0s]
Analyzing 6 items...
No issues found! (ran in 2.9s)
```

Evidence: `build/ng-final-migration-6/nav-analysis-terminal.log`.

## Per-file equivalence and restored coverage

### Browser refresh authority

The retired Classic Chats/Crons/Activity aggregate maps to one retained
`NgSessionsModel` rendered by `NgSessionsSidebar`. Archive reads map
independently to `NgArchivedPage`.

Retained assertions:

- a held Crons read cannot replace the confirmed Chats title;
- the post-rename Chats refresh is an explicit new physical read;
- a late Crons result cannot rewrite the NextGen title owner;
- archive recovery is independent of a held active-session scan; and
- explicit archive refresh must fence the older initial archive snapshot.

The rename is persisted through the production API/model controller boundary.
This avoids conflating refresh ownership with the separate production
`ngPromptText` reverse-animation controller-disposal defect.

Final result: two title/physical-refresh cases pass. The three archive-page
cases reach the actual page and fail on its absent operational refresh owner.

### Composer resume hosts

The three retired host shapes map to:

- `NgParallelWorkspacePage` / `NgParallelChatPane`;
- `resumableChatRoute` for a pushed cron/notification-style host; and
- `PopoutChatApp`.

The cases retain real roster reads, stored IDs, add-without-removing the prior
workspace pane, replacement of only the pushed route, pop-out stacking, and
Close returning to the underlying host.

The original construction-site audit was restored against actual NextGen
`NgChatView` construction. Every stored-session host must supply
`onResume:`; the two bot preview/editor constructors are the precise
rosterless exemption. All four cases pass.

### Quick chat lifecycle

Six digest contracts remain intact. The two widget cases use the actual
`ng-brand-new-chat` button, production `NgChatController` send path, returned
stored ID, real Project picker, and cwd. Project exclusion passes; one-off
72-hour registration is RED.

### Session archive/menu authority

The removed `SessionListScreen` maps to `NgSessionsSidebar` /
`NgSessionsModel`; the separate archive projection maps to
`NgArchivedPage`. The rewrite now contains 23 cases and restores the
contracts identified by the parent coverage audit:

- physical paging reset after none / older-page / full-refresh pre-change
  reads, with exact expected offsets 0 then 2;
- held older-page and full-refresh responses containing both the target and an
  archived server-pinned backfill;
- exact legacy REST Bearer owner, path, PATCH body, and GET read-back;
- separate PATCH failure and accepted-PATCH/failed-GET behavior, including an
  operational Retry requirement;
- disposal during both PATCH and GET phases;
- transport-confirmed removal, no optimistic disappearance, later physical
  unarchive, retry after failure, and disposal;
- duplicate plus conflicting stale Archive/Rename/Delete callbacks;
- server and AI rich-hit archive/unarchive matrices with stale success and
  stale failure, exact AI provider/model/query rewrite, pin clearing, excerpt,
  owner, and every rich metadata field;
- archived search with an empty ordinary list;
- an older ordinary read omitting a confirmed unarchive;
- archived rich content search and archive-page restore.

Paging setup uses one bounded physical `loadMore` page offscreen, then starts
the explicit held older/full request. This avoids the model's legitimate
multi-page 20-chat fill loop intercepting the wrong fixture gate.

### Project move rows

Retired Classic All/Unassigned/Archived filter cards and standalone views map
to the one production NextGen row action sheet. Presentation is asserted once;
the rest is operational through `ProjectsRepository` and exact
`session.workspace.move`.

Retained/restored assertions include:

- Pin/Move/Rename presentation;
- exact session key and destination cwd;
- complete row metadata and unrelated-row independence;
- held project picker ownership;
- session data refreshed while move RPC is pending;
- held pre-move session metadata plus concurrent rename;
- a second row moving while the first RPC is pending;
- cancel/retry, same-frame double callback, picker-load disposal, and remote
  success/failure disposal; and
- archived move-before-restore through the actual `NgArchivedPage`.

Ten pass. Double callback single-flight and archived move-before-restore are
observed REDs.

### Terminal review

Clipboard/review tests now use a real loopback `HostTerminalFixture`,
`NextGenGateway`, `TerminalChatLink`, and the production terminal page.
The widget-test `HttpOverrides` is removed for this loopback fixture, the
test waits for the actual host-terminal websocket upgrade, and owner release
timers are drained before teardown.

Retained operational assertions:

- macOS and Linux paste shortcuts map to the production reviewed intent;
- no xterm `PasteTextIntent` bypass remains;
- keyboard, drop, and secondary-mouse paste show the payload and send no bytes
  before confirmation/cancel;
- stale-chat input is refused and sends no bytes;
- explicit gateway Close produces exact
  `{profile: work, attach: <terminal-id>, action: close}`; and
- Windows/POSIX minimal environment contracts.

Those five non-native cases pass. The two local-process cases remain enabled
and fail with explicit `PREREQUISITE` messages because
`ARES_TERMINAL_FIXTURE_HELPER` is unavailable. They are not product bugs,
skips, or native-build requests.

## Observed product REDs and source traces

### NAV-ARCHIVED-PAGE-REFRESH — 3 cases

Observed failures:

- `archive retry is independent of a held active chat scan`;
- `recovered archive survives completion of an older active scan`; and
- `explicit Archived refresh must not finish on pre-refresh snapshot`.

All three find zero `RefreshIndicator` widgets on the actual archive page.
`NgArchivedPage` has one post-frame `_load`; errors render a static
`NgEmpty`, successful loads do not clear `_error`, and no generation fence
exists (`lib/nextgen/ui/more_page.dart:512-590`).

### NAV-QUICK-1 — 1 case

`a quick chat is recorded with its 72 h deadline` sends through the actual
controller, obtains the stored ID, then observes
`QuickChatStore.isQuick(id) == false`. Project exclusion passes.
`NgMainPage._newChat` only calls `_openId(null, '')`
(`lib/nextgen/ui/main_page.dart:1213-1222`) and never registers the stored
result.

### NAV-ARCHIVE-RETRY — 2 cases

Both a rejected PATCH and an accepted PATCH followed by failed GET retain the
row and surface HTTP 500, but expose no `Retry` action. The sidebar catch path
only emits a toast (`lib/nextgen/ui/sessions_sidebar.dart:938-966`).

### NAV-ARCHIVE-PAGING — 3 cases

After confirmed archive, expected/actual physical offsets were:

- none: expected `[0, 0]`, actual `[0, 2]`;
- held older: expected `[0, 2, 4, 0]`, actual `[0, 2, 4]`;
- held full: expected `[0, 0, 2, 0]`, actual `[0, 0, 2]`.

Archive calls `model.remove`, which removes rows but neither resets
`_serverOffset` nor establishes a new paging generation
(`sessions_sidebar.dart:585-598,938-946`).

### NAV-ARCHIVE-BACKFILL — 2 cases

Both held older-page and held full-refresh responses retain
`archived-pin` in the active model. The stale target is fenced, but ordinary
chat projection does not reject archived server-pin backfill.

### NAV-ARCHIVE-CALLBACK — 1 case

After one Archive choice, invoking captured stale Archive/Rename/Delete
callbacks produces three null-check errors instead of harmlessly fencing the
obsolete callbacks. Action-sheet callbacks directly pop their captured
Navigator context (`sessions_sidebar.dart:804-835`).

### NAV-ARCHIVE-SEARCH — 7 cases

The server/AI stale-success/stale-failure matrix, empty-ordinary-list case,
ordinary-read omission case, and basic archived rich search all lose the hit.
`NgSessionsModel._projectSearch` explicitly discards every archived result
before assigning sessions or excerpts
(`lib/nextgen/ui/sessions_sidebar.dart:170-177`). The tests retain exact
rewrite/provider/model, wire mutations, pin state, excerpt, lineage, timestamps,
counts, model, source, preview, and owner assertions.

### NAV-MOVE-DOUBLE — 1 case

Two same-frame invocations of the captured Move action open the picker but
produce zero `session.workspace.move` calls, rather than exactly one. The
action sheet has no per-row in-flight fence and each callback directly pops
the sheet (`sessions_sidebar.dart:804-835,925-926`).

### NAV-ARCHIVED-MOVE — 1 case

The actual archived row exposes no `Move to project`. `NgArchivedPage`
provides only Restore and open (`lib/nextgen/ui/more_page.dart:570-587`).
The enabled case still requires exactly one
`session.workspace.move {session_key: archive, cwd: /srv/project-b}` before
any restore.

## Terminal prerequisites

Exactly two failures are environmental prerequisites:

1. packaged local PTY Close/death contract;
2. descendant/background process cleanup.

Both require `ARES_TERMINAL_FIXTURE_HELPER`. Native builds were forbidden and
no helper was present. The five gateway/clipboard/view/environment cases are
real operational passes and do not depend on that helper.

## Final evidence

- `build/ng-final-migration-6/nav-browser-final2.jsonl`
- `build/ng-final-migration-6/nav-composer-final4.jsonl`
- `build/ng-final-migration-6/nav-quick-final.jsonl`
- `build/ng-final-migration-6/nav-archive-final4.jsonl`
- `build/ng-final-migration-6/nav-project-final2.jsonl`
- `build/ng-final-migration-6/nav-terminal-final4.jsonl`
- `build/ng-final-migration-6/nav-analysis-terminal.log`
- `build/ng-final-migration-6/coverage-audit.md`

All final logs contain terminal `done` events. No case is skipped or ignored.
