# Plan 331 — A Wear workout survives the app being killed: the watch reopens into the same workout instead of starting a new one (parity sweep 2, gap B)

Status: seeded 2026-11-27; built 2026-11-28 (Dart verified here; the Kotlin is guarded as source text only and is owed an Android build). Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Needs a real watch and a Kotlin edit (the Mac has no Android SDK): the lead writes the Kotlin from exact text and it is guarded as source text.

## What the sweep found

Apple's wrist recovers a workout left open by a killed process: at launch `recover` reads the stored session; when it is still active and the platform can continue, the workout is ADOPTED (one Fitness workout for one session, totals kept; `WatchPlatformWorkout.swift` 536-607, plan 140); otherwise it is ended, kept if the session was still active, discarded if not. The Wear wrist ends every stranded exercise at launch (`watch_platform_workout.dart` 452-462 `recoverInProgress`: `_store.end()` per stranded type) and the restored session then begins a NEW exercise (`wear_app.dart` 297 then `sensors.start`), so after a kill the calorie counter and the watch-face chip stopwatch restart from zero (`WorkoutService.kt` 74) and Health Services holds two exercises for one session. The Dart side already finds what is stranded (`inProgressActivityTypes`).

## What the user will see

Kill the OmniTrain app on the watch mid-run (or let the system do it), open it again: the workout carries on as one workout, the chip stopwatch keeps counting from the real start, and calories are not reset. Nothing changes when the session was already finished or discarded.

## Goal and acceptance

A restored, still-active session adopts the exercise Health Services still holds; any other case ends it exactly as today. Acceptance: S-33101..S-33106 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: Health Services really keeping an exercise alive across the app process dying and the chip keeping its start time (owner check 47).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33101 | The store interface gains `continueInProgress(String sessionId)`: it answers true when the platform still reports an in-progress exercise of the session's activity type and the service has re-attached to it (no new exercise is begun, sensors keep their stored start). `recoverInProgress` takes the stored session and runs Apple's rule: still active and continue succeeded, adopt; else end the stranded exercise as today. | `watch_platform_workout.dart` 378-390, 452-462; `WatchPlatformWorkout.swift` 536-607 |
| D-33102 | Order at launch: the recovery needs the stored session before `engine.restore()`, so the shell passes a closure that reads the newest stored session row (Apple passes `storedSession`); it runs once per open workout (a second call with a workout already held does nothing: Apple S-16801). | `wear_app.dart` 296-300; `WatchPlatformWorkout.swift` 579-607 |
| D-33103 | Kotlin (lead-written): `WearWorkout`/`WorkoutService` gain an adopt path: ask `ExerciseClient` for the current exercise, re-register the update callback and the ongoing-activity chip with the exercise's own start time, and answer true; it answers false when none is in progress or the type differs. The exercise is NOT ended on adoption. | `WearWorkout.kt` 157; `WorkoutService.kt` 71-77 |
| D-33105 | Built shape (lead, 2026-11-28): the continue call is an OPTIONAL interface `WatchWorkoutContinuation` beside `WatchWorkoutOutcomeSource` (a store without it reads as "cannot continue", so existing store fakes stay untouched); the stored session comes from a new read-only `WatchSessionEngine.peekStoredSession()` (the engine's store calls stay inside the S-004 set: it only reads); `WatchPlatformWorkout` remembers the adopted session id and the session's own `start` takes the adoption over without beginning or ending anything; the native method is `adopt` with `{activity, startedAtMillis}`. Deviation from D-33103: the chip stopwatch counts from the SESSION's start instant (epoch ms passed by Dart), not the exercise's own start time (Health Services' `ExerciseInfo` does not carry one and a start-time read needs a live update); the adopt also answers false when the in-progress exercise's TYPE differs from the stored session's type (Apple's rule: the type was fixed when the workout opened). On Wear `end()` has no saving flag: an adopted workout ends exactly like any other. | `watch_platform_workout.dart`; `WearWorkout.kt` `adopt`; `WorkoutService.kt` `chipStart` |
| D-33104 | Not in scope: keeping the route and sensor readings recorded before the kill (the route is in memory only, plan 326 D-32606), and adopting a workout of a session the wrist cannot find. |  |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: the Dart `WatchPlatformWorkout` over a fake store that records `begin`, `end`, `inProgressActivityTypes`, `continueInProgress`; sessions are plain records. Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33101 | an active stored session and a store that reports one exercise in progress and continues it | no `end` and no second `begin`; the workout is held as running for that session | the recovery ends every stranded exercise |
| S-33102 | the same with a store whose `continueInProgress` answers false | the stranded exercise is ended and the session starts a new one, as today | adoption does not exist, so this guards the fallback only: it passes before and after by design |
| S-33103 | a stored session that is completed, abandoned, or absent | the stranded exercise is ended, never adopted | the rule is unconditional today |
| S-33104 | recovery called twice with a workout already held | the second call changes nothing (no second `end`, no second adoption) | there is no once-per-workout guard |
| S-33105 | an adopted workout, then the session completes | the exercise ends once, saved; and an abandoned end discards it | the adopted workout is unknown to the lifecycle |
| S-33107 | `WatchSessionEngine.peekStoredSession` over a store with an older active row and a newer completed row of one session, and over an empty store | the newest row by sequence, null when empty, and the engine is NOT restored (no session, no observations in memory) | the launch has no way to read the stored session before `restore()` |
| S-33108 | a source guard on `wear_app.dart` `_boot` | the whole recovery statement passes `storedSession: widget.engine.peekStoredSession` and comes before `await widget.engine.restore();` | recovery runs without the stored session, so it can never continue |
| S-33109 | `recoverInProgress` whose `storedSession` closure throws, with a continuing store and a stranded exercise | the stranded exercise is ended, the call returns the ended types and does not throw | an unread stored session would abort the launch before the engine restores |
| S-33106 | the Kotlin text (source guards) | `WearWorkout.kt` contains the whole adopt statements and does not call `endExerciseAsync` on the adopt path; `WorkoutService.kt` seeds the chip from the exercise's start time | the Kotlin has no adopt path |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `lib/watch/sensors/watch_platform_workout.dart`, `lib/watch/app/wear_app.dart`, `lib/watch/wear_main.dart`, new `test/wear_continue_on_kill_test.dart`; exact code in the brief | serial |
| P1b | lead | `android/app/src/wear/kotlin/dev/sasha/omnitrain/WearWorkout.kt`, `WorkoutService.kt` (the builders may not write `android/`), plus the source guard test | after P1 |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "recoverInProgress\|ends it" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the Wear sensors doc says recovery ends the workout; the keeper reads `docs/wear_os_app_sensors.md` and rewrites that sentence (a MODIFIED row is added by the keeper with its exact Old marker before the build).

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 47. (owner) on a real Wear watch: kill | S-33101 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | test/wear_continue_on_kill_test.dart | S-33101 |
| `docs/wear_os_app_sensors.md` | MODIFIED | a service started again for a recovered workout restarts its stopwatch at zero | a service started again for a workout the launch adopted seeds its stopwatch | S-33106 |
| `docs/wear_os_app_sensors.md` | MODIFIED | still running and ends it, before the restored session | only when the stored session is not active or the exercise cannot be continued | S-33102 |
| `docs/wear_os_app_sensors.md` | ADDED | - | ## A workout survives the app being killed | S-33101 |

## Progress

- [x] P1 Dart recovery and wiring (builder)
- [x] P1b Kotlin adopt path (lead); tests and source guards (builder run)
- [ ] P2 docs, review, full suite, commits
- [ ] Owner check 47: start a run, force-stop the app from the watch's app list, reopen: one workout, the chip and calories keep counting

## Assumption Log

- A-1: The claim that Health Services keeps an exercise alive after the app process dies is read from its documentation, not run; if it does not, the adopt path answers false and everything stays as today.
- A-2: Apple 'keeps it up to now' for a stored session still active whose workout cannot be continued: Wear ends it (the same outcome as today for a failed continue).
- A-3: This is Kotlin work the Mac cannot compile: guarded as source text, built and run on Windows later (the owner said not pressing).
- A-4: S-33101..S-33106 and D-33101..D-33104 are unused (grep 2026-11-27).
- A-5 (review, 2026-11-28): a stored session that cannot be read counts as "no stored session" (the stranded exercise is ended, the boot goes on); S-33109 pins it.
- A-6: known limits, recorded not fixed. (a) A second native `adopt` would overwrite the energy callback without clearing the first; Dart's once-per-open-workout guard admits one adopt per process, so it is unreachable as wired. (b) If `engine.restore()` fails after an adoption, the adopted workout stays open until the user starts a session or relaunches (Apple discards it when restore ends with no session); reachable only through a failed restore and self-healing.
