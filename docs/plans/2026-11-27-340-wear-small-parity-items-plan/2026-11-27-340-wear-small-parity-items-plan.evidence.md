# Evidence — plan 340, the small parity items

## Group A (A1 and A2) — built and verified 2026-11-29, base `1900babc`

Facts from the lead's build:

- **Start screen (D-34005).** One scrolling list on every screen size, in
  Apple's order: the modality grid, the planned button, the routines (or the
  empty sentence), the missing-routine sentence, `Nutrition`, a divider and
  `Sync` (or the `Syncing` row; both only when the watch offers Sync), the
  status line, the phone-problem line, the entries-waiting line, the Health
  line, `Diagnostics` (debug and profile builds), then Wear's own
  `Search on phone` hint last. Nothing is pinned under the list. Held by
  `test/wear_start_order_test.dart` (`S-34001 the order, roomy: everything
  on, one list, nothing pinned under it`, `S-34001 the order, compact: the
  same order in content space`, `S-34001 compact, no Sync offer: the divider
  and Sync are out, Nutrition stays`); the older layout tests
  `test/wear_start_screen_compact_test.dart` (S-29604..S-29606) and
  `test/wear_start_connection_screen_test.dart` (S-32205) were adapted to
  one lazy list.
- **The missing-routine sentence clears on arrival (D-34006).**
  `WatchStartScreen.revision` changes clear it; the shell bumps one counter
  after every frame the orchestrator received. Held by
  `test/wear_start_order_test.dart` (`S-34013 the notice clears on an
  arrival, in either direction`) and, through the shell,
  `test/wear_start_restore_shell_test.dart` (`S-34013 a frame from the
  phone clears the missing-routine sentence, through the shell`).
- **Restore (D-34006).** While the watch restores what it holds it shows
  the Start screen at once (no spinner) and ignores taps until the restore
  ends. Held by `test/wear_start_restore_shell_test.dart` (`S-34014 a held
  restore paints the Start screen, ignores a tap, then the same tap opens
  the picker`).
- **Menu and rest wording (D-34007).** The session menu has a divider
  between the exercise rows and `Add Exercise`
  (`test/wear_menu_screen_test.dart`: `S-34002 a divider sits between the
  exercise rows and Add Exercise`). The rest screen shows a small `Rest`
  caption above the effort name, also in the always-on look, in the muted
  colour (`test/wear_ambient_screen_test.dart`: `S-34002 the rest screen
  shows the Rest caption above the effort name`, `S-34002 the Rest caption
  stays in the always-on look`, `S-34002 the caption colour is the muted
  one when not dimmed`). The Add Exercise list, when empty, says
  `No exercises yet. Sync with your phone.`; the Start picker keeps
  `No exercises yet. Search on the phone and send one over.`
  (`test/wear_menu_screen_test.dart`: `S-34015 the Add list, empty, says to
  sync with the phone`). The End Session (Finish) and Discard Session
  questions list the action button above `Cancel`
  (`test/wear_menu_screen_test.dart`: `S-34016 the Finish question lists
  Finish above Cancel`, `S-34016 the Discard question lists Discard above
  Cancel`). The menu's opener stays Wear's own bottom `Menu` button, not
  Apple's top list icon (Wear-only, kept: a round screen with the clock in
  the corner).

(The lead appends the observed counts and mutants here.)

## Group B — built and verified 2026-11-29, base `d5d02f70`

Facts from the lead's build (D-34008, D-34002):

- **What the user sees.** When the exercise picker opens over a workout
  that already holds exercises, its first rows are those exercises in the
  workout's order, one row per slot, in the primary (filled) button style; a
  tap on one moves the workout to that exercise and adds nothing, and hands
  the session back like any pick. Below them is the usual A-to-Z list
  without the exercises the workout already holds (grouped Recommended /
  Other as before). The menu's Add Exercise list is unchanged: it offers the
  whole list and a pick appends a slot at the end, so a superset can still
  be built. This is Apple's `WatchExercisePickerView` behaviour.
- **Where.** `WatchSessionStartPaths.inSessionRows`,
  `availablePickerExercises` and `selectExercise(slotId)`
  (`lib/watch/start/watch_session_start_paths.dart`), and
  `WatchExercisePickerScreen` (`lib/watch/start/watch_exercise_picker.dart`:
  the leading rows, `_select`, `keepPosition` keeping the whole list).
- **Tests.** `test/wear_picker_session_rows_test.dart`: `S-34017 the
  session's ladder is the leading rows and the list loses what the ladder
  holds`, `S-34017 no running workout: no leading rows, the whole list`,
  `S-34017 a superset keeps a row per slot`, `S-34017 selectExercise moves
  to a held slot and refuses a gone one`, `S-34003 the picker lists the
  workout's own rows first and never re-offers one`, `S-34003 a tap on the
  workout's own row moves to it and adds nothing`, `S-34003 a tap on an
  available row still appends and follows`, `S-34003 a ladder holding the
  whole list still shows its own rows, not the empty-list sentence`,
  `S-34003 two taps on the workout's own row inside one frame move once`,
  `S-34018 the Add list offers the whole list and appends at the end`.
  One older test body changed on purpose:
  `test/wear_exercise_picker_order_test.dart` (the compact-list order test
  that read Charlie after Bravo: the ladder's own Charlie now leads and the
  A-to-Z list no longer offers it again).

(The lead appends the observed counts and mutants here.)

## Group C — built and verified 2026-11-29, base `26ee206f`

Facts from the lead's build (D-34003):

- **The fine step.** On the Apple watch one Crown click moves a weight by
  1 kg or 1 lb and a duration by 1 s, while the minus and plus buttons take
  the quick step (2.5 kg, 5 lb, 5 s); counts and distance keep their one
  step. The Wear drag and rotary turn now does the same:
  `WatchMetricStepping.fineStepFor`, `adjust(..., fine: true)` and the
  constants `fineKilogramsPerDetent`, `finePoundsPerDetent`,
  `fineSecondsPerDetent` (`lib/watch/logging/watch_metric_stepping.dart`),
  `WatchLoggingState.adjust(metricKey, detents, {fine})`, and `_turnField`
  in `lib/watch/logging/watch_logging_screen.dart`; the buttons keep the
  quick step. Held by `test/wear_dial_fine_step_test.dart`:
  `S-34004 the fine step is one unit of the digit`,
  `S-34004 the quick step is unchanged`,
  `S-34004 adjust takes the fine step only when asked`,
  `S-34004 a turn on the weight row moves one kilogram, the buttons move
  2.5`, `S-34004 a turn on a duration row moves one second, the buttons
  five` (the period-length row of a sports workout is the one duration row
  the wrist dials; holds and timed efforts have none).
- **The tick.** Each turn that completes a detent plays one selection click
  (`WatchHaptics.playDetent`, `SystemWatchHaptics.playDetent` = one
  `HapticFeedback.selectionClick`) on the logging rows and on the food
  portion; a turn too short for a detent plays nothing, the buttons play
  nothing. Held by `S-34005 a turn that completes a detent ticks once, half
  a detent does not`, `S-34005 the buttons do not tick`,
  `S-34005 the food portion ticks per detent too`,
  `S-34005 SystemWatchHaptics.playDetent is one selection click` (same
  file). Apple's Crown clicks come from SwiftUI's own Crown haptics.
- **The portion words.** The food portion step buttons are named `Less` and
  `More` (their tooltip and spoken name), Apple's words, where they read
  `Less food` and `More food`. Held by
  `S-34006 the portion buttons are named Less and More` (same file). The
  portion screen stays inline on Wear (a pushed screen on Apple): a
  structural choice, Wear-only keep.
- **Two items not built (D-34009), owner to confirm.** (a) The New PR
  banner's text stays Wear's black-or-white by accent where Apple's is
  always black: on the accents the wrist wears whose luminance is below
  0.18 black reads 3.0 to 4.6:1 and white 4.6 to 7:1, so matching Apple
  would lower legibility, and the design system forbids relaxing a contrast
  rule to match; the existing banner tests guard it
  (`test/wear_personal_record_banner_test.dart`). (b) The pager already
  fades instead of sliding when the system's reduce-motion flag is on
  (`S-28720 with reduced motion the new page only fades`,
  `test/wear_pager_screen_test.dart`), so the sweep's row was stale;
  nothing was changed.
- **Caveat.** Wear's tick is Flutter's selection click, an impact pattern:
  how it feels against Apple's Crown click is owner check 58, and a native
  vibration step is open if it is too faint.

(The lead appends the observed counts and mutants here.)

## Group D — built and verified 2026-11-29, base `ae0d6794`

Facts from the lead's build (D-34004, scenarios S-34009, S-34010, S-34019):

- **What the user gets.** The Wear wrist counts steps in every session the
  user allows physical activity for, as the Apple wrist does, and a timed
  effort (a run, a timed block) reaches the phone with the steps taken
  during its own window. No step total appears on the wrist's screen and no
  live frame carries it. A watch or exercise type that does not report steps
  sends none; a set, a hold and a round carry none (the wire accepts `steps`
  for `timed` only). Held by `test/wear_steps_test.dart`
  (`S-34009 a timed effort carries the step total of its own window`,
  `S-34009 no step sample inside the window sends no steps`,
  `S-34009 only a timed entry carries steps`) and
  `test/wear_steps_native_test.dart` (`S-34010 the workout asks for the step
  total (source guards)`).
- **Dart.** `WatchSensorSummaries.steps`
  (`lib/watch/session/watch_sensor_summaries.dart`) sums the platform's
  cumulative counter: the chain starts at the last count before the window
  (zero when there is none), a smaller count is a restart so the new count
  is itself the steps since, a measured zero is zero and is sent, no count
  inside the window is null, and non-finite and negative counts are ignored
  (`test/wear_steps_test.dart`, group `S-34009 the steps chain`).
  `WatchStepsSource` (`lib/watch/sensors/watch_sensor_recording.dart`) is a
  separate optional interface like `WatchEnergySource`; the recorder stores
  each count as a `steps` sample and cancels the subscription at `stop`
  (`S-34019 the recorder stores each count and stops listening at stop`,
  `S-34019 a refused or absent steps source records none`).
  `WearSensorSource` (`lib/watch/sensors/wear_sensor_source.dart`) opens the
  channel `omnitrain/wear_sensors/steps` and answers `stepsPermission`
  through `activeEnergyPermission` (one prompt, one remembered refusal)
  (`S-34019 the Wear source asks for steps through the activity permission
  and remembers one refusal`, `S-34019 the Wear source streams the numbers
  of its steps channel`). `WatchLoggingState._sensorSummary` adds `steps`
  for a timed entry (`S-34009 a timed effort carries the step total of its
  own window`).
- **Kotlin (lead-written, never compiled on the Mac, guarded as text).**
  `StepsStream.kt` (a clone of `EnergyStream.kt` on the steps channel),
  `WearWorkout.kt` (`DataType.STEPS_TOTAL` requested with the calories only
  when the physical-activity permission is held and the exercise type
  supports it; one `metricsCallback` forwards calories and steps; an
  adopted exercise reports both) and `SensorsRegistrar.kt`. One limit to
  say plainly: because steps share the calories' permission answer, a watch
  whose Health Services does not support the calorie total answers
  `unavailable` for steps too. Held by `test/wear_steps_native_test.dart`
  (the three `S-34010` source-guard groups).
- **Four older text guards updated to the new Kotlin statements**
  (`metricsCallback`, `start(type, calories, steps, result)`):
  `test/wear_calories_native_test.dart` group `S-30604 the workout carries
  calories (source guards)` and `test/wear_workout_native_test.dart` test
  `S-30009 the exercise client: permission, types, config, service`.
- **Not proven.** The Kotlin has not been compiled (no Android SDK on the
  Mac; it is built on the Windows machine) and the
  `androidx.health.services` names (`DataType.STEPS_TOTAL`,
  `getData(...)?.total`) are unchecked against the library; how Health
  Services reports steps on a real watch, and the number the phone shows
  for a run, are owner check 58.

(The lead appends the observed counts and mutants here.)

## Group A observed output (lead, 2026-11-29, base `1900babc`)

- Start/shell tests before and after: 13 files, `+191 All tests passed`. Menu/rest/picker/shell files: `+241 All tests passed` before the new tests, `+69` on the five touched files after.
- New tests: `test/wear_start_order_test.dart` (4), `test/wear_start_restore_shell_test.dart` (2), four in `test/wear_menu_screen_test.dart`, three in `test/wear_ambient_screen_test.dart`.
- Mutation pass: 20 one-line mutants over `watch_start_screen.dart`, `wear_app.dart`, the menu, rest, picker and copy files. First pass: 17 killed, 3 survived (arrival counter not bumped, revision not passed to the screen, caption text changed). Added a through-the-shell S-34013 test and a literal `Rest` assertion; all 20 killed on re-run.
- Full suite `flutter test`: `+10466 ~4: All tests passed!`. `flutter analyze`: 174 issues (the baseline; one unused import in a new test was removed). `test/ui_standards_contract_test.dart` and `test/docs_indexing_contract_test.dart`: `All tests passed`. Hive-import invariant grep: empty.
- Not seen: how the one scrolling Start list, the `Rest` caption and the action-first questions look and feel on a real Wear watch (owner check 58). The menu's top list icon (Apple) was not built (D-34007, Wear-only keep).

## Group B observed output (lead, 2026-11-29, base `d5d02f70`)

- Picker/Start/shell tests before and after: 10 files, `+151 All tests passed`. One older test body changed on purpose: `test/wear_exercise_picker_order_test.dart` S-31227 (the ladder's own Charlie now leads and is not offered again).
- New file `test/wear_picker_session_rows_test.dart`: 4 plain tests (S-34017), the screen cases S-34003 (own rows first, tap moves and adds nothing, an available tap still appends, a ladder holding the whole list at 400 and 192 dp, two taps in one frame), and S-34018 (the Add list keeps the whole list and appends): `+11 All tests passed` with the reviewer's two follow-ups.
- Mutation pass: 13 one-line mutants over `watch_session_start_paths.dart` and `watch_exercise_picker.dart`. 11 killed, 2 survive and are not observable: the `if (_adding) return;` guard in `_select` (a second tap inside one frame never reaches the handler in the widget tester; it is the same guard and field `_add` uses, held by S-28134), and the compact-branch condition `isCompact && !nothing` (with leading rows and no available rows the Column branch draws the same rows; only the hint's place differs).
- Review: APPROVE with CHANGES-level docs finding fixed (`docs/wear_os_app.md` said the in-workout rows were not built; sentences changed, file kept under the 80% band at 52,369 bytes, 59 bytes of room: it needs a split before its next edit).
- Full suite: `+10476 ~4 -1` with the one red being the docs size band after the first docs edit (fixed, `test/docs_indexing_contract_test.dart` and `test/ui_standards_contract_test.dart` `+54 All tests passed`). `flutter analyze`: 174 issues (baseline). Not seen on a real watch: the picker over a workout the phone filled (owner check 58).

## Group C observed output (lead, 2026-11-29, base `26ee206f`)

- Fifteen existing test files (stepping, logging surfaces and layout, work clock, haptics parity, banner, rest alarm and ping cap, ambient, alert timing, nutrition, screen-reader labels, water bar and wiring, shell): `+294 All tests passed` with no existing test body changed; eight `WatchHaptics` fakes gained a one-line `playDetent`.
- New file `test/wear_dial_fine_step_test.dart`: 12 tests (S-34004 fine step table, adjust, the logging screen's turn and buttons; S-34005 tick per detent, none for a half detent or a button, the food portion, `SystemWatchHaptics.playDetent` is one selection click, a refused turn plays none; S-34006 the portion labels): `+12 All tests passed`.
- Mutation pass: 18 one-line mutants (each fine-step constant and arm, `adjust`'s fine branch, the state's pass-through, `_turnField`'s `fine: true` and its tick and the tick gate, `playDetent`'s effect, the portion tick, both labels, the tick-before-check order): all killed.
- Full suite: `+10489 ~4: All tests passed!`; `flutter analyze` 174 issues (baseline); docs contract tests green.
- Not built, owner to confirm (D-34009): the banner text colour (Apple's black-only reads worse on accents below luminance 0.18) and the pager fade (already built, `S-28720`). Not seen on a real watch: how Flutter's selection click feels against Apple's Crown click (owner check 58).

## Group D observed output (lead, 2026-11-29, base `ae0d6794`)

- Dart half: ten related existing test files `+182 All tests passed` after the production change (no existing Dart test body changed). Four older Kotlin text guards were re-pointed to the new statements on purpose (`wear_calories_native_test.dart` S-30604 x3, `wear_workout_native_test.dart` S-30009).
- New: `test/wear_steps_test.dart` (10 tests: S-34009 chain, restart, zero and null, bad samples last, a timed effort through the logging state with schema validation, none outside the window, timed only; S-34019 recorder, refused or absent source, the Wear source's permission and stream) and `test/wear_steps_native_test.dart` (8 source guards, S-34010): `+18` and `+8`.
- Mutation pass: 16 Dart one-line mutants and 9 Kotlin text mutants: all killed (two Dart survivors, the NaN filter being redundant with `>= 0` and a negative sample telescoping away, were killed by a test of bad samples placed last).
- Full suite: `+10507 ~4: All tests passed!`; `flutter analyze` 174 issues (baseline); docs contract tests green.
- Not seen: the Kotlin compiling and Health Services reporting steps on a real watch (owner check 58, built on the Windows machine).
