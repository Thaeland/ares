# Remote answered-request notification fixture reconciliation

Base product commit: `8719439688b47d8148d7e5dfe06a7cc3014cf1eb`.

The completed 95-file combined proof reported 1385 visible successes, 86 errors and three assertion failures, 100 hidden successes, zero skips/unfinished tests, terminal false, test exit1, analysis exit0, unchanged source. Report SHA-256: `a4e8f9a2d1d2b952d0556035013bfce9bb04200492833b6c54ee2f894a688d64`.

Four newly nonpassing keys in `nextgen_remote_answered_request_test.dart` failed at an empty question-notification list before the existing once/cancellation/reconnect assertions. They are not dismissed without execution:

1. Counting by old literal title `Hermes has a question` no longer identifies the accepted private-field-redacted generic attention copy. The fixture now selects `HermesNotificationKind.input`, preserving actual notification identity rather than locale-dependent wording. Captures and production are unchanged.
2. The accepted Main request path coalesces one zero-delay event-loop batch before checking exact outstanding raw authority. Bare `tester.pump()` does not elapse fake time, even zero; the actual SDK `flutter_test/lib/src/binding.dart:2248-2254` invokes `_currentFakeAsync.elapse(duration)` only when duration is non-null. Existing two-pump sequences now explicitly use `Duration.zero` twice. This drains due zero-delay work without adding elapsed time, extra rendering frames, arbitrary sleep, or suppressing an exception.

The kind-only full-file probe still had two successes/four errors and is preserved as `remote-answered-kind.jsonl`; it was NOT called green. The final kind + explicit zero-pump full-file run passed all six original cases, one hidden loader, zero skipped/unfinished, terminal success=true, actual exit0, 10708ms. All original exactly-once beyond throttle, highlight clearing, remote-answer cancellation, socket-drop retention, redelivery and authoritative-read assertions remain. No product source or request/replay/authority policy was changed.

Command:

```sh
env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter test --no-pub -j1 --reporter json test/nextgen_remote_answered_request_test.dart
```

Evidence under `build/project-notification-integrated/`:
- `combined.jsonl`, `summary.json`: original complete95-file RED.
- `remote-answered-kind.jsonl`: intermediate RED.
- `remote-answered-kind-zero-pump.jsonl` + stderr/summary: final complete6-case GREEN.

Final report SHA-256: `b58c2255de0e5d1b3841c0f1f3bf4db63863dac4c3725cc87eb5b39e231ce55d`.
Final test SHA-256: `ae3e820fca7ea01457d8021bf6f1edfcfa29d8d5a028b593b5f48f60d9121d76`.

This focused proof is not a new complete95-file result. Broad known failures and queued core/layout/TPS feature/build/device gates remain. Do not declare full parity or APK readiness.
