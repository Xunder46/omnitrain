# Plan 319 — the Wear wrist says why a sensor is silent (evidence)

P8 (docs keeper), 2026-11-24, from the lead's verification.

## What the units changed

- 319a: `WatchSensorRecorder` keeps the answers (`heartRateAccess` asked at
  every start and kept after the stop, `locationAccess` asked only for a
  distance exercise and cleared at stop); `WearPlatformWorkoutStore` keeps
  `lastBeginFailed` (true only for the native `false`); the optional
  `WatchWorkoutOutcomeSource` interface; `WatchPlatformWorkout.openFailed`
  (kept after `end`, reset by the next `start`); `WatchSessionSensors`
  exposes `workoutOpenFailed`; the Kotlin `WearWorkout.begin` answers `true`
  started, `false` failed, `null` nothing asked; the four words live in
  `lib/watch/sensors/watch_sensor_notice_copy.dart`.
- 319b: `WatchLoggingState` derives `sensorNotices` (the workout failure
  first, then the refused location on a distance exercise, derived on every
  read) from the `workoutNotice` closure; the logging header draws the lines
  under the status line, every line in the roomy layout and only the first on
  a round layout under 260 dp.
- 319c: `WatchWorkoutSummary.heartRateNote` (access wins, the failed-workout
  arm, a recorded average says nothing); `WatchWorkoutSummaryState` takes the
  two closures and exposes `pendingNote` read at display time; the summary
  screen draws `note` once under the rows and above Done; the shell wires
  `workoutNotice`, the two summary closures and `note:`.
- 319d: `WatchSensorRecorder.sessionChanged` and the private
  `_startLocationIfNeeded` with the `_locationAnswered` latch; the shell's
  `_syncSensors` hands the engine's session to `WatchSessionSensors.sessionChanged`
  on the sensor lane in the branch that used to return.

## Scenarios -> tests

| Scenario | Test file | What it asserts |
|---|---|---|
| S-31901 | `test/wear_sensor_access_test.dart` | the recorder keeps both answers (`denied` on the run, `granted`, `unavailable`), a lift never asks for location, and a new start forgets the last session's answer |
| S-31902 | `test/wear_sensor_access_test.dart` | `stop` clears `locationAccess` and keeps `heartRateAccess`; the next start reads fresh answers |
| S-31903 | `test/wear_platform_workout_store_test.dart` | `lastBeginFailed` is true only for the native `false`; `null`, `true`, a `PlatformException` and a missing handler are not failures; each begin resets first |
| S-31904 | `test/wear_sensor_access_test.dart` | `openFailed` true after a failing start, kept by `end`, reset by the next start; a succeeding store and a store that cannot tell read false; a throwing start leaves no stale failure; `WatchSessionSensors` reports it |
| S-31905 | `test/wear_workout_native_test.dart` | source guards on `WearWorkout.kt`: the early return answers `result.success(null)`, the `catch` in `start` answers `false`, the future listener answers the started value, and no other `result.success(null)` remains in `start` |
| S-31906 | `test/wear_sensor_notices_state_test.dart` | the state lists `Workout didn't start` first, then `No distance, location permission is off` for a refused location on a distance exercise; granted, unavailable and null say nothing; a lift has no line; a refused heart rate says nothing in the header; the default closure never speaks |
| S-31907 | `test/wear_sensor_notices_state_test.dart` | the jump lift -> run -> lift removes and restores the distance line |
| S-31908 | `test/wear_sensor_access_test.dart` | the four `WatchSensorNoticeCopy` constants carry the exact words |
| S-31909 | `test/wear_workout_summary_state_test.dart` | `heartRateNote`: access-off with no average -> `noHeartRate`; workout failed with no average -> `noHeartRateNoWorkout`; both -> the permission wins; an average or neither -> null |
| S-31910 | `test/wear_workout_summary_state_test.dart` | `pendingNote`: null with nothing pending, read NOW from the closures (a flipped closure changes the next read), null after `dismissPending` |
| S-31911 | `test/wear_sensor_notices_screen_test.dart` | the header at 800x600, 227 and 192 dp: the line found once inside the view under the name, both causes in workout-then-distance order in the roomy layout with the compact layouts keeping only the first, no cause drawing no notice, no exception |
| S-31912 | `test/wear_sensor_notices_summary_test.dart` | the note found once under the last row and above Done, Done inside the view and tappable, no note drawn when there is none |
| S-31913 | `test/wear_sensor_notices_summary_test.dart` | the shell's closures through the real surfaces: a refused heart rate shows `No heart rate, sensor permission is off`; a stored beat shows `Avg HR` and no note; granted with no beat and a failing store shows `No heart rate, the workout did not start`; a running workout with the failing store shows `Workout didn't start` in the header |
| S-31914 | `test/wear_location_reask_test.dart` | starting on a lift asks nothing; reaching the run asks once, starts measuring, stores the answer and a fix |
| S-31915 | `test/wear_location_reask_test.dart` | measuring never asks again; a refusal is asked once and never measures; lift-only changes ask never; the latch ends with the session so the next start asks again; a second start while measuring subscribes once; a new start after a refusal asks again; `stop` returns a fresh state |
| S-31916 | `test/wear_location_reask_shell_test.dart` | the shell's jump hands the engine's session to the recorder: one ask and the refusal line shown, a granted answer starts measuring, a start on the run asks at start and not again on a poke, a step after the session finished asks nothing, a step after the session was replaced asks only once |

## Mutation passes (the lead)

- 319a: 19 mutants (16 in Dart, 3 in the Kotlin source guards); 5 survived the
  builder's tests and were closed by a tests-only round; then all 19 killed.
- 319b: 7 mutants, all killed.
- 319c: 15 mutants, all killed.
- 319d: 12 mutants, 5 survived (D01, D04, D05, D09, D12: the two latch resets,
  the measuring arm and two shell guards) and were closed by two tests-only
  rounds; then all 12 killed.

- Full suite (2026-11-24, after units 319a to 319d, before the docs edits): 9689 passed, 4 skipped, 6 failed; the six are the known `test/day_key_repair_test.dart` failures (S-26402..S-26407), nothing else red
- Analyze: 174 issues, 0 errors (the baseline)

## Not verified

- The Kotlin `begin` answers on a real watch or emulator (the Kotlin side has
  no test harness; owner check 36).
- The permission prompts as the system shows them.
- A 192 dp round watch's header notice line (owner check 36).
