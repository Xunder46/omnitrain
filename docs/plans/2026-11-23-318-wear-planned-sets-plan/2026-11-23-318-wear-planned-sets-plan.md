# Plan 318 — The Wear logging screen says "Set k of N" and starts each set from the phone's planned reps and load (series 310-314 follow-up, audit item 5, part 2)

Status: seeded 2026-11-23, planned as two units: 318a (the state: the caption and the plan-first starting values; no screen) and 318b (the logging header draws the caption). Base commit: `e5080167`. Analyze baseline: 174 issues, 0 errors (re-measure before building). Owner defaults taken 2026-11-23 ("Yes, plan 318"): copy the Apple rule exactly, including starting a set from the phone's row rather than from the last set logged. The sensor notices are plan 319.

## What the audit found

The Apple logging screen reads the phone's `plannedSets` for a set effort (plans 36b, `WatchPlannedSetsTests.swift`): the header says `Set k of N` (`WatchLoggingState.setCaption`, `WatchLoggingState.swift` 361-371, joined with the sensor readings into one status line `WatchLoggingModel.swift` 134) and each set's reps and weight tiles start from that set's planned row, not from the last set logged (`initialValue`, 975-1005: `plannedSets[setsHeld]`, the `reps` of the row, the `loadKg` of the row or 0 when the row carries none, the old chain past the planned rows or for a row with no `reps`). The Dart wrist never reads `plannedSets` (`grep -rn "plannedSets" lib/watch/logging` finds nothing before plan 316's rest labels, which read only the length for the rest line): its header shows the exercise name and the sensor line (`watch_logging_screen.dart` `_header` 235-309) and `_initialValue` (`watch_logging_state.dart` ~570-596) starts every value from the last set logged, else the kind default. The slot maps the Dart engine stores already carry the phone's rows (PROTOCOL.md 333-340; `lib/state/watch/watch_session_adoption_bridge.dart` 320).

## Goal and acceptance

For a set exercise the phone planned the rows of, the Wear logging screen's header says `Set 2 of 3` (k the set about to be logged, N the planned count or k itself once past the plan, so an extra set reads as its own last number), and the reps and weight start from that set's planned row: after you log set 1 the screen shows set 2's planned reps and load, not what you just did. Past the planned rows, or with no plan, nothing changes from today. Dialling still wins over the plan until the set is logged.

Acceptance: S-31801..S-31813 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new failure in the watch/wear reader set against a clean checkout; Docs delta applied. Not provable without a real watch: owner check 35.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-31801 | `WatchLoggingState` reads the current slot's `plannedSets` for a SET effort only: a private getter `_plannedSets` returning the row list when `effortKind == set` and the slot's `plannedSets` is a non-empty list of maps, else null. A slot that declares another kind, or a hold/timed/round slot, never reads the key. | `WatchLoggingState.swift` 818-826 |
| D-31802 | `String? get setCaption`: null without `_plannedSets`; else `Set ${setsHeld + 1} of ${max(planned.length, setsHeld + 1)}`. `setsHeld` = the number of `set`-kind entries the engine holds for the current slot (the phone's and the wrist's own unconfirmed ones alike): the file already has `_observations` (current slot's entries) to count from. | `WatchLoggingState.swift` 361-371, 836-841 |
| D-31803 | `_initialValue`: for a set effort with `_plannedSets` and `setsHeld < planned.length`, the row `planned[setsHeld]` decides: `reps` = the row's `reps` when it is a number (else the old chain: last logged, else the kind default), `weight` = the row's `loadKg` when it is a number, else `0` (a row with no `loadKg` is a planned load of 0, NEVER the last logged load). Past the planned rows, with no plan, or for any other metric, the existing chain stands (`_lastLogged ?? _targetFor`). The plan-first rule applies only while the user has not dialled the value: `_field` already prefers `_dialled[...]` over `_initialValue`. | `WatchLoggingState.swift` 975-1005 |
| D-31804 | The planned load rides in kilograms (canonical) and is shown through the wrist's saved unit by the existing `_displayValueFor`; nothing new converts. | `PROTOCOL.md` 333-340; Apple S-3626 |
| D-31805 | The header: the caption joins the sensor readings into ONE status line, as Apple's `statusLine` does (two short captions cost a whole row on a 40 mm screen): `Set 2 of 3  ·  72 bpm` (the file's own `'  ·  '` separator), the caption alone when there is no reading, the readings alone when there is no caption. In the compact layout the existing merged line (countdown, sensors) gets the caption first; a set effort has no countdown, so the caption never meets one. The roomy layout shows the same joined text in the sensor line's place. Nothing is drawn for a null caption. | `WatchLoggingModel.swift` 130-135; Dart `watch_logging_screen.dart` `_header`, `_sensorLine` |
| D-31806 | Out of scope: the Apple wrist's added-weight / assist row on a bodyweight set (a set always offers its weight there, plans 52c, 52d; the Dart `_metricKeys` filters the weight row by the `load` capability, so a push-up's planned `loadKg` has no row to start): a separate parity gap found while seeding, a candidate plan; the sensor notices (plan 319); persisting anything new; any phone change. | `WatchLoggingState.swift` metric keys; Dart `watch_logging_state.dart` 431-460 |

## Input-reality checklist

- **Writers/units.** Writers of `setsHeld`: the wrist's own `log()` and the phone's entries (snapshot, importer path) both land in `engine.entries`; the getter derives on every read, so there is no stored counter to drift. Units: reps are counts, `loadKg` canonical kilograms, displayed through `units.weightUnit`.
- **Lifecycle.** A set logged on the phone during or before the screen moves the caption and the starting values on the next build. A set deleted on the phone (a correction removes an entry) moves them back. Relaunch: the plan keys ride in the stored session row (checked under Hive, S-31810). A structure change that replaces the slot's plan: the next read uses it.
- **Settings changing while open.** The weight unit changing while the screen is up re-displays the planned load through the new unit (existing behaviour of `_displayValueFor`).
- **Time edges.** None.
- **Load cost.** One scan of the current slot's entries per build (a few hundred at most), which the file already does for `_lastLogged`.
- **Wording.** `Set k of N` is Apple's text verbatim.
- **Slot competition.** The header line already carries the countdown (rounds) and the sensor line; the caption only exists for sets and so shares a line with the sensor readings only; the compact name row, the round bezel and the `n/N` counter are unchanged. Measured at 192, 227 and 800x600 by the screen test (S-31808).

## Scenarios

Fixture names are unusual: `Alpha Press` (`sx-a`, `ex-a`, capabilities `['reps','sets','load']`) with `plannedSets` rows `R1 = {reps: 8, loadKg: 40.0}`, `R2 = {reps: 6, loadKg: 42.5}`, `R3 = {reps: 5}` (no load); `Bravo Row` (`sx-b`) with rows `{reps: 12, loadKg: 20.0}`, `{reps: 10, loadKg: 22.5}`. State tests run through the engine and a real `WatchLoggingState`, under Mock and Hive. `value(key)` is `surface.fields` canonical value. Apple twin: `WatchPlannedSetsTests.swift` (S-3623..S-3632).

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-31801 | Alpha with R1..R3, 0 sets logged; then 1, 3 and 4 sets logged (through `log()` and a phone entry) | caption `Set 1 of 3`, then `Set 2 of 3`, `Set 4 of 4` (past the plan reads its own number), `Set 5 of 5` | the getter does not exist |
| S-31802 | no `plannedSets`; `plannedSets: []`; a hold slot (`effortKind` `drill`) carrying R1..R3; a timed slot carrying them; a slot declaring `round`; a session with no exercise | caption null in every case | a foreign slot would show a set caption |
| S-31803 | Alpha R1..R3, 0 sets logged; the user logs set 1 after dialling reps +4 (12) | before: reps 8, weight 40.0; after logging: reps 6, weight 42.5 (row 2, not the 12 just logged) | the screen starts from the last set logged |
| S-31804 | the third set (R3 has no `loadKg`), the last logged load being 42.5 | reps 5, weight 0 (never the last logged 42.5) | the load would carry over |
| S-31805 | a fourth set (no row 4) after logging 3 sets with reps 7 and load 45.0 | reps 7, weight 45.0 (the old chain: last logged) | past the plan the chain must stand |
| S-31806 | a row with no `reps`: `{loadKg: 30.0}` as row 1, nothing logged, kind default reps | reps = the kind's default (the old chain), weight 30.0 | a row without reps would zero or crash the reps |
| S-31807 | the user dials reps +2 on set 1 (planned 8) before logging | the field reads 10 until the set is logged, then set 2 starts at 6 | the plan would overwrite a dialled value, or the dial would persist onto the next set |
| S-31808 | screen: Alpha set 2 of 3 with a heart-rate reading of 72 at 800x600, 227x227, 192x192; and without a reading; and a hold exercise | the header shows `Set 2 of 3  ·  72 bpm`; with no reading `Set 2 of 3`; a hold shows no caption; no exception (`tester.takeException()` null); the status line stays inside the view | the header never shows the caption |
| S-31809 | a phone `session_snapshot` carrying a set entry for `sx-a` while the screen state is held | caption and values move to the next row on the next read (`Set 3 of 3`, row 3 values) | derived-on-read would be broken by a cached counter |
| S-31810 | Hive and Mock: the session with plans, a NEW engine restored over the same store, a new surface | caption and starting values read the same as before the restore | a plan lost on restore would read as no plan |
| S-31811 | Alpha R1, defaults untouched, `log()` | the stored and emitted set carries `reps` 8 and `loadKg` 40.0 | the planned values would not reach the wire |
| S-31812 | jump from Alpha (dialled reps +4 on Alpha) to Bravo and back | Bravo: `Set 1 of 2`, reps 12, weight 20.0; back on Alpha: the dialled reps 12 still held, caption `Set 1 of 3` | a plan or a dial would follow the session across slots |
| S-31813 | a bodyweight set slot (capabilities `['reps','sets']`) with R1..R3 | caption `Set 1 of 3`, reps 8, and no weight row at all (the logged set carries no `loadKg`) | the bodyweight slot would crash or show a weight it cannot log |

Readers of the changed code (all must stay green; the lead runs them and compares by name against a clean checkout): `test/watch_dialled_per_exercise_test.dart` (S-6410..S-6415), `test/watch_logging_surfaces_test.dart`, `test/watch_logging_stepping_test.dart`, `test/watch_timed_fill_test.dart`, `test/wear_heart_rate_per_effort_test.dart`, `test/wear_rest_labels_test.dart`, `test/wear_logging_layout_test.dart`, every `test/watch_*.dart` and `test/wear_*.dart` that reads `fields` or `_initialValue`'s chain (grep `WatchMetricKey.reps` and `fields` in `test/` for the exact list before building); a test that pins "the next set starts from the last set logged" with a plan in its slot must be re-pinned to the plan row (none expected: no existing Wear fixture carries `plannedSets`).

Mutation pass by the lead over every guard family: the effort-kind gate, the non-empty list rule, `setsHeld` counting only sets, `max(planned, held+1)`, `setsHeld < planned.length`, the reps-number fallback, the weight-zero rule, the dialled-wins rule, the per-slot dial, the header join arms (caption only, readings only, both), each layout size.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 (318a) | `crew-builder-watch` | `lib/watch/logging/watch_logging_state.dart` (`_plannedSets`, `setCaption`, `_initialValue`), new `test/wear_planned_set_values_test.dart` (S-31801..S-31807, S-31809..S-31813, Mock and Hive) | exact code in the brief; no screen |
| P2 (318b) | `crew-builder-watch` | `lib/watch/logging/watch_logging_screen.dart` (the status line in `_header`) | after the lead verifies 318a; exact code in the brief |
| P3 (318b) | `crew-builder-watch` | new `test/wear_set_caption_screen_test.dart` (S-31808) | separate run, after P2 |
| P4 | `crew-docs-keeper` | `docs/wear_os_app.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "last logged\|starts from what\|start from the last" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the only live hit is `docs/watch_session_sync.md` 176-177, which describes the Apple wrist's rule ("The wrist reads `plannedSets` for a `set` effort only") and stays true of both wrists; no Wear doc says a Wear set starts from the last set logged.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app.md` | ADDED | - | The logging header counts the sets the phone planned | S-31801, S-31803 |
| `docs/wear_os_app.md` | ADDED | - | 35. (owner) on a real Wear watch paired with a phone | S-31808 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_planned_set_values_test.dart` | S-31803 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_set_caption_screen_test.dart` | S-31808 |

## Progress

- [ ] P1 state and tests (318a)
- [ ] Lead verification, mutation pass (318a)
- [ ] P2 header (318b)
- [ ] P3 screen test (318b)
- [ ] Lead verification, mutation pass (318b)
- [ ] P4 docs
- [ ] Review and commit
- [ ] Owner check 35 (real Wear watch + phone)

## Assumption Log

- A-1 (lead, 2026-11-23): "copy Apple exactly" is the standing default and the owner's answer to the plan-318 question: the caption words, the plan-first starting values (even though a set then starts from the planned reps rather than from what the previous set logged), the zero planned load for a row without `loadKg`.
- A-2: the slot maps the Dart engine stores carry the phone's `plannedSets` unchanged; checked by S-31810 under Hive and by plan 316's S-31615.
- A-3: scope guard (`pr-scope-guard`): about 70 production lines in the state, about 10 in the screen, two test files and four doc lines; two units inside the budget.
- A-4: a bodyweight set on Wear has no weight row (D-31806), so a planned added weight or assist cannot show; found while seeding, not part of this plan. Candidate plan 320.
- A-5: the owner check numbers run 31, 33, 34 (32 was reserved by plan 316 before the order changed); this plan takes 35.
