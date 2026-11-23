# Plan 314 — The Wear Start screen offers the four modality buttons, and backing out of the picker leaves no empty workout (series 310-314)

Status: seeded 2026-11-23, built as two units: 314a (the paths: a modality start, the cancel rule, the effort kind of a modality; no screen) and 314b (the grid on the Start screen, the picker in start mode, the cancel wiring). Base commit: `8ff58ce9`. Analyze baseline: 174 issues, 0 errors. The Recommended/Other grouping of the picker (the modality's exercises first) is NOT in this plan: it is its own plan (phase limit, `.github/copilot/pr-scope-budget.md`); the list stays A to Z.

## What the review found

The Apple Start surface opens with a 2x2 grid in the phone's home-tile order and colours: Cardio, Resistance, Sports, Isometric (`WatchModalityStart.swift`; words and colours `watch/contract/watch_modality_start_contract.json`; view `WatchStartView.swift` `WatchModalityStartGridView` 356). A tap creates nothing: it remembers the modality (`beginModalityStart` `WatchStartPaths.swift` 751) and opens the picker; the pick starts the session in one creation that already holds the exercise and carries the modality (`startModalityWorkout` 801); closing the picker drops the mode and gives up an empty session (`cancelIfNothingPicked` `WatchStartView.swift` 341, `cancelEmptyFreeWorkout` 828). The Apple Start view has no Free workout button any more (owner call 2026-11-13, plan 176). The Wear Start screen still has one (`lib/watch/start/watch_start_screen.dart` `_freeWorkoutButton`): it creates a session with no modality BEFORE the pick, so backing out of the picker leaves an empty active session that the phone hears about, and a Wear workout never carries a modality (the phone's calendar and Health typing then follow the first exercise only). Plan 313's free plan has the same empty-session hole (D-31311).

## Goal and acceptance

The Wear Start screen shows the four modality buttons first (words and colours from the contract; no `Free workout` button); a tap creates nothing and opens the exercise picker; the pick starts a session that carries the modality and holds that exercise as its effort kind; leaving the picker without a pick leaves nothing behind, and the same holds for the picker a free plan opens.

Acceptance: S-31401..S-31417 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new failure in the `test/watch_*` and `test/wear_*` set against the base; Docs delta applied. Not provable without a watch: owner check 30.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-31401 | New `lib/watch/start/watch_modality_start.dart`: `WatchModalityCell` (`key`, `label`, `color`) and `WatchModalityStart.cells` (the four rows, constants, in the contract's order) plus `startSentence(label)` = `Start <Label> workout`. The rows are constants as on the Apple wrist (no phone widget import into `lib/watch`); a new test holds them to `watch_modality_start_contract.json` (the phone's own tokens are already held to the same file by `test/watch_modality_start_contract_test.dart`). | `WatchModalityStart.swift` 47-60; the contract |
| D-31402 | `WatchEffortKind.forModality(String?)` in `lib/watch/logging/watch_logging_state.dart`: cardio `timed`, resistance `set`, isometric `drill`, sports `round`, anything else (null, `free`, an unknown key) null. A test holds it to `ModalityConfig.configs[key].effortKind` for the four. | `WatchLoggingState.swift` 84 |
| D-31403 | `WatchSessionStartPaths`: `pendingModalityStart` (getter), `beginModalityStart(String)` (remembers; creates nothing, appends nothing, emits nothing), `cancelModalityStart()`. | Apple 747-759 |
| D-31404 | `startModalityWorkout(String modality, WatchCatalogExercise exercise)`: clears the pending mode; a live ACTIVE session (with or without exercises) takes the pick as one more exercise (`addExerciseToSession(exercise, effortKind: forModality(modality))`, the session keeps its own modality); otherwise `_engine.createSession(modality: modality, exercises: [slot])` with the slot `exercise.toSlot(sessionExerciseId: exercise.slotIdFor(sessionToken(_newId())), effortKind: forModality(modality))` (the routine path's token rule, plan 81 D-9). No `session_started` frame: only a plan reports. | Apple 801-821 (plan 201 D-20105) |
| D-31405 | `cancelEmptyFreeWorkout()` returns true after `_engine.abandonSession()` when the held session is active with no exercise; a session with an exercise, an ended one, or none is never touched (false, no frame). | Apple 828-835 |
| D-31406 | `addExerciseToSession` gains `String? effortKind`; it and `addExerciseToEnd` default it to `forModality(<live session's modality>)`, so an exercise added to a Cardio workout logs as timed as on Apple (plan 206 D-20601). A session with no modality is unchanged: the slot carries no `effortKind` key. | Apple `addExerciseToSession` 843-856 |
| D-31407 | `WatchModalityStartGrid` (new `lib/watch/start/watch_modality_grid.dart`): 2 columns, 4 dp gaps (`WatchStartScreen.rowGap`) both ways, cells at the width's 1.4 : 1 aspect capped at 72 dp tall (`cellMaxHeight`), 12 dp corner radius, the cell's colour as fill, the label one line and scaled down rather than wrapped (`FittedBox`), the label dark or light by the fill's luminance (`ThemeData.estimateBrightnessForColor`), the whole cell tappable, `Semantics(button, label: startSentence)`. Calls `onPick(cell)`. | `WatchModalityStartGridView` 356-408 (cap is ours: a tall test window and real watches differ) |
| D-31408 | `WatchStartScreen`: the grid is the first thing on the screen, above the planned button, in BOTH layouts, and in both it is the first item of the scrolling list (the roomy layout used to pin the planned button above the routine list; the planned button and the grid now scroll with the routines there, and the notice, `Sync`, `Log food`, `Diagnostics` and the hint stay pinned under the list: a 148 dp pinned grid plus the pinned buttons add up to more than 300 dp, so the 300 dp roomy test would overflow); the `Free workout` button and `_startFreeWorkout` are removed (the paths' `startFreeWorkout` stays: a free plan uses it). A tap: `paths.beginModalityStart(cell.key)` then push `WatchExercisePickerScreen(paths, startModality: cell.key, onExerciseAdded: onSessionStarted)`. | Apple `startModality` 306 |
| D-31409 | `WatchExercisePickerScreen` gains `String? startModality`: a pick with it set calls `paths.startModalityWorkout(startModality, exercise)` instead of `addExerciseToSession`. Everything else (rows, order, compact rule) is unchanged. | Apple `select` 513 |
| D-31410 | Backing out. Both pushes of the picker from the Start screen (a grid tap, a free plan) go through one helper that awaits the route, then `paths.cancelModalityStart()` and `paths.cancelEmptyFreeWorkout()`; a true answer calls the new optional `WatchStartScreen.onSessionCancelled`, which `lib/watch/app/wear_app.dart` wires to `setState(_syncTicker)` so the shell stops showing the empty session. This replaces plan 313 D-31311's "backing out leaves the empty session". The phone is told the session was abandoned through the lifecycle the engine already sends; a discarded workout leaves the plan planned (`watch_session_adoption_bridge.dart` 181, plan 130 D-13030), so the user can start it again. | Apple 341-346 |
| D-31411 | Out of scope, and why: the Recommended/Other grouping (own plan; `recommendedFor` stays stored and unused); a modality for a free plan; a grid cell for Free training (the Apple wrist has none); the phone-side Health typing (already done for modality sessions, plan 308). | scope |

## Input-reality checklist

- **Writers / units.** None new: the cells are constants. A modality session writes the same rows a routine start writes.
- **Lifecycle.** A tap creates nothing, so a kill, a sync or the screen sleeping while the picker is open leaves nothing to clean; the pending mode lives only in memory and a restart forgets it (Apple the same). A pick while a session is live (the phone started one while the picker was open) adds to it and keeps its modality (D-31404). A phone-pushed slot arriving while a free plan's picker is open makes the session non-empty: backing out leaves it (D-31405).
- **Settings changing while open.** None read. The theme accent does not recolour the cells (the phone's modality colours are fixed, as on Apple).
- **Time edges.** None.
- **Load cost.** Four cells per build; no per-row work.
- **Wording.** `Cardio`, `Resistance`, `Sports`, `Isometric`, and the spoken `Start <Label> workout`, from the contract. `Free workout` goes away.
- **Slot competition.** At 192 dp the grid takes the top of the one scrolling list: 16 dp inset + 61.4 dp + 4 dp + 61.4 dp = about 143 dp of 192, so the first routine peeks below it and scrolls; at 227 dp the cells are 72 dp (cap): 16 + 148 = 164 of 227. Numbers re-derived: inner width = screen - 16 (surfaceInset 8 each side); cell = (inner - 4) / 2: 86.0, 103.5 and 390.0 for 192, 227 and 800; height = min(cell / 1.4, 72): 61.43, 72, 72.
- **Concurrent messages.** `startModalityWorkout` has awaits; the engine's one-live-session rule (`createSession` returns the held row) decides a race with a phone-started session; the pick then lands as an added exercise only when the held session is ACTIVE; the check and the add are two reads of the engine, as the Apple code does them.

## Scenarios

Fixtures: the harness of `test/wear_planned_down_test.dart` (the fake store pair, `_validator()`, a fixed `now`, frames captured by the engine's `onEmit`) and its routine and plan builders; a catalog list of exercises with capabilities (an exercise with `time`, one with `reps`+`load`, one with `hold`) from the routines' `fallbackExercises`. Data scenarios run under Mock and Hive.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-31401 | `WatchModalityStart.cells` against `watch/contract/watch_modality_start_contract.json` | four cells, same keys, labels and `#RRGGBB` (from the cell's colour) in the same order; `startSentence('Cardio')` is `Start Cardio workout` | no cells |
| S-31402 | `WatchEffortKind.forModality` for the four keys, `null`, `free`, `walking` | `timed`, `set`, `drill`, `round`, null, null, null; each of the four equals `ModalityConfig.configs[key]!.effortKind` | no function; a swapped pair |
| S-31403 | `beginModalityStart('sports')` | `pendingModalityStart` is `sports`; `engine.session` is null, no frame emitted, no row in the store; `cancelModalityStart()` clears it | a tap would create a session |
| S-31404 | `startModalityWorkout` for each of the four modalities with an exercise `e1`, no live session | a session with `modality` = the key, exactly one slot of `e1` whose `effortKind` is the table's kind, slot id `sx-e1~<token>` where the token is `sessionToken` of the id the paths mint (the paths' `idFactory`, as the routine start's slot ids are asserted today: the engine mints the session id separately), `pendingModalityStart` null; frames are the lifecycle and the snapshot, no `session_started`; after a restart (second engine and paths over the same store) the stored session holds the same modality | the start would carry no modality or the wrong kind |
| S-31405 | (a) a live active session holding an exercise, `startModalityWorkout('sports', e2)`; (b) a live EMPTY active session; (c) an ENDED (abandoned) session | (a) the pick is a second slot with the `round` kind, the session's own modality is unchanged, one session row id; (b) the same arm, filled in place; (c) a NEW session is created with the modality | each arm of the live-session rule |
| S-31406 | `cancelEmptyFreeWorkout` with (a) an empty active session, (b) an active session with one exercise, (c) an abandoned session, (d) no session | (a) true, the session is abandoned, one `abandoned` lifecycle frame; (b) false, the row and the frames unchanged; (c) false, no new frame; (d) false | no function; an arm of the guard |
| S-31407 | `addExerciseToSession` and `addExerciseToEnd` of a time-capable exercise into (a) a `resistance_lifting` session, (b) a no-modality session, (c) with an explicit `effortKind` | (a) the slot carries `set`; (b) the slot has no `effortKind` key; (c) the explicit kind wins | the default from the session's modality |
| S-31410 | the Start screen at 800x600, 192x192 and 227x227 | the four labels `Cardio`, `Resistance` (same row, to its right), `Sports`, `Isometric` (the next row), each cell filled with the contract colour, each with the semantics label `Start <Label> workout` | there is no grid on the screen |
| S-31411 | the same sizes, one plan and 12 routines | 192: the cell height is `(176 - 4) / 2 / 1.4` = 61.43 (tolerance 0.01) and the gap between the two cells is 4 both ways; 227 and 800x600: the cell height is exactly 72; at 192 the grid's top is at least 16 from the top (`compactEdgeInset`) and the planned button sits below it with a 4 dp gap; at 800x600 the grid is above the planned button and the first routine, as the first items of the routine list; at 300x300 (the roomy layout of S-29606, all buttons) there is no overflow exception | the compact first-item rule; the 72 cap |
| S-31412 | tap `Sports` at 800x600 | `onSessionStarted` not called; `engine.session` null; no frame; the exercise picker is on screen; `pendingModalityStart` is `sports`; tapping `Runner One` calls `onSessionStarted` once with a session whose modality is `sports` and whose one slot has the kind `round` | the picker's start mode |
| S-31413 | tap `Cardio`, then pop the picker without a pick | nothing was created, `pendingModalityStart` is null, no frame, `onSessionCancelled` not called | a stale pending mode |
| S-31414 | a free plan started from the Start screen (`Hill sprints`); (a) pop the picker, (b) pick `Runner One`, (c) while the picker is open the engine gets a slot (a phone push) and then the picker pops | (a) the session is abandoned (`status` abandoned, one `abandoned` frame) and `onSessionCancelled` is called once; (b) the session holds the pick, `onSessionCancelled` never called; (c) the session stays active, `onSessionCancelled` never called | the empty-session hole; cancelling a session that has an exercise |
| S-31415 | the Start screen at the three sizes | no `Free workout` text anywhere (a literal) | the button would still be there |
| S-31416 | `WearApp` (the harness of `test/wear_app_test.dart`) with a free plan started and the picker popped | after the pop the shell shows the Start screen again (the grid labels are on screen), not the logging surface | the shell would keep showing the abandoned session |
| S-31417 | tap an exercise in the picker with the paths' store of the pick held on a gate, then press back (`handlePopRoute`), for (a) a modality pick and (b) a free plan's pick; then release the gate | (a) and (b): back is refused and the picker stays until the pick lands; (a) the session then starts with the pick and `onSessionStarted` runs; (b) the empty session is never abandoned, no `abandoned` frame, and it ends holding the pick | back would pop the picker mid-pick: the Start screen's cancel could abandon the empty session the pick is joining, or a started session would reach no surface (review finding 1) |

Readers of the changed code (all stay green or are updated by P4): `test/watch_session_start_test.dart` (the group at 1425 taps `Free workout`: it becomes the grid's flow), `test/wear_start_screen_compact_test.dart` (taps and positions `Free workout` at lines 145, 162 and 192), `test/wear_planned_start_screen_test.dart` (the planned button is now below the grid: S-31310 and S-31314 positions), `test/wear_exercise_list_wiring_test.dart`, `test/wear_menu_screen_test.dart`, `test/wear_app_test.dart`, `test/watch_dialled_per_exercise_test.dart`, `test/helpers/watch_pair_harness.dart` and `test/watch_convergence_random_test.dart` (they start a free session through the ENGINE, which is unchanged). The lead runs every `test/watch_*.dart` and `test/wear_*.dart` after each unit.

Mutation pass by the lead over: each `forModality` row, the pending clear, the live-session arms (active, empty, ended), the slot's token and kind, the cancel guard's three arms, the default kind in the two add methods, the cell constants, the 1.4 aspect and the 72 cap, the grid's position in both layouts, the removal of `Free workout`, the picker's start-mode branch, the cancel wiring after both pushes and the callback.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 (314a) | `crew-builder-watch` | new `lib/watch/start/watch_modality_start.dart`, `lib/watch/logging/watch_logging_state.dart`, `lib/watch/start/watch_session_start_paths.dart` | spec by analogue; no tests |
| P2 (314a) | `crew-builder-watch` | new `test/wear_modality_start_test.dart` (S-31401..S-31407) | after P1 |
| P3 (314b) | `crew-builder-watch` | new `lib/watch/start/watch_modality_grid.dart`, `lib/watch/start/watch_start_screen.dart`, `lib/watch/start/watch_exercise_picker.dart`, `lib/watch/app/wear_app.dart` | after the lead verifies 314a; exact code in the brief |
| P4 (314b) | `crew-builder-watch` | new `test/wear_modality_start_screen_test.dart` (S-31410..S-31415), one test added to `test/wear_app_test.dart` (S-31416), and the reader updates in `test/watch_session_start_test.dart`, `test/wear_start_screen_compact_test.dart`, `test/wear_planned_start_screen_test.dart` | after P3 |
| P5 | `crew-docs-keeper` | `docs/wear_os_app.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's mutation pass over both units |

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app.md` | MODIFIED | the planned-workout button first when there is one, then the routines, then `Sync`, `Free workout` | the four modality buttons first, then the planned-workout button when there is one | S-31411 |
| `docs/wear_os_app.md` | MODIFIED | a plan's button pinned above the routine list there too, also 56 dp | the grid, a plan's button and the routines are one scrolling list there too, the grid cells 72 dp and the plan's button 56 dp | S-31411 |
| `docs/wear_os_app.md` | MODIFIED | and the Free workout list) | and the list a modality button opens) | S-31412 |
| `docs/wear_os_app.md` | MODIFIED | session when the user backs out of the exercise picker (plan 314), the | backing out of the exercise picker abandons the empty session | S-31414 |
| `docs/wear_os_app.md` | MODIFIED | is kept for the modality start buttons (plan 314). The routines request | is kept for the Recommended and Other groups (not built yet). The routines request | S-31411 |
| `docs/wear_os_app.md` | MODIFIED | 12. (owner) on a Wear watch: start a Free workout, log a set, End Session and | 12. (owner) on a Wear watch: start a Cardio workout from its button, pick an exercise, log a set, End Session and | S-31412 |
| `docs/wear_os_app.md` | MODIFIED | the first routine is on screen and starts; `Sync`, `Free workout` and | the four modality buttons are on screen first; the first routine starts; `Sync` and | S-31411 |
| `docs/wear_os_app.md` | MODIFIED | Free workout, and the list shows the phone's exercises, including ones | a modality button, and the list shows the phone's exercises, including ones | S-31412 |
| `docs/wear_os_app.md` | MODIFIED | 28. (owner) on a real small round Wear watch: open Free workout and Add | 28. (owner) on a real small round Wear watch: open a modality button and Add | S-31411 |
| `docs/wear_os_app.md` | ADDED | - | ## The modality start buttons | S-31412 |
| `docs/wear_os_app.md` | ADDED | - | 30. (owner) on a real Wear watch paired with a phone | S-31412 |

## Progress

- [x] P1 production (314a)
- [x] P2 tests (314a)
- [x] Lead verification, mutation pass (314a: 25 mutants, none alive)
- [x] P3 screen (314b)
- [x] P4 tests (314b; P4a the new file, P4b the readers, two more readers fixed by the lead)
- [x] Lead verification, mutation pass (314b: 26 mutants, none alive)
- [x] P5 docs
- [x] Review (approve with fixes: one major and four minors, all fixed) and commit, one commit for both units

## Assumption Log

- 2026-11-23 (lead): "match the Apple watch" is the standing default, so no owner question is asked. Deviations: D-31407's 72 dp cap on the cell height (a tall window and a watch differ), D-31410 also cancelling a free plan's empty session (Apple's free plan has no picker), D-31411 (no grouping yet).
- The owner's call of 2026-11-13 (four modality buttons instead of Free workout) is carried to Wear; `startFreeWorkout` stays in the paths only for a free plan.
