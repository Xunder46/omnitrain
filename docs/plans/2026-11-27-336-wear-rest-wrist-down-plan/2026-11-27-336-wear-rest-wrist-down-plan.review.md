# Review: plan 336a

Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 3
Diff vs Predicted Files: conforms — exactly the phase scopes (P1 Dart, P1b Kotlin, P1c the two tests, P2 the three docs, plus the plan doc itself); `test/day_key_repair_test.dart` is the owner's and ignored per the brief. No file outside the plan's scopes.

Method: read every changed file whole (the two big tests in two ranges each) and the unchanged surfaces the diff reads (`watch_rest_ping.dart`, `watch_timer_math.dart`, `timer_derivation.dart`, `watch_records.dart`, `MainActivity.kt`, `watch_logging_screen.dart` `SystemWatchHaptics`). No test run — the brief forbids it and states the full suite passes.

## Findings

1. [Minor] `android/app/src/wear/kotlin/dev/sasha/omnitrain/RestPingScheduler.kt:28` (`MAX_HOLD_MS`) — after 30 minutes of one arming the wake lock expires; with the screen off the timer stops firing, and the Dart half still holds `isArmed == true`, so the rest screen keeps its own tap suppressed too: a wrist-down rest longer than 30 minutes silently loses its taps until the next re-arm. This follows D-33605's explicit cap (a deliberate battery trade-off), but neither the Kotlin doc comment ("The longest the CPU is held for one arming") nor the sensors doc sentence "a wake lock capped at 30 minutes keeps the timer on time" tells the reader the ping stops after the cap. Fix: one sentence in the sensors doc section (and ideally check 53) that a wrist-down rest is tapped only while the wake lock is held, i.e. the first 30 minutes per arming. Guard: doc-only; no test possible without the watch.
2. [Minor] `android/app/src/wear/kotlin/dev/sasha/omnitrain/RestPingScheduler.kt:44` (`MAX_KEPT_FIRES`) — kept fires cap at 50 and the cap drops the oldest, so a wrist-down rest that accumulates more than 50 boundaries before any `takeFires` (e.g. 30 min at a 30 s interval = 60) loses its earliest `rest_ping path=native` lines — exactly the diagnostics check 53 tells the owner to read. Taps are unaffected; only log lines. Fix: none needed, or a word in the Kotlin comment that the bound drops the oldest kept fires.
3. [Minor] `lib/watch/logging/watch_logging_state.dart:294` — the two `rest_ping` writers use different `late` units and formats: the screen's `noteRestPing` writes `late=Ns` (whole seconds) and the native `noteNativeRestPing` writes `late=Xms` (milliseconds, with the `ms` unit). Both are per decision (D-33604 names the native format; the screen's line is unchanged), but a maintainer parsing the log sees the same kind carrying two shapes. Fix: none required; if touched again, align the unit word. Guard: none needed.

## Answers to the brief's five questions

1. **RestPingScheduler.kt** — compiles on minSdk 30: `createWaveform(long[], int[], int)` (API 26), `getSystemService(Class)` (API 23), `vibrate(VibrationEffect, AudioAttributes)` (API 26, deprecated at 31 — a warning, per A-3), `newWakeLock`/`setReferenceCounted`/`acquire(timeout)` (API 1), `Handler(Looper.getMainLooper())` (fine). `WorkoutService.running` is public-read/`private set` in the companion — readable from another file, set only inside the service; `@Volatile` is valid there. The timings array is `[0,25,75,25,...,75,25]` (length 14) with amplitudes `[0,90,0,90,...,0,90]`: seven 25 ms pulses at amplitude 90, 100 ms apart, first entry the 0 initial delay — matches `SystemWatchHaptics.restPingTaps` (7 light impacts at 100 ms). All mutable state is touched only from the main thread (the channel handler, the Handler callbacks, `WorkoutService.onDestroy`). Catch-up is right: an early wake re-posts and waits; a late wake pings once for the multiple reached (`reachedMs`), never for the skipped ones; `scheduleNext` restarts from `now` after each fire. `arm` cancels first, refuses when `running` is false or the interval is not positive.
2. **WorkoutService.kt / WearRestChannel.kt / SensorsRegistrar.kt / manifest** — `running` is set after `startForeground` and cleared in `onDestroy`; the only path that skips `onDestroy` is a process kill, where the scheduler's state dies with the process. `arm` after the service stopped answers false (`running` false). `arm` before the service is up answers false and the Dart retry (below) covers the relaunch. `WearRestChannel` is constructed once per engine in `registerSensors`, which `MainActivity.configureFlutterEngine` calls once; the handler is held by the engine's messenger. The application context is the right one — `arm` re-derives `applicationContext`, so nothing pins the Activity. The wear manifest declares `VIBRATE` and `WAKE_LOCK` exactly once each.
3. **watch_rest_alarm.dart + shell wiring** — the alarm cannot get stuck armed: every end path (`_onFrame`, `_endRest`, `_menuChanged`, `_ratingChanged`, the boot/catch-up path) passes `_syncTicker`, and `_refresh` syncs every second while the session is active; `sync(null)` clears `_armed` synchronously and enqueues the disarm. A paused rest, interval 0, a stopped rest and an inactive session all give a null plan (`restAlarmPlan`). `dispose` syncs null before the engine goes away, and the service's `onDestroy` cancels behind it. The retry is bounded: the first ask plus 5 retries, never sooner than 2 s apart (`_lastAsk` gate), then the screen's own ping; a missing native half costs six failed channel calls over 10 s. The double-play window (a boundary between `arm`/`disarm` being sent and answered, or between `sync(null)` and the native disarm) is at most one channel call — accepted by D-33603.
4. **restAlarmPlan / noteNativeRestPing / screen** — the effective start `startedAt + accumulatedPauseMs` is exactly what `activeElapsedMs` subtracts (`elapsedMs = now - startedAt - accumulatedPauseMs`, `TimerInstants.elapsedMs`), and the plan requires `state == running`, so `pausedAt`/`stoppedAt` are null and the arithmetic agrees. A phone message that restarts or replaces the rest produces a new `recordId`, so the plan differs and one `arm` replaces the native schedule (S-33603). A Dart rule whose `lastPinged` advanced while armed owes no stale ping: `_pingIfOwed` calls `_ping.isOwed` (which advances `lastPinged`) before the `pingArmed()` early return, and `isOwed` only ever pings a boundary above `lastPinged` — S-33607 pins this (disarm at 31 s taps nothing for 30).
5. **Tests and docs** — every quoted name exists verbatim: groups `S-33601 restAlarmPlan`, `S-33607 the rest screen while the alarm is armed`, `S-33611 retries`, `S-33609 native fires into the log`, and the named tests inside them. The tests can fail: S-33601 exercises real `restAlarmPlan` arithmetic (a 4 s pause), S-33602/03/11 exercise `sync` against a scripted fake channel (repeat-silence, drain-before-re-arm, 2 s gaps, the 5-retry cap, in-flight gating), S-33607 pumps the real screen against a recording `WatchHaptics` and a diagnostics log, S-33608 mocks the real `omnitrain/wear_rest` (true/false/null/throwing/missing/malformed), S-33609 checks the log lines, S-33610 drives the real `WearApp` shell through arm/disarm/finish/dispose with the harness built inside the test bodies. The Kotlin source guards assert whole statements and an ordering (`_inOrder`, `earlyWake` before `reached`), so a changed argument or a deleted statement fails. The docs text is true to the code, including "at most five more times two seconds apart", the wake-lock cap, the notification-usage tap and the no-exact-alarm claim. Check 53's number is free (52, then the new 53, then 55; 54 is left for 336b).

## Docs delta

| Doc | Change | Status |
|---|---|---|
| `docs/wear_os_app_sensors.md` | ADDED `## The rest ping with the wrist down (plan 336)` | applied |
| `docs/wear_os_app_verification.md` | ADDED `test/wear_rest_alarm_test.dart` bullet | applied |
| `docs/wear_os_app_parity_checks.md` | ADDED check 53 (owner, wrist down) | applied |

Doc edits the table does not name: none — the diff touches only these three docs plus the plan's own doc.

## Assumption Log rulings

- A-1 (owner check 38 could show the Dart ping on time; owner chose to build) — ratify; the owner decided 2026-11-28.
- A-2 (native vibration strength is the owner's to judge) — ratify; check 53 covers it.
- A-3 (Kotlin guarded as source; no newer API than minSdk 30; the deprecated vibrate overload) — ratify; verified API by API above.
- A-4 (S-33601..S-33610, D-33601..D-33606 unused before) — ratify.
- A-5 (`RestPingScheduler` an object; `arm` false unless `WorkoutService.running`) — ratify; matches the code.

## Scenario coverage

S-33601 → `test/wear_rest_alarm_test.dart` · `S-33601 a running rest with a pause gives row, effective start, interval` (+ five null-case siblings)
S-33602 → `test/wear_rest_alarm_test.dart` · `S-33602 arm once, repeat silently, disarm, re-arm` (+ `S-33602 an answer of false leaves the alarm unarmed`)
S-33603 → `test/wear_rest_alarm_test.dart` · `S-33603 the interval changing mid-rest re-arms with the new interval` (+ `S-33603 a new rest with the same interval re-arms once`)
S-33604 → `test/wear_rest_alarm_native_test.dart` · the seven source guards (`nextDueAt`, `fire`, the wake lock, `arm`, the pattern, the kept fires, the service/channel/registrar/manifest/Dart wiring)
S-33607 → `test/wear_rest_alarm_test.dart` · `S-33607 armed: nothing plays, and letting go does not owe the old boundary` (+ `S-33607 disarmed from the start…`)
S-33608 → `test/wear_rest_alarm_test.dart` · the five S-33608 client tests
S-33609 → `test/wear_rest_alarm_test.dart` · `S-33609 two native fires write two path=native lines in order` (+ drain-on-collect, drain-on-re-arm, no-log sibling)
S-33611 → `test/wear_rest_alarm_test.dart` · `S-33611 a refused plan is asked again 2 s apart until it is accepted` (+ the 5-retry cap, the in-flight sibling)
S-33610 → `test/wear_rest_alarm_test.dart` · the four S-33610 shell tests (arm-once, disarm-on-end, disarm-on-dispose, no-channel)
S-33605, S-33606 → 336b, not built, out of scope.

Tests: not run — the brief forbids it and states the full suite passes.
