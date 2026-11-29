# Plan 336a evidence

Status: built (336a P1 Dart, P1b Kotlin, P1c tests) and the docs pass written (P2, 2026-11-28). The lead appends the pass counts below; this file records what changed and the commands that verify it, from the plan's own facts.

## What changed

With the wrist down during a rest nothing ticks the rest screen, so the rest ping no longer depends on it. While a workout runs, the shell (`WearAppState`, from `_syncTicker`, the once-a-second `_refresh`, and `dispose`) keeps a native scheduler in step with the running rest (`WatchRestAlarm`, `lib/watch/logging/watch_rest_alarm.dart`). The plan comes from `WatchLoggingState.restAlarmPlan()`: the running rest's row, its effective start `startedAt + accumulatedPauseMs` in epoch ms, and the phone's Rest Ping interval; null when no rest runs, the rest is paused, or the interval is Off. The channel is `omnitrain/wear_rest` (`arm`, `disarm`, `fires`; `WearRestAlarmChannel`), answered by the Wear build's Kotlin (`WearRestChannel.kt` → `RestPingScheduler.kt`).

The native `RestPingScheduler` (a Kotlin object) vibrates at each multiple of the interval — seven 25 ms pulses 100 ms apart at amplitude 90, the on-screen ping's pattern, with notification usage attributes — holding a partial wake lock (no cap; released on disarm, on a new arming and when the workout service stops) so a timer fires with the screen off. It arms only while `WorkoutService.running` (the foreground workout service); `WorkoutService.onDestroy` cancels it. A late wake pings once for the multiple the rest has reached and never for the skipped ones; an early wake waits.

No double ping: while the native half holds the plan (`WatchRestAlarm.isArmed`) the rest screen's tick advances the ping rule but plays no tap and writes no `rest_ping` line (`WatchRestScreen.pingArmed`); with the native half missing, answering false (no workout service, permission refused) or disarmed, the screen pings as before. A plan the native half did not accept is asked again at most 5 more times, 2 s apart (the service may not be up yet after a relaunch adopts the workout), then the screen's own ping stays.

The diagnostics log keeps both paths: the native fires (boundary and how late, in ms) are read back by `fires` before every re-arm or disarm and when the app resumes, and written as `rest_ping` lines with detail `boundary=Ns late=Xms path=native` (`WatchLoggingState.noteNativeRestPing`); the screen's own lines have no `path` word.

Manifest: `VIBRATE` and `WAKE_LOCK`. Not verified on a real watch; the Kotlin cannot be compiled on the Mac, so it is guarded as source text (`test/wear_rest_alarm_native_test.dart`) and built on the Windows machine later. 336b (ambient mode, the dimmed minutes, the countdown-end taps through the same scheduler) is not built.

- `lib/watch/logging/watch_rest_alarm.dart` — the alarm: `sync`, `collect`, `isArmed`, the retry cap of 5 at 2 s
- `lib/watch/logging/watch_logging_state.dart` — `restAlarmPlan()` and `noteNativeRestPing`
- `lib/watch/logging/watch_rest_screen.dart` — `pingArmed`, the silent tick while armed
- `lib/watch/app/wear_app.dart` — the shell syncing the alarm from `_syncTicker`, `_refresh` and `dispose`, collecting on resume
- `lib/watch/wear_main.dart` — `restAlarm: const WearRestAlarmChannel()`
- `android/app/src/wear/kotlin/dev/sasha/omnitrain/RestPingScheduler.kt` — the native scheduler (new)
- `android/app/src/wear/kotlin/dev/sasha/omnitrain/WearRestChannel.kt` — the channel answers (new)
- `android/app/src/wear/kotlin/dev/sasha/omnitrain/WorkoutService.kt` — `running` and `onDestroy` cancelling the scheduler
- `android/app/src/wear/kotlin/dev/sasha/omnitrain/SensorsRegistrar.kt` — the channel registered
- `android/app/src/wear/AndroidManifest.xml` — `VIBRATE`, `WAKE_LOCK`
- `test/wear_rest_alarm_test.dart` — S-33601, S-33602, S-33603, S-33611, S-33607, S-33608, S-33609, S-33610
- `test/wear_rest_alarm_native_test.dart` — S-33604, source guards on the Kotlin and the manifest

## Docs pass (P2)

- `docs/wear_os_app_sensors.md` — new section `## The rest ping with the wrist down (plan 336)`, after the plan 339 section
- `docs/wear_os_app_verification.md` — a bullet for `test/wear_rest_alarm_test.dart` (mentioning `test/wear_rest_alarm_native_test.dart`) near the plan 339 bullet
- `docs/wear_os_app_parity_checks.md` — owner check 53 added between check 52 and check 55

## Commands (for the lead to append the observed counts)

- `flutter test test/wear_rest_alarm_test.dart test/wear_rest_alarm_native_test.dart`
- `flutter analyze`

## Observed results (lead, to append)

- `flutter test test/wear_rest_alarm_test.dart test/wear_rest_alarm_native_test.dart`: 28 + 10 tests, all passed.
- Full suite (`flutter test`, 900 s cap): `+10329 ~4: All tests passed!` (before the plan: +10291 ~4).
- `flutter analyze`: 174 issues, 0 errors (the baseline); `flutter test test/ui_standards_contract_test.dart test/docs_indexing_contract_test.dart` with the two new files: +92 passed; the invariant grep for `hive_workout_repository` is clean.
- Lead's mutation pass: 47 mutants (27 Dart, 20 Kotlin source). All killed except two equivalent ones: D19 (`!isResting` in `restAlarmPlan` is implied by the rest row's own state, because every end of a session stops the rest timer) and D21 (`!owed || pingArmed()` is the same behaviour as the two separate returns, since the rule has already advanced). D05 (retry ignores an ask in flight) and D06 (retries not reset for a new plan) survived the first round and were killed after two test fixes; D27 (the screen skips the rule while armed) was added and killed.
- Independent review (`crew-reviewer`): APPROVE, 0 blocker, 0 major, 3 minor; the wake-lock-cap note was added to the Kotlin comment and the sensors doc, the other two need no change.
- Not seen on a real watch: wrist-down timing, the vibration strength, do-not-disturb, the uncapped wake lock (owner check 53). The Kotlin was not compiled on the Mac (no Android SDK, no `kotlinc`); it is guarded as source text and must be built on the Windows machine.
