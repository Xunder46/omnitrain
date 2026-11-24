# Review: plan 319

Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 0 · tests: not run by the reviewer (the brief forbids it); the lead's numbers from the evidence file stand: full suite 9689 passed, 4 skipped, 6 failed (the known `test/day_key_repair_test.dart` S-26402..S-26407), analyze 174 issues, 0 errors (baseline).

Diff vs Predicted Files: conforms — `git status` and `git diff --stat` over the working tree show exactly the 22 files the brief lists (10 lib/android production files, 3 docs, 9 test files), nothing outside; the only other entries are the plan, its evidence and this review file.

## Findings

None. The five brief questions were checked against the code and the tests; each closes clean (answers below).

## The brief's five questions

1. **`WearWorkout.kt` answers exactly once on every path.** `begin`: the early return (`name == null || !holdsBodySensors()`) answers `result.success(null)` once and returns; a synchronous `getCapabilitiesAsync()` throw falls to `start(type, calories = false, result)`, which answers once; the capabilities listener runs `start` once, which answers once. `start`: the `catch` answers `result.success(false)` and returns before the listener is registered; the future listener answers `result.success(started)` once. No path answers twice; the only unanswered path is a Health Services future that never completes, which is platform behaviour, outside the code's paths, and covered by A-2/owner check 36. The source guard `test/wear_workout_native_test.dart` S-31905 pins all three answers and asserts `start` contains no other `result.success(null)`.
2. **`_locationAnswered = true` before the ask is not a regression.** Before the change, a throwing `_source.locationPermission()` propagated out of `start` unchanged (no catch in the recorder); after, it propagates out of `_startLocationIfNeeded` through `start`/`sessionChanged` to the same caller. The shell's `_inSensorLane` (`wear_app.dart`) catches every step error and only `debugPrint`s ("A failure is reported and never thrown"). The one new consequence — the latch stays set, so the session never re-asks — matches the pre-change net behaviour, where no re-ask mechanism existed at all; `stop` and the next `start` reset the latch, and S-31915 (d)/(f)/(g) pin that.
3. **No path where a summary shows another session's refusal or failure.** (a) A new session while a summary is up: `WatchWorkoutSummaryState.note` clears `_pending` when a different session id becomes active (`watch_workout_summary.dart`: `if (held != null && held.sessionId != session.sessionId) _pending = null;`), and the shell re-notes on every build, so the stale-note window is one frame (the note is read at display time by D-31907, so it can vanish a frame before the summary does — cosmetic, by design). (b) A phone-ended session owes no summary at all (`if (_engine.endedByPhone(session)) return;`). (c) A restored session at launch owes none (`_activeSeenId` is null at launch, the completed branch returns early). A stale `heartRateAccess` cannot leak: every `start` nulls and re-answers it (S-31901/S-31902); `openFailed` is reset at every `start` (S-31904).
4. **No test that cannot fail.** Every new test asserts on values the code under test writes (the getters, the source's ask/subscription counters, finders on the exact copy strings and keys). The one guarded assertion the brief flags — `test/wear_sensor_notices_summary_test.dart`, S-31912 at 227/192: `if (tester.any(noteAfter)) { expect(doneRect.top, greaterThanOrEqualTo(...)); }` — skips only when scrolling Done into view has taken the note off-screen; the same note-above-Done order is asserted unconditionally at 800x600, where a note-below-Done mutant still fails, and the note's presence is asserted before the scroll at every size. Not skippable into a false pass.
5. **Docs claim no more than the code does.** Every test name/group/sentence quoted in `docs/wear_os_app_sensors.md` was found in the named file this run. The one candidate imprecision — "`null` when nothing was asked because the body-sensor permission is not held" omits `begin`'s `name == null` early return — is unreachable from Dart: `WatchActivityTypes.wearFor` (`watch_platform_workout.dart`) never returns null (it falls back to `generic.wear`). The old markers are gone from the live docs (grep for the three stale phrases hits only `docs/plans/` and an unrelated sentence in `docs/watch-app-setup-and-qa.md`).

## Assumption Log rulings

- A-1 (Wear words are the lead's, owner-changeable): ratify — one constants file, pinned by S-31908.
- A-2 (no Kotlin harness; source guard + owner check 36): ratify — the guard exists and is specific.
- A-3 (early return stays `null`; the two causes never overlap on Wear): ratify — the Dart store returns before the channel call when the heart-rate permission is not granted (`wear_sensor_source.dart` `begin`), and the access-wins arm is still tested (S-31909).
- A-4 (`sessionChanged` gap found while seeding): ratify — built and tested (S-31914..S-31916).
- A-5 (scope budget): ratify — the diff matches the predicted files and unit split.
- A-6 (owner check number 36): ratify — check 36 is in `docs/wear_os_app.md`.
- A-7 (ids unused before): not re-checked (the brief forbids re-deriving); the ids are used consistently in tests and docs now.

## Docs delta

- `docs/wear_os_app.md` MODIFIED (summary note sentence) -> applied
- `docs/wear_os_app.md` ADDED (check 36) -> applied
- `docs/wear_os_app_sensors.md` MODIFIED (header/summary say so) -> applied
- `docs/wear_os_app_sensors.md` MODIFIED (`WearWorkout.begin` answers whether the exercise started) -> applied
- `docs/wear_os_app_sensors.md` MODIFIED (a lift-first session subscribes on reaching distance) -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_sensor_access_test.dart` -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_location_reask_test.dart` -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_location_reask_shell_test.dart` -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_sensor_notices_state_test.dart` -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_sensor_notices_screen_test.dart` -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_sensor_notices_summary_test.dart` -> applied

Doc edits the table does not name: `docs/wear_os_app_sensors.md` also gains the two sections "A silent sensor says why (plan 319)" and "Location when the user reaches a run (plan 319d)" plus a closing "Verified by ..." paragraph — all named tests exist and the sentences match the code checked above. No allowlist entry was added and no ratchet moved (`test/helpers/ui_standards_allowlist.dart` is untouched); the new `Text`s use the theme's `bodySmall` with no colour literals.

## Scenario coverage

S-31901 -> `test/wear_sensor_access_test.dart` · group "S-31901 the recorder keeps the permission answers" (4 cases) + "a start on a lift forgets the location answer of the last session"
S-31902 -> `test/wear_sensor_access_test.dart` · group "S-31902 stop clears location, keeps heart rate"
S-31903 -> `test/wear_platform_workout_store_test.dart` · "S-31903 lastBeginFailed remembers only a real failure" + "S-31903 a begin that ends early clears the last failure"
S-31904 -> `test/wear_sensor_access_test.dart` · group "S-31904 the platform workout remembers a failed start" + "a start that throws leaves no stale failure" + "WatchSessionSensors reports the workout failure"
S-31905 -> `test/wear_workout_native_test.dart` · "S-31905 the native begin answers tell the Dart half what happened" (source guard; real proof owner check 36)
S-31906 -> `test/wear_sensor_notices_state_test.dart` · group "S-31906" (8 cases)
S-31907 -> `test/wear_sensor_notices_state_test.dart` · "S-31907 the line follows the exercise on screen"
S-31908 -> `test/wear_sensor_access_test.dart` · "S-31908 the notice words"
S-31909 -> `test/wear_workout_summary_state_test.dart` · "S-31909 the missing-heart-rate line"
S-31910 -> `test/wear_workout_summary_state_test.dart` · "S-31910 the state's pendingNote"
S-31911 -> `test/wear_sensor_notices_screen_test.dart` · 13 `testWidgets` (800/227/192 x four causes + the lift case)
S-31912 -> `test/wear_sensor_notices_summary_test.dart` · 6 `testWidgets` (note/no-note x three sizes)
S-31913 -> `test/wear_sensor_notices_summary_test.dart` · 6 shell tests (refused/granted+beat/failed/fine, header line, no header line)
S-31914 -> `test/wear_location_reask_test.dart` · "S-31914 starting on a lift asks nothing; reaching the run asks once and a fix is stored"
S-31915 -> `test/wear_location_reask_test.dart` · arms (a)-(g)
S-31916 -> `test/wear_location_reask_shell_test.dart` · 5 `testWidgets` (jump, granted, run-first, D09, D12)

## Assumption Log rulings

## Scenario coverage
