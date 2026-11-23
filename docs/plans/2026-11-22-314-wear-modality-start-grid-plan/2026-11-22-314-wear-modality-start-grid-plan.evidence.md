# Plan 314 evidence — phase P5 (docs keeper, 2026-11-23)

- `docs/wear_os_app.md`: the four modality cells (contract order and colours) and
  the effort kinds (Cardio `timed`, Resistance `set`, Isometric `drill`, Sports
  `round`); the modality start paths (a tap creates nothing, the pick starts the
  session carrying the modality) and the cancel rule (a backed-out picker
  abandons the empty session, a session with an exercise is kept); the grid
  first in both Start-screen layouts with the 300 dp one-list clause; the
  picker's start mode; the shell callback; owner checks 12, 16, 27, 28
  reworded; new section `## The modality start buttons`; owner check 30 added.
- `docs/wear_os_app_verification.md`: two new entries
  (`test/wear_modality_start_test.dart`, `test/wear_modality_start_screen_test.dart`),
  S-31416 named in the `test/wear_app_test.dart` entry, and the
  `test/wear_start_screen_compact_test.dart` and
  `test/wear_planned_start_screen_test.dart` entries brought into line.
- Lead's observed verification: `flutter analyze` 174 issues, 0 errors (baseline);
  `test/wear_modality_start_test.dart` 32 tests (Mock and Hive) and
  `test/wear_modality_start_screen_test.dart` 15 tests green; the readers
  `test/watch_session_start_test.dart`, `test/wear_start_screen_compact_test.dart`,
  `test/wear_planned_start_screen_test.dart`, `test/wear_app_test.dart` green
  after their updates (120 tests across the six files in one run).
- Lead mutation pass: 25 production-line mutants of the data layer and 26 of the
  screen, all killed.
- Deviations: the 72 dp cap on the cell height; the free plan's empty session is
  also given up when its picker is closed (Apple's free plan has no picker); the
  roomy layout's grid, planned button and routines are one scrolling list (the
  pinned layout would overflow 300 dp); Add Exercise now names the modality's
  kind (Apple parity).
- Owner check 30 needs a real watch. Not built: the Recommended/Other grouping
  (`recommendedFor` stored but unused), a modality for a free planned workout, a
  Free-training button.

## After the review (lead, 2026-11-23)

- Review verdict: approve with fixes (one major, four minors). Fixed: the major
  (a back gesture while a pick is being stored could race the Start screen's
  cancel) by `PopScope(canPop: !_adding)` in the exercise picker, proved by the
  new `S-31417a` and `S-31417b` (both fail with the guard turned off, pass with
  it); the Start screen's post-await reads hoisted above the push; three doc
  sentences (the 40 dp claim, the unpinned 300 dp clause, the freshness stamp).
- Two readers the plan did not list were fixed by the lead because the Start
  screen is a scrolling list now: `test/wear_workout_summary_screen_test.dart`
  and `test/wear_diagnostics_send_test.dart` (scroll to the button first).
- Final run: `flutter analyze` 174 issues, 0 errors; full suite see the plan's
  commit message; `test/wear_modality_start_screen_test.dart` now 17 tests.
