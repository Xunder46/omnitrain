# Plan 321 — The Wear wrist writes down when its rest pings and countdown taps fire, so a wrist-down test can show whether they are on time (series 310-314 follow-up, audit item 6, measuring half)

Status: built, reviewed (APPROVE) and committed 2026-11-24 (seeded the same day), one unit (321, built in two runs: the state and screen wiring, then the proof). Base commit: `cc13b12a`. Analyze baseline: 174 issues, 0 errors (re-measure before building). Owner default taken 2026-11-24 ("Let's go with 6?"): measure before fixing. This plan builds ONLY the measurement; what to build next depends on what the owner's watch log shows (D-32106).

## What the audit found

On Apple the rest ping and the countdown taps moved to a host-driven scheduler because a SwiftUI rest view is not redrawn while the wrist is down (plan 61, `WatchRestPingScheduler.swift`). On Wear the same two cues still run from the screens' own timers: the rest ping from `_WatchRestScreenState`'s `Timer.periodic` (`watch_rest_screen.dart` 56-75, rule `WatchRestPing`), the countdown taps from `WatchLoggingScreen._refresh` (`_haptics.poll(now)`, `watch_logging_screen.dart` 135-140), and both play through `HapticFeedback.mediumImpact()` (`SystemWatchHaptics`, `watch_logging_screen.dart` 47-66), a window-bound call. A Dart `Timer` does not stop with the screen the way a SwiftUI redraw does, and plan 300's foreground service keeps the process alive, so the ping may already arrive on time; but three things are unknown and cannot be read from code: (1) whether the timer fires on time with the screen off (Wear OS may sleep the CPU between alarms); (2) whether `HapticFeedback` vibrates when the window is not visible; (3) how late a ping is when it fires after a sleep. This Mac has no `adb` or emulator (`which adb emulator` empty), so nothing here can be measured by me; the watch log can: the wrist already keeps a diagnostics log with a `scene` line for each lifecycle change (`inactive`, `background`, `resumed`), and the Diagnostics screen shows it.

## Goal and acceptance

The wrist's diagnostics log gains two kinds of line: `rest_ping` each time a ping is played, with the boundary the rest had reached, the rest's elapsed whole seconds when the ping was played, and how late that was; and `countdown_alert` each time a countdown tap is played, with the timer's kind and how late the tap was against the instant the countdown ended. With these and the existing `scene` lines, a three-minute wrist-down rest shows whether the pings fired on time and what the app's lifecycle was, and the owner's note of which taps they felt separates a timer that slept from a haptic call that did nothing. Nothing about when or whether the wrist pings changes.

Acceptance: S-32101..S-32105 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new red in the watch/wear reader set; Docs delta applied. Not provable here: owner check 38 (a real watch).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32101 | `WatchLoggingState` takes an optional `DiagnosticsLog? diagnostics` (constructor parameter, default null). Two methods: `void noteRestPing({required int boundarySeconds})` and `void noteCountdownAlert(WatchTimerMilestone milestone)`. Both do nothing without a log, and a failing `note` never reaches the caller (the log's own `note` already swallows errors). | `diagnostics_log.dart` 82-110; `watch_session_engine.dart` 775 (`position_kept`) |
| D-32102 | `rest_ping` line: kind `rest_ping`, `session` the active session's id, detail `boundary=<n>s elapsed=<m>s late=<m-n>s`, all whole seconds. `boundary` is the multiple of the interval the ping stands for: `(elapsed ~/ interval) * interval` at the instant the rule said owed, which `WatchRestPing` does not return, so the rest screen computes it the same way from the same two numbers it already passes (`restElapsedSeconds()`, `units.restPingSeconds`) and passes it to `noteRestPing`. No coalescing: one line per ping (a 30 s interval writes about 10 lines in five minutes; the log keeps 3000). | `watch_rest_ping.dart` 45-52; `watch_rest_screen.dart` 66-75 |
| D-32103 | `countdown_alert` line: kind `countdown_alert`, `session` the active session's id, detail `timer=<kind> late=<ms>ms` where `late` is `now - milestone.at` (the countdown's completion instant) in whole milliseconds, never negative (floored at 0). `WatchLoggingScreen._refresh` calls `noteCountdownAlert` once per milestone it plays, right before `haptics.play`. | `watch_timer_haptics.dart` 53-72; `watch_logging_screen.dart` 135-140 |
| D-32104 | The shell passes its own log: `WearAppState._logging` gets `diagnostics: widget.diagnostics`. No other constructor of `WatchLoggingState` changes (the parameter is optional). | `wear_app.dart` 138-148 |
| D-32105 | No new wire, storage, Kotlin or permission. The detail carries numbers and the timer kind only (no exercise name, no payload value), like every other line. | `docs/wear_os_app.md` "The diagnostics log" |
| D-32106 | Out of scope, and the decision tree the log feeds (not built): (a) lines on time (`late` 0 to 2 s), `scene` lines say `inactive` or `background` while they fire, and the owner felt NO tap: the haptic call does nothing with the window hidden: a later plan plays the tap through a native `Vibrator` call from the foreground service; (b) lines late or arriving in a burst after the screen came back: the timer slept: a later plan, with an owner decision on battery (a wake lock while a rest is open, or a repeating alarm), and a host-driven scheduler like Apple's; (c) lines on time and every tap felt: audit item 6 is closed with no change. | audit item 6; plan 61 |

## Input-reality checklist

- **Writers/units.** One writer per line, from the surface that plays the tap. Units: whole seconds for the rest line, whole milliseconds for the countdown line, UTC wall clock from the log's own stamp.
- **Lifecycle.** Lines are written only while a screen that owns the timer is mounted: if the OS suspends the whole process, no line is written and the next run's `launch` line names the last event; that absence is itself the evidence the measurement exists to catch. The log survives a kill (it appends to storage).
- **Settings changing while open.** The interval changing mid-rest changes the boundary the next line names (the rule already reads it each tick).
- **Time edges.** `late` for the rest line is whole seconds (a tick is one second, so 0 or 1 is on time); a first tick after a long sleep reads its real lateness. The countdown's `late` is measured against the completion instant the engine computes, floored at 0.
- **Load cost.** One string and one append per ping or alert; at most one line a second even at the shortest interval.
- **Wording.** Plain keys and numbers; nothing user-facing changes.
- **Slot competition.** None: no widget changes.

## Scenarios

Fixtures: a session with `Alpha Press` (`sx-a`, capabilities `['reps','sets','load']`), a log `DiagnosticsLog(storage: InMemoryDiagnosticsStorage(), clock: ...)` as `test/wear_diagnostics_shell_test.dart` `_log()` builds it, a fixed clock the test moves. State tests are plain `test()`; screen tests are `testWidgets` with explicit pumps (the screens own a 1 s ticker, so no `pumpAndSettle`, no real `Future.delayed`).

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32101 | state with the log; a rest running 65 s (interval 30): `noteRestPing(boundarySeconds: 60)` | one event of kind `rest_ping`, session id of the session, detail `boundary=60s elapsed=65s late=5s` | the state has no such method |
| S-32102 | state without a log: both methods called; and a log whose storage throws | no exception, nothing written | a missing log would throw |
| S-32103 | a round countdown with a completion instant 3 s before `now`; and one 0.4 s before; and one in the future (clock moved back) | `noteCountdownAlert` writes `countdown_alert` with detail `timer=round late=3000ms`, `late=400ms`, and `late=0ms` | the late value would be wrong or negative |
| S-32104 | `WatchRestScreen` over a state with the log, interval 30 s, a rest started 29 s ago; pump to 31 s, then to 61 s | exactly one `rest_ping` at the 30 boundary (`boundary=30s`, `late=0s` or `1s`), a second at the 60 boundary, none between; with interval 0 (Off) no line | the screen never writes the line, or writes one per tick |
| S-32105 | `WatchLoggingScreen` over a state with the log and a countdown that ends while the screen is up; pump past it | exactly one `countdown_alert` for that countdown (not one per tick), and the shell wiring: a `WearApp` built with a log hands it to its surfaces (a rest played through the shell writes `rest_ping` into the shell's log) | the screen or the shell never reaches the log |

Readers of the changed code: `test/wear_diagnostics_shell_test.dart` (a rest line must not change its pinned event counts; check), `test/watch_rest_surface_test.dart`, `test/watch_logging_surfaces_test.dart`, `test/watch_timed_fill_test.dart`, `test/wear_rest_labels_screen_test.dart`, `test/wear_logging_layout_test.dart`, `test/wear_sensors_shell_test.dart`, `test/wear_set_caption_screen_test.dart`; any test that asserts the exact list or count of log events with a rest or countdown running (grep `events()` and `diagnostics` in `test/wear_*` and `test/watch_*` before building).

Mutation pass by the lead: the boundary arithmetic, the lateness arithmetic (sign and floor), the kind and key names, one line per ping (not per tick), one per alert, the shell's wiring, no-log safety, interval Off writes nothing.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `lib/watch/logging/watch_logging_state.dart` (D-32101), `lib/watch/logging/watch_rest_screen.dart` (D-32102), `lib/watch/logging/watch_logging_screen.dart` (D-32103), `lib/watch/app/wear_app.dart` (D-32104), new `test/wear_alert_timing_log_state_test.dart` (S-32101..S-32103) | exact code in the brief; no full suite |
| P2 | `crew-builder-watch` | new `test/wear_alert_timing_log_screen_test.dart` (S-32104, S-32105) | separate run, after P1 |
| P3 | `crew-docs-keeper` | `docs/wear_os_app.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's mutation pass; the brief names the owner-check list (38) |

## Docs delta

Stale-term sweep (`grep -rIn "rest_ping\|countdown_alert" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): no live hit; both names are new.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app.md` | ADDED | - | a `rest_ping` line for each rest ping played | S-32101, S-32104 |
| `docs/wear_os_app.md` | ADDED | - | 38. (owner) on a real Wear watch paired with a phone | S-32104, S-32105 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_alert_timing_log_state_test.dart` | S-32101 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_alert_timing_log_screen_test.dart` | S-32104 |

## Progress

- [x] P1 state, screens, shell and state tests
- [x] Lead verification, mutation pass
- [x] P2 screen and shell tests
- [x] P3 docs
- [x] Review and commit
- [ ] Owner check 38 (real Wear watch, APK reinstalled): then decide the next plan from the log (D-32106)

## Assumption Log

- A-1 (lead, 2026-11-24): measure first, because three unknowns (timer sleep, window-bound haptic, lateness) cannot be settled from code and this Mac has no Android tooling; a fix built blind could add a wake lock or a native service for a problem that does not exist, with a battery cost.
- A-2: the existing `scene` lines (lifecycle changes) and `launch` line already carry the lifecycle evidence, so no new lifecycle logging is added.
- A-3: the log cannot say whether a tap was felt: `HapticFeedback` returns nothing. The owner's own note of which taps they felt is part of owner check 38.
- A-4: scope guard (`pr-scope-guard`): about 35 production lines in four files, two test files, four doc lines; one unit.
- A-5: S-32101..S-32105 are unused (`grep -rn "S-321" test docs watch lib` empty, 2026-11-24).
