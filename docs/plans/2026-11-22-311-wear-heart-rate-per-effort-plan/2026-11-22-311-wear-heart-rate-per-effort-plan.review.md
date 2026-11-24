# Review: plan 311 (per-effort heart rate and a round's paused time on the Wear wrist) · P1+P2 · 1b61eae7..89c64c44

Verdict: APPROVE WITH FIXES
Counts (the lead's run, pasted from the evidence file — the brief forbids running tests on this PC): `flutter analyze` 174 issues, 0 errors (baseline 174); `test/wear_heart_rate_per_effort_test.dart` 25 passed; readers 1654 passed, 827 failed, every failure reproduced on the clean baseline. Guards: the brief carries no prove-red verdicts, so every guard below is unproven by me; the lead's mutation pass (evidence) killed 22/23, the 23rd argued equivalent (a set event carries no window keys).

Diff vs Predicted Files: outside the plan's named files are `docs/watch_session_capture.md` (+5, unnamed by the Docs delta, listed below) and the plan-310 bookkeeping (`310 plan.md` 2-line validator-claim correction, the 310 review file, the 311 plan and evidence files — expected).

## 1. Round identity — OK

`_metricPayload`'s round case reads `timerFor(WatchTimerKind.round)` (`watch_logging_state.dart:753`) and `_roundWindow` reads the same getter (`:850`) in one synchronous pass; `_sensorSummary` merges before the first `await` (`:705`, before `endRest` and `_startFollowOnTimer`), so the newest round timer at merge time is still the one that timed the round. When a countdown exists, the event's `startedAt` is `countdown.startedAt` (`_roundWindow`, `:849-861`), so `pauses`' `startedAt` filter keeps exactly that timer's rows and the `pausedMs` countdown is the same timer. The four worry paths:

- **second tap** — the follow-on countdown started after the previous log is this round's clock; the merge runs before the next `_startFollowOnTimer`, so it cannot pick up a newer countdown than the window's.
- **recovered workout** — `timerFor` (`watch_session_engine.dart:2240-2245`) and `timerRows` (`:261-267`) filter by the same `_session?.sessionId`, and `sensorSamples` is session-filtered too (`:226-229`): rows and samples restore together or not at all; with no countdown the fallback window sends no `pausedMs` and no pauses — the same shape as the Apple code.
- **countdown ran out, restarted** — the newest timer wins and the old timer's rows fail the `startedAt` equality.
- **round logged after the next-round countdown started** — that countdown is the round's own clock; window and pauses agree.

`_newestTimer` is session-scoped, so a previous session's countdown can never be paired with this round.

## 2. Apple parity — OK, one Minor

Rule for rule against `WatchSensorSummaries.swift` 88-121, 190-252 and `WatchLoggingState.swift` 1360-1397: same kind filter, `isFinite` and `>= lowestHeartRateBpm`, inclusive window, half-open pause bound (`at >= start && at < end`), mean clamped into `[lowest, highest]`, max = highest; `pauses` — same `startedAt` equality, sequence order, resume→`recordedAt`, then `stoppedAt`, then window end; `pausedMs` — accumulated + open pause to the earlier of stop and window end, capped at the window; kind switch — timed/hold pair without pauses, round pair with pauses, set nothing. The `steps` field Apple's timed case sends is omitted by decision D-31106 (no Wear step source), not a drift.

1. [Minor] `lib/watch/session/watch_sensor_summaries.dart:118-119` — Dart compares `toUtc().millisecondsSinceEpoch` (floors) where Swift's `wholeMilliseconds` (`WatchSensorSummaries.swift:335-337`) rounds, and Dart's `utcIso` can put six fractional digits on the wire where Apple's formatter emits three (`WatchRecords.swift:164-173`). A reading within 0.5 ms of a pause bound can count on the Dart wrist and not on the Apple one. Not fixable by this plan's port (it is `utcIso`'s wire shape, pre-existing); worth a sentence in the parity notes if the series ever claims bitwise equality. Fix: have Dart's `wireInstant` truncate to ms like the protocol's `.sss` shape. Guard: a test with a sub-millisecond pause bound.

## 3. Wire safety — OK, one Minor

`heartRate` clamps the mean into `[lowest, highest]`, so average ≤ maximum always; `fields` emits both or nothing; the kind guard keeps the pair and `pausedMs` on rounds only (`watch_logging_state.dart:781-816`, `:766`); `pausedMs > 0` only, so the key is absent when zero or when no countdown exists. The validator already knows the fields (`message_validator.dart:141-157`: the pair on timed/round/hold, `pausedMs` on round) and the phone's importer already reads them (`watch_session_importer.dart:1756, 1787, 2419, 2423`). No downstream hash or exact-payload comparison: entries are keyed by `entryId`/`messageId`, and the reader re-run found no new failure.

2. [Minor] `lib/watch/logging/watch_logging_state.dart:756-760` vs `lib/core/sync_protocol/message_validator.dart:571` — the sender caps `pausedMs` at `floor(end) − floor(start)` (endpoint floors), the validator measures `floor(end − start)` (floor of the difference): with sub-millisecond fractions on both instants the validator's window can be 1 ms shorter than the sender's cap, and an entry whose `pausedMs` equals the cap would be refused. I traced reachability: every real writer's pause sum floors its own intervals, so the sent value stays ≤ the validator's window unless the pause begins within the countdown's first millisecond or a mirrored/hand-built row carries `accumulatedPauseMs ≥ window` — reachable only off-wrist today. Fix (if ever needed): cap at the validator's own measure, or truncate the window to ms as in finding 1. Guard: S-31103's cap arm run through the validator with a µs-offset clock.

## 4. Tests — Defect: Major

S-31105's post-window reading (200 @ 10:15 against a 10:05–10:10 window) is really outside and its presence is really asserted (avg 120 / max 140 fail if it counts). S-31107's readings sit on both sides of both pause bounds (0:10 before, 0:20/0:30 inside, 0:40 after the 0:15→0:35 pause) and its rows come from the real engine (`startTimer`/`pauseTimer`/`resumeTimer`), not hand-built ones. S-31108's over-long round is refused for the length's reason: the same shape with `pausedMs: 20000` is accepted, so the refusal is the bound's and not a missing field. Both arms of open-at-log vs resumed, of stop vs no-stop, and the merge for timed, hold and round are covered; the set's kind guard is pinned by S-31105's third test (the M22 mutant is equivalent per the evidence).

3. [Major] `lib/watch/logging/watch_logging_state.dart:754` — the `countdown == null` arm (no `pausedMs`, fallback window from `_roundWindow:851-859`) has no test: every round test in the file starts a countdown first, yet `canLog` (`watch_logging_state.dart:237-239`) does not require one, so a round logged before any countdown exists is a reachable path a regression in the null arm (or in `_roundWindow`'s fallback) would pass green. Fix: one test in `S-31107` logging a round on a fresh `sports` surface with no countdown, asserting no `pausedMs` key and a pair over the fallback window. Guard: that test.
4. [Minor] `test/wear_heart_rate_per_effort_test.dart:459-485` — S-31106's hold test builds readings at 10:09:00/10:09:30 only and never asserts the entry's window bounds; the plan's fixture ("a hold effort with the same readings") includes a reading after the window, and none is present, so the hold path is never shown to reject a post-window reading the way the timed path is. Fix: add the 200 bpm reading past the window and assert max stays 140.

## 5. Docs — OK

Every sentence of the new `docs/wear_os_app_sensors.md:51-86` paragraph reads true against the code (log-time summary, set bare, half-open pause, `pausedMs` cap and absence rules, `timerRows`, validator acceptance), and all 19 quoted test names exist verbatim in `test/wear_heart_rate_per_effort_test.dart` (checked each by reading the file). `docs/wear_os_app.md:584-590` owner check 26 matches the behaviour (pair on timed and round, paused length shown, no dip from the paused seconds, nothing when heart rate is refused). No sentence claims something no test pins without marking it; owner check 26 is the only unproven claim and is marked owner. The Docs delta table's three rows are all applied. One edit the table does not name: `docs/watch_session_capture.md:255-260` now says the Dart twin sends per-entry heart rate and `pausedMs` — the claim is true of the code, but the Docs delta table does not list it.

## Assumption Log rulings

- A-1 (importer stores per-effort heart rate, bounds as quoted): ratified — the importer reads the keys and the validator rules are at the quoted lines.
- A-2 (`recordedAt` is the instant of each state change): ratified — `pauseTimer`/`resumeTimer`/`stopTimer` stamp `recordedAt` with the same `now` they write `pausedAt`/`stoppedAt` from (`watch_session_engine.dart:2087-2117`).
- A-3 (scope guard, ~90 production lines): ratified — 3 lib files, 1 test file, docs; inside the budget.

## Scenario coverage

S-31101 → `readings inside the pause are left out, the resume instant is kept` + `without the exclusion every reading counts`; S-31102 → all four arms tested; S-31103 → all four arms tested; S-31104 → both sessions/kinds tests; S-31105 → three tests; S-31106 → one test (finding 4); S-31107 → three tests, the no-countdown arm missing (finding 3); S-31108 → both tests; S-31109 → four tests. None MISSING outright; finding 3 is a missing arm.

## Plan text vs code (one line each, not fixed)

- Plan S-31106 says "a hold (drill) effort with the same readings"; the test builds different readings and drops the post-window one (finding 4).
- Plan D-31102/D-31104 lean on `wireInstant` "at the resolution the wire writes it"; in Dart `wireInstant` is an identity round trip that preserves microseconds (`wire_timestamps.dart:11-17`), not the ms truncation the Apple `wireInstant` performs — the basis of findings 1 and 2.

## Overall

APPROVE WITH FIXES — no blocker. The port matches Apple rule for rule and the wire cannot be broken by a real wrist; add the missing no-countdown round test (finding 3), ideally with finding 4's stronger hold fixture, and note findings 1-2 in the series' parity notes.

## Fixes applied by the lead (2026-11-23)

- Finding 3 (Major): added `a round logged with no countdown running sends no pausedMs and a pair over its fallback window` to `S-31107` (no countdown, a 200 bpm reading before the 3-minute fallback window, readings 100 and 140 inside it: pair 120/140, no `pausedMs`). Killed a mutant that made the no-countdown arm send 5000.
- Finding 4 (Minor): the S-31106 hold test now also stores 200 bpm readings before and after the 1-minute window. Killed two mutants (the hold's window ending 10 minutes late, starting 2 minutes early).
- Findings 1 and 2 (Minor): not changed; they come from `utcIso` carrying microseconds and are parity notes for the series, not defects of this plan.
- Counts: `test/wear_heart_rate_per_effort_test.dart` 26 passed (was 25).
