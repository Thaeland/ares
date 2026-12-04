# NextGen final test migration, shard 2

**FINAL: all 25 owned files are migrated and executed.** Fatal-infos analysis of all 25 tests plus all five new fixtures passes. The completed final whole-manifest run has **167 visible successes, 211 visible errors, zero skipped cases, 26 hidden successes, zero loading errors**, and `done.success=false`. This is source-migration completion, **not passing parity or release readiness**. The [final executed gate](#final-executed-whole-manifest-gate) supersedes the intermediate/predicted checkpoints retained below.

Worktree `ares-ng-final-tests-2`, branch `fix/ng-final-tests-2`, base `b8dc473c`.
Production and pre-existing support are read-only. This document is updated with the exhaustive manifest mapping and completed verification below; it is not a release-readiness claim.

## First verified chunk

Fatal-infos analysis of the two root suites, foldable suite and `support/ng_migration_d2_chat.dart` is clean (`root-fold-analysis.log`). Completed full three-file execution (`root-fold-final.jsonl`) is recorded below; these are enabled behavioural RED tests, not compile failures.

Foldable tests retain all original five contracts: three device widths, keyboard-open usability, non-overlap, minimum 44×44 send target and centered 800 dp readable cap. Actual NextGen Send is 40×40, so four cases fail the unchanged accessibility minimum. The wide composer is 976 dp, failing the original readable-cap contract. Trace: `chat_view.dart` `_composer`/`_composerColumn`, unconstrained full-width Container and 40 dp send control. No production edit or lower threshold was made.

## Root authority regression found during migration

`application_root_navigation_authority_test.dart` and `notification_session_page_cancellation_test.dart` retain the real application root, native-notification dispatch, actual REST/HTTP transport, owner/account mutation fences, delayed body/page reads, push revocation/expiry, single-flight and mTLS assertions. Only the actual mounted destination changed to `NgChatView.chat.storedId` and its immutable gateway connection. No Classic adapter was introduced.

NextGen's sidebar/dashboard traffic is independent of authoritative notification resolution. The loopback root fixture now uses `/dashboard` for NextGen dashboard traffic, keeping the original Bearer-authenticated `/api/sessions` authority boundary unchanged. The IO-only pagination fixture separately records the existing authoritative 50-row lookup pages and all background traffic (NextGen sidebar pages are 60 rows).

**Observed product RED:** `main.dart` declares `notificationClientFactory` and `testNotificationSessionLookup` but does not use either. `_openNotificationSession` routes directly with `routeNotificationToNextGen` (around lines 1042–1050), instead of resolving the canonical stored session under the original asynchronous owner fence. Thus no authoritative lookup enters the held boundary. This is not fixed by merely finding a visible NextGen composer. The complete original late-page/body/account/push contracts remain enabled but their downstream assertions cannot be reached until authoritative resolution exists.

Reproduction, using the mandatory shared verification slot:

```
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/application_root_navigation_authority_test.dart --plain-name 'equivalent ordinary taps share one held lookup and one route'
```

`build/ng-final-migration-2/root-probe.jsonl`: completed terminal done false; one visible error, two hidden loading successes (the second loaded file had no name match), zero skips. The failure is `Navigation boundary did not arrive`, at the held authoritative lookup, not a missing Classic import. Earlier `root-initial.jsonl` includes incorrect fixture accounting of independent NextGen background traffic and is diagnostic only, not the final gate.

# Complete original-to-NextGen mapping

All 25 manifest files have been migrated. The source maps below retain the unique contracts and explain layout/API retirements. Source-predicted REDs are not claimed as executed results.


# Render coverage and source audit

These are the migration-time source traces. Observed execution and final per-file results are reported in the verification section, not inferred from these predictions.

## Original-to-NextGen behavior map

### test/chat_density_chat_screen_test.dart — all six original cases

The old ChatScreen REST fixture is now a real `NextGenGateway(restHttpClient:)`
plus `NgChatController.open()` and `NgChatView`. Every fixture asserts GET-only
traffic, `Authorization: Bearer *** the exact stored-session messages
path, and both loaded message contents.

1. Stored compact launch → compact actual user-bubble insets are smaller in
   both dimensions than a subsequent comfortable setting.
2. Missing saved value → comfortable initial preference and geometry, followed
   by an actual smaller compact layout.
3. Stale compact broadcast with absent saved key → persisted default must win;
   both notifier state and relative actual geometry are checked. **Expected RED**.
4. Live settings change → save compact and comfortable through ChatDensityStore,
   observe both geometry transitions on the same mounted chat, retain the same
   controller item objects and exact user/assistant content.
5. Compact accessibility → screen-reader semantics must identify You and Hermes
   with their respective message contents exactly once. **Expected RED**.
6. Comfortable accessibility → the same exactly-once role/content semantics
   contract, including no duplicate message speaker. **Expected RED**.

Retired layout detail: Classic's visible comfortable sender headers and its
specific compact/comfortable inset constants. The replacement explicitly tests
NextGen's role-specific content, actual geometry, persistence, live updates and
speaker semantics. Colour/alignment alone is not treated as accessible speaker
identity. No accessibility contract was retired.

### test/chat_quick_actions_test.dart — six original cases, nine replacements

All interactions mount actual NgChatView/controller. No fake MessageBubble or
replacement retry callback exists.

- Default/opt-in action-row layout → unfinished replies have no completed-reply
  actions; completed replies expose inline copy/read/retry and one SelectionArea
  covering the reply. Rendering must not submit a prompt.
- Missing callbacks → actual admission conditions: a running turn withholds
  regenerate while completed-reply copy remains available. NextGen owns its
  read-aloud controller rather than receiving an optional bubble callback;
  unavailable playback is exercised through a failing platform speaker prepare,
  with no spoken text, no residual reading identity, visible failure feedback,
  and no prompt submission.
- Retry callback wiring → actual UI retry calls the production controller,
  performs one `session.history` read for `render-runtime`, and sends exactly one
  `prompt.submit` with the original prompt, durable row 41,
  `confirm_truncate`, `confirm_empty_truncate`, and nonempty submission ID.
- Newest reply rule → a two-turn transcript exposes only one regenerate control;
  pressing it submits only the second prompt with durable row 43 and preserves
  the earlier answer. NextGen intentionally allows copying older replies.
- Long-press full-action sheet → NextGen's direct inline selection replaces the
  sheet/Select text dialog. Long-press obtains the real selectable region's Copy
  action, invokes it, and checks actual nonempty selected message text at the
  clipboard channel. Copy/read/retry remain reachable and nothing is submitted.
- Full-message Copy → exact `A finished answer` bytes at Clipboard.setData plus
  the actual localized NextGen copied feedback.
- Read-aloud callback presence additionally becomes an operational test: actual
  NgReadAloud dispatches the exact reply to a fake platform speaker, binds its
  reply identity, then the real Stop action cancels playback and clears identity.

Retired only the Classic opt-in flag, action widget keys, optional callback
shape, and full-action-sheet layout. Their replacement coverage is above;
selection, clipboard, retry identity and capability feedback were not reduced
to control visibility.

### test/hermes_deeplink_platform_test.dart — all seven original cases

- Android, iOS/macOS, Windows and Linux source registration/channel/primary
  window assertions are retained unchanged; these do not claim native execution.
- Cold getInitialLink publication/one-shot consumption and warm onDeepLink
  validation/rejection remain unchanged.
- Warm Classic WorkspaceScreen integration → actual `NgMainPage` in NgScope
  with a real REST NextGenGateway. Platform-channel delivery selects the known
  `s-warm` session, fetches its history, renders the existing answer, and places
  `Check the logs` in the actual `ng-composer-field`. Checks the controller's
  exact stored ID, `/api/sessions/s-warm/messages`, bearer credentials on all
  HTTP requests and **zero POSTs**. No test-only session navigation callback.

### test/message_links_test.dart — all original contracts retained

Every former standalone MessageBubble test hydrates actual production
NgChatController items and mounts NgChatView. Both roles and both brightness
modes remain. The files boundary is a RemoteFilesClient probe; delegated
transcripts retain the real DelegatedTaskTimeline/DelegatedTaskController.
Their tiny history fixture is copied into the new named helper, so no other
worker's test library is imported.

- Six role/files/brightness combinations: exact APK and release URLs, no launch
  during render, external-browser flags, empty headers, no file download and
  no accidental message-action sheet.
- Bare URL including query/fragment, LAN angle autolink, reference link, and bold
  link: exact destinations preserved.
- All shipped locales still resolve translated failure feedback.
- Mixed web/MEDIA: web opens only the web destination, then the file action asks
  for exactly `/srv/my report.pdf`, with no second external launch.
- Classic Select text dialog → direct production SelectionArea. Long-press
  selection sends no URL, then tapping the same link still opens it while the
  transcript remains mounted. The separate quick-actions test proves selected
  text reaches the clipboard.
- Launcher false/PlatformException: user-visible failure, no unhandled exception.
  **Assistant path expected RED.**
- Late false result after transcript disposal: no snackbar/dialog/exception.
- All 13 unsupported/null/empty/relative/file/script/data/intent/mail/artifact/
  malformed inputs remain independent inert-external-launch assertions, now for
  both user and assistant roles (26 cases instead of one loop). This prevents
  the first bad href from hiding later regressions. **Several assistant cases
  expected RED.** Delivered-file preview handling is still a separate transport
  from external URL launch, as in the mixed-content case.
- Inline and fenced code link examples remain inert.
- Phone/wide delegated task failure modals remain visible above their origin;
  closing feedback restores the original task and closing the task is harmless.
- Phone/wide false/error completion after pop but before unmount: the obsolete
  Classic selection-dialog route is replaced by a pushed real NextGen transcript
  route. Checks exact origin route revocation, still-mounted origin context,
  no failure UI, eventual disposal and no exception. Delegated-task modal cases
  remain unchanged. **Assistant thrown-completion cases expected RED.**
- Delegated link opening still cannot fetch history again.

### test/theme_timeline_density_test.dart — full palette/brightness matrix

Every original HermesPalette goes through
`NextGenPreferences.mapClassicPalette`, including palette aliases, and mounts
real NextGen transcript content under the resulting NextGen theme. Both
brightness values and both densities remain exercised.

- User fill and Markdown text ink match actual NgColors; assistant Markdown ink
  matches its unfilled transcript surface. Both text contrasts remain >= 4.5.
- Live compact setting has smaller horizontal/vertical actual user insets and
  reduces measured conversation height without replacing message contents.
- Classic-specific sender-header, bubble margin and assistant-fill constants
  retire only in favor of the above actual NextGen layout/contrast checks.
  Speaker accessibility remains explicitly covered in the density suite.
- Shared GatewaySubagentCard still starts collapsed, expands a mixed group,
  preserves completed/failed/interrupted/cancelled/unknown icon/color/semantic
  labels and >= 4.5 contrast, and retains the running spinner color and exact
  localized active count. It is mounted under the same actual NextGen theme.

## Source-traced expected RED blockers (all enabled)

### R-DENSITY-DEFAULT: absent persisted key fails to reset stale broadcast

`lib/nextgen/ui/chat_view.dart:1144` (`didChangeDependencies`), specifically
1151–1153, reads ChatDensityStore only when the preference key exists.
`lib/core/services/chat_density_preference.dart` makes a missing key resolve to
comfortable, but the view never asks the store in this case. A prior compact
broadcast survives. Test: `stored default wins over a stale density broadcast`.

### R-SPEAKER: transcript role is not exposed to screen readers

`lib/nextgen/ui/chat_view.dart:4974` (`_UserBubble`) and `:5309`
(`_AssistantBlock`), including the user content at 5014–5082 and assistant
SelectionArea at 5614–5623, have no role/speaker semantic labels. They rely on
visual alignment/colour and content. Both density speaker tests retain the
role-announcement requirement; visible sender headers need not be restored.

### R-LINKS: assistant bypasses guarded web-link launch

`lib/nextgen/ui/chat_view.dart:5399–5404` calls `Uri.tryParse` then invokes
`launchUrl(...externalApplication)` without web-scheme/host validation,
awaiting the result, catching errors, or presenting failure feedback. Therefore
parseable unsupported hrefs may launch, false results do not inform the user,
and thrown/late thrown results can escape as asynchronous errors.

Contrast the actual user path at `chat_view.dart:5060–5062`, which calls
`openMarkdownWebLink`. That shared handler in
`lib/core/widgets/markdown_link_handler.dart:8–25` validates http/https, a
nonempty host and no user-info, catches platform failures, and checks mounted
state plus originating-route activity before feedback. The existing delegated
transcript also uses that handler. The tests preserve this contract on the
actual assistant renderer instead of routing the fixture through the safe
handler itself.



# Wire coverage and source audit

These are the migration-time source traces. Observed execution and final per-file results are reported in the verification section, not inferred from these predictions.

## New fixture boundary

`test/support/ng_migration_d2_wire_transport.dart` contains the minimum loopback `BindingServer` HTTP/JSON-RPC transport fixture extracted from the previously imported `normal_gateway_alias_handoff_wire_test.dart`, plus bounded pumping and actual NextGen mount/send/disposal helpers. It imports no test suite. The server records requests/frames, returns real HTTP history bytes, publishes JSON-RPC events, holds `session.create` acknowledgements, and allows recovery-v2 RPC responses. `WireChat` instantiates **production** `NextGenGateway`, `NgChatController`, and `NgChatView`; no fake owner, NextGen layer, send implementation, or replacement UI is installed. Its Send action uses the real composer, with exact prompt text and runtime assertions.

The parent's existing app wrapper supplies localization/theme/NgScope and fake native voice adapters. The helper does not alter it. Receipt tests inspect actual `NgItem` identity/content and, where relevant, rendered content and native share output; these are not control-visibility substitutes.

## Original → NextGen coverage map

### `duplicate_review_persisted_turn_wire_test.dart` — all 10 cases retained

| Original case | Actual NextGen replacement and assertions |
|---|---|
| Identical real prompts/replies, cold reopen | Two real composer sends, persisted row IDs 3–6, exact six-entry transcript (including duplicate identical text), rendered duplicate answers, disposal/recreation of **both** gateway/controller, HTTP cold hydration, user row IDs `[1,3,5]`, exactly two wire submits. |
| Lag then history HTTP error | Keep received prompt/answer while persistence lags; force real 503 during public `resync`; retain exact transcript and visible answer; publish the saved rows, retry, require one copy and no additional submit. |
| Held Refresh versus newer alias veto | Hold a physical HTTP read, open a second real controller on the same stored/runtime identity with newer partial metadata, require both presentations to suppress the non-final answer; release older response and require veto to survive; a later genuinely fresh response may restore the answer. |
| Alias veto versus older admission snapshot | Same durable alias/partial-output requirement without the held refresh, with a long 65-tool persisted turn. No synthetic owner merge is injected. |
| Four held-context schedules | Success/error of old physical page × new turn still live/already complete. Use actual NextGen page size (`ngHistoryPage`, 60); old HTTP response cannot replace the newer assistant object, running state, text, or error; final complete six-entry transcript and exactly two submits remain required. |
| Interrupted context recovered manually | Old context HTTP fails while a new prompt streams; final completion, real resync and real older-page loads restore both full turns without resubmitting. |
| Failed automatic context bounded | Real older-page 503, two minutes of fake time with no retry spin, explicit resync/loadOlder retry, full transcript and exactly one submit. Two older-page attempts required, allowing NextGen's window-sized refresh to change the concrete offset. |

**Presentation/API mapping:** deleted Chat actions → Refresh is replaced by the actual public `NgChatController.resync()` used by NextGen's foreground reconciliation. There is no fake Refresh button. Old `historyRows/displayRows/phase` private owner checks map to actual item identity, ordered content, running/error flags, row IDs and physical reads. Receipt retirement is verified by no duplicate displayed turn after authoritative correlation, not by asserting an unavailable Classic list is empty. Old local-owner binding maps to two real controllers attached to the same durable/runtime identity; the shared presentation-authority obligation is still asserted and can fail.

### `independent_core78_stock_received_status_test.dart` — all four width/check cases retained

Real failed ID-less stock completion, then successful identical-body completion, at 400 and 1000 pixels. Both cases retain:

- Exact two submitted prompts/runtime IDs, first failed flag followed by successful latest-turn flag.
- First assistant receipt object remains present after the second receipt; two identical received bodies retain separate identities.
- Actual NgChatView State, transcript scroll controller and text controller remain identical.

The two independently runnable checks are:

- `canonical-controls`: real `session.resume` + HTTP resync must retain both received copies **and** uncorrelated canonical output (three bodies); both local prompts remain. Actual NextGen overflow → Export/share is captured at the native share channel, with provenance text and all three bodies required.
- `known-status`: visible retained failure/interruption status after the snackbar expires and a newer success arrives. This runs independently so missing canonical retention does not mask the lost failure status.

Classic `ChatDisplaySource` subtree wrappers are retired; equivalent origin assertions are now the explicit three-way receipt/canonical multiplicity after a controlled physical read, object identity before it, and exported provenance. No private Classic projection is imported.

### `normal_gateway_stock_idle_settlement_test.dart` — original case retained

Real draft controller → held `session.create` response (zero premature submits) → durable/runtime binding → one exact prompt → received stock completion → real `session.resume` reporting `idle` and fresh history. Requires stopped lifecycle, no failure/interruption/error/unknown-outcome warning, received + canonical content kept separately without correlation, no pending prompt/held queue, exactly one creation/submit.

The old owner `rowFloor == 0` is expressed by starting a genuinely empty draft/history and asserting no prompt dispatch before create binding. The old pending-marker cleanup check maps to no pending production NgUserItem/no held queue after settlement; NextGen does not use `NormalGatewayPendingStore`. The test does not instantiate that unused store and claim its emptiness proves NextGen recovery. Cold recovery is separately exercised in the recovery-v2 file.

### `normal_gateway_alias_viewer_wire_test.dart` — two originals split into four runnable probes

Both 400/1000 widths retain the full viewer sequence, and gain an independent `viewer=false` convergence probe so a missing viewer entry cannot hide owner/alias bugs:

- Hold an actual local `session.create` while a canonical pane physically reads forty stored parent rows.
- Receive real subagent event; retain original child goal, parent draft, and actual scroll offset.
- `viewer=true`: click actual NextGen Show subagents and child goal, require retained production `DelegatedTaskTimeline`, real child GET/read content, no child composer.
- Release create, bind both controllers to exact stored/runtime IDs, exactly one parent submit. Real parent message/reasoning/tool events may not disturb the reader/parent position.
- Repeat actual parent HTTP reloads; deliver new runtime alias with same `child_session_id`; require one child anchor and original goal on both controllers.
- Viewer must fetch completed child content, retain goal/child ID/succeeded outcome, use only GETs and `include_compacted=true`; Close returns to untouched parent draft/scroll. No extra submission.

The removed `GatewaySubagentCard.onOpenTask` callback is **not** replaced with a test-created route. If the NextGen dock cannot open its child, the test remains red at the actual entrypoint.

### `reasoning_visit_main81d_test.dart` — 16 original scenarios, plus seven independent probes

- Both pure retained `ChatPresentationRegistry` bounded visit/alias tests are unchanged: alias direction, independent pins, max capacity, evicted alias non-resurrection, closing reasoning versus tool scopes, closed registry rejection.
- All eight width × verbose × manual-choice visit scenarios now use actual WS and NgChatView. They retain stored and received reasoning, tool expansion, State/route/editor identity under covering navigation, unsent draft, receipt keys, offscreen/lazy preservation, fresh-view reset, no resubmit and immutable server history IDs. Native history uses `reasoning`; legacy metadata parsing is separately required below.
- Four REST/SSE scenarios use actual REST client request bodies/headers and completion stream. Exact Bearer credential and `/v1/chat/completions`, `X-Hermes-Session-Id: stored`, final user message, one submit, stored reasoning choices through stream/completion, route disposal/reopen and final output remain asserted.
- Both same-State account/profile replacements remain. A manual closed choice on verbose=true must reset to the replacement owner's open default, with zero sends and actual credential-specific history reads.
- Added independent `reasoning.available` replacement test: initial delta + available snapshot must retain item identity and replace, not append, the reasoning text. Main visit matrix uses an ordinary delta for its covered-route update so this separate parser bug does not prevent lazy/reopen assertions from running.
- Added four quiet-output probes (width × WS/REST) preserving the original finality assertions: canonical metadata-free REST reply is not assumed final; streamed partial answer is not promoted in quiet mode; prompt remains visible; terminal completion reveals the answer; one submit. These requirements were not silently removed when adapting the main expansion tests.
- Added two native-hydration probes (WS/REST) for the original `_gateway_reasoning` / `_gateway_reasoning_verbose` saved-row dialect, with content and no-send checks. Native `reasoning` fixtures therefore do not conceal a legacy history regression.

**Explicit layout equivalence:** Classic reasoning/tool ExpansionTile widgets → the real NextGen `_Disclosure` header and content within the keyed assistant block. We inspect/tap the actual widget subtree, never inject expansion state. NextGen's verbose preference default is open (quiet default closed); manual choices survive the same visit and reset to that preference on a new visit. The old hard-coded default-collapsed oracle is retired in favor of this operational preference mapping. The reverse list's latest position is offset 0. A NextGen reply groups reasoning/tools/output in one lazy cell, so long output physically evicts the older saved cell and moves the live reasoning header offscreen inside its cell. Assertions require preserved saved pin after actual eviction and received/tool pin after offscreen traversal. Route-local State reset and transcript/draft retention remain required.

### `client_held_recovery_resume_test.dart` — all four originals + one protocol probe

Replaces `_Turns extends InertTurnApplicationSession` and injected observer callbacks with real NextGen view/controller and loopback JSON-RPC gateway advertising recovery-v2. The fixture serves actual `session.open`, v2 submit ACK, `turn.interrupt`, and complete terminal reconciliation snapshots with assistant text, digest and final row reference.

- Completed turn drains one held prompt once.
- Resume during held Stop unparks but sends nothing until terminal interruption; then drains once.
- Row Send during held Stop likewise unparks/drains without duplicating Stop/admission.
- Refused queued admission preserves exact text and queue identity paused, renders refusal, and does not retry after two minutes.
- Added independent resync probe requiring accepted-turn `turn.reconcile`, terminal snapshot text, and one held dispatch without replaying the first prompt.

Every live scenario also requires actual `session.open`, distinct canonical lowercase `client_turn_id` UUIDs, exact runtime, and (where relevant) one **turn.interrupt** for the accepted turn/client ID. Both interrupt methods are recorded/responded to so current wrong-method behavior yields a precise assertion instead of a fixture timeout. Queue admission uses public `enqueue`; Resume and row Send use the actual retained `ClientHeldQueueBar`. No recovery state is injected into the controller.

## Source-inspected product blockers (enabled, parent must execute)

Line numbers below are from this worktree during review; parent edits may move them.

1. **Receipt provenance/failure retention and canonical replacement.** `lib/nextgen/data/chat_controller.dart:1913` `_reconcile` reads resume/history; around 1993 it calls `_setRows`, whose implementation at 1339 clears/rebuilds `items`. There is no independent retained receipt layer in this path. This threatens CORE78's two receipts + independent canonical row and stock-idle's two origins. `lastTurnFailed` is a single latest-turn bool at 1658, overwritten at 2229; `NgAssistantItem` has no per-receipt failure outcome. `lib/nextgen/ui/chat_view.dart:287` exports plain User/Hermes/Thinking blocks without unconfirmed-receipt provenance. Enabled cases: CORE78 canonical-controls/known-status at both widths and stock-idle settlement.
2. **Partial-history veto and alias authority.** `_itemsFrom` at `chat_controller.dart:1540` creates closed assistant items and consumes text without the original `partial` presentation veto. Controllers have independent `items`; `NextGenGateway.bindRuntime` only maps runtime→stored ID and does not merge presentation observations. Both duplicate-review alias-veto schedules remain enabled. No fake owner merge was introduced to make them pass.
3. **Final snapshot text after streaming.** `chat_controller.dart:2214–2221` replaces text on `message.complete` only when existing reply text is empty or `_replyGap` is set. A different authoritative final after a live partial can leave the partial body. The four held-context schedules and reasoning visit final-text assertions preserve the original complete-answer requirement.
4. **Child viewer/alias correlation missing.** `lib/nextgen/ui/session_dock.dart:693–820` `_SubagentRow` renders goal/status/Stop with no child-open action. `lib/nextgen/data/session_control.dart:447` `ngApplySubagentEvent` keys on `subagent_id`, ignores `child_session_id`, and creates another entry for a runtime alias. The parent reload/viewer/goal/no-write tests remain enabled, independently split for entrypoint versus convergence.
5. **Reasoning snapshots/legacy history/visit pins.** `chat_controller.dart:2069–2071` appends both `reasoning.delta` and `reasoning.available`; the independent snapshot test expects replacement. At 1546 history accepts only `display_reasoning`/`reasoning`, not `_gateway_reasoning`, reproduced independently through WS and REST hydration. `chat_view.dart:5343` stores manual expansion overrides only in `_AssistantBlockState`, and 5567 reads the override/default; there is no visit pin store in that widget. Lazy eviction may reset a manual pin, while same-State same-key replacement may lend it to another account/profile. All lifecycle variants remain enabled.
6. **Quiet finality.** `_itemsFrom` at 1540 creates closed assistant entries for metadata-free rows; `_AssistantBlock._build` around `chat_view.dart:5619` renders nonempty assistant text without the original quiet/finality gate. Four independent quiet probes retain this original policy contract.
7. **Recovery-v2 integration absent from NextGen path.** `_attach` at `chat_controller.dart:1112` and `_reconcile` at 1932 call `session.resume`; `send` at 3028 uses `_submitPromptWithCompatibility` (3658), and `stop` at 3283 calls `session.interrupt`. No NextGen `session.open`/`turn.reconcile`/`turn.interrupt` recovery-v2 path was found. Tests assert the actual v2 protocol instead of relabeling legacy dispatch as recovery. Parent must not weaken these assertions to accept `session.interrupt`.
8. **Refused held admission loss / repeated Stop.** `_scheduleLocalDrain` at `chat_controller.dart:2474` removes the entry before calling `send`; a false return does not restore it. `sendQueuedNow` calls Stop again while already stopping, and `stop` has no in-flight guard. The refused recovery queue and row-Send-during-Stop cases retain text/identity/no-retry/exactly-one-Stop assertions. Parent is already fixing queue behavior elsewhere; re-run rather than assume these source locations remain unfixed.

Potential paging/async fixture issues must be distinguished from product RED by the parent run. In particular, tests use NextGen's 60-row page size and reverse scroll geometry rather than Classic's 50-row/forward layout. No pass count or full parity claim is made before that run.



# Workspace coverage and source audit

These are the migration-time source traces. Observed execution and final per-file results are reported in the verification section, not inferred from these predictions.

## Original-to-NextGen behavioral coverage map

### active_scope_refresh_test.dart

| Original contract | Enabled NextGen equivalent |
| --- | --- |
| Chats/Crons/Search/Unassigned manual refresh and chat return each read fresh data | Four root cases mount `NgMainPage`, use its actual drawer/More/Unassigned routes, add rows before manual refresh and while a real `NgChatView` is open, and require new I/O plus both persisted titles on return. Exact history reads, persisted assistant content, one `session.resume`, and no `prompt.submit` replace the fake “Persist and return” conversation. |
| Fresh refresh must not join a held old scan | Full Chats/Crons × old-first/fresh-first × old-success/old-failure matrix remains. Two held physical responses, exact new read admission, pending completion until the fresh response, fresh content, no stale error/loading, and post-reopen titles are asserted. Separate local Search and Unassigned held-read cases retain those scopes' admission contracts. |
| Refreshed titles must feed other workspace consumers | The old injected Activity `titleSnapshots` callback maps to the actual shared `NgSessionsModel.sessions` identities/titles consumed by NextGen Home and drawer, followed by a fresh drawer mount with no extra refresh. The obsolete callback itself is retired; fresh data ownership remains asserted. |
| Active Retry succeeds while archive is held/fails | Both Chats and Crons mount their real sidebar concurrently with `NgArchivedPage`. Retry must produce fresh active I/O, all seven recovered rows, no active error/loading, and independent archive failure. |
| Active/archive refreshes are independent in either completion order; late old errors/results cannot overwrite either | Both targets retain all four archive-first/active-first × old-success/old-failure combinations, with separate physical active/archive requests and real archive widget state. New refresh admission, independent settlement, fresh content and no stale archive errors remain required. |

Classic's separate `limit=5` preview request/count is not prescribed to the
NextGen 60-row browser. Exact physical admission is asserted where two epochs
must coexist; root entry tests require increased reads. The first-page usability
contract is separately retained in cron/scope-loading tests, not retired.

### cron_shell_listing_test.dart

| Original contract | Enabled NextGen equivalent |
| --- | --- |
| Only proven empty cron rows are shells; malformed/missing/null/negative counts are unknown; source/title matching remains narrow | Original parser tests retained, including zero strings/floats/bools/maps/lists/NaN/Infinity and exact title/source boundaries. |
| Home counts/project searches cannot resurrect shells | Original `buildHomeDigest` and `filterProjectSessions` behavior retained. |
| Transport retains sparse rows and membership for non-UI consumers | Actual `ApiClient.getSessions`, `SessionBrowserLoader` raw all-shell paging/progress replay, and `DashboardClient.getArchivedSessions` raw totals/offsets retained. Deleted screen-local filter calls map to the same production `Session.isUntitledCronShell` predicate plus separately exercised NextGen UI partition tests. Exact 5/100 loader request offsets and 107-row archive walk remain. |
| Session copies retain count and raw-preview authority | Original title/archive/stored-ID copy assertions retained, including stripped Android context that cannot prove a raw row empty. |
| Hidden shell reappears when content arrives | Actual NextGen Crons model refresh, visible completed preview, and opened stored identity/count/content. |
| Embedded and standalone browsers search all retained rows without shells | Actual docked and Drawer presentations of `NgSessionsSidebar`; every unique model query, unknown count, cron/non-cron partition, and opened identity retained. |
| Cached/progressive active and archived scopes show real content while later reads wait, then show shell's new content after refresh | Two independently enabled NextGen active/archive partial-page tests retain successful first-page rows, pending progress, completed content, and fresh shell-to-content transition. Exact obsolete five-card layout count maps to successful retained content plus total complete data; progressive usability remains required and is currently source-blocked. |
| Full-text snippets prove content; empty hits remain suppressed | Actual full-text search through dashboard HTTP, sparse browse/refresh rows and exact snippet/open identity retained. |
| Archived source partition suppresses shells and preserves unknown counts | Separate real archive tests require shell suppression and a cron-only filter, then open a count-unknown archived row. Missing archive filtering is explicitly RED, not classified as obsolete. |

Deleted `WorkspaceSessionKind`/view/filter enum loops are replaced by the real
NextGen chat/cron/local-search and archived-source cases. Quick Chat archive
projection is covered by the explicit expired-Quick-Chat case below.

### server_chat_pins_test.dart

| Original contract | Enabled NextGen equivalent |
| --- | --- |
| Exact PATCH and GET read-back for pin/unpin, mismatched acknowledgement/read-back/identity rejection, error-code distinction | Existing `ApiClient` tests retained unchanged. |
| Archive clears known/unknown shared pins, old servers never receive unsupported fields | Existing exact-body/read-order `ApiClient` tests retained unchanged. |
| Pin-known provenance, stale-read overlay semantics and stable pinned ordering | Existing model/`ConfirmedChatPins` tests retained unchanged. |
| Workspace ordering, filter exclusion, stale read cannot undo confirmed unpin, later Desktop edits win | Actual NextGen sidebar ordering, server writes/read-back, all publication snapshots during held pre-unpin response, subsequent external pin adoption, and final wire sequence. Running-filter exclusion is additional coverage. A **separate recent-date filter case** preserves the original older-than-20-days exclusion contract and remains enabled despite the missing NextGen filter. |
| Unsupported/unknown server pin capability must not cause unsupported mutations; server-known Quick Chat can unpin | Actual NextGen unknown-row local pin fallback is exercised, with local state and zero server PATCH; known Quick Chat unpins through exactly one server PATCH. UI now intentionally permits a device pin, so absence of a Pin label is not treated as the safety contract. |
| Failed pin retains row and offers same-intent Retry | Real failed HTTP PATCH, unchanged server pin/row, error, Retry, second PATCH, and confirmed pin. Missing Retry remains enabled. |
| Legacy screen pin/unpin survives reopen without device store | Fresh production NextGen model/widget owner is created after unmount, ordering is reloaded from server, LocalChatPinStore is empty, then unpin is verified. |
| Full-text hits inherit listed pin; unlisted hit's pin is unknown | Real full-text request/excerpt, listed `pinKnown` and unpin mutation, unlisted `pinKnown=false` local fallback with no server PATCH. |
| Desktop pin appears without local write | Change server state after initial mount, physically refresh, assert reordered row and no PATCH. |
| Older local pins migrate onto supported server and local source is cleared | Exact migration PATCH, server state, empty old LocalChatPinStore, and final ordering retained as an enabled likely RED case. |

### session_list_search_rename_test.dart

Both server and AI modes remain; each is split into a rich-hit metadata case
and a delayed-read/external-edit case so one known defect does not mask the
other. The real rename dialog submits one requested title. The actual
Dashboard API performs PATCH and GET read-back; only its authoritative saved
title may render. Rich model, preview, count, pin and lineage must survive the
sparse mutation response. Held pre-save search publication cannot restore the
old title; its new excerpt and unrelated hit are preserved. The field query,
mode menu, AI rewritten-query display, rewrite/search count relation and exact
rewrite body are asserted. A later physical search must accept another device's
newer title instead of applying a permanent local override.

The removed Classic SearchBar hint maps to the actual NextGen mode tooltip plus
query/controller/mode state. Dashboard search/mutation routes use the explicit
`https://desktop.invalid:9443/dashboard` origin and deployment token, with no
REST Bearer leaked there. AI rewrite alone uses `/mobile/v1/search/rewrite`
and the exact REST Bearer credential/body. NextGen's automatic post-save refresh
is allowed as a legitimate additional request; single mutation and physical
fresh-read behavior are still checked.

### workspace_chat_archive_test.dart

| Original contract | Enabled NextGen equivalent |
| --- | --- |
| Archive/unarchive confirmed state fences old progress/final reads | Real sidebar HTTP archive removes the row and unread summary, held old list response cannot resurrect it, actual Archived page opens the saved row, then Restore sends false and a fresh sidebar reload shows it. Stored ID, lineage, model, 23 messages, preview and cleared shared pin remain asserted. |
| Duplicate archive while acknowledgement is held dispatches once | Separate real action-sheet re-entry case holds the first physical PATCH, invokes Archive again and requires only one request before release. |
| Failed archive retains content and repeats exact intent on Retry | Failed real PATCH retains title/preview, exposes error, then Retry must submit the identical archive/clear-pin body and remove the row. |
| Disposal during archive cannot emit after teardown | Actual mounted sidebar is removed while PATCH waits; after acknowledgement/read-back there must be no model publication or widget exception. |
| Home archive reconciliation rejects old progress and permits later external restoration | Actual shared Home/sidebar model and its unread count are observed through a UI archive and held response. Every post-archive publication is empty; later server restoration is accepted on fresh read. |
| Expired local Quick Chat appears in Archived and restore clears local expiry | Real `QuickChatStore` deadline + real NextGen archive page and restore request; store must reopen as `promoted`, then chat returns to sidebar. No fake projected rows added by fixture. |
| Shell integration sends authenticated exact mutations/read-backs; server may repeat archived pins | Dashboard-origin/token/body/read-back assertions live in the main round-trip case; a separate fresh-read case explicitly sends an archived pinned row in the active response and requires it hidden, then restores it through real Archived UI. |

NextGen dashboard-origin credentials replace Classic's separate active REST
client for dashboard-capable connections. Original direct REST pin/archive
mutation contracts remain in `server_chat_pins_test.dart`; no credential check
was replaced by merely checking a control.

### workspace_scope_loading_test.dart

| Original contract | Enabled NextGen equivalent |
| --- | --- |
| Default/saved on-device mode sends no query; enabling gateway search sends once; disabling revokes held response | Both cases use actual mode menu and retained `SessionSearchAccess`; verify exact query list, local match, no late secret excerpt, further private query never sent, and persisted local mode. Each HTTP request is owner-profile/token checked. |
| Unassigned and Archived retain a first page while independent older reads wait, even after nine seconds | Split into two real page cases; successful rows/progress, long hold, final later row, and completion independent of held active model are retained. No copied loader or fake preview UI. |
| Active failure cannot hide successful archive | Real failed model HTTP + actual archive paging, scroll/open final row 20, archived identity and no active error on archive page. |
| Late Unassigned subscription retains successful pages before older failure and excludes filed chats | Actual `projects.tree` membership parsed by production repository; first five filed IDs excluded, unfiled row retained across held later-page failure, explicit error and no false empty verdict required. |
| Post-rename refresh cannot join an older epoch | Real rename dialog/PATCH/GET read-back, held old/fresh HTTP responses, distinct physical admission, fresh completion ownership and final authoritative title. |
| Archive failure is Retry, not empty | Error body and no “Nothing archived”; actual Retry must fetch and render a row, clear error. |
| Explicit archive origin/prefix/profile | All actual requests assert HTTPS desktop host, port 9443, `/hermes/api/sessions`, `profile=work`, archived-only scope, deployment token and no unrelated Bearer; opened archived identity also asserted. NextGen's actual 100-row batch offsets replace Classic's initial-five batching constant. |
| More Unassigned shares the existing owner walk; manual refresh cannot reuse stale cache | Real completed NextGen model followed by real Unassigned page; claimed IDs excluded, one shared physical walk expected, local query finds later row 11, then manual refresh must fetch and show row 99. Extra duplicate initial walk remains an explicit likely RED contract. |

## Source-traced likely RED blockers (all enabled)

Line references are against the production source read during this handoff;
parent production work may move them. These are source findings pending the
parent's actual test run, not verified error counts.

1. **Manual refresh borrows an old physical request.**
   `lib/nextgen/ui/sessions_sidebar.dart:341-353` returns `_refreshing` and waits
   for `_refreshOnce` before starting the trailing read. A held old network
   request therefore blocks fresh admission and completion. Reproduced by all
   held-physical/overlapping matrices and the post-rename scope test.
   `:380-384` also immediately projects cached browse rows for local search;
   manual Search refresh does not fetch newly persisted conversations.

2. **Successful partial active/Unassigned/archive pages are withheld.**
   Sidebar `sessions_sidebar.dart:439-468` accumulates locally until the walk
   finishes, publishing only after the loop. Unassigned
   `lib/nextgen/ui/unassigned_page.dart:106-123` does the same and `:125-130`
   clears all rows on a later-page failure. `lib/nextgen/ui/more_page.dart:522-531`
   awaits `getArchivedSessions(maxPages: 5)` without `onProgress`. Enabled cron
   active/archive and scope Unassigned/archive partial-content cases preserve
   the usability contract; late Unassigned failure preserves content retention.

3. **Archive page has no refresh/retry or source partition, and does not
   suppress empty cron shells.** `more_page.dart:550-595` renders `_sessions`
   directly, without a RefreshIndicator, Retry action, cron filter, or shell
   predicate. Errors also remain in `_error` across `_load` success. Enabled
   overlapping refresh, archive-retry, cron shell and cron-only archive tests
   require the operations and resulting content, not just button visibility.

4. **Unassigned cannot refresh during an older load and does not share the
   already completed browser walk.** `unassigned_page.dart:166` disables
   refresh while `_loading`; `:91-113` starts a separate projects/session walk
   without the shared `NgSessionsModel`. Enabled manual-race and shared-walk
   tests retain distinct-read authority and physical-read-count assertions.

5. **Confirmed pin changes can transiently be overwritten by an older read.**
   `sessions_sidebar.dart:575-584` only changes current lists; the pin action
   `:892-901` schedules another refresh. The held older `_refreshOnce` then
   replaces the list at `:466` before the trailing read. The test records every
   publication, so a later correcting read does not hide the regression.

6. **Pin/archive failures expose a toast but no same-intent Retry.**
   `sessions_sidebar.dart:964-965` calls `ngToast` only. The failed pin,
   failed archive and independent active-retry tests retain actual second
   request/result expectations. Sidebar listing errors are text only at
   `:1139-1151`, also without Retry.

7. **No in-flight per-row archive intent deduplication.**
   `sessions_sidebar.dart:780-804` revalidates current row/owner but has no
   pending mutation fence; `:938-946` starts another PATCH each time. Reopening
   the real sheet during a held archive must not duplicate the write.

8. **Expired Quick Chats are absent from the archive projection and restore
   does not clear their local status.** `more_page.dart:522-542` only loads the
   server archive and restores through `gateway.api`; it does not load or
   promote `QuickChatStore`. The original expiry/store assertions are enabled.

9. **Active browse can resurrect archived pinned rows repeated by a server.**
   Sidebar `:455-468` filters cron shells/removed IDs, but not `s.archived`.
   `includesChat` at `:184-194` also lacks archived exclusion. The explicit
   fresh external-archive case sends a repeated archived pin and requires it
   hidden before reopening/restoring it in Archived.

10. **Older local pins are not migrated to a supported server.**
    `sessions_sidebar.dart:65-84` loads LocalChatPinStore and prefers a known
    server pin; there is no migration PATCH/removal. The older-device pin test
    requires server state, exact wire mutation, empty old store and order.

11. **Search hit metadata and later external titles are shadowed indefinitely
    by a browse snapshot.** `lib/core/services/session_search_projection.dart:27-32`
    chooses `byId[...]` wholesale over the hit. Sidebar `:170-178` uses that
    projection; `:575-584` updates the browse title on rename without a
    read-start epoch. The metadata and fresh-external-edit cases stay separate
    for both server and AI search, retaining model/count/preview/pin/lineage,
    authoritative title, excerpt and exact query assertions.

12. **Recent-date filtering has no NextGen equivalent.**
    `sessions_sidebar.dart:35` exposes All/Running/NeedsYou/Crons only, and
    `:1295-1334` renders those filters. The original 20-day-old pinned row
    exclusion is preserved as its own enabled case; Running-filter coverage is
    not claimed as date-filter parity.



# Chat coverage and source audit

These are the migration-time source traces. Observed execution and final per-file results are reported in the verification section, not inferred from these predictions.

## Original → NextGen behavior map

### chat_archive_menu_test.dart

| Original contract | NextGen assertion path |
| --- | --- |
| Cold archive before pending-receipt hydration, with/without active turn | Hold real `session.resume` beneath `chat.open()`, invoke captured actual NextGen archive callback, require no PATCH while ownership is unknown; resolve to running or idle and check admission. Separate persisted-marker upgrade probe seeds the exact credential/profile receipt scope and verifies the real store can read it before requiring NextGen to fence archive. |
| Listed and durable target identity, exact PATCH/readback, unsent draft, one flight | Real `sessionApi.setSessionArchived` over authenticated prefixed HTTP; listed ID, durable ID and additional slash/hash/space ID. Require exactly one PATCH while readback is held, no success before readback, exact archive/unarchive intentions and preserved composer text. NextGen intentionally adds `pinned:false` when archiving, and the transport checks that full payload and acknowledgment. |
| Stale callbacks cannot duplicate/conflict with archive | Captured NextGen archive callback is invoked again during the held readback. Separate title-tap probe requires no rename dialog while archive owns the mutation. |
| Reopen reads current metadata, not stale navigation flag | Start server archived and require actual Unarchive choice/current metadata GET before mutation. |
| Failed readback retains state and Retry repeats intent | Mismatching readback keeps sidebar row and exposes error; deliberately choose the same archive action again, then require second exact write, successful readback, sidebar removal and Unarchive state. Retry entry is the actual NextGen menu rather than the deleted snackbar action. |
| Late pre-write metadata cannot undo confirmed state | Hold the initial real view metadata GET, require it to have started, confirm archive, release old false metadata, and require Unarchive to remain. No manually disconnected metadata fetch is used as a fake UI race. |
| Owner reconciliation precedes success | Mount actual `NgSessionsModel` supplied to the view, hold readback, require row retained/no notification/no success; release readback and require one removal notification and success. NextGen owner reconciliation is synchronous `sessions.remove`, so the old asynchronous callback seam is retired, not re-created. |
| Disposal suppresses completion callbacks/UI | Hold PATCH, unmount, confirm later; sidebar stays unchanged and no toast/exception appears. |
| Unsaved local draft cannot archive | Actual new `NgChatController(sessionId:null)` has no archive option; invoke stale callback anyway and require zero reads/writes. |
| Rename owns mutation before write | Open actual title rename dialog and immediately invoke stale archive callback; require no archive PATCH, cancel then deliberately archive. |
| Sending/streaming/reattach fence stale archive | Three independent cases hold real `prompt.submit` receipt, emit live events, or hold a second `session.resume`; exact one submit is observed before stale archive is invoked. No archive mutation is allowed. |

Retired only presentation-specific `chat-actions-menu`, `chat-archive-progress`, separate `unarchive` callback value, and old async owner-callback APIs. The NextGen callback uses a single `archive` action to toggle state. Safety assertions are on server writes/readback, owner reconciliation, draft state and stale actions, not merely menu visibility.

### chat_rename_test.dart

- All shared `Session.withTitle` metadata invariants remain: ID/model/source/message count/activity/preview/start/end/last-active/pin/lineage/archive/local-draft state.
- All real ApiClient wire cases remain: trimmed title-only PATCH, Bearer credential, `/profile/mobile` prefix, encoded ID, returned server-normalized title, local blank rejection, HTTP 400/401/404/405/500 failures, malformed/wrong-ID/missing-title acknowledgments.
- Both original listed/durable UI identities mount a real NextGen controller with the target stored ID. Title tap → actual `ngPromptText` dialog → keyboard done sends once, adopts server-confirmed title and preserves unsent composer text.
- Cancel/blank/unchanged never-write contract remains. Blank dialog presentation changed (NextGen closes on submit); no server mutation is the preserved contract. Unchanged writes remain an enabled regression probe.
- Failed save retains old title and exposes the actual NextGen error plus server body.
- Held save requires single flight even through a second real title tap, then disposes the route and releases the HTTP response; one write and no disposal exception remain required.
- `TextFormField` and menu Rename are retired in favor of NextGen's title gesture and dialog `TextField`/Save. No fake rename or compatibility widget exists.

### chat_large_paste_test.dart

Every original case/parameter loop remains. The filesystem seam is still a pure `AttachmentDraftService` fixture; actual NextGen intake, composer, upload/send sequencing, draft store and sibling writer ownership execute.

| Original family | Preserved evidence |
| --- | --- |
| Toolbar large paste → attachment | Exact CRLF bytes and media type, original caret/instructions preserved, zero send before click, `file.attach` before exactly one `prompt.submit`, exact runtime and prompt/reference, cleared durable draft after successful send. NextGen wire order is file refs first, then instruction; both exact parts remain asserted. |
| Short/3000 chars | Stays inline with no prepare call/chip. |
| Repeated large pastes | Separate names, exact stored texts, independently removable chip and cached-file deletion; removed paste absent from durable draft. |
| Prepare failure | Entire original inline text survives, error contains the underlying write failure, persisted draft matches. |
| Held prepare versus newer edit/clear | Stale Send callback cannot bypass preparation; newer text/empty wins, late file is removed, no chip remains, durable draft matches. |
| Leave during prepare | Late cached file removed and inline paste restores on reopen. |
| Unsent attachment reopen | Latest instruction plus full paste reappears inline, no attachment duplication. |
| Android editing selection | Reversed selected range only is removed, exact pasted bytes staged, text before/after preserved. |
| Retype identical text | Intermediate edit revokes older conversion; matching later text must not make stale file current again. |
| Upload failure | Zero prompt submits, no premature deletion, paste remains recoverable and survives reopen. |
| Leave during upload | Late upload receipt must not submit; unsent text recovers. |
| Detached/mounted explicit admission refusal | Both instruction lengths; exact recovered inline text, no duplicate attachment, one original attempt only. Old `onSent` test hook is gone; definite refusal is a real JSON-RPC error (`reason: rejected`) at `prompt.submit`. |
| Held removal versus sibling edit/clear | Two actual NextGen routes share gateway draft ownership. Sibling has its real `NgScope`; removal completion cannot reclaim newer writer, including empty clear, and storage/reopen preserve it. |
| Voice versus held preparation | Actual NextGen Dictate button/stale callback must not start listening while prepare waits; once released, start/cancel retains attachment and text. |
| Detached/sibling rejection versus newer draft/clear | Newer edit and deliberate empty clear never resurrect old paste on callback, pop or reopen. |
| Lost acknowledgment after dispatch | A request reaches the actual RPC boundary, then fails ambiguously; zero automatic replay and no composer resurrection. |
| Whitespace-only pastes | Space and CRLF payloads survive durable reopen exactly, and explicit clear removes them. |
| REST and programmatic hydration | REST paste stays inline; remounting its durable text into a gateway view does not reinterpret hydration as a fresh paste. |

Old `AttachmentDraftTile` becomes actual NextGen `InputChip`; old Send icon becomes its actual tooltip; old `VoiceComposerStartButton` becomes actual Dictate `IconButton`. No fake NextGen attachment layer or discarded race loops.

### chat_verbose_mode_test.dart

The old application/session fixture is replaced with real gateway/controller/view lifetime. The nested route navigator preserves an actual gateway/controller above the chat route. History comes through dashboard/REST HTTP, never copied Classic projections. Raw source rows are retained separately from rendered assertions. `_shown`/`_hidden` inspect real rendered rich text under `ng-transcript`; controller data alone is not visibility proof. The surface is large except in explicit eviction tests so offscreen eviction cannot falsely satisfy hidden-prose assertions.

| Original family | NextGen replacement/assertions |
| --- | --- |
| Quiet saved history, interrupted stock fixture, ordered multiple finals | Exact real stored rows through HTTP; keep users/final replies visible and commentary, tool output, private metadata, incomplete prose hidden; retain original stock interrupted raw content and reveal it after verbose reopen without sending. Ordered confirmed finals must remain in source order. |
| Current activity in both verbose modes | Real composer submit and gateway reasoning/tool/start/complete/progress/subagent/interim/delta events; exact running tool identities, latest detail and delegated goal; no partial/commentary prose when quiet; final once and late child events cannot restart parent. |
| Parent settled with children still running | Parent activity ends, late child updates do not own a new parent, new turn proceeds once and own tool remains current. |
| Leave → fail → reopen, both modes | Same actual owner survives route departure; error delivered while away is rendered persistently without missed-transition snackbar dependency or spinner; quiet partial stays hidden; one send. |
| Held/rejected WAL × verbose modes | Real SharedPreferences platform gate from original fixture remains; failure must immediately revoke current prose/stop spinning while retaining prior final, prevent a new dispatch until durable receipt, survive route reopen, and not replay. NextGen lacks this durable owner path; these probes remain enabled. |
| Active alias reattachment | Gateway runtime→stored mapping and actual same controller retained across pop/reopen, no resend, current tools retained, partial hidden and eventual final shown. |
| Message receipt versus lifecycle completion | `message.complete` renders received answer but may not settle ownership; RPC receipt alone also may not settle; authoritative idle/completed resume/history must retain distinct saved/received sources rather than invent identity. |
| Owned turn.end promotes deltas | Hidden before success, rendered once after success, stable across reopen/no resend. |
| Preview/reused/transformed flags | Keep only selected final preview, exclude earlier commentary, one rendered final before/after reopen. |
| Failed/interrupted/unknown completion | Never promote partial, end with visible failure/unconfirmed outcome. |
| Unknown/known row floor recovery | Initial failed/successful HTTP history reads, subsequent idle resume and next completed turn; neither saved nor received interrupted prose can revive, prior confirmed final survives, no extra send. |
| Late successful A terminal versus B | Both terminal event types, with/without turn identity, cannot complete B before B's message.start; own B frames complete B once. |
| Stored/live details and private bodies | Original legacy reasoning sidecar must survive history parse; verbose reasoning is displayed, tool raw arguments still need actual gesture; reports/subagent/background state retained. Missing model/source metadata is not called an obsolete feature. |
| Metadata manual state, refresh and eviction | Real HTTP reload, metadata content update, reasoning manual state, actual element eviction, same-visit restoration and visit reset; old model detail remains required. |
| Separate reasoning pins across preview transfer | Two source-local reasoning segments keep independent open/closed state and identity; preserve reasoning→tool→reasoning order and one preview final. |
| Manual pins × completion while away | Actual NextGen disclosures and tool rows; open/close gestures survive live updates and proven element eviction. Subagents now live in the non-lazy dock: assert row visibility/manual choice while transcript evicts, updated goal and route-reopen reset. |
| Quiet→verbose→quiet | Retained reasoning/tool/delegated/background detail remains available without sending; quiet hides raw detail, actual mode persistence and route remount used. |
| Received/history provenance explanation | Separate enabled probe retains both received and differing saved answers, unconfirmed-source labeling and actual explanation-dialog interaction, without claiming the missing NextGen action is equivalent. |
| SSE activity × verbose modes | Real REST client, Bearer and session header, streamed request body, seven-byte transport fragments, reasoning/tool progress/completion/status, final only at successful terminal and one request. |
| SSE text-tool-text order | Real fragments and completion, actual geometry ordering, no duplicate or loss on stale history reload. |
| Four SSE failure types | Named error, JSON error, bare EOF, truncated EOF: partial never becomes final, persistent terminal feedback, no spin or resend. |
| Eight stale-history outcomes + rejected next send | Empty/previous/user-only/failed/untyped/partial/commentary/typed-unrelated rows; successful received final retained once through later refusal and genuine HTTP refresh, private/unconfirmed rows excluded, exact two submissions. |

Layout retirement map: Classic `MessageBubble`, `Gateway*Card`, metadata expansion tiles and `ChatActivityBar` are not reintroduced. NextGen uses assistant blocks with inline disclosures, token metadata, a current-work transcript status row, and a separate subagent dock. NextGen's documented verbose default is expanded thinking/tools; tests perform explicit inverse manual gestures and verify visit reset to that default instead of enforcing Classic's collapsed-by-default geometry. Source-content, provenance, ownership, persistence, ordering and explicit gesture/pin contracts remain enabled. UI Refresh is mapped to the actual controller `reloadTranscript()` HTTP operation because the removed menu is not NextGen's refresh API.

### classic_kanban_dock_test.dart

All original cases remain in this file against NextGen (no cross-import of another test file):

1. Actual composer → `prompt.submit` → `kanban_create` events: exact one send/runtime/text, row/status, source watch, live board update, fold, disposal closes source. Dock stays above actual composer.
2. Narrow card tap opens real board route on exact card, same immutable owner and connection, correct detail sheet, no pane.
3. Wide provenance-discovered card opens actual pane; composer stays usable beside it; closing detail/pane leaves chat intact.
4. Switch chat with board read held: old watch/source closes; foreign chat cards and late response cannot contaminate new chat.
5. Real cold HTTP history restores cards without submit; unfinished versus finished colors use `NgColors.text`/`text3`; only finished card dismisses and label/count updates.
6. Real REST-only connection without dashboard must retain known rows and explain board refusal visibly on row tap.
7. Both 260/340 px keyboards at 320×640 and 2× text retain the original **absolute** no-overflow, reachable composer/Send and ≤25% dock-scroll bounds. No conditional relative-only weakening.

Classic strip/pill keys map to actual `ng-dock`, `ng-dock-kanban`, `ng-composer-field`. Theme token names map to actual NextGen colors. Existing `nextgen_kanban_dock_test.dart` was consulted read-only; its weaker conditional keyboard comparison was not substituted for these absolute contracts.

## Enabled likely RED blockers, exact source traces

Line numbers are the production files inspected at this workspace revision; parent changes may move them. These are not executed result counts.

### ARCHIVE — persisted/current ownership and metadata fences

- `lib/nextgen/ui/chat_view.dart:224` initializes `_sessionArchived = false`; no initial metadata load sets it. `:314` `_toggleArchiveSession` checks only stored ID and its own `_archivingSession`, then mutates. Reopen-current-flag and late-initial-metadata tests require a genuine initial GET; they will expose its absence.
- `chat_view.dart:314–341` has no loading/resume/running/rename ownership check. `:3149` title gesture stays active; `:3657` rename does not coordinate with archive. Held hydration, persisted receipt, sending/streaming/reattach, rename→archive and archive→rename safety probes stay enabled.
- `lib/nextgen/data/chat_controller.dart:1052` `open()` loads history and resumes, but does not hydrate retained NormalGateway receipt ownership. `:722` constructor registers streams; no durable normal receipt store is consumed. The extra exact-scope persisted receipt probe makes upgrade ownership explicit.
- Real archive mutation/readback itself remains in `lib/core/services/connection_manager.dart:1840` and validates exact ID, requested archive state, pin clearing and readback. The test retains those checks; it does not replace the API with fake mutation methods.

### RENAME — duplicate/unchanged ownership

- `lib/nextgen/ui/chat_view.dart:3657` opens `ngPromptText` and calls `chat.rename` without a busy guard or unchanged-title check; `:3149` permits another title tap while save waits.
- `lib/nextgen/data/chat_controller.dart:4279` always calls `sessionApi.renameSession` for a stored ID. Unchanged-title no-write and concurrent rename probes remain enabled. Underlying API validation/error cases are unchanged.

### PASTE — conversion authority, recoverable text and intake controls

- `chat_view.dart:2505–2550` `_consumePaste` prepares text and strips it from input after staging; `:2621–2652` `_queueDraft` checks mounted/chat/slots, not the originating text revision. New-edit, clear, ABA and late conversion cleanup probes preserve the missing revision fence.
- `chat_view.dart:2074` `_removeDraft` removes chip/cache only. `:2129–2148` clears input/chips before `chat.send`; `:1784` closes writer and `:1811–1813` removes unsent cached attachments on dispose. There is no generic-pasted-text fallback journal represented in those paths. Reopen, held upload, explicit rejection and whitespace-only durable recovery stay enabled (parent is already repairing draft/recovery elsewhere).
- `lib/nextgen/data/chat_controller.dart:2880` `send`, `:2990` upload/refs assembly, and its catch around `:3047` retain failure on `NgUserItem`; UI generic pasted-text restoration is not supplied there. Tests distinguish real explicit JSON-RPC admission refusal from lost acknowledgment rather than fake `onSent` flags.
- `chat_view.dart:4222` composer `canSend`, `:4600` dictation button and `:2083` `_send` do not consistently fence held `_intake` work. Stale Send/Dictate callbacks remain tested.
- `chat_view.dart:4460–4480` paste formatter and `:2534` pasted-text handling are not restricted to REST-incompatible attachment staging; the REST-inline no-prepare contract remains enabled.

### VERBOSE/RECEIPTS — source projection, lifecycle and durable authority

- `lib/nextgen/data/chat_controller.dart:1540–1562` concatenates assistant rows into a reply without the original confirmed-final/interim/partial projection; `lib/nextgen/ui/chat_view.dart:5613` renders any nonempty assistant text even when open and quiet. Quiet saved/partial/error probes therefore intentionally remain strong.
- `chat_controller.dart:2214` combines `message.complete` and `turn.end` and immediately calls `_finishTurn`; `:2436` closes all reply blocks and clears running, while `:2240` failure does not revoke previously accumulated prose. `:2880` admits sends without a retained terminal-WAL fence. Message-receipt-versus-lifecycle, failure/WAL, stale A/B terminals and unknown-floor probes exercise these differences.
- `chat_controller.dart:2075` tracks tools in one assistant block; `:2069` concatenates reasoning into one string; `:2140` supports selected subagent events but not the old `subagent.update` spelling. Separate reasoning-segment pins/order and live tool/subagent update assertions are preserved.
- `chat_controller.dart:1322` `reloadTranscript` calls `_setRows` and replaces the view with history. No received-vs-canonical provenance reconciliation is supplied by that method. Retained final under eight stale histories and the explicit received-history explanation test remain enabled.
- `chat_controller.dart:1548` reads `display_reasoning`/`reasoning`, not the original `_gateway_reasoning` sidecar; `chat_view.dart:5675–5696` metadata shows token/tool counts, not original model/role provenance. Sidecar/model detail assertions remain enabled.
- `chat_view.dart:5567–5568` manual disclosure choices are widget state; `_ToolRowState` at `:5826` has widget-local `_open`. Genuine lazy eviction tests probe loss of those choices; they do not equate offscreen text with retained state.
- `chat_controller.dart:3237–3272` REST callbacks append tokens immediately, track progress as running tools, and finish failures without revoking partial text; the send call omits `onStatus`. Actual SSE status, completed-tool, partial-failure and final-retention tests remain enabled.
- Background completion is routed to an expanded `NgCommandItem` at `chat_controller.dart:2252–2263`, and the command card renders independently of verbose (`chat_view.dart:4830`). Quiet raw-notice hiding remains asserted.

### KANBAN — no-dashboard feedback and absolute keyboard geometry

- `chat_controller.dart:983–993` always creates a `WorkspaceChatKanbanSource` unless disposed and uses socket-connected state for online. `lib/core/services/chat_kanban_dock.dart:791–800` only sets `noDashboard` when source is null, then returns silently when offline. The REST-only known-card explanation probe exposes this mismatch if no other route supplies the reason.
- Absolute 2×/keyboard cases remain enabled. Existing `nextgen_kanban_dock_test.dart` documents that its own 2× comparison is conditional because composer height was already too large. This worker retained the stricter original absolute bounds; any failure needs a layout fix, not retiring that safety/accessibility contract.

# Execution-driven fixture review

The first whole-manifest run compiled all files but contained harness faults. Its 152 successes / 222 errors are **not** a count of confirmed product regressions. The corrections below preserve the assertions and distinguish those harness faults from the product failures in the final run.


## Workspace post-execution fixture corrections

## Actual harness repairs

1. **Synchronous matchers at transport boundaries.** HTTP/RPC callback checks
   in `active_scope_refresh`, `session_list_search_rename`,
   `workspace_chat_archive` (including `_ArchiveHost.handle`), and
   `workspace_scope_loading` now use `expectSync`. Every existing header,
   origin, path, method-name, query and body matcher is retained. Ordinary test
   assertions still use Flutter `expect`. This prevents a pump guard violation
   from being caught by production as an ordinary list/search HTTP failure.
   The helper also records/rethrows transport `TestFailure`s and asserts that
   collection in a separate teardown, so a real mismatched request cannot be
   hidden by production's catch-and-display behavior.

2. **Dashboard mutation snapshot route.** Production
   `DashboardSessionWrites._identity` (`dashboard_api_client.dart:82-120`)
   reads `GET sessions/<id>/mutation-snapshot` before PATCH. Previously:
   the pin host interpreted `mutation-snapshot` as a chat ID and returned
   `session_not_found`, archive returned a list body as a snapshot, search
   rename asserted the list path, and scope rename counted/held the snapshot
   as a list read. Each affected fixture now explicitly answers that route
   with JSON `404 {"detail":"Not Found"}`. This is the production-supported
   older-dashboard response (`:91-100`), preserving these fixtures' exact bare
   PATCH-body contracts. It is a transport capability declaration, not a
   replacement mutation implementation. PATCH and GET read-back still run
   through the real dashboard client. No extra fields were allowed in the
   existing exact-body expectations.

3. **Pin error payload.** The failed-pin response now supplies JSON
   `{"error":"offline"}` with status 503. The dashboard error parser
   (`dashboard_api_client.dart:40-55`) uses JSON error/detail text; arbitrary
   non-JSON `offline` becomes `HTTP 503`. The original visible `offline`,
   unchanged row, exact attempt count, Retry, and successful second mutation
   assertions remain.

4. **Real row selection and diagnostics.** `workspaceMenu` reads the mounted
   `NgSessionsSidebar.model`, requires no model error and the requested title
   in its data, then requires one matching production row before long press.
   Failure reasons include error/loading/query plus IDs, titles, sources and
   archive state. It selects the keyed production row Material and scrolls
   the row/action into view; it never supplies a row or directly runs an
   action. The privacy test explicitly checks the initial real model error
   and `Live chat 1` data. Root cases inspect the actual NgMainPage-owned
   sidebar model, not the helper's separate model.

5. **Cron finder collision.** The partition/search loop previously found the
   sidebar's `New chat` shortcut as if it were a result. Its title finder is
   now restricted to real row Materials. Missing-title rows use the original
   parser's `Untitled` placeholder (`Session.fromJson`, `session.dart:284`),
   not the shortcut label. All shell exclusion, named/preview text, model
   matching, source partition, count provenance and opened-ID checks remain.
   In particular the `Real work`, `Completed report`, `Now real content`, and
   `Shell now contains a report` visible-content requirements were not removed.

6. **Refresh and timing.** Root manual refresh scopes the real
   `RefreshIndicator` to the sidebar and awaits its `onRefresh` future before
   asserting physical I/O and new titles. Unassigned still uses its actual
   refresh control. Held-refresh races still start distinct operations without
   waiting for the deliberately held old response. Bounded pumping now uses
   five 100 ms steps, allowing the 300 ms search debounce and modal transitions
   to advance through frames; it does not settle indefinitely on held loads.
   Search/rewrite counts, exactly one rename, exact rewrite body, delayed
   excerpts, rich metadata and later external-title assertions are unchanged.

7. **Fixture isolation and error visibility.** Each fixture starts and tears
   down with an empty `ViewCollection` and `wrapWithView: false`, removing the
   previous View/MediaQuery as well as MaterialApp. Each fixture has its own app
   key. Cleanup uses `finally` to dispose model/gateway/client and reset the
   test view even if unmounting throws; held-response teardown releases remain.
   Each bounded frame asserts `takeException()` is null: the first framework
   exception fails the case explicitly instead of continuing through cascades.
   No exception is accepted or silently drained, and no dialog/controller
   lifecycle behavior is patched in the fixture.

## Product traces that remain enabled

These are source findings plus the supplied first-run traces, not claims that
the repaired suites have been executed or that every listed assertion is now
reachable past earlier product failures.

- **Refresh admission/local search:** `sessions_sidebar.dart:341-353` returns
  the current refresh and queues a trailing operation. A held old request
  blocks fresh physical admission. `:380-384` projects cached browse data for
  local search without fetching a new list. Exact held-read counts, independent
  completion, fresh titles and later stale-error/result fences stay asserted.
- **Progressive content:** sidebar `:436-466` publishes collected pages only
  after its loop; Unassigned `unassigned_page.dart:100-130` accumulates then
  publishes, and clears content on a later-page error. Archived
  `more_page.dart:522-531` awaits the whole walk without a progress callback.
  First-page content during held loads and later-failure retention remain RED
  contracts, including the nine-second hold.
- **Retry and archive controls:** sidebar list errors (`:1139-1151`) render
  text and action errors (`:964-965`) toast without same-intent Retry. Archived
  `more_page.dart:550-595` has no Retry/refresh/source filter or shell
  suppression, and `_load` does not clear `_error` on success. The tests still
  require actual second requests/results and source filtering.
- **Dialog disposal:** the first run reports `TextEditingController was used
  after being disposed` at real `widgets.dart:605`. `ngPromptText` awaits
  `showDialog` at `:600`, then disposes at `:622` while the route can still
  animate out. This remains a product failure. No animation override,
  substitute dialog, accepted exception, or production edit was introduced.
  The subsequent first-run MediaQuery descendant failures are not independent
  proof of archive behavior; full-view teardown targets that contamination.
- **Cron preview presentation:** `Session.fromJson` supplies `Untitled` when
  the title is absent (`session.dart:284`); `ngSessionTitle`
  (`sessions_sidebar.dart:614-618`) prefers any nonempty title to preview.
  The sidebar tile (`:1413-1438`) shows title, optional details and search
  snippet, not the ordinary content preview. The real preview-text failures
  remain, independently of the repaired shortcut finder.
- **Pin/rename freshness:** pin replacement (`sessions_sidebar.dart:892-901`)
  followed by an older refresh publication (`:466`) can overwrite confirmed
  state. `session_search_projection.dart:27-32` chooses the browse row wholesale
  over a richer/fresher hit. All publication snapshots, rich metadata, delayed
  excerpt retention and later external edits remain asserted. The first-run
  zero pin mutations were blocked by the fixture snapshot route and must not
  be cited as evidence of a product pin-write defect.
- **Missing date filter/local pin migration:** `NgSidebarFilter` at `:35` has
  no Recent option. Local pin loading (`:65-84`) reads device state without
  migration PATCH/removal. Both original contracts remain separately enabled.
- **Archive authority:** `_actions` (`:780-804`) and archive dispatch
  (`:938-946`) have no in-flight intent deduplication. Active browse at `:466`
  does not exclude a repeated archived server row. Archived loads/restores
  (`more_page.dart:522-542`) do not project expired QuickChatStore entries or
  clear local expiry. Deduplication, stale-read exclusion, content identity,
  local expiry clearing and external restoration checks remain intact.
- **Unassigned authority:** `unassigned_page.dart:91-123` starts its own walk
  rather than sharing the sidebar model; `:166` disables refresh while loading.
  Shared-walk counts and new physical refresh admission remain required.

No skip/exclusion, fake product row, alternate browser implementation, relaxed
body matcher, removed substantive assertion, or green-verification claim was
added. The parent's next run must distinguish any remaining harness problems
from these retained product contracts.

## Chat post-execution fixture corrections

## Fixture changes

### Send admission and transport assertions

`tapD2ChatSend` in the owned helper pumps after text entry, then waits at most 20 additional 50 ms frames for the actual `IconButton` with tooltip `Send` and non-null `onPressed`. It requires exactly one matching enabled button and taps it once. It does not dispatch through a fake controller, call an old callback, retry a submit, or alter running state. Verbose `_Fixture.send` and all three archive send/stream/reattach cases use it. Their existing exact submission-count assertions remain.

Transport assertions now use Flutter's `expectSync`: archive HTTP auth/URL/method/content type/payload, verbose stock session/text and SSE auth/path/session/body, and the original rename wire callback. Matcher arguments are unchanged. `expect` calls inside transport futures can execute during a guarded pump; the guard conflict is a fixture error and can be caught by production's transport-error handling before counters advance. It must not be reported as product refusal or product RED. Test-body assertions continue using ordinary `expect`.

The owned view mounts supply the existing read-only `FakeRecorder` through the production `voiceRecorder` seam. The initial repair added an optional recorder argument. The final native-boundary audit now defaults the owned fixture to the existing FakeRecorder as well; explicit recorder arguments still take precedence. The real `VoiceRecordingController`, chat controller, gateway, view, history and mutation APIs remain in use. No native implementation is invoked for these unrelated archive/rename/verbose probes.

### Cold archive route sequence

The cold test captures the real menu callback, opens then explicitly dismisses its popup, verifies popup items are gone, starts held `chat.open()` hydration, and only then delivers the delayed archive selection. It does not require an archive item to remain available during loading. Fresh `_openMenu` calls assert no existing popup items. This prevents a second menu interaction from being attempted through an old popup barrier without silently toggling or dismissing arbitrary routes.

All unknown-owner/running-owner no-write checks, subsequent idle archive admission, exact target and payload, readback/notification timing, draft retention, stale callback, rename exclusion, retry, metadata ordering and disposal assertions remain. With callback guard conflicts removed, the first no-write assertion may now expose the missing product admission fence before the previously observed second-tap failure is reached. This is predicted, not an executed result.

### Rename lifecycle isolation and independent contracts

`pumpD2RenameDismissal` checks each still-mounted dialog `EditableText` controller after flushing microtasks and before each bounded exit-animation frame. A temporary listener is immediately removed on a live controller. If the controller has already been disposed, the helper unmounts the still-intact tree, drains a frame, and **rethrows the disposal exception with its stack**. It does not swallow/expect the exception, replace the dialog, modify its animation, extend controller lifetime, or let a broken build continue into another test. This shifts detection to the controller-liveness check before Flutter can damage the element tree. The expected isolation effect still needs parent execution.

All original rename UI cases and their assertions remain enabled; the archive Cancel path uses the same lifecycle check. The original rename UI tests will still be RED while the product disposes its controller too soon. Their downstream checks remain in place for the eventual product fix.

Additional individually selectable tests exercise the real controller through the existing API HTTP boundary without dialog dismissal:

- `real controller unchanged rename never writes`: trimmed unchanged name must issue no PATCH and keep the original controller and visible title.
- `real controller rename has one pending wire mutation`: held valid acknowledgment, exact first target/body, original title while pending, a competing call, one-write admission, server-confirmed final title, and unsent composer preservation. The held response is always released in `finally`.
- `real controller rename completes safely after route disposal`: exactly one real PATCH, route unmount before acknowledgment, then no snackbar or framework exception. The response is always released in `finally`.

Also restored the original blank-name UI contract as a separate enabled test: Save disabled, keyboard submission keeps the dialog open, Cancel closes it, no writes, original title retained. The earlier migration treated closing on blank submission as a presentation change; the original file actually asserts disabled admission and retained dialog state. This new probe preserves those original assertions rather than relaxing them. It is source-predicted RED because the real Save callback is unconditional. Existing cancel/blank/unchanged coverage was not removed.

## Product traces kept enabled

Observed failures and source-predicted failures are distinguished below. No post-repair result is claimed.

| Contract | Observation / production trace |
| --- | --- |
| Rename dialog lifetime | **Observed** disposed-controller exception in all five UI cases. `widgets.dart:593` creates the controller; `:600` awaits `showDialog`; `:608` and `:612`/`:616` pop on keyboard/Cancel/Save; `:622` immediately disposes the controller. The result future resolves before the exit transition removes its `TextField`. |
| Rename unchanged/single-flight | **Predicted** independently reachable RED. `chat_view.dart:3149` leaves title tapping active, `:3657` opens a prompt without a busy/unchanged guard; `chat_controller.dart:4279` calls `renameSession` for every stored-ID request. The original UI and new controller probes keep both boundaries covered. |
| Blank rename admission | **Predicted** RED. `widgets.dart:615` creates a `FilledButton` with an unconditional callback; `:608` pops any submitted value. The later `chat_view.dart:3663` empty-title check prevents the write but does not preserve disabled Save / open dialog. |
| Archive vs rename | **Observed** unexpected rename dialog during held archive readback. `chat_view.dart:314` only guards its own archive operation and stored ID; `:3657` does not coordinate rename ownership with archive. |
| Archive cold/persisted/sending/streaming/reattach ownership | **Predicted after fixture repair**, not inferred from zero submits or swallowed guard errors. `chat_view.dart:314` has no hydration/running/rename guard. `chat_controller.dart:1052` opens history/resumes without hydrating the retained NormalGateway pending-marker store. Exact-scope persisted-marker loading remains asserted in the test. |
| Archive current metadata | **Observed** missing Unarchive on reopen and zero initial metadata reads. `chat_view.dart:224` initializes the flag false; `:326` sets it only from the mutation result. Initial metadata, late-read ordering and retry checks remain. |
| Quiet stored prose/finality | **Observed** commentary/interrupted prose leaks in three no-send cases. `chat_controller.dart:1540` combines assistant rows; `:1553` appends their text without a confirmed-final/partial/interim filter. `chat_view.dart:5613` renders nonempty assistant text independently of quiet mode and open-turn state. |
| Saved reasoning/details | **Observed** missing legacy sidecar and unexpected visible Saved reasoning. `chat_controller.dart:1546` reads `display_reasoning`/`reasoning`, not `_gateway_reasoning`; disclosure choices at `chat_view.dart:5567` are widget-local. Raw sidecar, actual visibility, metadata, explicit gestures and genuine eviction assertions remain. |
| Message receipt vs lifecycle; WAL; stale terminals | **Predicted after admission repair**. `chat_controller.dart:2214` handles `message.complete` and `turn.end` together and finishes the turn; `:2240` fails it without revoking accumulated prose; `:2436` clears running. The send path does not implement the retained terminal-receipt WAL admission fence. No finality, rejection/held-WAL, A/B terminal or error assertions changed. |
| Alias/recovery/history provenance | **Predicted after admission repair**. `chat_controller.dart:1322` reloads history into `_setRows`; it does not reconcile the retained received-vs-saved provenance used by these contracts. Alias reattach, unknown/known row floors, received output explanation, stale-history outcomes, no replay and exact submission counts remain untouched. |
| SSE activity/failure/final retention | **Predicted after admission repair**. `chat_controller.dart:3224` uses the real streaming client; token callbacks append immediately, tool progress remains running, error finishes without removing partial prose, and no status callback is supplied. Seven-byte chunking, auth/session/body checks, source order, four failure types and eight stale-history outcomes remain. |

## Additional executed fixture corrections

- Actual Send and Dictate controls are found as `IconButton`s by their icon; Flutter's tooltip finder returns an internal `RawTooltip`, not an `IconButton`. The original held-intake disabled/stale-callback assertions remain. They now fail on actual non-null production callbacks rather than an invalid test cast.
- Remaining pasted-text recovery is asserted explicitly as non-null durable text containing the second paste after removal of the first. A null draft is a meaningful recovery failure, not a null-assertion crash.
- The Kanban no-dashboard explanation is required explicitly before reading its Text and testing row interaction. Its absence is still enabled RED. The live Kanban send fixture now pumps the enabled production Send control before one tap.
- Reasoning visit fixtures follow changing reverse-list extents to reach genuinely lazy cells. Tool disclosures are identified by their actual `_Disclosure.icon`, not a currently rendered leading Icon (busy tools replace that Icon with a spinner). The exact tested origin route is removed to establish disposal/new-visit state; cover/uncover route identity and no-resend assertions still use actual navigation. Native REST sends require the exact user text plus the published `AndroidPromptContext` suffix, rather than falsely demanding the old transport-seam's plain text at the real model boundary.
- `fixture-recheck.jsonl` and `visits-kanban-recheck.jsonl` complete with terminal done events; they establish that these cases now reach real held-intake, durable-recovery, no-dashboard, final-snapshot, reasoning-pin/owner and layout assertions. They are diagnostics, not substitutes for the final whole-manifest run.

## Newly observed shared dialog failure

All actual rename UI paths reproduce `A TextEditingController was used after being disposed`. `lib/nextgen/ui/widgets.dart:593–623` creates the editor, awaits `showDialog`, then disposes its controller at line 622 before the reverse transition unmounts the TextField. Save, Cancel and keyboard Done can trigger it. Reproduce through `test/chat_rename_test.dart` with the same serial JSON command used below. This is production RED; no animation override, accepted exception, controller-lifetime shim or production edit was added. Independent real-controller unchanged/single-flight/disposal probes retain the otherwise masked mutation contracts.

## Final executed whole-manifest gate

This section records the final source, not a partial stream, green-only selection, or inferred outcome. All code edits stopped before this last run. The 25-file manifest was compared programmatically with the 25 executed suite paths. All five new `test/support/ng_migration_d2_*.dart` fixtures were included in fatal-infos analysis. Production and pre-existing support were unchanged.

- Analysis: **exit 0, No issues found, 30 items**, `all25-last-analysis.log`.
- Runtime: **exit 1**, terminal `{"success":false,"type":"done","time":308652}` in `all25-last.jsonl`.
- Actual testDone counts: **167 visible success, 211 visible error, 0 visible failure, 0 skipped; 26 hidden success, 0 hidden errors**. The hidden results comprise 25 suite-loading successes and the reasoning file's teardownAll success. The visible case count is **378**; hidden cases are not user-test passes.
- **Zero compile/loading errors**, zero non-JSON lines. There are **214 error events**, which are not interchangeable with the **211 errored cases** (a case may report more than one exception).
- `all25-last-audit.json` verifies the complete scope and found no MissingPluginException, guarded-async conflict, dirty-build-scope cascade, unevaluated-finder error, or RawTooltip/IconButton cast failure. These checks do not prove that every failing case is a distinct product defect.
- Only three whole files are green: quick actions (9), deep links (7), theme/timeline density (20). Other passing cases are not represented as whole-file passes.

All paths in the table are manifest-owned. Unique behaviour and reviewed obsolete-layout replacements are mapped in the source-audit sections above. Downstream assertions behind an earlier RED remain enabled but are **not** claimed as exercised successfully.

| Owned path | Visible success | Visible error | Hidden success | Final status and retained contract |
| --- | ---: | ---: | ---: | --- |
| `test/active_scope_refresh_test.dart` | 4 | 20 | 1 | MIGRATED / RED: refresh/return; held physical/scoped reads; stale completions and Retry |
| `test/application_root_navigation_authority_test.dart` | 0 | 14 | 1 | MIGRATED / RED: canonical lookup; account/profile/push/credential authority and single-flight |
| `test/chat_archive_menu_test.dart` | 7 | 10 | 1 | MIGRATED / RED: archive owner admission, exact writes/readback, retry and metadata ordering |
| `test/chat_density_chat_screen_test.dart` | 3 | 3 | 1 | MIGRATED / RED: persisted/live density, relative geometry and exactly-once speaker semantics |
| `test/chat_foldable_layout_test.dart` | 0 | 5 | 1 | MIGRATED / RED: phone/foldable/keyboard bounds, 44 dp Send and 800 dp readable cap |
| `test/chat_large_paste_test.dart` | 12 | 14 | 1 | MIGRATED / RED: paste intake, exact content, attachment removal, durable draft and stale-owner fences |
| `test/chat_quick_actions_test.dart` | 9 | 0 | 1 | GREEN: copy/selection, one exact regeneration, read-aloud failure/stop and newest reply |
| `test/chat_rename_test.dart` | 12 | 8 | 1 | MIGRATED / RED: rename validation, dialog lifetime, unchanged/pending/disposed mutation fences |
| `test/chat_verbose_mode_test.dart` | 3 | 48 | 1 | MIGRATED / RED: quiet finality, receipt/WAL/lifecycle, stale history, aliases, SSE order/failure |
| `test/classic_kanban_dock_test.dart` | 7 | 1 | 1 | MIGRATED / RED: actual Kanban launch/send, dashboard capability, disclosure and no-backend feedback |
| `test/client_held_recovery_resume_test.dart` | 0 | 5 | 1 | MIGRATED / RED: held FIFO, recovery-v2 reconciliation, no automatic replay and receipt ownership |
| `test/cron_shell_listing_test.dart` | 8 | 8 | 1 | MIGRATED / RED: cron shell suppression, raw server offsets, source filtering and fresh pagination |
| `test/duplicate_review_persisted_turn_wire_test.dart` | 4 | 6 | 1 | MIGRATED / RED: persisted-turn provenance, alias veto, exact wire target and no duplicate submit |
| `test/hermes_deeplink_platform_test.dart` | 7 | 0 | 1 | GREEN: cold/warm links, exact account/chat identity, prefill and no automatic submission |
| `test/independent_core78_stock_received_status_test.dart` | 0 | 4 | 1 | MIGRATED / RED: failed partial versus successful identical-body stock receipt at both widths |
| `test/message_links_test.dart` | 45 | 12 | 1 | MIGRATED / RED: assistant/user links, exact destinations, file preview/download and no eager fetch |
| `test/normal_gateway_alias_viewer_wire_test.dart` | 0 | 4 | 1 | MIGRATED / RED: actual HTTP/WS task viewer, alias convergence, parent hydration and ownership |
| `test/normal_gateway_stock_idle_settlement_test.dart` | 0 | 1 | 1 | MIGRATED / RED: stock success followed by resumed idle; durable final answer and no false uncertainty |
| `test/notification_session_page_cancellation_test.dart` | 0 | 13 | 1 | MIGRATED / RED: late page/body cancellation, account/push expiry, mTLS and no unauthorized route |
| `test/reasoning_visit_main81d_test.dart` | 6 | 17 | 2 | MIGRATED / RED: lazy reasoning visits, cover versus disposal, manual pins, replacement owner and finality |
| `test/server_chat_pins_test.dart` | 13 | 4 | 1 | MIGRATED / RED: server/local pin intent, sorting, exact mutation/readback, errors and retry |
| `test/session_list_search_rename_test.dart` | 0 | 4 | 1 | MIGRATED / RED: server/AI search rename, delayed hits, rich metadata and external edits |
| `test/theme_timeline_density_test.dart` | 20 | 0 | 1 | GREEN: actual NextGen theme/timeline density geometry and content identity |
| `test/workspace_chat_archive_test.dart` | 3 | 4 | 1 | MIGRATED / RED: archive deduplication, stale rows, title/expiry restoration and exact mutations |
| `test/workspace_scope_loading_test.dart` | 4 | 6 | 1 | MIGRATED / RED: active/archive/Recent/date scopes, shared Unassigned reads and independent refresh authority |

### Final fixture corrections, distinct from product RED

- Workspace dialog dismissal now performs the same live-controller check as chat rename: if production disposed a still-mounted editor, unmount the intact tree and rethrow the real error with its stack. No exception is accepted. This prevents the real dialog bug from corrupting subsequent test element trees.
- Wire, reasoning, large-paste and common owned mounts use the existing FakeRecorder through the production recorder seam. Reasoning config-replacement tests mock only native TTS calls and clean up that channel at file teardown. Actual chat state, voice recording controller, HTTP, WS and ownership logic remain production.
- Real browser rows are scoped separately from the root's simultaneously mounted recent-chat cards; the unique-row matcher remains exactly one. Search refresh explicitly grants that browser/account's persisted **server** search mode and returns the actual `/sessions/search` results schema with an exact `q=Original` transport assertion. All four complete manual-refresh/real-chat-return variants now pass; local-only search was not falsely treated as remote I/O.
- Verbose revisit tests remove the exact origin route to establish disposal rather than invoking PopScope's leave policy; independent cover/uncover contracts remain. Missing ordered SSE tool content is explicitly asserted before geometry lookup, preserving the missing-content RED rather than crashing on an empty finder.
- Active-browser Retry is explicitly required before clicking it. The missing retry action remains an enabled behavioural failure, not a failed attempt to tap a nonexistent test finder.

### Remaining production/review work

The 211 RED cases are **not 211 independent confirmed bugs**. Several related cases fail the same admission/lifecycle contract, and earlier failures prevent downstream assertions. Detailed names, expected/actual values and stack traces are in `all25-last-summary.txt`; the source traces above identify the retained contracts and distinguish observations from predictions.

Priority groups remain: root notification canonical-resolution authority; queue/recovery-v2/WAL and received-versus-saved finality; rename dialog disposal and mutation single-flight/validation; archive owner/readback/metadata coordination; durable large-paste recovery and intake fences; quiet/SSE/tool/reasoning/alias provenance; browser refresh/archive/search/pin/expiry authority; speaker semantics, minimum target/readable-width geometry, assistant links, and missing Kanban capability feedback. No production fix was attempted in this test-only shard. The parent's concurrent product fixes are not present or validated merely because these tests now compile.

### Reproduce the exact final scope

Run from the worktree. Keep the shared slot wrapper and serial test execution:

```bash
tests=(
  test/active_scope_refresh_test.dart
  test/application_root_navigation_authority_test.dart
  test/chat_archive_menu_test.dart
  test/chat_density_chat_screen_test.dart
  test/chat_foldable_layout_test.dart
  test/chat_large_paste_test.dart
  test/chat_quick_actions_test.dart
  test/chat_rename_test.dart
  test/chat_verbose_mode_test.dart
  test/classic_kanban_dock_test.dart
  test/client_held_recovery_resume_test.dart
  test/cron_shell_listing_test.dart
  test/duplicate_review_persisted_turn_wire_test.dart
  test/hermes_deeplink_platform_test.dart
  test/independent_core78_stock_received_status_test.dart
  test/message_links_test.dart
  test/normal_gateway_alias_viewer_wire_test.dart
  test/normal_gateway_stock_idle_settlement_test.dart
  test/notification_session_page_cancellation_test.dart
  test/reasoning_visit_main81d_test.dart
  test/server_chat_pins_test.dart
  test/session_list_search_rename_test.dart
  test/theme_timeline_density_test.dart
  test/workspace_chat_archive_test.dart
  test/workspace_scope_loading_test.dart
)
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter analyze --no-pub --fatal-infos "${tests[@]}" test/support/ng_migration_d2*.dart
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json --timeout 30s "${tests[@]}"
```

Reports, parsers and the exhaustive machine-readable scope audit are local under `build/ng-final-migration-2/` (gitignored), not fabricated committed output. Earlier `first`, `final`, `final-v2`, `final-v3`, and focused recheck reports are diagnostics, **not** the final counts. `all25-last.*` is the last complete single-command manifest execution, after every code repair.

SHA-256, computed from the completed files:

- `all25-last.jsonl`: `5662a6023e26eb3312f424126c5c598b26761bf1537b65a81856ef5972af0a17`.
- `all25-last-analysis.log`: `a37909fc7fe34251b7d702a8e4d19a41cc3e45ad36d83be1420fa0e17641fc04`.

Final scope audit: **25 owned test files + five new owned fixtures + this report = 31 changed paths** relative to `b8dc473c`; no out-of-scope path, removed-Classic screen import, test skip, ignore or exclusion was introduced. No production/pre-existing-support, dependency, version, native/emulator, full-project suite, other-worktree, installed-Hermes, push/tag/release operation was performed. Shared verification used at most one own command at a time. Combined integration/full-suite/native/release gates remain parent-owned and unverified here.
