# NextGen final test migration 6: render

## Scope and constraints

This migration changes only the six assigned tests plus the new render fixture:

- `test/chat_composer_keyboard_test.dart`
- `test/chat_history_scroll_test.dart`
- `test/delegated_task_timeline_test.dart`
- `test/gateway_wake_owner_classic_test.dart`
- `test/spaces_screen_test.dart`
- `test/widget_test.dart`
- `test/support/ng_migration_d6_render_chat.dart`

No production file, existing support file, shared migration document, dependency, or git state was modified. There are no skips, ignores, exclusions, Classic imports, Classic compatibility wrappers, or visibility-only replacements. The historical `gateway_wake_owner_classic_test.dart` filename remains only because it is an assigned path; its implementation is NextGen-only.

The migration follows `nextgen-only-parity.md` and migration notes A/B/C: the real `NgChatController`, `NgChatView`, `NextGenGateway`, `NgProjectsPage`, `NgSessionDock`, shared `TranscriptReader`, REST/SSE client, RPC boundaries, and wake/voice owner are exercised. Remote peers are deterministic fakes; production projection and UI are not replaced.

## Shared render fixture

`ng_migration_d6_render_chat.dart` mounts the production `NgChatView` in `NgScope` with a real `NgChatController`. `D6RenderGateway` is a connected, call-recording `NextGenGateway` boundary and implements the real `connected()`/unwrapped `call()` contract. The attachment fake only prepares native shared payloads into real `AttachmentDraft` values, and the speaker fake proves the real `NgReadAloud` path was invoked. The fixture supplies no alternate transcript, composer, card, project, delegation, or scroll UI.

## Per-file equivalence and status

### `chat_composer_keyboard_test.dart`

- The four original phone/large-text/landscape matrices now mount `NgChatView`, ingest two photos through `initialSharedPayload`, and assert the exact `InputChip` names, multiline caret geometry, Attach/Dictate/Send hit targets, IME boundary, and retained chips.
- The notice assertion now delivers an actual `StreamEvent(type: 'notice')` through `NextGenGateway.debugEmit`, checks its exact text, and checks all composer controls against the 232 px keyboard boundary.
- The tiny-viewport assertion uses the real NextGen composer and exact 160 px boundary.
- Classic `AttachmentDraftTile` ordering maps to the actual horizontal NextGen draft-chip row. The operational reorder assertion remains enabled as a deliberate product RED; it was not weakened to chip visibility.

### `chat_history_scroll_test.dart`

- Pure policies remain exact: one-shot initial alignment, stream-start follow ownership, direct-scroll disarm/rearm, actual-end unread clearing, followed-message unread suppression, and chronological REST prompt insertion exactly once.
- Remote receipt tests drive real NextGen events and assert assistant identity/key stability, no duplicate item, exact prose, exact reasoning, exact ordered tool IDs, tool output, preview/reuse turn cardinality, and latest public code-copy output. Hidden, report, and user code remain excluded from the selected received reply.
- REST tests use `NgMigrationAChat` and the real REST/SSE code path. LF and CRLF streams are fragmented byte-by-byte (including UTF-8), interleaved tool-progress receipts are ordered, the exact single POST/history ordering is asserted, and durable hydration must retain both tool outputs without duplicates.
- Durable hydration replaces the optimistic NextGen projection and asserts one exact user row, one exact assistant row, and one `t1` tool. Older paging uses the real `DashboardApiClient` boundary, preserves the exact live assistant/tool object and output, and requires the user's nested disclosure state after returning to the live end.
- Delayed success/error reads, a reader drag while opening, and empty-first-read followed by populated refresh now exercise `NgChatController.open()` against real delayed/paged API boundaries. Retained content, exact reader offset, error ownership, and later latest alignment remain asserted.
- Transcript behavior uses the actual reversed `ListView`: initial latest position, mixed-height phone/wide latest position, live follow, parked-reader preservation, find match count/navigation, prompt timeline navigation, keyboard cycles, command-palette focus isolation, and draft preservation.
- The app command palette is the production shared palette. Filtering is case-insensitive, no-match state is exact, Refresh invokes the actual controller read, no prompt is submitted, and the 320 px/200%/IME geometry stays asserted.
- Classic's global Copy-last-code operation is retained separately from per-block copy. It must ignore later user/hidden/report rows, follow visible completion rather than commentary, and honor only an explicit durable receipt when saved text differs after a real refresh.
- Transformed/previewed completion keeps preview/commentary chronology and quiet/verbose visibility distinct. `reasoning.available` must replace the partial while `reasoning.delta` appends, and late reasoning must stay collapsed until the production disclosure is operated.
- Classic-only layout segmentation (`MessageBubble` + separate reasoning/activity cards) maps to one actual `NgAssistantItem`: prose -> `item.text`, reasoning receipts -> `item.reasoning`, tool batches -> `item.tools` in receipt order, lifecycle -> `item.open`, and widget identity -> `item.key`/object identity. This is the precise NextGen projection rather than a fake recreation of retired Classic cards.
- Product assertions remain enabled for the missing formatting controls, missing server-file composer browser, ignored rendered completion replacement, and missing parked-reader latest/unread affordance.
- Classic's old non-persistent “reopen at end” layout assertion is not blindly renamed: actual NextGen intentionally supplies `TranscriptReader.storageKey` and owns persisted reader position. Opening-at-latest is asserted for fresh histories, while same-owner reader persistence remains the NextGen mapping.

### `delegated_task_timeline_test.dart`

- Shared production support remains covered for every locale and every typed history failure; failed/error/interrupted/cancelled/completed icons, semantic labels, heading honesty, and error color remain exact.
- Commentary/reasoning separation, loading/error/retry, Markdown, reasoning disclosure state, tool arguments/result, refresh stability, empty/unavailable distinction, explicit older paging, lifecycle polling pause, and disposal fencing all continue against the production shared timeline/controller.
- Steer and stop ACK tests now use the live NextGen controller: `subagent.start`, durable ACK hydration, late progress, exact live ID/current/status, actual dock expansion/row key, terminal event, and retained single child are asserted.
- Stored completed delegation tests use actual `delegate_task` tool rows and exact `session.messages` owner params. Both retained and absent child references remain enabled as product REDs because NextGen does not project durable rows into a reachable card/timeline.
- The phone/wide and completion-timing matrix mounts a long real NextGen parent transcript, parks its reversed scroll position, retains an exact draft, opens the actual subagent dock, and then requires a child timeline. Parent message/reasoning/tool delivery, frozen scroll, draft ownership, failed terminal state, and late-progress non-regression remain in the assertion body.

### `gateway_wake_owner_classic_test.dart`

- All four `WakeVoiceRequest` contracts remain unchanged: one-shot exact owner, fresh-session gate, expiry, and same-gateway profile resolution/default normalization.
- The four focused widget tests use `NextGenLiveFixture` and production NextGen wake/voice ownership. They assert exact A/B connection handoff, no microphone/no submit in the hearing chat, B-only fresh owner start, missing-profile notice and `wake.resume`, same-profile new-chat ownership, and `start_new_session: false` in-place ownership.
- The coverage-audit shell gap is closed by an additional passing case over the real `NextGenHome` and `NgMainPage`: production `switchTo` replaces alpha with beta, the beta fresh controller consumes the one-shot request, then the real `onNewChat` callback replaces an existing beta controller for a same-profile fresh wake.

### `spaces_screen_test.dart`

- The actual successor is `NgProjectsPage`/`ProjectsPane`, not a renamed `SpacesScreen`. The fake follows the real unwrapped `NextGenGateway.call` contract; unsupported capability is a real `JsonRpcError(code: -32601)` after `connected()`.
- Local named-space compatibility remains profile-scoped and read-only. Exact named count and exactly one `projects.list` probe are asserted. The original All chats (2), Unassigned (1), and named-space (1) count tuple remains one enabled product RED so every missing value is reported together.
- Unassigned is not reduced to a label check: the enabled contract supplies two gateway-owned sessions, assigns one locally, requires the Unassigned scope to browse only the other session, taps that exact row, and requires `onOpenSession` to receive session `two`.
- The original named local-space selection is also retained operationally: selecting `Hermes Android` must browse its assigned session `one` and open that exact owner. Local create and rename remain enabled against the profile-scoped `ChatSpaceStore`; the compatibility RPC must remain read-only. These are explicit REDs because the current compatibility cards have no interaction or mutation actions.
- Selecting a server Project asserts the actual `ProjectDetailScreen` and exact `projects.project_sessions {'project_id': 'p1'}` owner.
- Create maps to exact `projects.create {'name': 'ScriptHive', 'description': 'Ship it'}` and returned server record. Rename maps to exact `projects.update {'id': 'p1', 'name': 'Hermes Android'}` and returned record.
- Retired local `ChatSpaceScope` selection maps to server project ID/drill-in. This is the actual NextGen assertion map; no local mutation shim was introduced.

### `widget_test.dart`

- `MessageBubble` is fully removed. Tests render history through `NgChatController` and `NgChatView`.
- Every NextGen accent/brightness combination retains WCAG AA user-bubble contrast. Dark user Markdown asserts the actual `MarkdownBody` style and contrast.
- Assistant Copy writes exact original Markdown; the toast is exact. User long-press Copy writes exact user text and never exposes Read aloud.
- The retired “Select text” dialog maps to the actual single inline `SelectionArea`; the multi-paragraph/code drag still proves selection crosses the whole reply with no nested `SelectableText` island.
- Read aloud invokes the actual `NgReadAloud`/speaker boundary with exact Romanian text.
- At 320/360 px and 200%, exact operational Copy, Read aloud, Report AI output, Retry, and Edit and resend semantics retain the 48 px contract.
- Retired sender labels map to actual operational hierarchy: right-aligned user bubble, left assistant content, and role-specific copy behavior. Tablet containment, fenced-code language, exact clipboard payload, and wrap/horizontal-scroll toggle remain exact.

## Local Spaces to Projects equivalence map

| Original local-Spaces contract | NextGen successor contract | Current status |
| --- | --- | --- |
| All chats count and browse | compatibility All chats scope over the gateway-owned session list | enabled RED: absent |
| Unassigned count and browse | subtract profile-scoped local assignments, browse session `two`, then open that exact `Session` | enabled RED: absent; downstream browse/open assertion retained |
| Named group count | profile-scoped `_LocalSpaceCard` count from `ChatSpaceStore.assignments` | observed pass in pass 2 |
| Select named group | browse assigned session `one`, then open that exact `Session` | enabled RED: card has no tap/route |
| Create local group on an unsupported gateway | device-owned `ChatSpaceStore` create, with no server mutation | enabled RED: compatibility mode is read-only |
| Rename local group on an unsupported gateway | device-owned `ChatSpaceStore` rename, with no server mutation | enabled RED: compatibility mode is read-only |
| Create/rename when `projects.*` is supported | exact `projects.create` / `projects.update` params and returned server record | observed pass in pass 2 |

The supported-server Project replacements are additional successor coverage; they do not erase the unsupported gateway's local grouping, ownership, or mutation contracts.

## Enabled product REDs and source trace

These assertions remain enabled and operational. “Observed” below means the completed `render-pass2.jsonl` reached that assertion; later fixture corrections are not reclassified as product failures without a completed post-fix run.

1. **Attachment ordering (observed)** — `chat_composer_keyboard_test.dart`. `lib/nextgen/ui/chat_view.dart:4269-4296` renders horizontal `InputChip`s with only `onDeleted`; there is no move-up/down or reorder callback. The exact second-photo up action and resulting order remain required.
2. **Tiny IME overflow (observed)** — `chat_composer_keyboard_test.dart`. At 860×360 with a 200 px IME, Flutter reports `A RenderFlex overflowed by 10.0 pixels on the bottom.` The strip reserves a 140 px minimum at `lib/nextgen/ui/session_dock.dart:1380-1398`, inside the outer composer padding at `chat_view.dart:4243-4255`; the no-overflow and exact 160 px keyboard boundary remain required.
3. **Formatting operations (observed)** — `chat_history_scroll_test.dart`. The real composer at `lib/nextgen/ui/chat_view.dart:4416-4525` supplies its field and send row but no bold/italic operation. Exact unfocused bold insertion and reversed-selection italic replacement remain enabled.
4. **Server-file composer browser (observed)** — `chat_history_scroll_test.dart`. `_attach` at `lib/nextgen/ui/chat_view.dart:1892-1944` offers Photos, Camera, native Files, capture, snippets, and status. It has no owner-bound “Browse server files” choice or `@file:` insertion path.
5. **Keyboard follow/re-arm (observed)** — `chat_history_scroll_test.dart`. Opening the IME leaves the reversed transcript at offset 480 instead of 0, both directly and on the re-arm cycle. `NgChatView` only listens to user scrolling at `chat_view.dart:1127-1133`; it has no metrics/focus transition that returns the reader to the latest item. The parked-reader preservation assertions remain separately passing.
6. **Rendered completion replacement (observed)** — `chat_history_scroll_test.dart`. `lib/nextgen/data/chat_controller.dart:2214-2221` reads only `text` for `message.complete` and only replaces an empty/gapped reply. It never reads `rendered`, `response_previewed`, or `response_reused`; exact rendered-over-raw replacement remains required.
7. **Parked-reader latest/unread affordance (observed)** — `chat_history_scroll_test.dart`. `NgChatView` mounts the reversed transcript at `chat_view.dart:4040-4103`. `TranscriptReader` exposes “Jump to latest” only inside the prompt dialog at `lib/core/widgets/transcript_reader.dart:420-445`, not persistently for a parked reader. The visible operational action and exact offset remain required.
8. **Durable completed delegation (observed)** — `delegated_task_timeline_test.dart`. `NgChatController` accumulates only live `subagent.*` events at `lib/nextgen/data/chat_controller.dart:2140-2151`; stored `delegate_task` rows do not produce a reachable `GatewaySubagentCard`. Both retained and absent child-reference cases remain enabled.
9. **Live child timeline (source-confirmed, fixture corrected)** — `delegated_task_timeline_test.dart`. `NgSessionDock` renders current rows at `lib/nextgen/ui/session_dock.dart:392-417`, but `_SubagentRow` at `session_dock.dart:693-820` has status text and Stop only—no row tap or child-history route. The four phone/wide/completion-timing cases still require a task timeline, then exact frozen parent scroll, draft ownership, parent prose/reasoning/tool delivery, failed terminal state, and late-progress non-regression.
10. **Local compatibility scopes and mutations (count absence observed; operational cases added)** — `spaces_screen_test.dart`. `_CompatibilityMode` at `lib/core/widgets/projects_pane.dart:475-554` only computes named assignment counts. `_LocalSpaceCard` at lines 558-610 has no callback. It emits no All chats/Unassigned scope, session browser, create action, rename action, or local selection route. Exact counts, named and Unassigned owned-session browse/open, and device-owned create/rename all remain enabled.
11. **Global copy-last-code selector (observed)** — `chat_history_scroll_test.dart`. NextGen exposes per-code-block copy at `lib/nextgen/ui/chat_view.dart:5446` and whole-reply Copy at lines 5630-5636, but no global latest-public-code operation or durable-receipt selector. All four receipt/verbose and hidden/report/user downstream clipboard assertions remain enabled.
12. **Transformed/commentary and late-reasoning semantics (observed)** — `chat_history_scroll_test.dart`. Completion at `lib/nextgen/data/chat_controller.dart:2214-2221` neither creates the transformed final nor preserves the preview/commentary boundary. `reasoning.available` shares the append branch with `reasoning.delta` at lines 2069-2071, and `_AssistantBlock` defaults the disclosure to verbose-open. Exact quiet/verbose chronology, replacement-versus-append, initial collapse, and operational expansion remain required.
13. **Older paging loses nested disclosure state (observed)** — `chat_history_scroll_test.dart`. The exact live `NgAssistantItem`, tool and output survive paging, but `_ToolRowState._open` is local widget state at `lib/nextgen/ui/chat_view.dart:5829-5831`; unmounting at the older end and returning resets the expanded output. The test scrolls back before asserting it.
14. **48 px action semantics (observed)** — `widget_test.dart`. The test enables semantics and materializes each offscreen action, but Copy exposes no semantics node with its exact label. `_ActionIcon` also uses `VisualDensity.compact` at `lib/nextgen/ui/chat_view.dart:5727-5737`; exact Copy, Read aloud, Report, Retry, and Edit and resend labels and at least 48 px remain required.

## Parent restoration of explicit unread accounting

After the all-six checkpoint below, `chat_history_scroll_test.dart` gained
`NextGen unread counts messages once across deltas completion and repeated
saved projections`. This restores the original per-message unread accounting
contract separately from merely finding a latest-message control. The actual
NextGen controller/view receives incremental prose, reasoning, tool receipts,
completion, two repeated projections of the same durable rows, and a second
message. All five observations are collected before one exact assertion:
`[1 new message, 1 new message, 1 new message, 2 new messages, 2 new messages]`.
The prompt must remain unsent, and operating the end action must clear unread
work without replay. No Classic widget or unread counter is supplied by the
fixture.

`unread-counts.jsonl` completes with **1 visible product error, 0 successes or
skips, 1 hidden loading success, terminal `done.success=false`**. Actual values
are `[null, null, null, null, null]`: NextGen exposes no such end/unread status.
Source trace is the absent parked-reader affordance at
`NgChatView` → `TranscriptReader` described in item 7 above, not a failure to
receive the stream. Fatal-infos analysis of the file and render helper is
clean (`unread-analysis.log`). The checkpoint totals below precede this added
case; `ng-final-test-migration-6.md` and the final combined report are
authoritative for current-source totals.

## Actual verification

Formatting completed for all seven Dart files. `git diff --check` is clean. A source scan finds no `ChatScreen`, `SpacesScreen`, `MessageBubble`, `ClassicLiveFixture`, `skip:`, `@Skip`, or ignore directive in the migrated files/helper.

### Terminal all-six run

The exact required command completed normally against the final sources:

```text
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json --timeout 30s test/chat_composer_keyboard_test.dart test/chat_history_scroll_test.dart test/delegated_task_timeline_test.dart test/gateway_wake_owner_classic_test.dart test/spaces_screen_test.dart test/widget_test.dart
```

`build/ng-final-migration-6/render-verified-final-formatted.jsonl` ends with `{"success":false,"type":"done","time":19977}`. All 109 started tests reached `testDone`: **75 visible successes, 28 visible product assertion errors, 6 hidden suite successes, 0 skips, 0 loader errors, and 0 unfinished tests**.

| File | Visible success | Visible product error |
| --- | ---: | ---: |
| `chat_composer_keyboard_test.dart` | 5 | 2 |
| `chat_history_scroll_test.dart` | 36 | 15 |
| `delegated_task_timeline_test.dart` | 12 | 6 |
| `gateway_wake_owner_classic_test.dart` | 9 | 0 |
| `spaces_screen_test.dart` | 3 | 4 |
| `widget_test.dart` | 10 | 1 |

The final actual error list is exactly the enabled RED set described above: attachment reorder/tiny IME; transformed chronology (2), global copy selector (4), formatting, paging disclosure, server files, keyboard follow (2), rendered replacement, late reasoning (2), latest/unread; durable delegation (2), live child timeline (4); compatibility counts/Unassigned/named browse/local mutations (4); and action semantics/hit geometry (1). Read aloud, operational user copy, REST tool hydration, delayed/empty opening, palette refresh, all wake-owner cases including the real shell, deep project params, and the fixture-corrected delegation cases pass.

### Terminal scoped analyzer

The required fatal-info command also completed against the same final sources:

```text
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter analyze --no-pub --fatal-infos test/chat_composer_keyboard_test.dart test/chat_history_scroll_test.dart test/delegated_task_timeline_test.dart test/gateway_wake_owner_classic_test.dart test/spaces_screen_test.dart test/widget_test.dart test/support/ng_migration_d6_render_chat.dart
```

Actual result: **No issues found (ran in 2.7s)**. The report is `build/ng-final-migration-6/render-verified-analysis-final-formatted.log`. `git diff --check` is clean. Earlier loopback-denied and intermediate fixture runs remain preserved for provenance, but they are superseded by this completed terminal run and do not classify final behavior.
