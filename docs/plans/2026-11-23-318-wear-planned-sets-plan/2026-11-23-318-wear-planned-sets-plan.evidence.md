# Plan 318 — planned sets on the Wear logging screen (evidence)

P4 (docs keeper), 2026-11-23, from the lead's verification.

- Changed: `WatchLoggingState` gained `_plannedSets`, `_setsHeld` and
  `setCaption`; `_initialValue` starts a set effort's reps and weight from
  that set's planned row (`loadKg`, or 0 when the row has none) while the
  plan runs and nothing is dialled; `watch_logging_screen.dart` joins the
  caption into the header's one status line (`Set 2 of 3  ·  130 bpm`),
  the caption alone with no reading, nothing drawn for a null caption.
- Lead's verification: `flutter analyze` 174 issues, 0 errors;
  `test/wear_planned_set_values_test.dart` 34 tests and
  `test/wear_set_caption_screen_test.dart` 12 tests green.
- Readers green with no edit: `test/watch_dialled_per_exercise_test.dart`,
  `test/watch_logging_surfaces_test.dart`,
  `test/watch_logging_stepping_test.dart`, `test/watch_timed_fill_test.dart`,
  `test/wear_rest_labels_test.dart`,
  `test/wear_heart_rate_per_effort_test.dart`,
  `test/wear_logging_bezel_test.dart`, `test/wear_logging_layout_test.dart`,
  `test/wear_pager_screen_test.dart`.
- Mutation pass: 20 mutants, 1 equivalent — a malformed non-object plan row,
  which the wire schema already refuses — the rest killed after one
  tests-only addition.
- Deviations: none from the plan. Not built: a weight row for bodyweight
  sets (a separate parity gap, candidate plan 320); the sensor notices
  (plan 319).
- Not provable without hardware: owner check 35 needs a real Wear watch
  paired with a phone.
