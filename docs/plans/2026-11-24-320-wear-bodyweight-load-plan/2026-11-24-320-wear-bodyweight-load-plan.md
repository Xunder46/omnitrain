# Plan 320 — A push-up or an ab wheel rollout has a weight row on the Wear watch, like the Apple watch and the phone (series 310-314 follow-up, found while seeding plan 318)

Status: built, reviewed and committed 2026-11-24; owner check 37 open. Seeded 2026-11-24, planned as two units: 320a (the state: a set always offers its weight; two tests re-pinned; the new state tests) and 320b (the screen proof at three sizes). One docs split comes first (P0). Base commit: `650818d4`. Analyze baseline: 174 issues, 0 errors (re-measure before building). Owner default taken 2026-11-24 ("Yes please" to plan 320): copy the Apple rule exactly (plans 52c phone, 52d Apple wrist), no wire or phone change.

## What the audit found

The Apple wrist stopped tying the set's weight row to the `load` capability in plan 52d: a set always offers `reps` and `weight`, so on an exercise without `load` (a push-up, an ab wheel) the weight is the added weight, or, negative, the band assist; the phone keeps such a set's `loadKg` in the set's extra-weight row (plan 52c) and sends it back in `plannedSets`. `WatchLoggingState.swift` 888-893 and 902-908 document it. The Dart wrist still filters the row: `_capabilityFor(WatchMetricKey.weight)` returns `ExerciseCapability.load` (`watch_logging_state.dart` 584-587) and `_metricKeys` skips a metric whose capability the exercise lacks (565-569). Measured with a throwaway probe on the current code (2026-11-24): a set slot with capabilities `['reps','sets']` shows `[reps]` only, with `['reps','sets','load']` shows `[reps, weight]`, a hold `['hold','time']` shows `[duration, extra-weight]`, a run `['distance','time']` shows `[duration, distance]`, a timed slot `['time']` shows `[duration]`, and a reps-only slot in free training (modality null, `['reps']`) shows `[reps]`. So on Wear a push-up can neither log an added weight or an assist nor start from the phone's planned added weight (plan 318 found this: its S-31813 pins "no weight row at all").

## Goal and acceptance

On the Wear watch a set exercise always has two rows, reps and weight, whatever its capabilities: dial +10 on a push-up and log, and the set carries `loadKg` 10 (the phone shows it as the set's added weight, plan 52c); dial a band assist (negative) and it is kept with its sign down to the wire's floor of -200 kg; leave it at 0 and the set carries no `loadKg`; a push-up the phone planned 5 kg added on starts its weight at 5. Holds, runs, intervals and rounds do not change.

Acceptance: S-32001..S-32008 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; the two re-pinned tests green with their new meaning and no other watch/wear reader red against a clean checkout; Docs delta applied. Not provable without a real watch: owner check 37.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32001 | `WatchLoggingState._capabilityFor` (`watch_logging_state.dart` 584-594) stops returning `ExerciseCapability.load` for `WatchMetricKey.weight`: the `case WatchMetricKey.weight:` arm goes, so a set effort offers `reps` and `weight` whatever the capabilities. `distance` keeps its capability. The doc comments of `_metricKeys` ("a bodyweight movement has no load row") and `_capabilityFor` are corrected: a set always offers its weight, as added weight or, negative, assist. Nothing else changes: the payload (`loadKg` when non-zero, the sign kept), the carry-over (`_lastLogged`), the planned-row start (plan 318), the -200 floor, the unit conversion already follow the metric key. | `WatchLoggingState.swift` 602-618; plan 52d D-1 |
| D-32002 | No wire, phone, Apple or contract change: the wire already carries `loadKg` on any set (plan 52c on the phone, plan 52d on the Apple wrist); the phone-side adoption of a wrist set on an exercise without `load` is unchanged. The label stays the file's `Load` for `weight`; the Apple twin's label is `Load` too (the added weight and the assist are one row). | `phone_entries.dart` 455-478; plan 52c |
| D-32003 | The kind precedence of `WatchEffortKind.ofSlot` (`ExerciseCapability.load` in `kindPrecedence`, line 71) is untouched: a slot's KIND still comes from its declared kind or its capabilities. A reps-only slot is a set, as before. | `watch_logging_state.dart` 60-95 |
| D-32004 | Out of scope: the hold's extra-weight row (already offered), a run's rows, any change to what a PR is (`watch_personal_bests.dart` already folds a set with `loadKg > 0` on the weight axis and a set without on the reps axis, as the phone does; a bodyweight set logged with added weight now counts on the weight axis, as on the Apple wrist, plan 52d: the weight-axis fold of a set with `loadKg > 0` is covered by `test/watch_personal_bests_test.dart` on loaded exercises, and this plan adds no PR test of its own for a bodyweight exercise with added weight; the review noted it as a minor gap). | `watch_personal_bests.dart` 150-200 |

## Input-reality checklist

- **Writers/units.** One writer of the row set: `_metricKeys`, derived on every read from the slot, so no stored state changes. Units: the weight is canonical kilograms and is displayed through `units.weightUnit` by the existing `_displayValueFor` (10 kg reads `22.0` in pounds); the step per detent is the existing one (`WatchMetricStepping`, 2.5 kg or 5 lb).
- **Lifecycle.** A session restored from the store re-derives the rows from the slot. A set logged on the phone with an added weight moves the next set's weight through the existing `_lastLogged`. An exercise added mid-session follows the same rule. Nothing is persisted that was not already.
- **Settings changing while open.** The unit setting changing re-displays the value (existing behaviour).
- **Time edges.** None.
- **Load cost.** None: the same derived list, one more entry for some slots.
- **Wording.** The row's label `Load` and the unit label come from the existing `_labelFor`/`_unitLabelFor`. No new text.
- **Slot competition.** A set with two rows is the layout every loaded set already has (the two tiles share one − / + pair, the compact layout scales the rows down into the space it is given): the screen test proves it at 800x600, 227 and 192 for a bodyweight slot (S-32007).

## Scenarios

Fixtures are unusual: `Push Alpha` (`sx-p`, `ex-p`, capabilities `['reps','sets']`), `Bench Alpha` (`sx-b`, capabilities `['reps','sets','load']`), `Plank Alpha` (`sx-h`, capabilities `['hold','time']`), `Run Alpha` (`sx-r`, capabilities `['distance','time']`, modality `cardio_endurance`). State tests run through the engine and a real `WatchLoggingState` (harness: `test/watch_logging_surfaces_test.dart` `surfaceFor`, `fieldValue`, `_emittedEvent`), plain `test()`; the stored/Hive behaviour is not touched (no storage change), so there is no Hive group. Apple twin: `WatchBodyweightLoadTests.swift` (S-8101..S-8105).

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32001 | each slot alone in a session: `Push Alpha` (resistance_lifting), the same slot in free training (modality null) with capabilities `['reps']`, `Bench Alpha`, `Plank Alpha` (isometric_stretching), `Run Alpha`, a timed slot `['time']` (cardio_endurance) | field keys in order: `[reps, weight]`, `[reps, weight]`, `[reps, weight]`, `[duration, extra-weight]`, `[duration, distance]`, `[duration]` | the push-up and the reps-only slot show `[reps]` |
| S-32002 | `Push Alpha`: dial weight +4 detents (10.0 kg), `log()`; and a second surface left at 0, `log()` | the first logged payload and emitted event carry `reps` 10 and `loadKg` 10.0 and `rejections` is empty; the second has no `loadKg` key | there is no weight row to dial; the set carries no load |
| S-32003 | `Push Alpha`: dial weight -8 detents, `log()`; then a surface where a huge negative dial is applied | the value is -20.0 and the payload `loadKg` -20.0 (the sign kept); the huge dial stops at -200.0 (the wire floor), asserted against `WireLimits.minLoadKg` | an assist cannot be dialled |
| S-32004 | `Push Alpha` carrying `plannedSets` rows `{reps: 8, loadKg: 5.0}`, `{reps: 6, loadKg: 7.5}`; log set 1 | before: reps 8, weight 5.0 and caption `Set 1 of 2`; after logging: reps 6, weight 7.5 | the planned added weight has no row to start |
| S-32005 | `Push Alpha` with no plan: dial weight +4, log; the next set | the next set's weight starts at 10.0 (the last logged) | the carry-over has no row to carry into |
| S-32006 | `Push Alpha` with `WatchUnitPreferences(weightUnit: 'lbs')`: weight dialled +4 detents (a detent is 5 lb) | the displayed text is `20.0`, the unit label `lbs`, and the canonical `value` is 20 lb in kilograms within the dial's own 0.001 grid (the dial rounds to the thousandth) | the row would not exist, so no unit shows |
| S-32007 | screen: `Push Alpha` and `Bench Alpha` at 800x600, 227x227, 192x192 | both show the same two rows (`Load` text found once each, the reps number found), the Log button inside the view, `tester.takeException()` null, and the bodyweight header and rows fit exactly as the loaded set's do | a second row on a slot that never had one could overflow a small screen |
| S-32008 | the re-pinned tests: `test/watch_logging_surfaces_test.dart` "S-001 a bodyweight set carries no load at all" and `test/wear_planned_set_values_test.dart` S-31813 | S-001: fields `[reps, weight]`, reps 10, weight 0, and `loadKg` still ABSENT at 0; S-31813: caption `Set 1 of 3`, reps 8, a weight row at 40.0 (R1's load), after one logged set 42.5, the logged payload carries `loadKg` 40.0 | both pin the removed behaviour (no weight row) |

Readers of the changed code (the lead runs them and compares by name against a clean checkout): `test/watch_logging_surfaces_test.dart` (the two bodyweight tests at ~236-262 and ~285-296: S-001 is re-pinned, the S-062 "an untouched dial and a bodyweight set send no loadKg" must stay green unchanged), `test/wear_planned_set_values_test.dart` (S-31813), `test/watch_dialled_per_exercise_test.dart`, `test/watch_logging_stepping_test.dart`, `test/wear_logging_layout_test.dart`, `test/wear_logging_bezel_test.dart`, `test/wear_set_caption_screen_test.dart`, `test/wear_heart_rate_per_effort_test.dart`, `test/wear_sensor_notices_*`, every `test/watch_*.dart` / `test/wear_*.dart` whose fixture has a set slot WITHOUT `load` in its capabilities and reads `fields`, the weight row or the logged payload (grep `capabilities` lists without `'load'` and `'reps'` in `test/` before building for the exact list; the full suite flags the rest), and the personal-best tests (a bodyweight set logged with an added weight now takes the weight axis).

Mutation pass by the lead: the capability filter back on weight; the filter removed for `distance` too (a run would show a distance dial it cannot measure: guard S-32001); the payload `load != 0` rule; the sign kept; the floor; the planned start for a slot without `load`; the carry-over; the unit display; the compact scale-down.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P0 | lead | `docs/wear_os_app.md` (move the `## The water count` and `## The personal bests` sections, about 5.4 KB, to a new `docs/wear_os_app_water_and_bests.md`, leave a pointer paragraph each), `docs/README.md`, `docs/state_management.md` only if it indexes the page | before P1: the page is 52,235 bytes of its 52,428 band and this plan adds an owner check; run `flutter test test/docs_indexing_contract_test.dart` after |
| P1 (320a) | `crew-builder-watch` | `lib/watch/logging/watch_logging_state.dart` (D-32001), `test/watch_logging_surfaces_test.dart` (S-001 re-pinned), `test/wear_planned_set_values_test.dart` (S-31813 re-pinned) | exact code in the brief; no screen; no full suite |
| P2 (320a) | `crew-builder-watch` | new `test/wear_bodyweight_load_test.dart` (S-32001..S-32006) | after the lead verifies P1 |
| P3 (320b) | `crew-builder-watch` | new `test/wear_bodyweight_load_screen_test.dart` (S-32007) | separate run, after P1 |
| P4 | `crew-docs-keeper` | `docs/wear_os_app.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's mutation pass; the brief names the owner-check list (37) |

## Docs delta

Stale-term sweep (`grep -rIn "no weight row\|no load row\|without a load row\|weight row (S-31801" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the only live hit is `docs/wear_os_app_verification.md` 144-145 ("a bodyweight set with a caption and reps but no weight row (S-31801..S-31813)"), a MODIFIED row below. No Wear doc says a push-up has no weight row elsewhere.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app.md` | ADDED | - | A set always offers its weight row | S-32001, S-32002 |
| `docs/wear_os_app.md` | ADDED | - | 37. (owner) on a real Wear watch paired with a phone | S-32002, S-32007 (owner check) |
| `docs/wear_os_app_verification.md` | MODIFIED | weight row (S-31801..S-31813). | a bodyweight set with a caption, reps and a weight row | S-32008 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_bodyweight_load_test.dart` | S-32002 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_bodyweight_load_screen_test.dart` | S-32007 |

## Progress

- [x] P0 docs split
- [x] P1 state and re-pinned tests (320a)
- [x] Lead verification, mutation pass (320a)
- [x] P2 state tests (320a)
- [x] P3 screen test (320b)
- [x] Lead verification, mutation pass (320b)
- [x] P4 docs
- [x] Review and commit
- [OWNER] Owner check 37 (real Wear watch + phone)

## Assumption Log

- A-1 (lead, 2026-11-24): "copy Apple exactly" is the standing default and the owner's "Yes please" to this plan; the Apple rule is plan 52d D-1.
- A-2: the wire and the phone already take `loadKg` on a set of an exercise without `load` (plan 52c, committed); this plan changes only what the Wear screen offers. Checked by S-32002's empty `rejections`.
- A-3: the field-key lists in "What the audit found" were measured with a throwaway probe on 2026-11-24 (not derived by reading); the probe file was removed.
- A-4: scope guard (`pr-scope-guard`): about 6 production lines (the arm removed, two comments), two re-pinned tests, two new test files and about 12 doc lines, one docs split; two units inside the budget.
- A-5: the owner check numbers run 31, 33-36; this plan takes 37.
- A-6: S-32001..S-32008 are unused (`grep -rn "S-320" test docs watch lib` is expected empty; re-check before building).
