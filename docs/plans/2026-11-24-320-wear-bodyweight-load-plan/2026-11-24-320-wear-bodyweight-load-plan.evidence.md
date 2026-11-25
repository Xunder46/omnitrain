# Plan 320 — the Wear weight row on a set without load (evidence)

P4 (docs keeper), 2026-11-24, from the code and the tests on disk.

## What the units changed

- 320a: `WatchLoggingState._capabilityFor`
  (`lib/watch/logging/watch_logging_state.dart`) keeps a capability only for
  `distance`; the `weight` metric is offered on every set effort, so a
  bodyweight set carries reps and a weight row. The doc comments of
  `_metricKeys` and `_capabilityFor` say the same. Two tests re-pinned:
  `test/watch_logging_surfaces_test.dart`
  `S-001 a bodyweight set offers its weight and sends it only when set` and
  `test/wear_planned_set_values_test.dart`
  `S-31813 a bodyweight set has a caption, reps and a weight row from its
  plan`. The neighbouring `S-062 an untouched dial and a bodyweight set send
  no loadKg` stayed as it was.
- 320b: `test/wear_bodyweight_load_screen_test.dart` — the screen proof that
  a bodyweight set's two rows and its Log button sit exactly where a loaded
  set's do, at 800x600, 227 and 192 dp.

## Scenarios -> tests

| Scenario | Test file | What it asserts |
|---|---|---|
| S-32001 | `test/wear_bodyweight_load_test.dart` | the field keys per slot, each alone in a session: a push-up (`['reps','sets']`) and a reps-only free-training slot show `[reps, weight]`, a loaded bench shows `[reps, weight]`, a plank shows `[duration, extra-weight]`, a run shows `[duration, distance]`, a timed slot shows `[duration]` |
| S-32002 | `test/wear_bodyweight_load_test.dart` | dialling the weight +4 detents (10.0 kg) and logging sends the event and stores the payload with `reps` 10 and `loadKg` 10.0, `rejections` empty; a surface logged untouched carries no `loadKg` key |
| S-32003 | `test/wear_bodyweight_load_test.dart` | a -8-detent dial reads -20.0 and logs `loadKg` -20.0, sign kept; a huge negative dial stops at `WireLimits.minLoadKg`, pinned to -200.0 |
| S-32004 | `test/wear_bodyweight_load_test.dart` | a planned bodyweight set opens on its row (caption `Set 1 of 2`, reps 8, weight 5.0) and after logging reads set 2's caption `Set 2 of 2`, reps 6, weight 7.5 |
| S-32005 | `test/wear_bodyweight_load_test.dart` | after logging a +10 weight the next set opens at 10.0, the last logged |
| S-32006 | `test/wear_bodyweight_load_test.dart` | with the pound unit: the field's unit label is `lbs`, the displayed text `20.0`, and the canonical value the kilograms that display was dialled to |
| S-32007 | `test/wear_bodyweight_load_screen_test.dart` | at 800x600, 227 and 192 dp a bodyweight set draws the same row-label counts and the same label rects and Log-button rect as a loaded set, Log inside the view, no exception, and the weight row shows its value and unit |
| S-32008 | `test/watch_logging_surfaces_test.dart`, `test/wear_planned_set_values_test.dart` | the re-pinned tests: `S-001 a bodyweight set offers its weight and sends it only when set` (fields `[reps, weight]`, reps 10, weight 0, no `loadKg` at 0) and `S-31813 a bodyweight set has a caption, reps and a weight row from its plan` (caption `Set 1 of 3`, reps 8, weight 40.0 from R1's `loadKg`, the logged payload carrying `loadKg` 40.0) |

## Mutation passes (the lead)

- 8 mutants (the weight tied to `load` again, the distance filter removed, a
  zero weight sent, the sign dropped, the floor removed, the planned weight
  ignored, no carry-over, the unit display ignored); all killed.

- Full suite (2026-11-24, after units 320a and 320b, before the docs edits): 9707 passed, 4 skipped, 6 failed; the six are the known `test/day_key_repair_test.dart` failures, nothing else red
- Analyze: 174 issues, 0 errors (the baseline)

## Not verified

- A real push-up logged on a watch, and the two rows and the Log button on a
  192 dp round watch (owner check 37, `docs/wear_os_app.md`).
