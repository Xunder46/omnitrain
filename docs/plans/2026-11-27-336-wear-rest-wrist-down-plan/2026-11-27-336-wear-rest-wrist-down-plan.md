# Plan 336 — The Wear rest keeps pinging with the wrist down and shows a dimmed minute count in ambient mode, as the Apple rest does (parity sweep 2, gap F; index plus two parts)

Status: 336a built, verified and reviewed 2026-11-28 (base `ca7c0843`); 336b not seeded. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch; owner said "Build 336" on 2026-11-28. Dart plus Kotlin (the lead writes the Kotlin: the Mac has no Android SDK and no `kotlinc`, so it is guarded as source text and built on Windows later). 336a first, 336b after; plan 321's owner check 38 (a wrist-down test with the timing log) is the measurement this plan acts on and its result may change the order.

## What the sweep found

Apple moved the rest ping and the countdown taps off the rest screen's tick onto a host-driven scheduler for a wrist-down screen (plan 61, `WatchRestPingScheduler.swift`), and the always-on rest screen shows whole minutes dimmed (`dimmedRestClock`, `WatchLoggingState.swift` 640-642). On Wear the ping runs from the rest SCREEN's tick (`watch_rest_screen.dart` `_pingIfOwed`, called from a `Timer.periodic` of one second): with the screen off nothing ticks, so the ping may never fire; the foreground service of plan 300 keeps the process alive but not the Dart tick or the CPU (plan 321 D-32106 recorded the decision tree for exactly this, and the Wear wrist writes a timing log so the first wrist-down test can show it). There is no ambient mode on the Wear rest screen.

## What the user will see

With the wrist down during a rest, the watch taps at each multiple of the phone's Rest Ping interval, on time. In ambient (always-on) display the rest shows a dimmed `N min` and the countdown-end taps fire too (336b). Nothing changes with the screen up.

## Goal and acceptance

336a: the rest ping is scheduled by the workout's foreground service (a native vibration at each due instant computed from the rest's start and the interval, with the CPU held awake for the rest), so it does not depend on a Dart tick; the on-screen ping stays as the fallback and never doubles it. 336b (own seed): an ambient rest screen and the countdown-end taps through the same scheduler. Acceptance for 336a: S-33601..S-33604 and S-33607..S-33611 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: wrist-down timing (owner check 53).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33601 | A native scheduler (`RestPingScheduler`, Kotlin, driven by the running `WorkoutService`) is told the rest's effective start instant and the ping interval over a new method channel `omnitrain/wear_rest` (`arm`, `disarm`, `fires`), and vibrates at each multiple of the interval. It is cancelled by `disarm`, by a second `arm` (which replaces the schedule), and by the service's `onDestroy`. `arm` answers true only while the workout service is running. | `WorkoutService.kt`; `WatchRestPingScheduler.swift` |
| D-33602 | The Dart half is `WatchRestAlarm` (`lib/watch/logging/watch_rest_alarm.dart`): the shell calls `sync(plan)` from `_syncTicker` (every path that changes the session or a phone message passes there) and from the once-a-second `_refresh`; the alarm sends `arm` when the plan differs from the last one sent and `disarm` when it becomes null, never twice for the same plan while it is armed. A plan the native half did not accept (the service may not be up yet after a relaunch adopts the workout) is asked again, at most 5 more times and not sooner than 2 s apart, then left to the screen's own ping. The plan comes from `WatchLoggingState.restAlarmPlan()`: the running (not paused, not stopped) rest's `recordId`, its effective start `startedAt + accumulatedPauseMs` in epoch milliseconds, and the interval, null when no rest runs, the rest is paused, or the interval is 0 (Off). | `watch_logging_state.dart` `isResting`; `watch_records.dart` `WatchTimerRecord` |
| D-33603 | No double ping: while the alarm is armed (the channel answered true) the rest screen's tick still asks the ping rule (so its `lastPinged` follows the rest) but plays no tap and writes no `rest_ping` line; with the native half missing, answering false or disarmed the screen pings as today. A race of at most the time one channel call takes is accepted. | `watch_rest_screen.dart` `_pingIfOwed` |
| D-33604 | The timing log keeps both paths: each native fire is kept by the scheduler (boundary seconds, how many ms after the due instant it fired) and handed to Dart by `fires` (which empties it), called before a re-arm or a disarm and when the app resumes; Dart writes `rest_ping` with detail `boundary=Ns late=Xms path=native` (`WatchLoggingState.noteNativeRestPing`). The screen's own lines are unchanged (no `path` word). | plan 321 D-32101..D-32104 |
| D-33605 | **Wake and vibrate policy (owner to confirm; not provable here).** The scheduler holds a `PARTIAL_WAKE_LOCK` (no cap, owner decision 2026-11-28 to match the Apple workout session: held from arming until the rest ends, a re-arm, or the service stops; released on disarm and cancel) so a `Handler` timer fires on time with the screen off; an exact-alarm permission is not used (Android 14 denies it by default). A catch-up after a late wake pings once, for the multiple the rest has reached, and never for the multiples skipped (the Dart rule). The tap is seven 25 ms pulses 100 ms apart at amplitude 90, the pattern of `SystemWatchHaptics.restPingTaps`, played with notification usage attributes so a background service may vibrate; do-not-disturb silences it. Manifest: `VIBRATE`, `WAKE_LOCK`. | `watch_logging_screen.dart` `SystemWatchHaptics.playRestPing` |
| D-33606 | 336b (own seed after 336a): ambient mode, `dimmedRestClock` ported, countdown-end taps through the scheduler. | `WatchLoggingState.swift` 640-642 |

## Input-reality checklist

- **Writers/units.** The rest's start comes from the stored timer row (wrist-started or a phone message); the unit is whole epoch milliseconds and whole seconds. The Kotlin trusts both.
- **Lifecycle.** An app kill ends the process, the service and the schedule: the relaunch's recovered session re-arms through `_syncTicker` from the stored rest (the timer row survives), so the ping resumes at the next multiple. A session ended on the phone or the wrist leaves no rest, so the plan is null and the alarm disarms; the service's `onDestroy` cancels too.
- **Settings changing while open.** The phone's Rest Ping interval can change mid-rest: the new plan differs, so one `arm` replaces the schedule and the next ping follows the new interval; a rest already past a multiple does not ping retroactively (the schedule starts from `now`). Units and accent do not matter.
- **Time edges.** Instants are UTC epoch arithmetic; the native next due is `start + (floor((now - start) / interval) + 1) * interval`, never earlier than `now`; a start in the future (clock jump) counts as elapsed 0. A rest paused on the phone disarms; resumed it re-arms from the new effective start.
- **Load cost.** One channel call per change of plan (a handful per workout), none per tick; the wake lock is held only during a rest with the interval on, until it ends or the workout stops (no cap).
- **Wording.** No new words on screen. The log lines use the existing `rest_ping` kind.
- **Slot competition.** No screen gains or loses a control.

## Scenarios

Fixtures: the Dart rest state with an injected clock and a fake channel recording `arm`, `disarm` and `fires`; the Kotlin text for source guards. Plain `test()` where no widget is pumped. Scenarios S-33605 and S-33606 belong to 336b.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33601 | `restAlarmPlan()` over a state with a running rest started at a known instant with `accumulatedPauseMs` 4000 and interval 30; then paused, stopped, no rest, interval 0, a session not active | the first gives the rest's `recordId`, `startedAt + 4000 ms` in epoch ms and 30; every other case is null | the method does not exist |
| S-33602 | `WatchRestAlarm.sync` over a fake channel: plan A, plan A again, null, plan A again | `arm` once for A (with both numbers), nothing for the repeat, `disarm` once for null, `arm` again for the last; `isArmed` follows each answer (true, false for an answer of false) | nothing sends to the native half |
| S-33603 | the interval changes from 30 to 60 mid-rest, and a new rest id with the same interval | one `arm` for each, `fires` drained before each re-arm | the alarm would keep the old schedule |
| S-33604 | the Kotlin text (source guards) | `RestPingScheduler.kt` holds the whole statements that compute the next due instant, take and release the wake lock, post and remove the timer, build the pattern and vibrate; `WorkoutService.kt` has the `onDestroy` that calls `RestPingScheduler.cancel()` and the running flag; the wear manifest declares `VIBRATE` and `WAKE_LOCK`; the registrar creates the channel; the channel handler answers `arm`, `disarm`, `fires` | there is no native scheduler |
| S-33607 | the rest screen at interval 30 past 30 s with the alarm armed, then disarmed at 31 s, then at 60 s | armed: no tap, no `rest_ping` line, the rule's `lastPinged` advances (disarming at 31 s does not tap for 30); disarmed at 60 s: one tap and one line, as today | both paths would tap |
| S-33608 | the real channel client over a mocked `omnitrain/wear_rest` | `arm` sends `startedAtMs` and `intervalSeconds` and returns the answer (true, false, null as false); a `PlatformException` or a missing plugin answers false and never throws; `fires` parses `[{boundarySeconds, lateMs}]` and returns an empty list for a malformed answer | the client does not exist |
| S-33609 | `fires` returns two native fires | two `rest_ping` lines with `path=native`, the boundary and late values, in order, none when the list is empty; collected when the app resumes | the native fires would leave no line |
| S-33611 | the channel answers false, then true on the third ask; a second plan after five failures | the alarm asks again 2 s apart (an injected clock), `isArmed` turns true on the answer; after 5 retries it stops asking; a new plan starts the count again | a relaunched rest whose workout service is not up yet would stay on the screen's ping for the whole rest |
| S-33610 | the shell (`WearApp`) with a fake channel: a set is logged with Rest Ping 30; Next; a second rest then Finish; the widget disposed during a rest | `arm` after the log with the rest's start; `disarm` after Next; `arm` then `disarm` at Finish; `disarm` at dispose; with no channel given the shell runs as before | the shell never syncs the alarm |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| 336a P1 | `crew-builder-watch` | Dart: new `lib/watch/logging/watch_rest_alarm.dart`, `watch_logging_state.dart` (two methods), `watch_rest_screen.dart`, `lib/watch/app/wear_app.dart`, `lib/watch/wear_main.dart`; exact code in the brief | serial |
| 336a P1b | lead | `RestPingScheduler.kt`, `WearRestChannel.kt` (new), `WorkoutService.kt`, `SensorsRegistrar.kt`, wear `AndroidManifest.xml` | after P1 |
| 336a P1c | `crew-builder-watch` | tests: `test/wear_rest_alarm_test.dart` (S-33601..S-33603, S-33607..S-33611) and `test/wear_rest_alarm_native_test.dart` (S-33604, source guards on the lead's Kotlin) | after P1b |
| 336b | its own seed after 336a | ambient mode, the dimmed clock, the countdown-end taps through the scheduler | after 336a |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "rest ping" docs/wear_os_app*.md | grep -v "docs/plans\|docs/history\|docs/releases"`): the only sentence that says where the ping comes from is `docs/wear_os_app_verification.md` (the plan 337 bullet: "the rest ping is seven light taps 100 ms apart"), which stays true for the on-screen path; the new text goes in the sensors doc. Owner check 54 (ambient minutes) arrives with 336b.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_sensors.md` | ADDED | - | ## The rest ping with the wrist down (plan 336) | S-33601..S-33604, S-33607..S-33611 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_rest_alarm_test.dart` | S-33601..S-33603, S-33607..S-33611 |
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 53. (owner) on a real Wear watch: rest with the wrist down | S-33604 (owner check) |

## Progress

- [x] 336a P1 Dart, P1b Kotlin, P1c tests
- [x] 336a P2 docs, review, full suite, commits
- [ ] 336b seeded and built
- [ ] Owner checks 53 and 54

## Assumption Log

- A-1: Plan 321's owner check 38 may show the Dart ping is already on time with the screen off (the foreground service keeps the process alive); then 336a is cheap insurance, and the owner can drop it. The owner chose to build it.
- A-2: A native vibration is not a Flutter haptic: its strength and pattern are a Wear `VibrationEffect`; the pattern copies the on-screen ping's (seven light taps 100 ms apart), the owner may find it fainter or stronger (check 53).
- A-3: The Mac cannot compile the Kotlin; guarded as source text, built on Windows later. The Kotlin avoids newer API than minSdk 30 allows, and the deprecated `vibrate(VibrationEffect, AudioAttributes)` overload is used because it exists on every level.
- A-4: S-33601..S-33610 and D-33601..D-33606 are unused (grep 2026-11-28).
- A-5: `RestPingScheduler` is a Kotlin `object` (one rest at a time); it answers `arm` false unless `WorkoutService.running` is true, so a rest without a platform workout (the permission refused) keeps the on-screen ping.
