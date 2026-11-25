# Review: plan 321
Verdict: APPROVE

Base `cc13b12a` · working tree · diff scoped with `git-diff cc13b12a --stat`: 9 files — plan md, `docs/wear_os_app.md`, `docs/wear_os_app_verification.md`, `lib/watch/app/wear_app.dart`, `lib/watch/logging/watch_logging_screen.dart`, `lib/watch/logging/watch_logging_state.dart`, `lib/watch/logging/watch_rest_screen.dart`, `test/wear_alert_timing_log_screen_test.dart`, `test/wear_alert_timing_log_state_test.dart`; untracked: evidence and this review. Matches the plan's Predicted Files (P1/P2/P3); nothing outside. Tests not run (brief forbids); counts taken from the brief's facts: state test 6/6, screen test 5/5, analyze 174 issues 0 errors (baseline), mutation pass 16/16 killed. Full-suite counts remain with the lead (evidence placeholders are theirs to fill).

## Answers to the brief's four questions

1. **`_pingIfOwed` line/ping pairing — no divergence path.** `WatchRestPing.isOwed` returns false when `restId == null || elapsed == null` (`watch_rest_ping.dart:37`) and when `interval <= 0` (`watch_rest_ping.dart:45`), so `owed == true` implies `elapsed != null && interval > 0`. The screen's guard `if (elapsed != null && interval > 0)` (`watch_rest_screen.dart:95`) is therefore always satisfied when reached, and `noteRestPing` runs before `widget.haptics.playRestPing()` (`watch_rest_screen.dart:96-100`): the ping can never play without its line. The reverse — a line for a tap that never arrives — happens only if `playRestPing` does not produce a vibration; that is D-32102's stated intent (line-before-tap) and the doc sentence says so. The screen and the note compute the boundary from the same `elapsed`/`interval` locals in one synchronous pass, and `noteRestPing` re-reads `restElapsedSeconds()` on the same clock with no await between, so the detail cannot name a different second.
2. **One milestone, one `countdown_alert` — guaranteed.** `WatchTimerHaptics._announced` is keyed on `timer.recordId` and `if (!_announced.add(timer.recordId)) continue;` (`watch_timer_haptics.dart:64`) drops every poll after the first. The poll instance lives across ticks and lifecycle changes: `_haptics` is created once in `initState` (`watch_logging_screen.dart:115`), and the `resumed` hook calls the same `_refresh()` (`watch_logging_screen.dart:133-135`) as the 1 s ticker, so a milestone drained by a resumed refresh cannot be re-emitted by the next tick. A new round is a new row id and owes its own line — intended (D-32103). The screen test pins this: four further ticks after the alert add none (`test/wear_alert_timing_log_screen_test.dart:336-343`).
3. **No test found that cannot fail; one loosened assertion (Minor 1); the shell real-clock case is not practically flaky (Minor 2).** See findings.
4. **Docs — no overclaim found; all four Docs delta rows applied.** The `wear_os_app.md` sentence says the line is written "just before the tap, so a tap that does not arrive still leaves its line" (true, `watch_rest_screen.dart:96-100`) and never says the log shows whether a tap was felt — owner check 38 puts "writing down which taps you felt" on the owner, and the check's decision tree mirrors D-32106 without claiming the timing changed. One unguarded clause: see Minor 3.

## Findings

1. [Minor] `test/wear_alert_timing_log_state_test.dart:121-134` — the plan's S-32102 fixture says "no exception, nothing written", but both S-32102 cases assert only `returnsNormally`; a note that swallowed the error yet left a partial or bogus write would still pass. Smallest fix: after the throwing-storage notes, `expect(log.events(), isEmpty)`. Guard: the added assertion (fails if the note ever writes before the storage throws).
2. [Minor] `test/wear_alert_timing_log_screen_test.dart:378` — the shell case runs on the wall clock: `restBase = DateTime.now().toUtc().subtract(const Duration(seconds: 31))` (line 366) pins the rest's start 31 s back, and every read after that uses real time, so elapsed = 31 s plus the real seconds spent between line 366 and the ping tick. The RegExp `3[12]s late=[12]s` tolerates 2 s of that drift; only a ≥ 2 s stall of the test process between two synchronous statements (elapsed 33+, `late=3s`) fails it. Not practically flaky, but the slack is a machine-dependent margin, not a fixed fixture; if it ever reddens on a loaded runner, this is the line to widen or clock-inject, not to re-run blindly.
3. [Minor] `docs/wear_os_app.md:320` — "the line is written just before the tap, so a tap that does not arrive still leaves its line" is true of the code but unguarded: no test plays a failing/throwing haptic and asserts the line still exists. Smallest fix: a `_RecordingHaptics` variant whose `playRestPing` throws, asserting the `rest_ping` line remains (would fail if the note moved after the play).

No blockers, no majors. The UI-standards ratchet is untouched (no allowlist entry in the diff), and the changed screens introduce no raw piece: the only control in the touched hunks is the pre-existing explicit-shape `FilledButton`.

## Docs delta

- `docs/wear_os_app.md` ADDED `rest_ping` sentence -> applied (diagnostics-log paragraph, line 320; true, tied to S-32101/S-32104; ordering clause unguarded -> Minor 3)
- `docs/wear_os_app.md` ADDED owner check 38 -> applied (real-watch check; felt-tap note and decision tree stay with the owner/D-32106, no overclaim)
- `docs/wear_os_app_verification.md` ADDED `test/wear_alert_timing_log_state_test.dart` -> applied (names and quoted details match the file on disk)
- `docs/wear_os_app_verification.md` ADDED `test/wear_alert_timing_log_screen_test.dart` -> applied (matches cases 1-5 incl. the shell row)
- No doc edit the table does not name; stale-term sweep's "no live hit" stands (both names are new in this diff).

## Scenario coverage

- S-32101 -> `test/wear_alert_timing_log_state_test.dart` · `S-32101 a ping 5 s past its 60 s boundary is noted once, with the session id and the exact detail` (exact detail, kind, session, once)
- S-32102 -> `test/wear_alert_timing_log_state_test.dart` · both `S-32102` tests (no-log state and throwing storage return normally; "nothing written" half loosened -> Minor 1)
- S-32103 -> `test/wear_alert_timing_log_state_test.dart` · the three `S-32103` tests (3000 ms, 400 ms, future instant floored at 0)
- S-32104 -> `test/wear_alert_timing_log_screen_test.dart` · `one rest_ping per boundary, none between`, `a tick that lands after a gap reads its real lateness`, `interval Off writes nothing` (exact details, haptic counts, 90 silent ticks)
- S-32105 -> `test/wear_alert_timing_log_screen_test.dart` · `a countdown that ends writes one countdown_alert` (one line, recomputed lateness, four ticks add none) and `the shell hands its log to the surfaces` (shell log reaches the rest surface)
- Guard redness: the brief carries no `prove-red` verdicts; the mutation pass (16 mutants, all killed — kinds, lateness sign/floor/units, boundary floor, per-tick and never-written lines, shell wiring, no-log safety, ping-not-played) is the evidence the plan cites; treated as met, unproven by prove-red.

## Assumption Log rulings

- A-1 measure first -> ratify (no Android tooling here; the log lines are the cheapest instrument).
- A-2 scene/launch lines carry the lifecycle -> ratify (`wear_app.dart:219` writes `scene` lines; no new lifecycle logging needed).
- A-3 the log cannot say whether a tap was felt -> ratify (`HapticFeedback` returns void; owner check 38 owns the felt-tap note).
- A-4 scope ~35 production lines, one unit -> ratify (actual: 59 inserted lines across the four `lib/watch/` files, still one unit).
- A-5 S-321 ids unused at seed time -> ratify (moot: the ids are now used by the two test files and the docs).
