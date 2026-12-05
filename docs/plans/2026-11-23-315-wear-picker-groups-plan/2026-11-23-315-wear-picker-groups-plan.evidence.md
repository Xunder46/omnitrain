# Plan 315 evidence — phase P5 (docs keeper, 2026-11-23)

- `docs/wear_os_app.md`: the picker's list is now two groups, `Recommended`
  then `Other` (the phone picker's own words), each A to Z, when the button or
  the workout has a modality and both groups have rows, otherwise one A-to-Z
  run; the modality of a list (`listModality`: the pending button while the
  live session holds no exercise, else the session's own; ended or
  empty-modality is none); the recommendation the list carries (`carrying` and
  the first-mention rule over the phone's own lists, so a recent sits in the
  group the phone gave it); the picker's headers in both layouts, spoken as
  headers; owner check 31 added.
- `docs/wear_os_app_start.md`: the modality button's list described, pointer to
  the `What the wrist shows` section; the "not built" list narrowed to a
  modality for a free planned workout and a Free-training button.
- `docs/wear_os_app_verification.md`: two new entries
  (`test/wear_exercise_groups_test.dart`,
  `test/wear_exercise_groups_screen_test.dart`).
- Lead's observed verification: `flutter analyze` 174 issues, 0 errors
  (baseline); `test/wear_exercise_groups_test.dart` 35 tests and
  `test/wear_exercise_groups_screen_test.dart` 11 tests green; the readers
  `test/wear_exercise_list_down_test.dart`,
  `test/wear_exercise_batch_store_test.dart`,
  `test/wear_exercise_picker_order_test.dart`,
  `test/watch_session_start_test.dart`,
  `test/wear_modality_start_screen_test.dart`,
  `test/wear_exercise_list_wiring_test.dart`,
  `test/wear_menu_screen_test.dart` green.
- Lead mutation pass: data layer 25 mutants, 24 killed, 1 equivalent (B04
  "own recommendation first" — a recent's own list is always empty, so it
  cannot differ); picker 11 mutants, all killed after one tests-only fix each
  round.
- Deviations: none from Apple (the header style is the Wear planned picker's
  `titleSmall`); the wire enum limits `recommendedFor` to the four modality
  keys, so an unknown key on the wire is refused — the "unknown key never
  matches" rule is held by a pure test only (S-31502e).
- What no test can show: the real watch — owner check 31. Not built: the
  Apple picker's in-workout rows, a modality for a free planned workout.
