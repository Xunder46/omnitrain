# Plan 321 — the wrist's `rest_ping` and `countdown_alert` timing lines (evidence)

P3 (docs keeper), 2026-11-24, from the code and the tests on disk.

## What the units changed

- 321 (P1/P2): `WatchLoggingState` takes an optional
  `DiagnosticsLog? diagnostics` (plan 321, D-32101) and offers two notes:
  `noteRestPing({required int boundarySeconds})` writes one `rest_ping` line
  with the session id of the active session and the detail
  `boundary=<n>s elapsed=<m>s late=<m-n>s` (whole seconds, the elapsed read at
  the note), and `noteCountdownAlert(WatchTimerMilestone)` writes one
  `countdown_alert` line with the timer's kind and the detail
  `timer=<kind> late=<ms>ms` (whole milliseconds against the completion
  instant, floored at 0) — `lib/watch/logging/watch_logging_state.dart`.
  Both notes do nothing without a log, and a storage that throws leaves the
  caller untouched (the log's own `note` never throws).
- The rest screen writes the line just before the tap:
  `_WatchRestScreenState._pingIfOwed` computes the boundary the rule stood for
  as `(elapsed ~/ interval) * interval` from the same two numbers it already
  passes the rule, calls `noteRestPing` before `haptics.playRestPing()`, and
  writes nothing when the rest is not running or the interval is Off —
  `lib/watch/logging/watch_rest_screen.dart`.
- The logging screen writes its line per milestone, not per tick:
  `WatchLoggingScreen._refresh` calls `noteCountdownAlert(milestone)` before
  `haptics.play(milestone)` for each milestone its poll returns —
  `lib/watch/logging/watch_logging_screen.dart`.
- The shell hands its log down: `WearAppState._logging` is built with
  `diagnostics: widget.diagnostics`, so a rest played through the shell writes
  into the shell's own log — `lib/watch/app/wear_app.dart`.

## Scenarios -> tests

| Scenario | Test file | What it asserts |
|---|---|---|
| S-32101 | `test/wear_alert_timing_log_state_test.dart` | group `S-32101 the rest ping line`, test `S-32101 a ping 5 s past its 60 s boundary is noted once, with the session id and the exact detail`: one event of kind `rest_ping`, the session id, detail `boundary=60s elapsed=65s late=5s` |
| S-32102 | `test/wear_alert_timing_log_state_test.dart` | group `S-32102 nothing the note can throw`: a state built without a log returns from both notes, and a log whose storage throws on append leaves both notes normal |
| S-32103 | `test/wear_alert_timing_log_state_test.dart` | group `S-32103 the countdown alert line`: `timer=round late=3000ms` for a tap 3 s after the completion instant, `late=400ms` for 400 ms, and `late=0ms` (never negative) for a completion instant in the future, the clock moved back |
| S-32104 | `test/wear_alert_timing_log_screen_test.dart` | group `S-32104 the rest screen lines`: one `rest_ping` per boundary and none between (`boundary=30s elapsed=30s late=0s` at 30, nothing for elapsed 32..59, `boundary=60s elapsed=60s late=0s` at 60, 61 adds nothing); a tick that lands after a gap reads its real lateness (elapsed 37 after one 37 s step: exactly one line, `boundary=30s elapsed=37s late=7s`, not one per skipped multiple); interval Off writes nothing in 90 ticks, log and haptic both |
| S-32105 | `test/wear_alert_timing_log_screen_test.dart` | group `S-32105 the countdown line and the shell`: a round countdown that ends while the screen is up writes exactly one `countdown_alert` for it (its detail computed against the countdown's own length; four further 1 s ticks add none), and a `WearApp` built with a log hands it to its surfaces — the rest surface played through the shell writes `rest_ping` lines (`boundary=30s`, elapsed 31 or 32) into the shell's log |

## Mutation pass (the lead)

16 mutants, all killed: the two kind names renamed; the rest lateness sign
flipped; the rest elapsed replaced by the boundary; the countdown lateness not
floored; the countdown lateness in seconds; the timer kind dropped; the session
id dropped; the no-log guard removed in each note (2); the boundary floor
lost; a rest line on every tick; the rest line never written; the countdown
line never written; the shell's log not handed; the ping itself not played.

- Review minors (APPROVE, 3 minors) closed by the lead after the review: the
  throwing-store case also asserts nothing reached the store; a new case
  `S-32104 the line is written before the tap is played` (an order-recording
  haptics counts the `rest_ping` lines at the instant the ping plays); a 17th
  mutant (the note moved after the ping) is killed by it. The shell case's
  real-clock margin (elapsed 31 or 32 s) is left as is.
- Full suite (before those two small additions): 9718 passed, 4 skipped, 6
  failed, the six known failures of `test/day_key_repair_test.dart`; the two
  new files and the docs contract tests re-run green after them (12 and 54
  passed).
- Analyze: `174 issues found`, 0 errors, equal to the baseline.

## Not verified

- Whether the Wear timers fire on time with the screen off (owner check 38, a
  real Wear watch, `docs/wear_os_app.md`).
- Whether the haptic call vibrates with the window hidden (owner check 38, a
  real Wear watch, `docs/wear_os_app.md`).
