# Plan 338 — The Wear wrist stops hoarding: finished workouts and raw readings are pruned the way the Apple wrist prunes them (parity sweep 2, gap H)

Status: built, reviewed and committed 2026-11-28; owner check 56 (optional, weeks of use) is open. Seeded 2026-11-27. Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Dart on the wrist. Verified by the lead before seeding: the prune calls exist only in the debug surface.

## What the sweep found

Apple's wrist keeps the newest 20 settled workouts and retires older ones at launch (`WatchSessionEngine.swift` 2096, 2164-2170 `pruneSettledSessions`, called from `ContentView.swift` 370), drops a finished session's raw sensor log once the phone has recorded its entries in full (`:1043`, `pruneSettledSensorSamples`) and after 14 days even if the phone never took them (`:2102`, `unacknowledgedReadingsRetention`). The Dart engine has `pruneConfirmed` and `pruneSettledSensorSamples` (`watch_session_engine.dart` 2430, 2478), but grep shows their only callers are the debug surface (`watch_session_debug_surface.dart` 270, 286); the Dart store has no `pruneSettledSessions` at all. So on Wear finished workouts and every raw heart-rate and GPS reading stay in the Hive store forever (`watch_session_store.dart` 6-12 documents the prunes it expects), and launches slow as it grows.

## What the user will see

Nothing visible at first; over weeks the watch keeps only the newest 20 finished workouts and discards raw readings once the phone has them, so the app stays fast and the watch's storage does not fill.

## Goal and acceptance

Production wiring of the existing prunes plus the missing settled-session prune, with Apple's limits. Acceptance: S-33801..S-33807 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33801 | `WatchSessionStore` gains `pruneSettledSessions({required int keepingNewest})` (in-memory and Hive), retiring every session that is not active and whose entries the phone has acknowledged, beyond the newest N by end time, with their observations, timers, ratings and readings; an active session, an unacknowledged one and the newest N are never touched. The engine exposes `pruneSettledSessions()` with `settledSessionsKept = 20`. | `WatchSessionEngine.swift` 2096, 2164-2170; `FileWatchSessionStore.swift` 139 |
| D-33802 | Production calls, as Apple's `ContentView.swift` 366-378 and `WatchSessionEngine.swift` 1043: `pruneSettledSessions()` at launch BEFORE `engine.restore()` (the engine never holds rows the store no longer has); `pruneSettledSensorSamples()` at launch AFTER `engine.restore()`, and after a receipt that acknowledged something (`_applyReceipt`). `pruneConfirmed()` is NOT wired: Apple keeps it out of production on purpose (plan 96 D-43: it would drop the water taps the count still reads), and the Dart tests pin that (`S-30206`, `S-28405`). | `wear_app.dart` `_boot`; `ContentView.swift` 366-378; `WatchSessionEngine.swift` 1043 |
| D-33803 | Raw readings of an ended session the phone never took are dropped after 14 days (`recordedAt` of its newest session row against the injected clock), checked wherever the readings prune runs (launch and receipt). | `WatchSessionEngine.swift` 2102-2160 |
| D-33805 | The Dart readings prune also gains Apple's hold for a session the wrist created: its readings stay until its `session_end` is acknowledged (`isEndAcknowledgedWhereOwed`, D-129); the Dart prune had no such hold because nothing called it in production. | `WatchSessionEngine.swift` 2135-2153, 2372 |
| D-33806 | One shared rule for both stores (as Swift's `retiredSessionIds` and `retiredRecordIds`): top-level helpers in `watch_session_store.dart`. A retired session is settled (newest row completed or abandoned), has every owed observation (set, timed, round, hold, rest, session_end, effort_rating) synced, and, when the wrist created it, a synced `end-<sessionId>`; the newest N by the newest session row's sequence stay. Retired rows: the session, timer, rating-prompt and sensor-sample rows, its observations except water taps and nutrition quick-logs, and every confirmation whose ids are all dropped. The store contract guard S-004 adds the one new name. | `WatchSessionStore.swift` 290-415 |
| D-33804 | Never pruned, as Apple: the session row itself and its entries until the phone has them; a pruned effort rating stays known (the `_awaitsReceipt` guard). | `watch_session_engine.dart` 122 |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: Apple's `WatchSettledSessionPruneTests` and the sensor-prune tests are the spec; the Dart engine over the in-memory store and the Hive store (Mock-first, then Hive; seed the Hive group in `setUp`). Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33801 | 25 settled sessions all acknowledged, then `pruneSettledSessions` | the newest 20 remain, the 5 oldest are gone with their rows | the method does not exist |
| S-33802 | settled sessions, one unacknowledged, one active | neither the unacknowledged nor the active is touched whatever its age | age alone would retire them |
| S-33803 | an ended session with readings and the phone's receipt arriving | the readings are dropped after the receipt, the entries stay until their own prune | nothing calls the prune in production |
| S-33804 | an ended session the phone never took, 13 days then 15 days after its end | readings kept at 13 days, dropped at 15 | there is no retention rule |
| S-33805 | a launch (`_boot`) with 25 settled sessions | exactly one prune call after restore, and the newest 20 are listed by the engine | launch never prunes |
| S-33806 | the same scenarios on the Hive store | identical results to the in-memory store (the parity invariant) | Hive has no method |
| S-33807 | a source guard on `wear_app.dart` and the receipt handler | `_boot` holds the sessions prune, then `engine.restore()`, then the readings prune, in that order, as whole statements; the receipt handler holds `if (acknowledged) await pruneSettledSensorSamples();` | no caller exists |
| S-33808 | a session the wrist created, ended and fully acknowledged except its `end-<id>` observation; then the end acknowledged | readings kept while the end is owed, dropped once it is acknowledged (and a phone-created session needs no end) | the Dart prune has no end hold |
| S-33809 | a wrist-created session whose end is acknowledged but one `set` is still owed, and a session with a water tap and a food quick-log | the owed set keeps the whole session; the retired session's water and food rows stay | the gate would read only the end |
| S-33810 | the store contract guard in `test/watch_session_engine_test.dart` (S-004) | the allowed set now names `pruneSettledSessions` and the engine's `_store.` calls stay inside it | a new store method would turn the guard red |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `lib/watch/session/watch_session_store.dart`, `in_memory_watch_session_store.dart`, `hive_watch_session_store.dart`, `watch_session_engine.dart`, `lib/watch/app/wear_app.dart`, new `test/wear_store_prune_test.dart`; exact code in the brief | serial; run Mock first, Hive after |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "pruneConfirmed\|never pruned" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the keeper edits live hits in `docs/state_management/watch_surface_wrist.md` if any say pruning is debug-only (MODIFIED rows added before the build).

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 56. (owner) on a real Wear watch after weeks of use: launches stay quick | S-33801 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | test/wear_store_prune_test.dart | S-33801 |
| `docs/wear_os_app_sensors.md` | ADDED | - | ## What the wrist keeps and what it retires | S-33803 |
| `docs/state_management/watch_surface_nutrition.md` | MODIFIED | can still tell what it may drop. The Swift wrist does not prune after a | On the Wear wrist a receipt that acknowledged something | S-33803 |

## Progress

- [x] P1 store, engine, wiring, tests (Mock then Hive)
- [x] P2 docs, review (CHANGES REQUESTED once: a header comment, the Hive delete order, one doc sentence: all applied), full suite, commits
- [ ] Owner check 56 (optional: needs weeks of use; a long-running test watch)

## Assumption Log

- A-1: The outbound frame ordering difference (scout sheet 5, row 13: on Wear a slow first send lets later frames overtake it) is NOT part of this plan: it is unverified and the engine's idempotent apply repairs it on the next sync; it is recorded in the findings file for a later look.
- A-2: Apple's retention numbers (20 sessions, 14 days) are taken as given; Wear's session records are the same size.
- A-3: S-33801..S-33807 and D-33801..D-33804 are unused (grep 2026-11-27).
- A-4 (review, 2026-11-28): the Hive retire deletes the session box LAST, so a crash between two box deletes leaves a session the next launch still reads as settled and finishes retiring; a crash between the observation box and the confirmation box can leave a few tiny receipt rows behind (the rule never revisits them). No test can interrupt the Hive deletes (no seam); the order is a one-line change guarded by review only.
- A-5: `pruneConfirmed` is deliberately not wired (D-33802); the store keeps its confirmed observations for the water count, as Apple does.
