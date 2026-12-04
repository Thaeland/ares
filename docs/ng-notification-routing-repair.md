# NextGen canonical notification routing repair

Branch: `fix/ng-canonical-notification-routing`.
Base: `6fde2ba1`.
Scope: application-root notification navigation only; no Classic destinations,
NextGen admission rewrite, other migration shards, native builds or releases.

## Outcome

The original two focused suites now pass all **27 visible cases** (14 root
navigation authority + 13 real-page cancellation). Eight additional focused
regressions pass. Final combined execution: **35 visible successes, zero visible
errors/failures, zero skips, three hidden loading successes**, terminal
`done.success=true`. Fatal-infos analysis of the production root and all three
suites passes with no issues.

## Production change

Compared `git show 6736b615^:lib/main.dart` with the current root. Reused its
notification intent, account/mutation fencing, ordinary single-flight, deferred
resume, authoritative client factory, retained session-owner lookup, and
identity-guarded finalization. Reused the existing real
`ApiClient.getSessionById(canContinue:, isCurrent:)`, including its 50-row
pagination, lineage-tip preference and client-side end probe. No resolver was
copied into a NextGen-only success path.

Both ordinary notification taps and push/Windows navigation enter this root
resolver. Only the destination is NextGen: publish the verified canonical stored
ID with the immutable origin profile and account/mutation provenance. Unknown
IDs do not open a draft or replace the current chat. Connection-only ordinary
notifications can select their connection without constructing a conversation.
Existing approval answering is outside this repair.

The intent copies push authority into an unmodifiable map and captures its
manager and mutation epoch before the first proof-check await. Checks surround
owner readiness, asynchronous push proof checks, body/page completion, and the
final destination handoff. Windows target resolution is rechecked as well.
A same-value credential mutation revokes an old intent, not merely a changed
credential string. Revoked ordinary intents cannot absorb fresh equivalent taps.
Push and ordinary taps do not coalesce or lend each other consent; different
Windows targets do not coalesce. Old finalizers cannot clear a newer flight.

An already-mounted matching NextGen chat is focused without recreating its
controller. Matching includes the complete immutable connection binding, not
just a session ID. This preserves a running owner and its unsent draft. Covering
routes can be popped back to the existing chat. Paused in-flight navigation is
retained and reruns lookup after resume under the original authority.

The production diff is confined to `lib/main.dart`; the existing shared
pagination, TLS factory, and NextGen destination implementations remain intact.

## Demonstrably incorrect fixture corrected

`application_root_navigation_authority_test.dart` configures
`dashboardPrefix: '/dashboard'`. Production `MobilePushService._dashboard` uses
`DashboardClient.fromConnection`; `MobilePushApi.events` uses that client's
`plugins/mobile-push/events` path. Consequently the actual event request is
`/dashboard/api/plugins/mobile-push/events`, not `/api/plugins/mobile-push/events`.

The migrated fixture's broad `/dashboard/` branch intercepted that event request
and returned a session-list body without `events`. Production correctly rejected
it in `MobilePushService._events`, before any routing lookup could start.
Evidence: after the resolver repair but before the fixture correction,
`repair-second.jsonl` has all 13 real-page cases and the ordinary single-flight
case green, with all 13 real-push cases timing out before their held first page.

The fixture now serves the actual prefixed event path before its broad dashboard
fallback. Its exact profile assertion remains, using synchronous `expectSync`
at the transport callback. The obsolete unprefixed event handler was removed.
No behavioral assertion, boundary, page offset, close observation, expiry clock,
TLS identity assertion, or pass criterion was weakened. The unchanged
`notification_session_page_cancellation_test.dart` passes all 13 cases.

## Additional regressions

`test/ng_notification_navigation_regression_test.dart` exercises the real root,
real session pagination and a dart:io-only transport replacement, following the
existing page-cancellation fixture. It retains actual NextGen views/controllers.

1. Same-value edit during the initial held push proof: no credentialed page.
2. Newer tap during that proof: only the newer target opens.
3. Root disposal during that proof: no credentialed page or route.
4. Unknown ordinary ID: exhaustive authoritative lookup, no chat/draft fallback.
5. Existing running owner: repeated tap retains controller, reply object,
   running state and exact unsent composer text, with no additional lookup.
6. Wrong lookup identity: the existing test seam returns an unrelated session;
   production must reject it. This seam is used only for rejection, never to
   manufacture a successful navigation.
7. Windows same-value edit during page one: no stale page two or chat.
8. Windows lineage root: real paginated resolution opens the current tip on the
   exact original profile.

The original suites additionally verify late partial response bodies, held
continuation fences, exact offsets/end probes, client closure, mTLS identity,
push revocation/wall-clock expiry, ordinary-vs-push replacement, newer taps,
credential edits/removal/pending writes, disposal, lifecycle resume and zero
prompt submissions.

## Executed RED → GREEN evidence

All logs are in local ignored `build/ng-notification-routing/`; `audit.json`
programmatically counts JSON `testDone` records by hidden/result/skipped and
checks terminal `done` events. Hidden loading records are not visible passes.
The one non-JSON line in each completed test log is the slot wrapper's diagnostic.

| Executed source / log | Visible success | Visible error | Hidden success | Terminal done |
| --- | ---: | ---: | ---: | --- |
| Unrepaired base, original two suites: `red-executed.jsonl` | 0 | 27 | 2 | `false`, time 57440 |
| Unrepaired base, **corrected fixture** and all three suites: `red-final-fixture.jsonl` | 3 | 32 | 3 | `false`, time 56348 |
| Repaired root, original two suites after fixture correction: `repair-third.jsonl` | 27 | 0 | 2 | `true`, time 9420 |
| Final repaired root, all three suites: `green-final-clean.jsonl` | 35 | 0 | 3 | `true`, time 10879 |

Each row has zero skips and zero loading errors. In the corrected-fixture RED
run the original suites still fail **14 + 13** cases; the new regression suite
has five errors and three successes. The final run passes **14 + 13 + 8**.
Thus the fixture correction alone does not turn the original product regression
green. Original production was temporarily restored from `HEAD:lib/main.dart`
for that RED run, then the repair restored before the final verification.

Exact final test command (exit 0):

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/application_root_navigation_authority_test.dart test/notification_session_page_cancellation_test.dart test/ng_notification_navigation_regression_test.dart
```

Final terminal record:

```json
{"success":true,"type":"done","time":10879}
```

Exact final analysis command (exit 0, `analysis-final-clean.log`):

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter analyze --no-pub --fatal-infos lib/main.dart test/application_root_navigation_authority_test.dart test/notification_session_page_cancellation_test.dart test/ng_notification_navigation_regression_test.dart
```

Actual analysis output: `Analyzing 4 items...` and
`No issues found! (ran in 2.5s)`.

## Setup and intermediate failures (not counted as parity results)

The new worktree initially lacked `.dart_tool/package_config.json`; the first
two commands stopped before test execution with the missing test dependency
configuration error. No dependency was installed or upgraded. Reused the
parent worktree's ignored generated package metadata after verifying identical
`pubspec.lock` contents; the package root is relative to this worktree. No other
worktree was modified.

An intermediate repair compile failed because a Windows guard was inserted
before the local intent declaration; corrected before behavioral verification.
An intermediate post-format fatal-infos analysis found six multi-line
single-statement brace infos; all were fixed, and both final analysis and tests
were rerun. Earlier setup, compile and lint failures are not green results.

No full suite, native/emulator/device, dependency/version, push/tag/release,
installed-Hermes, or unrelated NextGen migration work was performed. This is a
verified bounded root-navigation repair, not a whole-product parity claim.
