# Evidence: plan 323 (the Wear wrist's screen-reader labels and the `Nutrition` button word)

Base commit `9d3e0d3a` (the seed). Built 2026-11-25 by `crew-builder-watch` in two runs (P1 production and helper tests, P2 screen-reader tests) plus one tests-only fix run; docs by `crew-docs-keeper`; independent review by `crew-reviewer`.

## Builds and checks seen

- P1: `test/wear_spoken_text_test.dart` 18 passed; the builder's eight-file run `+169`; the lead re-ran a 16-file reader set (`wear_spoken_text`, `wear_effort_rating_screen`, `wear_start_screen_compact`, `wear_rest_labels_screen`, `wear_pager_screen`, `wear_menu_screen`, `watch_nutrition_quick_log`, `wear_logging_layout`, `watch_logging_surfaces`, `wear_logging_bezel`, `wear_calories`, `wear_water_bar`, `wear_diagnostics_shell`, `wear_workout_summary_screen`, `wear_start_connection_screen`, `wear_modality_start_screen`): `All tests passed` at `+313`.
- P2: `test/wear_screen_reader_labels_test.dart` 14 passed (S-32301 x2, S-32304 x3, S-32305 x2, S-32306 x2 plus the source guard, S-32307, S-32308 x2, S-32309).
- `flutter analyze`: 174 issues, 0 errors, equal to the baseline, after P1 and after the fix run.
- Invariant grep (`hive_workout_repository` imports in `lib/state|features|widgets|core`): empty.

## Deviations from the seed

- The weight field is labelled `Load` on Wear (`Load 60.0 kg`, `Load 120.0 lbs`), not Apple's `Weight`, and the unit is `lbs`, not `lb`: the tests assert what the screen draws. The plan text was aligned to the code.
- The food row's 1-kilocalorie fixture is added in the test to a copied envelope, because the shared fixture file is out of the run's scope.
- The builder replaced one `pumpAndSettle` in a copied reveal helper with explicit pumps.

## The lead's mutation pass (24 mutants, `mutate_323.py`)

J01 label back to `Log food`; J02 hours dropped; J03 minutes dropped; J04 seconds always plural; J05 zero case empty; J06 negative not clamped; J07 rating words; J08 page regex loose; J09 page words; J10 row trim dropped; J11 row children not excluded; J12 page children not excluded; J13 page label raw; J14 clock value frozen; J15 clock live region; J16 clock children not excluded; J17 rating label old; J18 Confirm hint dropped; J19 title header dropped; J20 food selected reversed; J21 food singular lost; J24 food label without comma: all killed on the first run. J22 (food row children not excluded) and J23 (food row `onTap` dropped) SURVIVED the first run: the test found the row by its full literal and tapped it by geometry. A tests-only fix run (the name asserted in exactly one node with `RegExp`; the double-tap through `tester.semantics.tap`) killed both. Final: 24 of 24 killed; no equivalent mutants.

## Review

`crew-reviewer`: APPROVE, no Blocker, no Major, two Minors. (1) The negative half of S-32305 arranges the null label it asserts: already pinned at the source by `test/watch_pager_state_test.dart:129` (`pageLabel` is null for a single exercise), so no change. (2) A duplicated "line is" in owner check 16 (pre-existing): fixed in `docs/wear_os_app.md`.

## Docs

`docs/wear_os_app.md` 51,987 bytes (band 52,428); `docs/wear_os_app_start.md` 14,411 bytes. Stale-term sweep for `Log food` in live docs: only the quoted test title at `docs/wear_os_app.md` 100 and the phone's fuel card at `docs/stats_screen.md` 415.

## Not provable here

Owner check 40: what TalkBack on a real Wear watch actually reads (the rest clock while it counts, the order of the nodes, the headings).
