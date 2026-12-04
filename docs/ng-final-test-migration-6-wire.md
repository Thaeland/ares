# Final test migration 6 — reviewed wire/root shard

## Authority and evidence

This report supersedes the earlier six-file predictions. Authoritative evidence is the completed all-25 `build/ng-final-migration-6/final-tests.jsonl`, with the full affected-file `finalization-unreconciled.jsonl` rerun after review. The consolidated [25-file report](ng-final-test-migration-6.md) and [machine-readable evidence](ng-final-test-migration-6-evidence.json) contain independently recounted cases, source SHA-256 values and raw-report checksums.

Results apply to production base `b8dc473cca1079b6f10e6d12b3aac8027cba4a57`; pre-finalization test HEAD is `54d8f2fbfa79eb72fd9a8e666569d6d2dcd58007`. These are not results for the parent's newer combined repair candidate. No production source was changed here.

## Exhaustive six-file contract map and actual outcomes

| Owned test | Actual NextGen boundary and retained operational contract | Visible pass | Product assertion RED |
|---|---|---:|---:|
| `application_root_alias_handoff_test.dart` | Real `HermesApp` → `NextGenHome` → `NgMainPage` → `NgChatView` over loopback canonical REST/WS. Retains Quick Chat draft ownership; held local→stored/runtime handoff; both notification aliases must refocus the same retained canonical `State`; one winning prompt; exact canonical notification/profile/account ownership; keepalive/activity settlement; canonical draft preservation; explicit retained-old-owner retry. | 1 | 10 |
| `chat_principal_routing_test.dart` | Real REST SSE or Basic login → cookie-bound ticket → WS. Both profiles assert exact credentials, session/profile, resume and prompt params, one send, no create/open/reconcile, REST-only Bearer credential isolation and failure/unknown admission semantics. | 8 | 2 |
| `independent_core78_physical_received_test.dart` | Real controller/view and independently held physical HTTP responses. All 2 widths × 3 fresh-history shapes × stale 200/503 cases retain failed assistant identity/content, latest-history admission, stale exclusion, exact view/scroll ownership and one prompt. | 0 | 12 |
| `normal_gateway_alias_handoff_wire_test.dart` | Real create/resume/submit transport, controller and one/two actual routes. Rejected create; successful create followed by a throwing local bind callback; explicit known-ID retry without duplicate create; delayed-create retained controller/route; newer draft; local unsent-draft persistence; canonical-first active-owner restart without replay. | 7 | 0 |
| `normal_gateway_review_regression_test.dart` | Real `NgMainPage`, controller/view, canonical events and notification sink. Pre-admission RPC refusal; live/recovered terminal matrices; duplicate-terminal fence; foreground/per-kind suppression; socket loss unresolved; real stop/start/WS-resume recovery; idle unknown with/without baseline; durable partial and usable successor; canonical draft remount/recreation. | 6 | 10 |
| `normal_gateway_unreconciled_widget_test.dart` | Real transcript/controller/view, REST history and canonical WS; production export hook; actual `NgReadAloud` with a recording speaker only at its native boundary. Quiet-mode incomplete-reply policy; verbose reasoning; held/failing history; concurrent stored/live ownership; exact view/scroll/item/tool/draft identity; ordered export; completed-live retention; repeated rows and unread; foreign history during current completion voice. | 13 | 5 |
| **Total** | **74 visible cases, no skips** | **35** | **39** |

All six hidden loader records pass. These totals replace the obsolete 26/48 subgroup result. A passing case is not proof that a different ownership matrix passed.

## Fixture review and correction

The shared `ng_migration_d6_wire_chat.dart` mounts production `NgChatController`, `NgChatView`, `NextGenGateway`, theme and scope. It substitutes only the loopback server, host/native services, and unused account-management callbacks. It supplies no replacement transcript, alias arbiter, admission controller or synthetic submit success callback. `StrictAuthorityGateway` checks canonical request contracts before custom handlers and supplies canonical-shaped receipts; `_PrincipalGateway` deliberately advertises legacy authority to test legacy dashboard compatibility independently of canonical authority.

The root `_send` invokes the **actual mounted Send button's** non-null production callback, not a test-provided callback. This bypasses a modal hit-test barrier, not admission. Notification navigation goes through `routeNotificationToNextGen`. Exact controller/`State` identity, profile/account payloads, prompt counts and draft ownership assertions remain enabled. The deliberately throwing `onCreated` callback is a local binding fault injection, not a fake admission implementation. The two-route test uses one controller by design; independent-controller convergence is separately exercised at the real root.

Review found one overclaim: `_RecordingReadAloud` overrode `read`, so it observed a view callback rather than production playback dispatch. It was replaced with an actual `NgReadAloud(speaker: ...)`. Only `_RecordingSpeaker.speak` records the native-boundary text after checking `isCurrent()`. No production `read` override remains. The full affected 18-case file rerun has **13 visible successes, 5 product assertion errors, 1 hidden loader success, zero skips, terminal `done.success=false` (11303 ms)**. The current answer is actually dispatched once and foreign stored content is not spoken. Fatal-infos analysis of that file and helper exits 0 with `No issues found!`.

Body-level `try/finally` releases held completers and closes loopback sockets/servers even after behavioral assertions fail. Network lifecycle work runs through `tester.runAsync`; bounded polling yields to real I/O and pumps frames. `pumpD6Wire` flushes the coalesced notifier **after** its predicate is satisfied. The earlier subgroup's missing-text predictions were partly missing-frame observations; they must not be carried forward as product defects.

## Actual remaining REDs and reached assertions

### D6-ROOT — 10 cases

Both alias-first cases and four canonical-inactive cases receive zero prompts after held create release (`:112` / `:203`). In the four canonical-active cases, one winning prompt, activity/keepalive settlement, notification payload ownership and focus checks are reached successfully, but the old source controller still has `storedId == null` (`:300`). The old report's stuck-activity and failed-cover-focus observations are superseded. Old-owner explicit retry remains enabled downstream of the source-binding assertion and is **not** claimed executed.

Relevant source at this fixed base: `_NgMainPageState._openId` and its `onCreated` cache assignment (`lib/nextgen/ui/main_page.dart`); `NgChatController._ensureSession` (`lib/nextgen/data/chat_controller.dart`). These are source traces, not proof of how a newer repaired candidate behaves.

### D6-PRINCIPAL — 2 cases

Both REST-only profile cases reach the completion request and visible `permission_denied`, then fail `chat.lastTurnFailed == true` (`:194`); actual is false. All eight dashboard success/resume-refusal/submit-refusal/lost-delivery cases pass their exact credential/cookie/session/profile and user-failure assertions after awaiting real transport settlement. The old report's missing REST error text and four dashboard failure projections are not current REDs on these test bytes.

### D6-CORE78 — 12 cases

Every case first renders `Retained failed output` and captures the exact assistant object. It then issues held-old and independent fresh physical history reads, releases the old response, and fails the retained-object assertion (`:189`): the resulting assistant list is empty or contains only a replacement history item. Thus the physical race **does execute**. View/scroll identity, stale-row exclusion, fresh-row rendering and final one-prompt checks remain enabled after this first failure; they are not claimed passed. `reloadTranscript` → `_setRows` replaces the items at this base. The prior pre-race missing-text interpretation is obsolete.

### D6-ALIAS — no remaining RED in this file

All seven cases pass, including two routes, exact one-submit behavior, newer composer draft, local-bind fault retry and active canonical-first restart. The historical case named `canonical reopen reads the migrated new-chat draft...` specifically proves **unsent local-key durability without create/send**; its body does not itself reopen a canonical route. Canonical reopen/remount durability is separately and explicitly required by the two enabled RED cases in the review file. Do not inflate the local-key case into a passing canonical migration claim.

### D6-REVIEW — 10 cases

- Four live aliases (`failed`, `interrupted`, `cancelled`, `canceled`) leave `lastTurnFailed` false (`:99`). Live `error` passes severity, single notification and canonical payload assertions; generic NextGen title copy is not classified here as a failure.
- Recovered `failed` and `interrupted` post `turnDone` instead of `turnError` (`:271`); recovered completed passes.
- Both idle-unknown baseline cases release `running` after actual reconnect/resume, but post one notification where silence is required (`:353`). Durable-partial rendering and successor-send checks remain enabled downstream, not claimed passed.
- Both canonical next-draft remount/recreated-preference cases have durable text before disposal but reopen with an empty composer (`:402`).

Source traces remain `_applyEvent` terminal classification and `_reconcile` → `_finishTurn` (`chat_controller.dart`), and `_turnFinished` (`main_page.dart`). The absent-route success, RPC refusal, notification preferences and unresolved-loss cases pass.

### D6-UNRECONCILED — 5 cases

Both quiet-mode cases render uncompleted `Received reply` (`:55` after review imports); both concurrent-history/export cases lose `Current received answer` after history reload (`:188`); repeated stored rows/unread fails to find the one-live `1 new` marker (`:320`). Later export/identity checks remain enabled but are not claimed executed past a failed earlier assertion. Both verbose reasoning cases now pass; earlier missing-reasoning claims are superseded. Stored-row usability during held/failing reads, completed-live unavailable-history cases and current-owned actual speech dispatch all pass.

Source traces: assistant rendering in `NgChatView`, unconditional history replacement via `_setRows`, and absent transcript-local unread affordance. These do not certify any newer combined candidate.

## Retired layout mapping and verification limits

NextGen has one chronological transcript, not simultaneous Classic canonical/received projections or `Saved history` / `Received · match unconfirmed` NOTICE chrome. Stored rows become real history items; WS output/reasoning/tools enter the same controller. Meaningful identity, durability, export ordering, voice ownership and no-replay assertions are retained; deleted `reserve`/pending-marker/`rowFloor` types are not reintroduced.

The original complete all-25 fatal-infos analyzer exits 0 (`final-analysis.log`, 28 items); tests exit 1 because enabled behavioral assertions and two PTY prerequisites remain. Only the voice-boundary file changed during this review and it was rerun in full; no full suite or entire 25-file rerun was performed merely for handoff. Every Flutter invocation used `env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...`, serial `-j1 --no-pub` tests and preserved exits/terminal events.

No skip, ignore, exclusion, production/pre-existing-support/dependency/version/native/emulator change, publication or installed-Hermes modification was made. Final staging and commit are restricted to the six owned tests, their new wire helper and shard-6 documentation/evidence.
