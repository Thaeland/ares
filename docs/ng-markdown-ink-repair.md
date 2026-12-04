# NextGen paired Markdown checkbox ink

Base: `1d229d8fb48de88931ad2f988ebd0c91e68caaa9` (includes the independently verified REST completed-reply repair).

`MarkdownStyleSheet.fromTheme` supplies a checkbox colour independently of the explicitly overridden prose colour. NextGen's user and assistant surfaces have role-specific foreground/background pairs, so inheriting the general Material checkbox ink can produce dark marks on a dark assistant surface. Existing tests caught this in twenty palette/brightness combinations.

The repair is two stylesheet assignments in `lib/nextgen/ui/chat_view.dart`: user checkboxes inherit the existing user paragraph style (including pending alpha), and assistant checkboxes use the existing assistant body foreground. No palette, layout, transport, retry, ownership or test assertions changed.

## Verification

Use `env -u PYTHONPATH python3 /Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py -- flutter ...` for every Flutter invocation.

- Unmodified `test/theme_ui_colors_test.dart` RED: 42 visible passes, 20 errors, exit 1, terminal false. Assertions identify the mismatched checkbox foreground, not a fixture send failure.
- Same exact test bytes GREEN: 62 visible passes, zero errors/skips, exit 0, terminal true. Tests assert role-paired ink and at least 4.5 contrast, plus existing inline/fenced-code, semantic-colour and selection behaviour.
- Whole-project `flutter analyze --no-pub --fatal-infos`: exit 0, `build/markdown-ink-repair/analysis.log`.
- Six complete files, same commands on the exact base and repair: `theme_ui_colors_test.dart`, `nextgen_brand_test.dart`, `context_composer_spacing_test.dart`, `local_runtime_integration_test.dart`, `deployment_token_transport_test.dart`, `ng_rest_pane_isolation_test.dart`. Base: 89 passes / 24 errors. Repair: 109 passes / 4 errors. All reports terminal and complete, no skips. Twenty recovered names; no new nonpassing names or formerly passing regressions.
- The four unchanged errors are `nextgen_brand_test.dart` project-picker/keyboard/cwd-send preconditions at phone/desktop widths and light/dark brightness. The six-file batch is **not green**. This does not establish full parity or APK readiness.

Report paths, source/report hashes and exact failed-name comparisons are in `ng-markdown-ink-repair-evidence.json`. No test was removed, skipped or weakened; no native build, emulator, offline-inference or physical-phone claim is made by this UI-only checkpoint.
