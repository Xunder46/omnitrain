# Review: plan 320
Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 1 · tests: not run (brief forbids; brief-established full suite 9707 passed, 4 skipped, 6 failed — the known `test/day_key_repair_test.dart`; analyze 174 issues, 0 errors)

Diff vs Predicted Files: conforms — `docs/README.md`, the plan and evidence files, `docs/wear_os_app.md`, `docs/wear_os_app_verification.md`, `docs/wear_os_app_water_and_bests.md` (new), `lib/watch/logging/watch_logging_state.dart`, `test/watch_logging_surfaces_test.dart`, `test/wear_planned_set_values_test.dart`, `test/wear_bodyweight_load_test.dart` (new), `test/wear_bodyweight_load_screen_test.dart` (new). Nothing outside.

## Findings

1. [Minor] `docs/plans/2026-11-24-320-wear-bodyweight-load-plan/2026-11-24-320-wear-bodyweight-load-plan.md:19` (D-32004) — "a bodyweight set logged with added weight now counts on the weight axis … a reader test confirms": no test in the diff (or found in `test/watch_personal_bests_test.dart`) logs a positive `loadKg` on an exercise without `load` through the personal-bests path. `S-28814 unloaded, assisted and zero-load sets use the reps axis` (test/watch_personal_bests_test.dart:173-184) covers only `loadKg: -20` and `0` on `ex-push-up`; the positive-load weight-axis case is asserted on `ex-bench` (S-28811). The behaviour itself is safe — the axis choice in `watch_personal_bests.dart:183` and `:202` reads only `loadKg > 0`, never the exercise's capabilities, so the change cannot alter the axis for any given payload — but a maintainer taking D-32004's word would believe a test exists for the bodyweight-with-positive-load path. Fix: one-line addition to `S-28814` (`expect(rig.set('ex-push-up', 13, loadKg: 5), isTrue)` with the frame's `e1rmKg` read back), or reword D-32004 to "untested here; the axis rule is capability-independent (see `watch_personal_bests.dart:183`)". Guard: the S-28814 addition above.

## Q1 — remaining readers that assume no weight metric without `load` capability

None found. Checked, by reading the code:

- `_capabilityFor` has exactly one consumer, `_metricKeys` (`lib/watch/logging/watch_logging_state.dart:570-571`), which feeds only `fields` (`:490-494`).
- Every reader of `fields` is shape-agnostic: `watch_logging_screen.dart:191,226` render whatever fields the state hands them; `_fieldOrNull` (`watch_logging_state.dart:805-811`, the `adjust` path) matches by metric key among the offered fields, so the dialled weight on a push-up is reachable.
- The logged-payload path is key-based and capability-free: `_metricPayload`'s set case (`watch_logging_state.dart:905-916`) reads `WatchMetricKey.weight` and omits `loadKg` when it is 0 or null — an untouched bodyweight dial still sends no load claim (S-001 and S-062 pin this).
- `_initialValue`'s planned-row branch (`:659-670`) reads `row['loadKg']` for the weight metric regardless of capabilities; the carry-over `_lastLogged`/`_valueIn`/`_protocolFieldFor` chain (`:691-718`, `:1032-1033`) is key-based.
- `watch_personal_bests.dart:177-207`: the axis is chosen from `loadKg > 0` alone; a negative assist folds onto the reps axis, matching the split doc's sentence.
- Rest labels (`watch_rest_labels.dart:165-179`) read only `plannedSets.length`; the workout summary (`watch_workout_summary.dart:60-76`) shows time, set/effort count and heart rate, no weight; the exercise list, catalog and GPS policy (`watch_routine_catalog.dart`, `watch_session_start_paths.dart`, `watch_platform_workout.dart:303-312`, `watch_sensor_recording.dart:163-165`) read capabilities for other purposes, not to decide a row.
- `watch_metric_stepping.dart:99,145`: the weight step and the `minLoadKg` clamp key off the metric key, so the -200 floor applies to the new row (S-32003 asserts it).

## Q2 — the phone adopts a wrist `loadKg` on an exercise without `load`

Confirmed, nothing rejects or drops it:

- Creation: `lib/core/services/watch_session_importer.dart:1671-1684` — "Plan 52c D-1: on an exercise without `load` the wire's `loadKg` is the set's added (or, negative, assisting) weight, which the phone keeps in the extra-weight row, never in the weight row": `exerciseHasLoad = exercise?.capabilities.contains('load') ?? false`, then `weightKg: exerciseHasLoad ? (entry.loadKg ?? 0.0) : 0.0` and `extraWeightKg: exerciseHasLoad ? 0.0 : (entry.loadKg ?? 0.0)`.
- Corrections: `watch_session_importer.dart:1838-1848` and `:1903-1910` route a corrected `loadKg` to the `extra-weight` row when the extra row exists, else `weight`.
- Validation: `watch_session_importer.dart:2385-2387` accepts any `loadKg` that is a `num >= WireLimits.minLoadKg` — no capability check — and `_Entry.loadKg` (`:2414`) carries it through. The shared schemas carry `loadKg` on any set entry (`lib/core/sync_protocol/wire_limits.dart:4-20`); S-32002's empty `rejections` proves the real schemas accept a push-up entry with `loadKg` 10.0.
- The outbound planned-set half already maps the extra-weight row to `loadKg` without `load` (`lib/state/watch/watch_session_adoption_bridge.dart:671-680`, 52c D-4), which is what S-32004's planned 5.0/7.5 rows exercise.

## Q3 — tests that cannot fail or loosened assertions

None found. Every assertion reads a value the changed code produces, and each would fail without the arm removal or a listed mutant:

- S-32001's six key-list asserts fail while the filter stands (the push-up and reps-only cases); the plank/run/timed cases kill the "distance filter removed too" mutant.
- S-32002 asserts the emitted-and-validated event, the stored payload (`engine.entries.last.payload['loadKg']`), and the absent key on an untouched dial — kills "a zero weight sent" both ways.
- S-32003's -20.0 with sign kills the sign mutant; the floor case asserts the clamped field value against `WireLimits.minLoadKg` and pins -200.0 — kills the floor mutant without needing a log.
- S-32004 asserts row 1 then row 2 after logging — kills "planned weight ignored"; S-32005 asserts the carry-over; S-32006 asserts unit label, display text and canonical kilograms on the 0.001 grid — kills the unit mutant. No `closeTo` is looser than the dial's own quantisation, and no guard can skip.
- S-32007's rect-equality between the bodyweight and loaded slots at all three sizes is the assertion that would fail on a compact-layout overflow; `takeException` is checked after each pump.

## Q4 — the docs

No sentence claims more than the code or the tests do. Each new behaviour sentence names a test that exists with the quoted name (`S-32001 the field keys a set effort offers`, `S-32002 the dialled weight reaches the event and the store; an untouched dial claims no load`, `S-32003 an assisted dial logs its negative load, sign kept`, `S-32003 a huge negative dial stops at the wire floor`, `S-32004 set 1 opens on its row; logging moves to row 2`, `S-32007 800 a bodyweight set draws the same two rows and the same Log button as a loaded one` and its 227/192 twins — all read in the test files this run; `S-003 logging a round numbers it and starts the next countdown` exists at `test/watch_logging_surfaces_test.dart:469`). The stale-term sweep is clean: every remaining hit of "no weight row / no load row / weight row (S-31801" lives under `docs/plans/` (history or the plan's own text); `docs/wear_os_app_verification.md:144-145` now reads "a bodyweight set with a caption, reps and a weight row from its plan (S-31801..S-31813, S-32008)".

## Docs delta

- `docs/wear_os_app.md` ADDED "A set always offers its weight row" -> applied
- `docs/wear_os_app.md` ADDED owner check 37 -> applied (wording matches the plan's owner-check list)
- `docs/wear_os_app_verification.md` MODIFIED "a bodyweight set with a caption, reps and a weight row" -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_bodyweight_load_test.dart` -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_bodyweight_load_screen_test.dart` -> applied

Doc edits the table does not name (all P0, named in the phase): the new `docs/wear_os_app_water_and_bests.md` with the two sections moved whole plus a split note; the replaced `## The personal bests and the water count` header and pointer paragraph in `docs/wear_os_app.md`; the `docs/README.md` index row for the new page. `docs/state_management.md` correctly untouched (it does not index the page). No stale cross-reference to the moved sections exists outside `docs/plans/`. Byte size not re-measured (no commands beyond git diff); by diff arithmetic the page is ~49 KB after removing ~5.4 KB and adding ~2.5 KB, below the 64 KiB ceiling the `docs_indexing_contract_test.dart` enforces — not re-verified by running it.

## Scenario coverage

S-32001 -> `test/wear_bodyweight_load_test.dart` six key-list tests | covered
S-32002 -> `test/wear_bodyweight_load_test.dart` `S-32002 the dialled weight reaches the event and the store; an untouched dial claims no load` | covered
S-32003 -> the two `S-32003` tests (sign kept; wire floor) | covered
S-32004 -> `S-32004 set 1 opens on its row; logging moves to row 2` | covered
S-32005 -> `S-32005 the next set opens at the weight just logged` | covered
S-32006 -> `S-32006 a pound dial shows pounds and stores its kilograms` | covered
S-32007 -> `test/wear_bodyweight_load_screen_test.dart` two `testWidgets` per size (800/227/192) | covered
S-32008 -> the re-pinned `S-001` and `S-31813` (diff read; `S-062 an untouched dial and a bodyweight set send no loadKg` untouched at `test/watch_logging_surfaces_test.dart:289`) | covered

## Input-reality checklist

Ratified against the code, not re-derived from the plan: one writer of the row set (`_metricKeys`, derived per read, nothing stored); restore re-derives (`WatchLoggingState` reads the engine's projection); the unit setting re-renders through `_displayValueFor`/`_unitLabelFor` on every read (S-32006); no time edges (no stored state); cost is one extra field per set read; wording grep done (Q4); slot competition is the loaded set's existing two-row layout, proved by S-32007's rect equality.

## Open questions

- None raised by the review. The single Minor above is the only item.