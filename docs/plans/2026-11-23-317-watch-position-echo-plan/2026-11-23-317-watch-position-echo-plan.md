# Plan 317 — A late phone snapshot can no longer pull the watch back to the exercise it just left (Apple Watch and Wear OS wrists)

Status: seeded 2026-11-23. Planned as one rule built on both watch stacks from one shared contract file: 317a the Wear wrist (Dart), 317b the Apple wrist (Swift), then the protocol text and docs. Base commit: `8cbe523f`. Analyze baseline: 174 issues, 0 errors (re-measure before building). Owner asked 2026-11-23: "plan the watch-side fix and cover both platforms". No phone change is needed for the fix (D-31706).

## What happened and why

Owner's holds workout of 2026-11-23 (phone-created session `session-1795476837864`, Apple Watch): three times the first hold started right after moving to the next exercise was adopted by the phone on the PREVIOUS exercise (23:39:07, 23:40:47, 23:47:59 UTC), leaving a stray timer value, a phantom "timer in progress" and, once, an extra hold row. The phone-side clean-up is committed (`e853b8f1`). The root cause, reproduced on the Apple engine by `watch/watchos/Tests/WatchSessionEngineTests/WatchHoldSlotAfterJumpTests.swift` (`testV3bStalePhoneSnapshotAfterTheJumpThenStart`, 9 tests, 2 assertions red on purpose): the watch moves to exercise B and tells the phone (`session_lifecycle`), the phone answers a request with a `session_snapshot` that was built before it applied that move (log: the phone's `frame_sent session_snapshot delivered` line precedes its `phone_state exercise=N` line at 23:39:04 and 23:40:46), and the watch applies the snapshot's `currentExerciseIndex`, which is the old exercise A. The watch's only staleness check is "older than the newest snapshot already applied" (`WatchSessionEngine.swift` `applySnapshotExclusive` 609-717; the Dart twin `lib/watch/session/watch_session_engine.dart` 640-700), which this snapshot passes. The next `startWork` then names A. The owner's copied diagnostics are in the session transcript, not on disk. The correct cases in the log (jumps at 23:37:05, 23:41:50, 23:48:25, 23:54:07, 23:55:26) had no phone snapshot in flight at that instant.

The Wear wrist is a port of the same engine and has the same snapshot rule, so it has the same hole.

## Goal and acceptance

A snapshot from the phone keeps applying structure, status, revision, timers, entries and everything else it carried, but it no longer moves the wrist's position BACK to an exercise the wrist moved away from a moment ago. The wrist's own jump wins over a phone snapshot that could not have known about it. Everything else about position stays: a real phone move (the lifecycle frame, a phone tap pulling the wrist to another exercise) and plan 54's "a running phone hold names its exercise" are untouched.

Acceptance: S-31701..S-31719 green on both stacks and each guard red without its change (the Apple red test `testV3b…` turns green); the same contract file read by both stacks; `flutter analyze` at most 174 issues, 0 errors; `swift test --filter WatchSessionEngineTests` green (1,610 tests incl. the new ones); no new failure in the watch/wear reader set against a clean checkout; Docs delta applied. Not provable without real devices: owner check 33 (the Apple Watch app must be rebuilt and reinstalled; the Wear APK reinstalled).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-31701 | **The echo rule.** When the wrist applies a `session_snapshot` for the session it holds, it keeps its own current exercise instead of the snapshot's position when ALL hold: (a) the wrist moved its own position (a pager jump, the menu, the rest Next, an advance) and remembers it as a move `(leftSlotId, toSlotId, atMs)` in its own clock; (b) the snapshot's position resolves, in the snapshot's own ladder, to the slot `leftSlotId` the wrist left; (c) the snapshot's envelope `sentAt` is earlier than `atMs + 10000` ms (`positionEchoWindowMs`); (d) the wrist's current slot is still in the snapshot's ladder. Then the new row's `currentExerciseIndex` is the index of the wrist's current slot in the snapshot's ladder. Everything else in the snapshot applies as today. | root cause above; `WatchSessionEngine.swift` 696-700; Dart `watch_session_engine.dart` 676-684 |
| D-31702 | The window and the comparison cross two clocks (the snapshot's `sentAt` is the phone's, the move instant the wrist's). This is the one rule in the snapshot protocol that does; it is bounded by the window (10 s, far above the seconds two paired devices drift) and by condition (b), so a skew only ever decides whether an echo of a slot the wrist just left is held. Stated as an explicit exception beside the "only the sender's own clock" sentence in PROTOCOL.md. A snapshot sent more than 10 s after the wrist's move that names the left slot is taken as the phone's own decision and applies. | PROTOCOL.md 530-545 ("uses only the sender's own clock") |
| D-31703 | Moves are remembered in memory, the last 8, per held session; a relaunch forgets them (a snapshot arriving after a relaunch inside the window applies as today: pinned by S-31713 as the known limit). Which paths record a move: every wrist-initiated change of position through the engine's own transition (`selectExercise`, `advanceExercise`, and whichever other callers reach `_transitionTo` / its Swift twin with a changed index); never a snapshot, a phone lifecycle or a phone `structure_change`. | `watch_session_engine.dart` 385-415, 1630-1676; Swift twin |
| D-31704 | A kept position writes ONE diagnostics note (`position_kept`, with the slot ids: `kept=<current> echo=<left>`; opaque ids, never a name) on both wrists, so the next copied log shows it. | owner's request for slot ids in logs (`8cbe523f`), plan 143 D-14307 |
| D-31705 | One shared contract file `watch/contract/watch_position_echo_contract.json` (ladder, moves, snapshot, expected slot) read by BOTH stacks' tests, as the rest-ping and logging contracts are; each stack's test also asserts the case count so a case cannot be dropped on one side. The lead writes the contract before any builder run. | `watch/contract/*.json`, `test/rest_ping_contract_test.dart` |
| D-31706 | Out of scope: any wire or phone change (a position stamp on the snapshot would be the more exact fix, but needs the schema, both validators and the phone sender; the echo rule needs none and is receiver-only), the symmetric rule on the phone for a stale watch snapshot, plan 54 timer adoption pulling the position (by design, Apple variant V7), and persisting moves across relaunch. | PROTOCOL.md; `WatchHoldSlotAfterJumpTests` V7 |
| D-31707 | Apple specifics: new function names in `watch/watchos/Sources` avoid the append-only guard's banned verbs (update, delete, remove, replace, edit, overwrite, write, clear, purge, wipe, reset, drop, truncate, erase, forget, modify, mutate, destroy, set); the Swift builder's Done list includes `swift test --filter WatchSessionEngineTests` (filtered runs never select the guard). Only the engine package changes (no SwiftUI): `swift test` is the proof; the owner rebuilds the watch app for the device. | `crew.md` playbook (r), (ac) |

## Input-reality checklist

- **Writers/units.** The wrist's own moves (one writer: the engine transition) and every incoming snapshot (one reader: `applySnapshot`). Units: milliseconds (UTC). No new stored field: the moves list is memory.
- **Lifecycle.** A session ending, a different session id in the snapshot, or a new session: the moves list is bound to the held session id and dropped with it. A snapshot naming another session never reaches the rule (refused or replacing before it). A relaunch forgets the moves (D-31703, S-31713).
- **Settings changing while open.** None.
- **Time edges.** Strict `<` at the window: sentAt `atMs+9999` kept, `atMs+10000` applies; a snapshot sent before the move (negative offset) is held. A wrist clock that jumps backwards (NTP) is not special-cased: the window is bounded by the 8 remembered moves.
- **Load cost.** One list scan of at most 8 moves and one ladder lookup per snapshot.
- **Wording.** Diagnostics note text only (D-31704).
- **Slot competition.** A phone structure change that removes the wrist's current exercise while a move is remembered: condition (d) fails and the snapshot's position applies (S-31709). The phone's own lifecycle move arriving inside the window is a different frame and is never held (S-31712).

## Scenarios

Contract cases use a ladder `a, b, c` (ids `sx-a`, `sx-b`, `sx-c`), times in ms relative to the wrist's move at 0. "keep X" = the stored position is slot X after the snapshot; "apply X" = the snapshot's own position is taken. Each case is one entry in `watch_position_echo_contract.json`; both stacks run all of them.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-31701 | wrist moved a→b at 0; snapshot (position a) sentAt +1000 | keep b | the snapshot's position a replaces b (the owner's bug) |
| S-31702 | same move; snapshot (position a) sentAt −5000 (built before the move) | keep b | same |
| S-31703 | boundary: sentAt +9999 then, in a second case, +10000 (both position a) | +9999 keep b; +10000 apply a | an unbounded rule would hold a real phone move forever; a missing rule applies both |
| S-31704 | wrist moved a→b; snapshot position c sentAt +1000 (the phone moved elsewhere) | apply c | a rule that ignores every position would swallow a real phone move |
| S-31705 | wrist moved a→b; snapshot position b sentAt +1000 (the phone has caught up) | keep b (applies b) | no difference expected: pins that a confirming snapshot is not treated as an echo |
| S-31706 | wrist moved a→b at 0 then b→c at 2000; snapshot position a sentAt +3000 | keep c | a rule remembering only the last move would take a |
| S-31707 | wrist moved a→b at 0 then back b→a at 3000; snapshot position b sentAt +4000 | keep a | the second move's left slot would be forgotten |
| S-31708 | no wrist move; snapshot position b | apply b | an always-hold rule would freeze position |
| S-31709 | wrist moved a→b; snapshot ladder `a, c` (b removed by a structure change), position a sentAt +1000 | apply a | condition (d) missing would point at a slot that is gone |
| S-31710 | engine-level: wrist moved a→b; a snapshot echoing a at +1000 that ALSO carries a new phone entry on slot c and a running `rest` timer | position keeps b; the entry is stored and the timer adopted exactly as without the echo | an implementation that refuses the whole snapshot would drop the entry and timer |
| S-31711 | the owner's chain at engine level: hold logged on a, wrist moves to b, the echo snapshot arrives, then the work clock is started (`startWork` on Apple, the Wear logging state's start) | the new hold timer row and the emitted `timer_state` frame carry `sx-b` | the timer names `sx-a` (Apple `testV3bStalePhoneSnapshotAfterTheJumpThenStart` is the red test that turns green) |
| S-31712 | a phone `session_lifecycle` (exercise advanced) naming a, 1000 ms after the wrist's move a→b | the wrist moves to a (a real phone move is never held) | an over-broad rule would hold phone lifecycle moves too |
| S-31713 | relaunch: moves are in memory only; restore the engine after the move, then the echo snapshot sentAt +1000 | apply a (the known limit) | pins the documented limit so a later change is deliberate |
| S-31714 | diagnostics: S-31701 writes exactly one `position_kept` note with `kept=sx-b echo=sx-a` and no name; S-31708 writes none | one note / none | no evidence in the next copied log |
| S-31715 | the contract: both stacks load `watch/contract/watch_position_echo_contract.json`, assert the same case count (11, read from the file by each side and compared to a literal in each test), and run every case | all cases green on both | a case dropped on one stack would go unnoticed |
| S-31716 | contract case: wrist a→b at 0, b→a at 3000, a→b at 9000; snapshot position a sentAt +12000 | keep b (the most recent leave of a, at 9000, counts) | a rule using the oldest leave of a would apply a |
| S-31717 | eight wrist moves (a→b, then b/c alternating to +7000), snapshot position a at +8000 | keep c (the first leave is still remembered) | a memory shorter than 8 would forget it |
| S-31718 | wrist on a; a pick of a (no move); a phone lifecycle moves it to c at +500; snapshot position a at +1000 | apply a (a no-op pick records no leave) | a no-op pick would be remembered as leaving a |
| S-31719 | a: session X, wrist a→b at 0, X finished, session Y with the same slot ids, a phone lifecycle moves Y to b, snapshot for Y naming a at +1000; b: the same, then the wrist moves b→c in Y at +2000 and the snapshot naming a arrives at +3000 | apply a in both (X's memory never leaks into Y) | moves bound to no session would hold a wrong echo |

Readers of the changed code (all must stay green; the lead runs them and compares by name against a clean checkout): every `test/watch_*.dart` and `test/wear_*.dart` that applies a `session_snapshot` or moves position (grep `selectExercise\|advanceExercise\|applySnapshot\|currentExerciseIndex` in `test/` for the exact list before building), `test/live_mirroring_test.dart`, `test/watch_session_projection_test.dart`; on Swift every file in `watch/watchos/Tests/WatchSessionEngineTests` (the full filtered suite), notably `WatchStaleSnapshotTests`, `WatchSnapshotFocusTests`, the lifecycle and reconciliation tests and `WatchHoldSlotAfterJumpTests` (its eight green variants must stay green; V3b turns green; V7 stays as is).

Mutation pass by the lead on both stacks over every guard: each of conditions (a)-(d), the strict window bound, the left-slot comparison, the 8-move memory, the per-session binding, the rest-of-snapshot application, the diagnostics note.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P0 | lead | new `watch/contract/watch_position_echo_contract.json` (the cases of S-31701..S-31709) | before any builder |
| P1 (317a, Wear) | `crew-builder-watch` | `lib/watch/session/watch_session_engine.dart`, new `test/wear_position_echo_test.dart` (S-31701..S-31715 Dart side; Mock and Hive groups) | exact code in the brief; parallel with P2 (disjoint scopes); runs the touched files only |
| P2 (317b, Apple) | `crew-builder-watch` | `watch/watchos/Sources/WatchSessionEngine/WatchSessionEngine.swift` (+ the diagnostics call), `watch/watchos/Tests/WatchSessionEngineTests/WatchPositionEchoTests.swift`, the existing `WatchHoldSlotAfterJumpTests.swift` (V3b green) | exact code in the brief; the one run that executes `swift test --filter WatchSessionEngineTests` |
| P3 | `crew-builder-watch` (docs-only) | `watch/sync_protocol/PROTOCOL.md` (the rule text and a changelog row) | outside the docs keeper's ceiling |
| P4 | `crew-docs-keeper` | `docs/wear_os_app.md`, `docs/watch_session_sync.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's mutation pass on both stacks |

## Docs delta

Stale-term sweep (`grep -rIn "replace structure\|replaces the position\|position, revision" docs watch/sync_protocol | grep -v "docs/plans\|docs/history\|docs/releases"`): the only live hit is `watch/sync_protocol/PROTOCOL.md` 518.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `watch/sync_protocol/PROTOCOL.md` | MODIFIED | snapshot MUST replace structure, status, position, revision, and timer state. | snapshot MUST replace structure, status, revision, and timer state, and its position unless the position echo rule below holds it back. | S-31701 |
| `watch/sync_protocol/PROTOCOL.md` | ADDED | - | The position echo rule: | S-31701, S-31703, S-31706 |
| `docs/wear_os_app.md` | ADDED | - | A late phone snapshot cannot pull the wrist back to the exercise it just left | S-31701, S-31711 |
| `docs/wear_os_app.md` | ADDED | - | 33. (owner) on a real Wear watch paired with a phone | S-31711 (owner check) |
| `docs/watch_session_sync.md` | ADDED | - | a late phone snapshot cannot pull the watch back to the exercise it just left | S-31701, S-31711 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_position_echo_test.dart` | S-31715 |

If plan 316 does not land first, owner check 33 is renumbered to the next free number when the docs are written.

## Progress

- [ ] P0 contract file
- [ ] P1 Wear rule and tests (317a)
- [ ] P2 Apple rule and tests (317b)
- [ ] Lead verification and mutation pass, both stacks
- [ ] P3 PROTOCOL.md
- [ ] P4 docs
- [ ] Review and commit
- [ ] Owner check 33 (real Apple Watch after reinstalling the watch app; real Wear watch)

## Assumption Log

- A-1 (lead, 2026-11-23): the mechanism is proven in the Apple engine replay (V3b) and read from the log's ordering (the phone's snapshot send precedes its `phone_state` line at the two jumps with an in-flight request). It is NOT proven for the owner's exact frames: no watch-side log carries slot ids. The new `position_kept` note (D-31704) closes that on the next workout. If the owner's wrong adoptions recur with no `position_kept` line, the cause is elsewhere and this plan is not the whole answer.
- A-2: the Wear wrist's snapshot application is the same rule as Apple's (read `watch_session_engine.dart` 640-700); the Wear wrist has no Apple-style pager `focusSlotId`, but its menu jump and the rest Next go through `selectExercise`, which records the move. To confirm in P1 by grep for every caller that changes `currentExerciseIndex`.
- A-3: 10 000 ms is the window. The owner's three cases were all inside 2 s. A longer window only widens how long a phone's deliberate return to the left exercise is deferred to its next snapshot; a shorter one risks clock skew. No owner question: observable behaviour is unchanged except the bug.
- A-4: scope guard (`pr-scope-guard`): about 60 production lines per stack, one contract file, two test files plus the edited Apple test, one protocol paragraph and three doc paragraphs; inside the budget as two builder runs in parallel plus a docs run.
- A-5: the earlier candidate numbers for audit item 5 move: plan 316 is the Wear rest lines and Next (seeded), plan 318 the set caption and plan-first values, plan 319 the sensor notices.
