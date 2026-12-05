# Plan 313 evidence — the Wear wrist starts today's planned workout

- What changed: the wrist stores `planned_down` plans as a `planned_catalog`
  row (newest wins on restart; an unchanged list is not stored again),
  `startablePlannedSessions` (the wrist's own local day; free or held
  routine; time, then name, then id), `startPlanned` and its one durable
  `session_started` report (the router's `planned_down` case, the engine
  emitter), and the Start screen's planned button above the routines with
  the `Planned workouts` picker and the missing-routine notice.
- Lead's verification: `flutter analyze` 174 issues, 0 errors (baseline);
  `test/wear_planned_down_test.dart` 24 tests (Mock and Hive) and
  `test/wear_planned_start_screen_test.dart` 14 tests green; full suite
  9403 passed, 4 skipped, 6 failed (the same six `day_key_repair_test.dart`
  data-migration tests that fail without this change).
- Lead mutation pass: 34 production-line mutants of the data layer and 20
  of the screen, all killed; one redundant condition was removed from
  `startPlanned` after the pass found it equivalent.
- Deviations: the unchanged list is not stored again (D-31303); routine
  buttons show the missing-routine sentence instead of throwing (D-31308);
  the plan's modality is unused (D-31312).
- Owner check 29 needs a real watch; no test can prove the pairing.
