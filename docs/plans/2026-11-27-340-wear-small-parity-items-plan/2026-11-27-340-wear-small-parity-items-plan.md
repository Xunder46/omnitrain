# Plan 340 — The smaller differences between the two watches, closed in four small PRs: Start and menu order and wording, the picker, the dial and portion screen, and steps (parity sweep 2, gaps J and K; index plan)

Status: built and committed 2026-11-29 (all four groups); owner check 58 on a real watch and the banner colour (D-34009) are open. Seeded 2026-11-27. Group A (A1 and A2) built and verified 2026-11-29 (base `1900babc`); group B built and verified 2026-11-29 (base `d5d02f70`); group C built and verified 2026-11-29 (base `26ee206f`); group D built and verified 2026-11-29 (base `ae0d6794`), with the banner colour and the pager fade left for the owner (D-34009). Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Four independent PRs, one builder run each, in the order below; each is a Dart change with its own tests (steps adds a Kotlin stream the lead writes). The owner can drop any item before its PR is built: the items marked **Wear-only, keep** are differences where Wear has something Apple lacks.

## What the sweep found

The sweep's smaller rows (scout sheets 1, 2, 3, 4, 6, each row cited there). Group A, the Start screen and menu: Nutrition sits before Sync on Apple and after it on Wear, the status lines and Diagnostics sit in different places and Wear pins the buttons where Apple scrolls (sheet 1 #29, #30); the 'routine not found' sentence clears on Apple when anything arrives but stays on Wear until the next tap (#11); Wear shows an OmniTrain splash while restoring where Apple paints the empty start surface at once (#31); the menu has no divider before End and Discard, the rest screen has no 'Rest' caption, and the list icon, the empty text of the Add list and the order of the confirm buttons differ (sheet 2 rows 18, 21, 23; sheet 6). Group B, the picker: Apple's picker shows the session's own rows and never re-offers an exercise already on the ladder; Wear offers the plain addable list and a pick can add a SECOND slot of the same exercise (sheet 1 #18). Group C, dials and food: the Wear rotary steps 2.5 kg or 5 s per detent with no 1 kg or 1 s fine step and no per-detent tick where Apple has both (sheet 2 row 7); the food portion is a pushed screen on Apple and inline on Wear, the step buttons read `Less`/`More` on Apple and `Less food`/`More food` on Wear, the new-record banner text is always black on Apple and black-or-white on Wear (sheet 3 #2, #4, #3); the Apple pager honours Reduce Motion (a fade) and Wear's always slides (sheet 6, setup 29). Group D, steps: Apple counts steps every session and a timed entry carries the step total to the phone (`WatchSensorRecording.swift` 256; `testS3115ATimedEntryCarriesTheStepTotal`); Wear has no steps source (`watch_sensor_recording.dart` 96: the kind exists as vocabulary only). Wear-only, keep: the 'Search on phone' hint, the back-while-storing guard, the Wear spoken sentences for food rows and the pager count.

## What the user will see

The two watches show the same order and words on Start and in the menu, the picker never adds a duplicate slot, the dial feels the same (fine steps and ticks), food portions read the same, the pager fades when the watch's reduce-motion setting is on, and a cardio entry on Wear carries its steps like Apple's.

## Goal and acceptance

Each group is accepted on its own scenarios below. Acceptance: S-34001..S-34012 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: how the dial and fade feel (owner check 58).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-34001 | Group A: Start-screen order and lines follow Apple's (`WatchStartView.swift` order read by the builder from the file, pinned by a Dart widget test): Nutrition before Sync; the 'routine not found' sentence clears when any frame arrives; the restore shows the empty start surface, not a splash; the menu gets a divider before End and Discard; the rest screen shows the 'Rest' caption; the add-list empty text, confirm-button order and the menu's list icon take Apple's. The 'Search on phone' hint stays (Wear-only). | sheet 1 #11, #29-31, #19; sheet 2 rows 18, 21, 23; `watch_start_screen.dart`; `watch_menu_screen.dart` |
| D-34005 | Group A1 (built first, 2026-11-29; base `f92e9a90`): the Start screen is ONE scrolling list on every screen size in Apple's order (`WatchStartView.body`): grid, planned button, routines or the empty sentence, the missing-routine sentence, `Nutrition`, a divider and `Sync` (or the Syncing row; both only when the shell offers Sync), the status line, the phone-problem line, the entries-waiting line, the Health line, `Diagnostics`, then Wear's own `Search on phone` hint last. Nothing is pinned under the list any more; compact keeps its 40 dp heights and 16 dp edge room. | `watch_start_screen.dart` `_body`/`_compactBody`; `WatchStartView.swift` 164-266 |
| D-34006 | Group A1: the missing-routine sentence clears when any frame arrives (Apple `.onChange(of: revision) { routineNotice = nil }`): `WatchStartScreen` takes `revision` (int, default 0) and clears its notice in `didUpdateWidget` when it changed; the shell bumps one counter after every `orchestrator.receive`. While the shell restores (`!_ready`) it paints the same Start screen at once under `IgnorePointer` instead of a spinner (Apple paints its empty start surface); the restore's end enables taps. | `wear_app.dart` `_onFrame`, `_surface`; `WatchStartView.swift` 270 |
| D-34007 | Group A2: the menu gets a divider between the exercise rows and `Add Exercise` (Apple `WatchMenuView.menu`); the rest screen shows the `Rest` caption above the effort name (Apple `WatchRestSurfaceCopy.restCaption`, always, dimmed too); the Add list opened from the menu says `No exercises yet. Sync with your phone.` when empty (the Start picker keeps `... Search on the phone and send one over.`, as on Apple); the Finish and Discard questions list the action first and `Cancel` second (Apple order). The menu's opener stays Wear's bottom `Menu` button, not Apple's top list icon (**Wear-only, keep**: a round screen with the clock in the corner; the icon is a layout choice with no behaviour). | `watch_menu_screen.dart`; `watch_rest_screen.dart`; `watch_exercise_picker.dart` `_nothingToOffer`; `WatchMenu.swift` 123 |
| D-34008 | Group B (built second, 2026-11-29; base `d5d02f70`): the Start picker (not the menu's Add list) shows what Apple's `WatchExercisePickerView` shows: the live active session's own ladder first, one prominent row per SLOT in ladder order (a superset's second slot has its own row), then the A-to-Z list minus every exercise the ladder holds, grouped by the list modality as today. A tap on a ladder row moves the session to that slot (the engine's `selectExercise`) and hands the session back; it adds nothing. The menu's Add list keeps the full A-to-Z list and appends at the end (Apple's own Add list offers the whole list so a superset can be built). Paths gain `inSessionRows`, `availablePickerExercises`, `selectExercise(slotId)` (Apple `pickerRows`, `availablePickerExercises`, `selectExercise`). | `watch_session_start_paths.dart`; `watch_exercise_picker.dart`; `WatchStartPaths.swift` 865-940; `WatchStartView.swift` 481-521 |
| D-34002 | Group B: the picker offers the session's own rows (Apple `WatchExerciseListView.swift`) and never an exercise already on the ladder; a pick of an existing slot jumps to it instead of adding a second one. | sheet 1 #18; `watch_exercise_picker.dart`; `WatchExerciseListView.swift` |
| D-34003 | Group C (built third, 2026-11-29; base `26ee206f`; revised from the index text after reading both sides): on Apple one Crown click moves a unit of the digit the value is read in (`WatchMetricStepping.fineStep`: 1 kg, 1 lb, 1 s) while the minus and plus buttons take the quick step (2.5 kg, 5 lb, 5 s) and the Crown clicks with a tick; counts and distance keep their step. Wear's drag and rotary turn takes the quick step and plays no tick. The Wear turn now takes the fine step (`WatchMetricStepping.fineStepFor`, `adjust(..., fine: true)`, constants `fineKilogramsPerDetent`, `finePoundsPerDetent`, `fineSecondsPerDetent` of 1) and plays a tick per turn that completes a detent (`WatchHaptics.playDetent`, `HapticFeedback.selectionClick`) on the logging rows and on the food portion; the buttons keep the quick step. The food portion step buttons read `Less` and `More` (the labels the screen reader speaks too). No shared contract file carries a stepping value (`watch_logging_contract.json` has none), so none changes. | `watch_metric_stepping.dart`; `watch_logging_state.dart` `adjust`; `watch_logging_screen.dart` `_turnField`; `watch_nutrition_screen.dart` `_rotate`, `_quickLog`; `WatchMetricStepping.swift` 74-79, 138-166 |
| D-34009 | Group C, two items NOT built, owner to confirm: (1) the New PR banner's text stays Wear's black-or-white by accent (Apple always black): on the accents the wrist wears whose luminance is below 0.18 black text reads worse than white (black 3.0 to 4.6:1 there, white 4.6 to 7:1), and the design system forbids relaxing a contrast rule to match; the gap is Apple's to close, not Wear's. (2) The pager already fades with reduced motion (`watch_logging_pager.dart` `disableAnimations`; `S-28720 with reduced motion the new page only fades`), so the sweep row was stale. | `watch_personal_record_banner.dart`; `watch_accent.dart` `labelColor`; `watch_logging_pager.dart` 136-171 |
| D-34004 | Group D (built last, 2026-11-29; base `ae0d6794`): Wear counts steps in every session the user allows it for, as Apple does (`startSteps`, D-125). Health Services' `DataType.STEPS_TOTAL` (a cumulative count since the workout began) is requested with the calories when the physical-activity permission is held and the exercise type supports it, and reaches Dart on a new event channel `omnitrain/wear_sensors/steps` (`StepsStream.kt`); the recorder stores each count as a `steps` sensor sample (`WatchStepsSource`, a separate interface like `WatchEnergySource`); `WatchSensorSummaries.steps` sums a window the Apple way (chain from the last count before the window, a smaller count means a restart, a measured zero is zero, none sampled is null); a TIMED entry carries `steps` when the window has a count (the wire schema and the validator already accept it for `timed` only). Steps ride on the same permission as the calories (`stepsPermission` answers through `activeEnergyPermission`, so one prompt and one remembered refusal); a watch or exercise type without steps sends none. Dart by the crew, Kotlin by the lead (never compiled on this Mac: guarded as source text, built on Windows). | `wear_sensor_source.dart`; `watch_sensor_recording.dart`; `watch_sensor_summaries.dart`; `watch_logging_state.dart` `_sensorSummary`; `WearWorkout.kt`; `WatchSensorSummaries.swift` 123-150; `WatchLoggingState.swift` 1372 |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: the existing widget test rigs per screen (copy, do not import); plain `test()` for stepping and the summaries.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-34001 | the Start screen pumped (roomy 400x400 and compact 192x192) with a routine, a plan, Sync, Nutrition, Diagnostics, a status line, a problem line, a waiting line, the Health line and a reachable phone | one list, top to bottom: grid, plan, routine, `Nutrition`, divider, `Sync`, status, problem, waiting, Health, `Diagnostics`, `Search on phone`; no button outside the list | the order is Wear's own and the buttons are pinned under the list |
| S-34013 | the Start screen after a routine tap that found the routine gone (notice shown), then pumped again with `revision` + 1 | the sentence is gone; pumped again with the same revision it stays | the notice only clears on the next tap |
| S-34014 | the shell before its restore finishes (`_boot` held open) | the Start screen is on screen (the grid), no spinner, and a tap on a grid cell opens nothing; after the restore a tap opens the picker | the shell shows a spinner until the restore ends |
| S-34002 | the menu pumped with two exercises; the rest screen pumped | a `Divider` sits between the last exercise row and `Add Exercise`; the rest screen shows `Rest` above the effort name (dimmed too) | neither exists |
| S-34015 | the Add list opened from the menu with no exercises; the Start picker with none | the Add list reads `No exercises yet. Sync with your phone.`; the Start picker still reads `No exercises yet. Search on the phone and send one over.` | the Add list shows the Start picker's sentence |
| S-34016 | End Session and Discard Session questions pumped | the action button (Finish / Discard) is above `Cancel` in both | Cancel is listed first |
| S-34003 | the picker over a ladder holding the exercise | that exercise is not offered; choosing the session's own row jumps without adding a slot | a pick adds a duplicate slot |
| S-34017 | plain `test()` over the paths: a live active session with slots `sx-a` (bench) and `sx-b` (row) and a catalog of bench, row, squat | `inSessionRows` lists the two slots in ladder order; `availablePickerExercises` lists squat only; with no session or a completed one `inSessionRows` is empty and `availablePickerExercises` equals `addableExercises`; a superset (bench in two slots) gives two rows; `selectExercise('sx-b')` moves the position to row and returns the record, a gone slot or no session returns null | the three members do not exist |
| S-34018 | the menu's Add list (`keepPosition: true`) over the same session | bench, row and squat are all offered and a tap on bench appends a second slot without moving the position | guards the Wear-and-Apple rule that the Add list offers the whole list: passes before and after by design |
| S-34004 | the metric stepping for weight and duration, in kg and lb, and the logging screen's turn and buttons | the fine step is 1 kg, 1 lb or 1 s and a rotary/drag turn moves by it; the minus and plus buttons still step 2.5 kg, 5 lb or 5 s; counts and distance are unchanged | the turn takes the quick step |
| S-34005 | a turn that completes a detent on a logging row and on the food portion; a turn too short for a detent | one `playDetent` per turn that completes a detent, none for a short turn; `SystemWatchHaptics.playDetent` is one selection click | the turn plays no tick today |
| S-34006 | the food portion buttons | labelled `Less` and `More` (tooltip and spoken name) | they read `Less food` and `More food` |
| S-34007 | the new-record banner (existing tests of the banner's colours) | unchanged: Wear's label colour follows the accent (D-34009) | guards the Wear-only keep: passes before and after by design |
| S-34008 | the pager with `disableAnimations` true and false (existing `S-28720`) | fades in the first case, slides in the second | held already: passes before and after by design |
| S-34009 | plain `test()` over `WatchSensorSummaries.steps` and a timed effort logged through `WatchLoggingState` with step samples stored | the entry carries `steps` (the window total, restart rule, last count before the window as the base); a measured zero is sent; no sample inside the window sends none; a hold, a set and a round carry none | steps are never summed or sent |
| S-34010 | the Kotlin text (source guards, `test/wear_steps_native_test.dart`) | `WearWorkout.kt` requests `DataType.STEPS_TOTAL` only when the exercise type supports it and the permission is held, and forwards each total to a `StepsStream` on `omnitrain/wear_sensors/steps`; `SensorsRegistrar.kt` creates it | there is no steps stream |
| S-34019 | the recorder over a source that also implements `WatchStepsSource`, and `WearSensorSource` over mocked channels | each count the source streams is stored as a `steps` sample, none is asked of a source without the interface or with the permission refused, the subscription is cancelled at `stop`; `WearSensorSource.stepsPermission` answers as `activeEnergyPermission` and a refusal is remembered once | the recorder records no steps |
| S-34011 | the Start screen's 'Search on phone' hint, the back-while-storing guard and the Wear spoken sentences | unchanged | they guard the Wear-only keeps: pass before and after by design |
| S-34012 | the shared contracts `watch_logging_contract.json` and `watch_sensor_contract.json` | unchanged and still read by both stacks | they guard the contracts: pass before and after by design |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| A1 | `crew-builder-watch` | `lib/watch/start/watch_start_screen.dart`, `lib/watch/app/wear_app.dart`, the Start/shell tests | first; S-34001, S-34013, S-34014; exact code in the brief |
| A2 | `crew-builder-watch` | `lib/watch/logging/watch_menu_screen.dart`, `watch_menu_state.dart`, `watch_rest_screen.dart`, `lib/watch/start/watch_exercise_picker.dart`, the menu/rest/picker tests | after A1; S-34002, S-34015, S-34016 |
| B | `crew-builder-watch` | `lib/watch/start/watch_session_start_paths.dart`, `lib/watch/start/watch_exercise_picker.dart`, the picker tests | after A; S-34003, S-34017, S-34018; exact code in the brief |
| C | `crew-builder-watch` | `lib/watch/logging/watch_metric_stepping.dart`, `watch_logging_state.dart`, `watch_logging_screen.dart`, `lib/watch/nutrition/watch_nutrition_screen.dart`, the haptics fakes in the tests | after B; S-34004..S-34006; exact code in the brief |
| D | `crew-builder-watch` (Dart) and the lead (Kotlin) | `lib/watch/sensors/watch_sensor_recording.dart`, `wear_sensor_source.dart`, `lib/watch/session/watch_sensor_summaries.dart`, `lib/watch/logging/watch_logging_state.dart`; `android/app/src/wear/kotlin/dev/sasha/omnitrain/` (lead) | after C; S-34009, S-34010, S-34019 |
| P | `crew-docs-keeper` | docs, plan evidence | after each group's mutation pass |

## Docs delta

Stale-term sweep: each group's keeper pass greps its own words (`Less food`, `More food`, `slides`, the Start order) in `docs/wear_os_app*.md` and adds MODIFIED rows with exact Old markers before that group's build.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 58. (owner) on a real Wear watch: Start reads in the Apple order | S-34001 (owner check) |
| `docs/wear_os_app_start.md` | MODIFIED | then `Sync`, `Nutrition`, `Diagnostics` (debug and profile builds) and the `Search on phone` hint | then `Nutrition`, a divider, `Sync`, the status lines, `Diagnostics` (debug and profile builds) and the `Search on phone` hint | S-34001 |
| `docs/wear_os_app_start.md` | MODIFIED | with the other buttons pinned under it | with every other button after it in the same list | S-34001 |
| `docs/wear_os_app_start.md` | ADDED | - | ## The picker over a running workout (plan 340, group B) | S-34003 |
| `docs/wear_os_app.md` | MODIFIED | The Apple picker's in-workout rows are not built: the Wear | The Apple picker's in-workout rows are built: the Wear | S-34003 |
| `docs/wear_os_app.md` | MODIFIED | `test/wear_exercise_list_wiring_test.dart`); a Wear wrist before this unit | `test/wear_exercise_list_wiring_test.dart`; over a running workout it leads with the workout's own rows, `S-34003`, `test/wear_picker_session_rows_test.dart`). The order is | S-34003 |
| `docs/wear_os_app_start.md` | ADDED | - | ## The dial and the portion buttons (plan 340, group C) | S-34004 |
| `docs/state_management/watch_surface_wrist_logging.md` | ADDED | - | On the Wear wrist the drag and rotary turn on a value row takes | S-34004 |
| `docs/wear_os_app_sensors.md` | ADDED | - | ## Steps on the Wear wrist (plan 340, group D) | S-34009 |
| `docs/state_management/watch_sensors.md` | MODIFIED | Both watch clients run the same layer: `lib/watch/sensors/` and `watch/watchos/Sources/WatchSessionEngine/WatchPlatformWorkout.swift` + `WatchSensorRecording.swift`. The steps sensor and the summaries (`WatchSensorSummaries.swift`) exist only in the watchOS package: `lib/watch/` records no steps and computes no summaries. | The Apple steps sensor and its summaries live | S-34009 |

## Progress

- [x] Group A built
- [x] Group B built
- [x] Group C built
- [x] Group D built
- [ ] Docs, review, full suite, commits per group
- [ ] Owner check 58

## Assumption Log

- A-1: Every item is small by itself; they are grouped only so the series has four reviewable PRs and the owner can strike an item. Group D is the only one with native work.
- A-2: Apple's order and wording are read from `WatchStartView.swift` and `WatchMenuView.swift` by the builder, because the scouts quoted lines but not whole orders; each group's brief carries the exact current order.
- A-3: S-34001..S-34012 and D-34001..D-34004 are unused (grep 2026-11-27).
