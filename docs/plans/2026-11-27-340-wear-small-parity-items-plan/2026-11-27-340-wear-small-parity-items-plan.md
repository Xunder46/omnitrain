# Plan 340 — The smaller differences between the two watches, closed in four small PRs: Start and menu order and wording, the picker, the dial and portion screen, and steps (parity sweep 2, gaps J and K; index plan)

Status: seeded 2026-11-27, not built. Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Four independent PRs, one builder run each, in the order below; each is a Dart change with its own tests (steps adds a Kotlin stream the lead writes). The owner can drop any item before its PR is built: the items marked **Wear-only, keep** are differences where Wear has something Apple lacks.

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
| D-34002 | Group B: the picker offers the session's own rows (Apple `WatchExerciseListView.swift`) and never an exercise already on the ladder; a pick of an existing slot jumps to it instead of adding a second one. | sheet 1 #18; `watch_exercise_picker.dart`; `WatchExerciseListView.swift` |
| D-34003 | Group C: the Wear metric stepping gains the fine step (1 kg, 1 s, the shared stepping contract's `fine` values) on the second click and a per-detent tick on the rotary; the food portion buttons read `Less` and `More`; the banner text colour rule is Apple's (black on every accent). The portion screen stays inline (a structural choice with no user-visible effect on a round screen: **Wear-only, keep**). The pager fades instead of sliding when the platform's reduce-motion flag is on (`MediaQuery.disableAnimations`). | sheet 2 row 7; sheet 3 #4, #3; `watch_metric_stepping.dart`; `watch_personal_record_banner.dart`; `watch_logging_pager.dart` |
| D-34004 | Group D: Health Services' step count is read through the same exercise callback as heart rate when the exercise type supports it (`ExerciseTypeCapabilities.supportedDataTypes` includes steps), stored as `steps` sensor samples, summed over a timed entry's window and sent as the entry's `steps` field (the wire and the phone's import already accept it); a watch or type without steps sends none. Kotlin by the lead. | `watch_sensor_summaries.dart`; `watch_sensor_contract.json` kinds; `WearWorkout.kt` |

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
| S-34001 | the Start screen pumped with a catalog and a routine | Nutrition appears before Sync; the missing-routine sentence disappears when a frame arrives | the order and the clearing rule are Wear's own |
| S-34002 | the menu pumped | a divider separates the exercises from End and Discard; the rest screen shows `Rest` | neither exists |
| S-34003 | the picker over a ladder holding the exercise | that exercise is not offered; choosing the session's own row jumps without adding a slot | a pick adds a duplicate slot |
| S-34004 | the metric stepping for weight and duration | the fine step is 1 kg or 1 s and a plain click steps 2.5 kg or 5 s (the shared stepping contract's values) | there is no fine step |
| S-34005 | a rotary detent over a field | one selection tick per detent | the rotary plays no tick per detent today |
| S-34006 | the food portion buttons | labelled `Less` and `More` | they read `Less food` and `More food` |
| S-34007 | the new-record banner on accents of luminance 0.10 to 0.18 | the label colour is black as on Apple | the colour follows the accent's label colour |
| S-34008 | the pager with `disableAnimations` true and false | fades in the first case, slides in the second | it always slides |
| S-34009 | a timed entry logged with step samples in its window | the entry carries `steps` (the window total); with no samples, no `steps` | steps are never recorded |
| S-34010 | the Kotlin text (source guards) | `WearWorkout.kt` requests the step data type only when the exercise type supports it and forwards it on the existing sample channel | there is no steps stream |
| S-34011 | the Start screen's 'Search on phone' hint, the back-while-storing guard and the Wear spoken sentences | unchanged | they guard the Wear-only keeps: pass before and after by design |
| S-34012 | the shared contracts `watch_logging_contract.json` and `watch_sensor_contract.json` | unchanged and still read by both stacks | they guard the contracts: pass before and after by design |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| A | `crew-builder-watch` | `lib/watch/start/watch_start_screen.dart`, `lib/watch/logging/watch_menu_screen.dart`, `lib/watch/logging/watch_rest_screen.dart`, `lib/watch/app/wear_app.dart`, tests | serial; exact code in the brief |
| B | `crew-builder-watch` | `lib/watch/start/watch_exercise_picker.dart` and its state, tests | after A |
| C | `crew-builder-watch` | `lib/watch/logging/watch_metric_stepping.dart`, `watch_logging_screen.dart`, `watch_logging_pager.dart`, `lib/watch/widgets/*`, `lib/watch/nutrition/watch_nutrition_screen.dart`, tests | after B |
| D | `crew-builder-watch` and the lead | `lib/watch/sensors/*`, `lib/watch/session/watch_sensor_summaries.dart`, `android/app/src/wear/kotlin/.../WearWorkout.kt` | after C; Kotlin by the lead |
| P | `crew-docs-keeper` | docs, plan evidence | after each group's mutation pass |

## Docs delta

Stale-term sweep: each group's keeper pass greps its own words (`Less food`, `More food`, `slides`, the Start order) in `docs/wear_os_app*.md` and adds MODIFIED rows with exact Old markers before that group's build.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 58. (owner) on a real Wear watch: the small ones | S-34001 (owner check) |

## Progress

- [ ] Group A built
- [ ] Group B built
- [ ] Group C built
- [ ] Group D built
- [ ] Docs, review, full suite, commits per group
- [ ] Owner check 58

## Assumption Log

- A-1: Every item is small by itself; they are grouped only so the series has four reviewable PRs and the owner can strike an item. Group D is the only one with native work.
- A-2: Apple's order and wording are read from `WatchStartView.swift` and `WatchMenuView.swift` by the builder, because the scouts quoted lines but not whole orders; each group's brief carries the exact current order.
- A-3: S-34001..S-34012 and D-34001..D-34004 are unused (grep 2026-11-27).
