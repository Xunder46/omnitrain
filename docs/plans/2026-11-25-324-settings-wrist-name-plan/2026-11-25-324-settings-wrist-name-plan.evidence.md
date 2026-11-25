# Evidence: plan 324 (the phone's Settings names the watch by platform)

Base commit `3550a253` (the seed). Built 2026-11-25 by `crew-builder-app` in one run (3.5 min); docs by `crew-docs-keeper`; independent review by `crew-reviewer`.

## Builds and checks seen

- Builder: six reader files `+54: All tests passed` (new `test/settings_watch_wrist_name_test.dart` 9, `settings_watch_status_test` 8, `settings_diagnostics_test` 8); `ui_standards_contract_test.dart` `+41`.
- The lead re-ran the same six files: `+54: All tests passed`; `flutter analyze`: 174 issues, 0 errors (baseline). The builder named the files outside its scope that build `WatchLinkState` (`settings_diagnostics_watch_log_test`, `rest_ping_gate_wiring_test`, `watch_link_state_test`): none asserts the brand text, all green.
- Full suite (lead): `+9827 ~4 -6`; the six failures are the known `test/day_key_repair_test.dart` reds (S-26402..S-26407), unrelated.
- Docs contract tests: run with the commit set (`ui_standards_contract_test`, `docs_indexing_contract_test`).

## Deviations from the seed

- The new test file imports `package:flutter/foundation.dart` for `debugDefaultTargetPlatformOverride` (material does not export it); the builder's first run failed to compile on it and was fixed in the same run.
- The Docs delta's two markers for `watch_surface_transport.md` and `wear_os_app.md` were re-aligned with the wording the docs keeper wrote (the plan's draft wording differed); the lint passes.
- The scenario row's Diagnostics-row clause was dropped after review (the row's place is S-14315's and does not depend on the title).

## The lead's mutation pass (9 mutants, `mutate_324.py`)

K01 Android branch inverted; K02 platform default a constant (iOS); K03 title not upper-cased; K04 row label back to the literal; K05 header back to the literal; K06 everything but iOS reads Wear; K07 fuchsia reads Wear; K08 title not derived from the name; K09 the `platform` argument ignored: all 9 killed on the first run, no survivors, no equivalent mutants.

## Review

`crew-reviewer`: APPROVE, no Blocker, no Major, one Minor (the Diagnostics-row clause of S-32402 was not tested on Android; the plan text was amended, S-14315 covers the row). The reviewer searched `lib/` for other brand strings visible on an Android phone: none (the Apple Health text names the health service).

## Docs

`docs/wear_os_app.md` 52,110 bytes (band 52,428); `docs/wear_os_app_phone_settings.md` 16,701; `docs/theme_and_settings.md` 18,499.

## Not provable here

Owner check 41: an Android phone with a paired Wear OS watch (the section and row names, the status words, no `Apple` anywhere in Settings).
