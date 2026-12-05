# Review: plan 331
Verdict: CHANGES REQUESTED
Counts: blocker 0 · major 1 · minor 3 · tests: not run (brief forbids; brief states targeted and full suites pass, mutation pass 22 killed)
Diff vs Predicted Files: conforms — every predicted file changed; `lib/watch/wear_main.dart` (P1 scope) is unchanged because D-33105's closure shape needs no wiring change; D-33105's `watch_session_engine.dart`, `wear_sensor_source.dart`, `watch_sensor_recording.dart` and the two adapted guards are outside the phase table but inside the decisions; `test/day_key_repair_test.dart` ignored (owner's, per brief).

## Findings

1. [Major] lib/watch/sensors/watch_platform_workout.dart:498 — the stored-session read `await storedSession()` is unguarded. Before this change recovery could not throw (`WearPlatformWorkoutStore.end` and `inProgressActivityTypes` both swallow, wear_sensor_source.dart:232-251), so `_boot`'s restore always ran; now a throwing `peekStoredSession` (a Hive read failure) escapes `recoverInProgress`, lands in `_boot`'s single catch (wear_app.dart:299-317) and skips `engine.restore()` plus every later boot step — the user reopens after a kill to an app with no restored session, paths, nutrition or preferences, and the stranded workout left open with a counting chip. Apple's unguarded read is contained by its engine-refresh caller; Dart's aborts the whole boot. Fix: wrap the read in `on Object` → null, so a failed read is "no stored session" → fallback end → boot proceeds; every scenario keeps its answer. Guard: a `recoverInProgress` test whose `storedSession` closure throws, expecting `['running']` returned and `ended` non-empty.
2. [Minor] lib/watch/app/wear_app.dart:378-403 with watch_platform_workout.dart:490 — if `engine.restore()` throws or otherwise yields no session while recovery adopted (boot's `finally` still runs `_syncTicker`), the adopted workout is held with nobody to end it this process: `_syncSensors` only stops sensors it started (`_sensedSession` is still null), so the chip and exercise run with no session on screen until the user starts one (a mismatched `start` ends it first) or relaunches (which re-adopts while the row is active). Apple discards the adopted workout when restore finishes with no session (`state_management/watch_sensors.md`, S-15004 reference). Reachable only through a failed restore, and self-healing; record as a known Wear deviation or end the adopted workout when `_ready` rises with no active session. Not proven reachable through any message path: the transport starts only after restore, so the store cannot change between the peek and the restore, and `restore()` picks the newest row by sequence — the same row `peekStoredSession` returned, so adopted and restored ids coincide.
3. [Minor] android/app/src/wear/kotlin/dev/sasha/omnitrain/WearWorkout.kt:237-241 (adopt body) — a second `adopt` overwrites `updates` without `clearUpdates()` first, leaking the first energy callback (it is never cleared; `end` clears only the last). Unreachable through the channel (Dart's once-per-open-workout guard admits one adopt per process), so no behaviour change today; a `clearUpdates()` before registering would make adopt idempotent as source text. Guarded as text only until the Windows build (A-3).
4. [Minor] docs/plans/2026-11-27-331-wear-continue-on-kill-plan.md (Docs delta table) — the keeper's two MODIFIED doc edits (the plan-300 launch sentence rewrite and the chip stopwatch sentence rewrite in `docs/wear_os_app_sensors.md`) are applied but absent from the table; the plan's own sweep note promised "a MODIFIED row is added by the keeper with its exact Old marker". Add the two rows so the table matches the evidence file.

## Question 1 — Dart recover/start/end vs Apple recover (watch_platform_workout.dart 439-531 vs WatchPlatformWorkout.swift 536-607)
No difference a user would notice on the happy paths. Once-per-open-workout guard matches (`_running != null` early return ↔ `guard platform.running == nil`, S-16801). The "nothing stranded" early return is outcome-equivalent and strictly safer (it also skips the stored read; S-33103e pins it). Adoption is active-only and non-nil-only, matching `stillActive, let stored`. Fallback order matches (adopt attempt, then end every stranded type). A throwing native call reads as refused (`on Object` → false, wear_sensor_source.dart:261-269) and the stranded exercise is ended — tested (S-33101c). The one notice-worthy difference is finding 1; the fallback's no-save-on-active-session difference from Apple's `saving: stillActive` is the ratified A-2 deviation.

## Question 2 — Shell order (wear_app.dart _boot → restore → _syncSensors)
No reachable path leaves an adopted workout open, except the restore-failure edge of finding 2. Between the recovery and restore the store cannot change (transport starts after `_syncTicker`; `pruneSettledSessions` cannot settle or complete the active newest row), so the restored session is always the adopted one; `start` then adopts (no begin/end), and any later end flows through `sensors.stop` → `platform.end`. A restored-but-completed session never reaches `start` (no adoption possible then either). Named path: finding 2 only.

## Question 3 — Kotlin as text
Would compile: `call.argument<String>` / `call.argument<Number>("startedAtMillis")?.toLong()` handle the codec's Integer-or-Long int; `ExerciseInfo.exerciseType` is the property form of `getExerciseType()` alongside the already-used `exerciseTrackedStatus`; the listener body needs no `return@addListener`; `Long` arithmetic with `coerceAtLeast(0L)` and the `intent?.getLongExtra(...) ?: -1L` shape are well-formed; the default-argument `startService(startedAtMillis: Long? = null)` keeps `start()`'s no-arg call valid and new workouts byte-identical (elapsed 0 → `chipStart == elapsedRealtime()`). The adopt path never ends or begins an exercise (no `endExerciseAsync`/`startExerciseAsync`/config) — pinned by the S-33106 body guard. The later `end` clears the adopt-registered callback (both `end` paths call `clearUpdates`). Double adopt leaks one callback — finding 3, unreachable as wired.

## Question 4 — Tests
At strength. Every scenario group has a test that would fail without its change: S-33101d fails on `continuing.ended` (recovery without the closure ends the stranded exercise) and S-33108 fails on `indexOf` without the change. No test that cannot fail: "S-33104 a recovery after a normal start asks nothing" kills a guard-removal mutant because the begun exercise is still in progress and the fallback would end it; the second-start test (S-33105d) kills the adopted-id-clearing mutation the brief names. The channel refusals cover true/false/null/throw/missing-handler. The Kotlin guards check whole collapsed statements, not single tokens.

## Question 5 — Docs
True to the code. Every quoted scenario id and test name in `docs/wear_os_app_sensors.md` (S-33101a/b/c, S-33102, S-33103, S-33104, S-33105a, S-33106 both quotes), `docs/wear_os_app_verification.md` and check 47 exists in `test/wear_continue_on_kill_test.dart` (checked each by reading the file). The rewritten launch sentence and the chip sentence state the adopted case and the fallback correctly; the chip's elapsed-realtime wording is corrected by the adopted-case sentence in the same paragraph. No doc sentence outside `docs/plans/` still says the Wear wrist ends every stranded workout at launch (grep over docs; `state_management/watch_sensors.md:385-415` is the Apple-side rule, correct as written). Check 47's "Health shows one workout" is an owner claim and marked as such.

## Docs delta
- docs/wear_os_app_parity_checks.md ADDED 47 -> applied
- docs/wear_os_app_verification.md ADDED test bullet -> applied
- docs/wear_os_app_sensors.md ADDED section `## A workout survives the app being killed (plan 331)` -> applied
- Unnamed applied edits (finding 4): sensors plan-300 launch sentence rewrite -> applied; sensors chip stopwatch sentence rewrite -> applied

## Assumption Log rulings
- A-1 ratify — native adopt answers false when nothing is in progress, so a false assumption degrades to today's behaviour; owner check 47 proves it on a real watch.
- A-2 ratify — documented deviation (D-33105): Wear's `end()` has no saving flag; the fallback discards where Apple saves, the same outcome as today.
- A-3 ratify — the Mac has no SDK; the source guards are the only protection until the Windows build (finding 3 stays source-level until then).
- A-4 ratify — the grep predates the build; the ids are now used by the new test file and docs.

## Scenario coverage
S-33101a -> test/wear_continue_on_kill_test.dart · S-33101a the platform holds the workout for its session
S-33101b -> test/wear_continue_on_kill_test.dart · S-33101b the session sensors adopt without a second exercise
S-33101c -> test/wear_continue_on_kill_test.dart · the five S-33101c channel tests (true, false, null, thrown, missing half)
S-33101d -> test/wear_continue_on_kill_test.dart · S-33101d the shell adopts the workout at launch
S-33102 -> test/wear_continue_on_kill_test.dart · S-33102 (refused, no-continuation, thrown)
S-33103 -> test/wear_continue_on_kill_test.dart · S-33103 (completed, abandoned, absent) + S-33103e nothing stranded
S-33104 -> test/wear_continue_on_kill_test.dart · S-33104 (second recovery, recovery after a normal start)
S-33105 -> test/wear_continue_on_kill_test.dart · S-33105a/d/b/c
S-33106 -> test/wear_continue_on_kill_test.dart · the four S-33106 source guards
S-33107 -> test/wear_continue_on_kill_test.dart · S-33107 (empty store, newest row, restores nothing)
S-33108 -> test/wear_continue_on_kill_test.dart · S-33108 the boot recovers the workout before the engine restores

## Resolution (lead, 2026-11-28)

Finding 1 (Major) applied: a stored session that cannot be read counts as "no stored session" (`recoverInProgress` catches it), pinned by S-33109, which fails without the catch. Finding 4 applied: the two MODIFIED rows were added to the Docs delta. Findings 2 and 3 recorded as known limits (A-6), not fixed: both are unreachable as wired or self-healing. Re-verified: `flutter test` 10250 passed (4 skipped), `flutter analyze` 174 issues (baseline), mutation pass 22 mutants all killed (one equivalent: `end()` clearing the adopted id).
