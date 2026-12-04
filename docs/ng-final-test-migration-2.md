# NextGen final test migration, shard 2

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
