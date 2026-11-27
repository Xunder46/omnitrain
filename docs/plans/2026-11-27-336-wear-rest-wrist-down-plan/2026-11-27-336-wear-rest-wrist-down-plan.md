# Plan 336 — The Wear rest keeps pinging with the wrist down and shows a dimmed minute count in ambient mode, as the Apple rest does (parity sweep 2, gap F; index plus two parts)

Status: seeded 2026-11-27, not built. Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Dart plus Kotlin (the lead writes the Kotlin: the Mac has no Android SDK). 336a first, 336b after; plan 321's owner check 38 (a wrist-down test with the timing log) is the measurement this plan acts on and its result may change the order.

## What the sweep found

Apple moved the rest ping and the countdown taps off the rest screen's tick onto a host-driven scheduler for a wrist-down screen (plan 61, `WatchRestPingScheduler.swift`), and the always-on rest screen shows whole minutes dimmed (`dimmedRestClock`, `WatchLoggingState.swift` 640-642). On Wear the ping runs from the rest SCREEN's tick (`watch_rest_screen.dart` 56 and the ping wiring 88-102): with the screen off nothing ticks, so the ping may never fire; the foreground service of plan 300 keeps the process alive but not the Dart tick (plan 321 D-32106 recorded the decision tree for exactly this, and the Wear wrist writes a timing log so the first wrist-down test can show it). There is no ambient mode on the Wear rest screen.

## What the user will see

With the wrist down during a rest, the watch taps at each multiple of the phone's Rest Ping interval, on time, and the countdown-end taps fire too. In ambient (always-on) display the rest shows a dimmed `N min`. Nothing changes with the screen up.

## Goal and acceptance

336a: the ping and countdown taps are scheduled by the foreground service (a native vibration at the due instants computed from the stored rest and the interval), so they do not depend on a Dart tick; the on-screen ping stays but never doubles it. 336b: an ambient rest screen. Acceptance for 336a: S-33601..S-33606 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: wrist-down timing (owner checks 53 and 54).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33601 | A native scheduler in `WorkoutService` (the foreground service already running during a workout) is told the rest's start instant and the ping interval over the existing method channel, and fires `VibrationEffect` taps at each multiple of the interval; it is cancelled when the rest ends or the workout stops. Dart sends `restStarted(startedAtMs, intervalSeconds)` and `restEnded()` from the state that already owns the rest (`WatchLoggingState`). | `WorkoutService.kt`; `watch_rest_ping.dart`; `WatchRestPingScheduler.swift` |
| D-33602 | No double ping: while the native scheduler is armed (the channel answered true), the Dart on-screen ping does not tap; if the native half is missing or answers false the Dart ping runs as today. | `watch_rest_screen.dart` 56, 88-102 |
| D-33603 | The pure rule that decides when a ping is owed (how far through the interval the rest is) stays in `watch_rest_ping.dart`; the native side is told only instants. The timing log of plan 321 keeps recording both paths so owner check 53 can compare. | `watch_rest_ping.dart`; plan 321 D-32101..D-32104 |
| D-33604 | 336b: ambient mode: the Activity opts into Wear's ambient support; in ambient the Dart rest screen shows `N min` (whole minutes, `WatchLoggingState.dimmedRestClock` ported) dimmed and nothing animates, and returns to the seconds clock on wake. Countdown-end taps use the same native scheduler (each running work countdown's due instant). | `WatchLoggingState.swift` 640-642; `watch_rest_screen.dart` |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: the Dart rest state with an injected clock and a fake native channel recording `restStarted` and `restEnded`; the Kotlin text for source guards. Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33601 | a set is logged (rest starts) with a Rest Ping interval of 30 s | the channel receives `restStarted` with the rest's start instant and 30; ending the rest (a log, a Start, Finish) sends `restEnded` | nothing tells the native side |
| S-33602 | the native half answers true; the rest screen ticks past 30 s | the Dart on-screen ping does not tap (one ping only); with the answer false it taps as today | both would tap |
| S-33603 | the interval changes on the phone mid-rest | the new interval is sent once and the next ping follows it; a rest already past a multiple does not ping retroactively | the channel never hears of the change |
| S-33604 | the Kotlin text (source guards) | `WorkoutService.kt` contains the whole statements that arm, fire and cancel the taps and cancels on workout stop; the manifest declares `VIBRATE` | there is no native scheduler |
| S-33605 | `dimmedRestClock` for 0, 59, 60, 3,599 s and a negative value | `0 min`, `0 min`, `1 min`, `59 min`, `0 min` (Apple's `max(0, s) / 60`) | the function does not exist (336b) |
| S-33606 | the rest screen pumped in ambient state (336b) | shows `2 min` dimmed, no seconds, no animation; wake shows the seconds clock | there is no ambient state |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| 336a P1 | `crew-builder-watch` | Dart: `watch_logging_state.dart`, `watch_rest_screen.dart`, `watch_rest_ping.dart`, the native channel client; new test; exact code in the brief | serial |
| 336a P1b | lead | `WorkoutService.kt`, `WearSensors.kt` method handler, `AndroidManifest.xml` (wear) and the source guards | after P1 |
| 336b | its own seed after 336a | ambient mode, the dimmed clock, the countdown-end taps through the scheduler | after 336a |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "rest ping" docs/wear_os_app*.md | grep -v "docs/plans\|docs/history\|docs/releases"`): the keeper edits sentences that say the ping runs from the rest screen (MODIFIED rows with exact Old markers added before the build). Owner check 54 (ambient minutes) arrives with 336b.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 53. (owner) on a real Wear watch: rest with the wrist down | S-33601 (owner check) |

## Progress

- [ ] 336a P1 Dart, P1b Kotlin
- [ ] 336a P2 docs, review, full suite, commits
- [ ] 336b seeded and built
- [ ] Owner checks 53 and 54

## Assumption Log

- A-1: Plan 321's owner check 38 may show the Dart ping is already on time with the screen off (the foreground service keeps the process alive); then 336a is cheap insurance, and the owner can drop it before the build.
- A-2: A native vibration is not a Flutter haptic: its strength and pattern are a Wear `VibrationEffect`; 337 defines the cue patterns and 336a reuses them.
- A-3: The Mac cannot compile the Kotlin; guarded as source text, built on Windows later.
- A-4: S-33601..S-33606 and D-33601..D-33604 are unused (grep 2026-11-27).
