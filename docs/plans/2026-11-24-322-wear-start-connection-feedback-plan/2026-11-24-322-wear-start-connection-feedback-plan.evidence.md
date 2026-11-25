# Plan 322 — the Start screen's phone-connection feedback (evidence)

P3 (docs keeper), 2026-11-25, from the code and the tests on disk.

## What the units changed

- 322a (commit `944511a9`): `lib/watch/start/watch_phone_status.dart` (new) —
  the three-state `WatchPhoneReachability` (`unknown`, `reachable`,
  `unreachable`), `WatchPhoneStatus.sentence` (null for unknown), and the copy
  class `WatchStartConnectionCopy` holding the Apple words. The transport
  gained `WatchPhoneReachability get reachability`, the private
  `_reachabilityKnown` flag and `_observeReachable` (a failed `status()` read
  counts as no answer), plus the public `onReachabilityChanged` callback fired
  only for news — `lib/watch/app/wear_watch_transport.dart`. The Start screen
  takes `phoneStatus` and renders the one `bodySmall` status line at the end
  of its scrolling list — `lib/watch/start/watch_start_screen.dart`. The shell
  wires the callback to a `setState` and passes `phoneStatus` —
  `lib/watch/app/wear_app.dart`. New tests `test/wear_phone_reachability_test.dart`
  (S-32201, the state half of S-32202).
- 322b (commit `03b26285`): `lib/watch/start/watch_sync_progress.dart` (new) —
  the ported `WatchSyncProgress` (quiet 2 s after the newest reply once the
  routines arrived, cap 20 s, the seven reply types, injected clock,
  `begin`/`noteArrival`/`isActive`/`endedWithoutAnswer`). The orchestrator owns
  one as `progress`: `sync()` begins it, `catchUp` only when reachable, and
  `receive()` notes the envelope's type in a `finally` —
  `lib/watch/start/watch_sync_orchestrator.dart`. While `isSyncing` the Start
  screen replaces the Sync button with the `Syncing…` row (one `Syncing`
  `Semantics` label, children excluded) and shows `phoneProblem` —
  `watch_start_screen.dart`. The shell drives a 500 ms `Timer.periodic` only
  while a sync waits (`isFollowingSync` test-visible), records
  `progress.endedWithoutAnswer` at the end of a manual sync as the no-answer
  line, and clears it on any reply frame — `wear_app.dart`. New tests
  `test/wear_sync_progress_test.dart` (S-32203, S-32204),
  `test/wear_start_connection_screen_test.dart` (S-32205) and
  `test/wear_start_connection_shell_test.dart` (S-32206).
- 322c (commit `b81d435b`): `lib/watch/start/watch_sync_notice.dart` (new) —
  `deriveSyncNotice` (rest windows neither counted nor aged; unreachable says
  `waiting(count)` at once; otherwise the oldest `recordedAt` must be at least
  90 s old) and `syncNoticeDeadline` for the one-shot timer. The engine gained
  the storage-order `unconfirmedObservations` getter —
  `lib/watch/session/watch_session_engine.dart`. The Start screen renders
  `syncNotice`; the shell computes the line at build and schedules one one-shot
  timer, re-armed on a frame arrival, a reachability change, a Sync and a
  session start or end (`_scheduleNoticeCheck`) — `wear_app.dart`. New tests
  `test/wear_sync_notice_test.dart` (S-32207) and the S-32208/S-32209 shell
  cases.

## Scenarios -> tests

| Scenario | Test file | What it asserts |
|---|---|---|
| S-32201 | `test/wear_phone_reachability_test.dart` | group `S-32201 phone reachability`: a fresh transport is unknown and `isPhoneReachable` false; the platform's answer decides (unreachable, then reachable); a failed read leaves it unknown and fires no callback; a `reachability` event flips the value with the callback once per change and silent on a repeat; a `state` event carries the answer too, same silence; the first answer is news even when it is false |
| S-32202 | `test/wear_phone_reachability_test.dart` (the sentences); `test/wear_start_connection_screen_test.dart` (the screen); `test/wear_start_connection_shell_test.dart` (the shell) | `unknown says nothing, an answer says the Apple words` (null / `Phone connected` / `Phone not reachable`); on screen at 300 dp nothing for unknown or null, one of the two sentences for an answer, no overflow and scroll-reachable at 192 dp with Sync still tapping, the status line the last list item of the roomy layout and above the phone hint; in the shell a cold start says nothing, the first answer shows its line, a change redraws the idle screen with `isTicking` false, and the `reachability` log line stays one per change |
| S-32203 | `test/wear_sync_progress_test.dart` | group `S-32203 the ported arithmetic (WatchSyncProgressTests.swift)`: inactive before begin, active after; a routines reply alone ends the sync at exactly 2 s quiet; later batches restart the quiet window; no reply ends at the 20 s cap; a foods reply cannot satisfy the routines gate; a begin while running continues the window and a later one is fresh; a non-reply type neither ends nor extends; replies in any order end at the newest; the bests reply keeps the window until its own quiet; a straggling bests reply does not revive it; `endedWithoutAnswer` true only after the cap with no routines |
| S-32204 | `test/wear_sync_progress_test.dart` | group `S-32204 the orchestrator feeds the window`: `sync` leaves the window active; a `routines_down` arrival is noted and two quiet seconds end the sync with an answer; a frame whose handler throws (`WatchEmissionRejected`) still notes its arrival; `catchUp` begins the window only when reachable |
| S-32205 | `test/wear_start_connection_screen_test.dart` | group `S-32205 the Syncing row and the no-answer line (plan 322b)`: at 300 dp `isSyncing` shows the row with its own spinner and no Sync button, and `false` restores it; at 192 dp both states overflow-free; the problem line beside the status line and after it, none without one; everything at once at 192 dp scroll-reachable; the row exposes exactly one `Syncing` semantics label |
| S-32206 | `test/wear_start_connection_shell_test.dart` | group `S-32206 the shell follows the sync window (plan 322b)`: a manual Sync with no reply — row while under the cap, no verdict before it ends, at the cap the row gone and the no-answer sentence shown; a `routines_down` reply ends the wait with no line; any reply (`preferences_down`) clears the line; a new Sync clears it at once; a launch catch-up shows the row and never says no answer; `isTicking` and `isFollowingSync` false once the window ends; the tick runs only while a sync waits |
| S-32207 | `test/wear_sync_notice_test.dart` | groups `S-32207 deriveSyncNotice` / `rest windows are neither counted nor aged` / `syncNoticeDeadline` / `the engine counts the unconfirmed`: nothing pending says nothing for every reachability; unreachable says `1 entry` / `2 entries` at once with the rest window between them uncounted; a reachable phone is silent until the oldest entry is 90 s old (89 s silent, exactly 90 s shown) and the count is every pending entry; unknown gets the same grace; a rest-only list never counts or ages; the deadline is the oldest `recordedAt` plus the grace, order-independent, unmoved by an older rest window; the getter counts a set and its rest, a receipt removes the set, and rows of a second session are included |
| S-32208 | `test/wear_start_connection_shell_test.dart` (the shell); `test/wear_start_connection_screen_test.dart` (the line's place on the screen) | group `S-32208 the waiting line (plan 322c)`: unreachable shows `1 entry waiting for your phone` at once with no ticker and no sync tick; a `receipt` clears the line; a reachable phone waits out the grace (silent at 89 s, the one-shot fires at 90 s); two sets say two entries; a reachability change re-arms the grace timer (a frame delivered while unreachable holds no timer); the radio silent, boot itself arms the timer; a frame arrival re-arms it; on the screen the waiting line reads the count, sits after the problem line and the status line, and fits at 192 dp |
| S-32209 | `test/wear_start_connection_shell_test.dart` (asserted inside the S-32208 and S-32206 cases) | after each case settles: `isTicking` false (`a finished session runs no ticker (plan 281)`) and `isFollowingSync` false — no ticker and no sync tick on the idle Start surface |

## Mutation pass (the lead)

- 322a: 12 mutants; one survived the first run — the state-changed event
  bypassing the `_observeReachable` helper (a mutated copy of the switch arm
  read the bool directly) — killed after `a state event carries the answer
  too, and a repeat is silent` was added.
- 322b: 21 mutants; one survived — the sync tick never cancelling itself —
  killed after the shell got the test-visible `isFollowingSync` and the two
  assertions (`the idle surface runs no ticker once the window ends`, `the
  sync tick runs only while a sync waits`); two anchors needed fixing after
  dart format, then all 21 were killed.
- 322c: 16 mutants; four survived the first run: the deadline decided by the
  newest entry (killed by the two-entry case `the oldest of two sets 30 s
  apart decides, in either order`); three timer re-arm triggers, of which the
  boot one was redundant with the boot's own ticker call and was removed from
  production, and the reachability one needed the case with a frame delivered
  while unreachable (`a reachability change re-arms the grace timer`).

- Review (CHANGES REQUESTED, 0 blockers, 2 majors, 3 minors) closed by the lead: a case pins that a just-finished workout's own end
  counts as an entry (one set and the end read `2 entries waiting for your phone`); `227-class` removed from the verification entry (the
  screen test has 300 and 192 dp cases only); check 39's last clause finished; `_followSync` returns when not mounted; the resume
  catch-up sentence marked as true by code identity (no test drives a resume).
- The first full suite found two regressions the reader list had missed: `test/wear_app_test.dart` S-28020 and S-31416 (a launch
  catch-up with the phone reachable now shows the `Syncing…` row, so the Sync button was absent and the spinner kept `pumpAndSettle`
  busy). Fixed in the test's harness (its orchestrator gets an injected sync clock that `_open` moves past the 20 s cap); no
  production change.
- Full suite (final): 9786 passed, 4 skipped, 6 failed, the six known failures of `test/day_key_repair_test.dart`.
- Analyze: `174 issues found`, 0 errors, equal to the baseline.

## Not verified

- Whether a real Wear watch reports the phone going away, and how long that
  takes (owner check 39, `docs/wear_os_app.md`).
- The look of the three lines and the Syncing row on a real round watch
  (owner check 39).
- The no-answer window on a real radio (owner check 39).
