# Plan 336 — The Wear rest keeps pinging with the wrist down and shows a dimmed minute count in ambient mode, as the Apple rest does (parity sweep 2, gap F; index plus two parts)

Status: 336a built, verified and reviewed 2026-11-28 (base `ca7c0843`); 336b and 336c built and verified 2026-11-29 (base `ce41ce90`). Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch; owner said "Build 336" on 2026-11-28. Dart plus Kotlin (the lead writes the Kotlin: the Mac has no Android SDK and no `kotlinc`, so it is guarded as source text and built on Windows later). 336a first, 336b after; plan 321's owner check 38 (a wrist-down test with the timing log) is the measurement this plan acts on and its result may change the order.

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
| D-33605 | **Wake and vibrate policy (owner to confirm; not provable here).** The scheduler holds a `PARTIAL_WAKE_LOCK` (cap 30 minutes, released on disarm and cancel) so a `Handler` timer fires on time with the screen off; an exact-alarm permission is not used (Android 14 denies it by default). A catch-up after a late wake pings once, for the multiple the rest has reached, and never for the multiples skipped (the Dart rule). The tap is seven 25 ms pulses 100 ms apart at amplitude 90, the pattern of `SystemWatchHaptics.restPingTaps`, played with notification usage attributes so a background service may vibrate; do-not-disturb silences it. Manifest: `VIBRATE`, `WAKE_LOCK`. | `watch_logging_screen.dart` `SystemWatchHaptics.playRestPing` |
| D-33606 | 336b (own seed after 336a): ambient mode, `dimmedRestClock` ported, countdown-end taps through the scheduler. | `WatchLoggingState.swift` 640-642 |

## Input-reality checklist

- **Writers/units.** The rest's start comes from the stored timer row (wrist-started or a phone message); the unit is whole epoch milliseconds and whole seconds. The Kotlin trusts both.
- **Lifecycle.** An app kill ends the process, the service and the schedule: the relaunch's recovered session re-arms through `_syncTicker` from the stored rest (the timer row survives), so the ping resumes at the next multiple. A session ended on the phone or the wrist leaves no rest, so the plan is null and the alarm disarms; the service's `onDestroy` cancels too.
- **Settings changing while open.** The phone's Rest Ping interval can change mid-rest: the new plan differs, so one `arm` replaces the schedule and the next ping follows the new interval; a rest already past a multiple does not ping retroactively (the schedule starts from `now`). Units and accent do not matter.
- **Time edges.** Instants are UTC epoch arithmetic; the native next due is `start + (floor((now - start) / interval) + 1) * interval`, never earlier than `now`; a start in the future (clock jump) counts as elapsed 0. A rest paused on the phone disarms; resumed it re-arms from the new effective start.
- **Load cost.** One channel call per change of plan (a handful per workout), none per tick; the wake lock is held only during a rest with the interval on, capped at 30 minutes.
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
| S-33612 | the Wear rest screen, interval 30 or 60, a rest 1798 s old ticked to 1799 and 1801 s, and one 7200 s old | one ping at 1799 s for interval 30 (boundary 1770); none for the 1800 s boundary of interval 60; none at 7200 s; the constant is 1800 | the screen pings at 1800 and 7200 s today |
| S-33613 | the Apple scheduler over a logged rest: 1799 s (interval 30), 1800.05 s and exactly 1800 s (interval 60), 7200 s | a ping and a wait at 1799 s; `step()` nil and no ping at the others; `maxPingMs` is 1 800 000 | the scheduler pings and keeps waiting for ever |
| S-33614 | the Kotlin text of `RestPingScheduler.kt` | `MAX_PING_MS`, the stop in `scheduleNext` and in `fire` placed before the wake, the tap and the kept fire; the lock cap stays | a rest past 30 minutes still taps and holds the lock |
| S-33615 | `WatchLoggingState.dimmedRestClock` over 0, 59, 60, 3599, 3600, -5 | `0 min`, `0 min`, `1 min`, `59 min`, `60 min`, `0 min` | the method does not exist |
| S-33616 | `WatchAmbientState` over a fake source: start true, stream false, repeats, a throwing answer, a stream value before the answer, dispose | false first; one notification per real change; a throwing answer stays false; the stream value wins over the late answer; no throw after dispose | the class does not exist |
| S-33617 | `WearAmbientChannel` over a mock method channel and simulated native `changed` calls | true, false, null and an exception read as true, false, false, false; `changed(true)` reaches the stream; `1` and `'yes'` read false | the channel does not exist |
| S-33618 | the Wear rest screen with and without an ambient notifier, a rest of 125 s, across a minute boundary | `2:05` and a `FilledButton` without it; `2 min`, one `OutlinedButton`, a black Scaffold with it; the clock returns when it turns false; Next still ends the rest; the spoken value is unchanged | the screen has no ambient look |
| S-33619 | `WearApp` with a fake ambient source (true, none, true then false) in a rest | dimmed, as before, and the clock returns on the change | the shell passes no ambient state |
| S-33620 | the Kotlin, gradle and manifest text | `WearAmbientChannel.kt` relays enter and exit and answers `current`, the registrar creates it, the dependency and the `uses-library` exist, `wear_main.dart` passes the channel | the ambient state never reaches Dart |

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
| `docs/wear_os_app_sensors.md` | ADDED | - | a rest pings for its first 30 minutes only | S-33612, S-33614 |
| `docs/wear_os_app_sensors.md` | ADDED | - | ## The rest screen in the always-on display (plan 336b) | S-33615..S-33619 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_ambient_test.dart` | S-33615..S-33619 |
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 54. (owner) on a real Wear watch: the always-on rest | S-33620 (owner check) |
| `docs/state_management/watch_surface_wrist_logging.md` | ADDED | - | stops pinging 30 minutes into a rest | S-33613 |
| `docs/watch-app-qa-wrist-logging.md` | ADDED | - | the 30-minute ping limit too, S-33613 | S-33613 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_ambient_screen_test.dart` | S-33618, S-33619 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_rest_ping_cap_test.dart` | S-33612 |

## Progress

- [x] 336a P1 Dart, P1b Kotlin, P1c tests
- [x] 336a P2 docs, review, full suite, commits
- [x] 336b seeded and built
- [ ] Owner checks 53 and 54

## Assumption Log

- A-1: Plan 321's owner check 38 may show the Dart ping is already on time with the screen off (the foreground service keeps the process alive); then 336a is cheap insurance, and the owner can drop it. The owner chose to build it.
- A-2: A native vibration is not a Flutter haptic: its strength and pattern are a Wear `VibrationEffect`; the pattern copies the on-screen ping's (seven light taps 100 ms apart), the owner may find it fainter or stronger (check 53).
- A-3: The Mac cannot compile the Kotlin; guarded as source text, built on Windows later. The Kotlin avoids newer API than minSdk 30 allows, and the deprecated `vibrate(VibrationEffect, AudioAttributes)` overload is used because it exists on every level.
- A-4: S-33601..S-33610 and D-33601..D-33606 are unused (grep 2026-11-28).
- A-5: `RestPingScheduler` is a Kotlin `object` (one rest at a time); it answers `arm` false unless `WorkoutService.running` is true, so a rest without a platform workout (the permission refused) keeps the on-screen ping.

## 336b and 336c seed (2026-11-29)

Owner 2026-11-29: "30 minute for both platforms" (a rest left running must not drain the battery) and "Build 336b". Base `ce41ce90`.

### 336c — the rest ping stops 30 minutes into a rest, on both watches

| Id | Decision | Backed by |
|---|---|---|
| D-33607 | No rest ping is owed once the rest has run 30 minutes (1800 s): the last ping is the last multiple of the interval before 1800 s; a multiple that is exactly 1800 s is not pinged. Apple: `WatchRestPingScheduler.step()` returns nil (loop ends, no tap) when `elapsedMs >= maxPingMs`. Wear: the same limit in the Dart rest screen's ping (`WatchRestPing.maxPingSeconds`, checked in `_pingIfOwed` after the rule; the rule and its shared contract table stay unchanged) and in the Kotlin `RestPingScheduler` (the wrist-down path; the 30-minute wake-lock cap stays as the battery bound). Resuming from a pause does not reset it: the rest's elapsed already excludes pauses. | `WatchRestPingScheduler.swift` `step`, `watch_rest_ping.dart` `isOwed`, `RestPingScheduler.kt` `scheduleNext`/`fire` |

Scenarios: S-33612 Dart rest screen (haptics fake, rest started 1799 s before an injected clock, interval 30): one tick plays one ping and writes one `rest_ping` line; with the rest 1800 s old and interval 60 (the 1800 s boundary) a tick plays nothing and writes no line; with the rest 7200 s old nothing (fails without the change: the 1800 and 7200 cases ping today). The constant is 1800. S-33613 Apple scheduler: a rest at 1800 s with interval 30: `step()` returns nil and plays no ping; at 1799 s it pings once (boundary 1770). S-33614 Kotlin source guard: `MAX_PING_MS = 30 * 60 * 1000L`, `scheduleNext` stops (no `postDelayed`, lock released) when the due instant is at or past `startedAtMs + MAX_PING_MS`, `fire` ends without a tap when the reached multiple is at or past it.

### 336b — the always-on rest screen shows a dimmed `N min` (Apple's `dimmedRestClock`)

What a user sees: with the wrist down and the watch in its always-on (ambient) display, the rest shows the effort name, `N min` (whole minutes) and the next line in muted colour on black; the Next button is an outline (no lit fill, burn-in). Raise the wrist and it is the usual `m:ss` clock again. Only the rest screen changes (Apple's other screens are dimmed by the OS).

| Id | Decision | Backed by |
|---|---|---|
| D-33608 | Countdown-end taps through the scheduler are NOT built: on Apple they come from the logging model's own 1 s `Timer` (`WatchLoggingModel.start`), kept alive by the workout session, not from `WatchRestPingScheduler`; Wear has the same shape (`watch_logging_screen.dart` `_refresh`) under the foreground service. Whether Wear needs a native timer for them waits for owner checks 38 and 53. | `WatchLoggingModel.swift` 85-103 |
| D-33609 | Ambient state comes from `androidx.wear` `AmbientLifecycleObserver` (dependency `androidx.wear:wear:1.3.0`, manifest `uses-library com.google.android.wearable required=false`), attached to the activity's lifecycle, relayed over the channel `omnitrain/wear_ambient`: native calls Dart `changed(bool)`; Dart asks `current` once at start. Kotlin is lead-written and guarded as source text (no SDK on the Mac). | `SensorsRegistrar.kt`, `WearRestChannel.kt` pattern |
| D-33610 | Dart: `lib/watch/ambient/watch_ambient.dart` — `WatchAmbientSource` (interface: `Future<bool> current()`, `Stream<bool> changes()`), `WearAmbientChannel` (the real one over the method channel; any error answers "not ambient"), `WatchAmbientState extends ChangeNotifier` (`bool ambient`, `start()`, `dispose()`; ignores duplicate values). `WearApp` takes `ambient: WatchAmbientSource?`, owns the state, passes `ambient: ValueListenable<bool>` (new optional param, default never ambient) to `WatchRestScreen`. | `wear_app.dart` `restAlarm` pattern |
| D-33611 | `WatchRestScreen` ambient look: background black; every text colour `onSurfaceVariant`; clock text `WatchLoggingState.dimmedRestClock(seconds)` (new static in Dart, `"${max(0, s) ~/ 60} min"`); the burned line stays; the Next button is an `OutlinedButton` with the same shape/height/handler. The 1 s tick and the ping stay unchanged; a rebuild is requested in ambient only when the whole-minute count changed or the ambient flag flipped. The spoken label/value are unchanged. | `WatchRestView.swift` 69, 142; `watch_rest_screen.dart` |

Scenarios: S-33615 `dimmedRestClock`: 0→`0 min`, 59→`0 min`, 60→`1 min`, 3599→`59 min`, 3600→`60 min`, -5→`0 min` (fails without the change: method missing). S-33616 `WatchAmbientState`: starts false; `start()` with `current()` true → true and one notification; a `changes()` false after true → false; a repeated value does not notify; `current()` throwing → stays false; after `dispose` a change does not throw. S-33617 `WearAmbientChannel` against a mock method channel: `current` true → true; a native `changed(true)` call → stream true; a non-bool/`PlatformException` → false. S-33618 rest screen (widget, Mock state): ambient false shows `m:ss` and a `FilledButton`; ambient true shows `N min` (a rest of 125 s shows `2 min`), no `FilledButton` and one `OutlinedButton` labelled Next, Scaffold background black; flipping the notifier back restores the clock; Next still ends the rest in ambient. S-33619 shell: `WearApp` with a fake source answering true shows the dimmed rest; with no source the rest looks as before. S-33620 Kotlin source guard: `AmbientLifecycleObserver` used in a new `WearAmbientChannel.kt`, channel name `omnitrain/wear_ambient`, `changed` invoked on enter and exit, registered in `SensorsRegistrar.kt`; gradle `androidx.wear:wear:1.3.0`; manifest `uses-library`.

Input-reality: writers/units: ambient bool from the OS only; seconds are whole. Lifecycle: the state is created with the shell and disposed with it; ambient flips while a rest is open and while none is (the rest screen listens only while mounted). Settings changing: none. Time edges: a rest crossing a minute in ambient redraws once. Load: one rebuild a minute in ambient (none per second). Slot competition: none.

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| 336c-A | `crew-builder-watch` | Swift: `WatchRestPingScheduler.swift`, `WatchRestPingSchedulerTests.swift` | parallel |
| 336c-B | lead edit (done, 2 lines in `watch_rest_ping.dart`, `watch_rest_screen.dart`); `crew-builder-watch` writes the test | new `test/wear_rest_ping_cap_test.dart` | parallel |
| 336c-K | lead | `RestPingScheduler.kt` cap; guard in new `test/wear_rest_ping_cap_native_test.dart` text | parallel |
| 336b-D | `crew-builder-watch` | `lib/watch/ambient/watch_ambient.dart` (new), `watch_rest_screen.dart`, `watch_logging_state.dart` (one static), `wear_app.dart`, `wear_main.dart` | parallel to the above |
| 336b-K | lead | `WearAmbientChannel.kt` (new), `SensorsRegistrar.kt`, `build.gradle.kts`, wear `AndroidManifest.xml` | parallel |
| 336b-T | `crew-builder-watch` | tests S-33615..S-33619 (`test/wear_ambient_test.dart`, `test/wear_ambient_screen_test.dart`), then the Kotlin guards S-33620 | after 336b-D, 336b-K |

Not provable here: the Kotlin compiles; wrist-down timing; how the ambient screen looks on a real watch (owner check 54).
