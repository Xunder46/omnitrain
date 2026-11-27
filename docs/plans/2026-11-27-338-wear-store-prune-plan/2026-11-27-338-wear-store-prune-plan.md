# Plan 338 — The Wear wrist stops hoarding: finished workouts and raw readings are pruned the way the Apple wrist prunes them (parity sweep 2, gap H)

Status: seeded 2026-11-27, not built. Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Dart on the wrist. Verified by the lead before seeding: the prune calls exist only in the debug surface.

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
| D-33802 | Production calls: `pruneSettledSessions()` at launch after `restore()`; `pruneSettledSensorSamples()` after a receipt that acknowledged a session's entries (Apple `:1043`); `pruneConfirmed()` at the same moments Apple calls its twin (the scout must cite the Swift site before the build: left to the brief). | `wear_app.dart` `_boot`; `WatchSessionEngine.swift` 1043 |
| D-33803 | Raw readings of an ended session the phone never took are dropped after 14 days (a pure rule over the session's end instant and the injected clock), checked at launch. | `WatchSessionEngine.swift` 2102-2160 |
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
| S-33807 | a source guard on `wear_app.dart` and the receipt handler | contains the whole prune statements | no caller exists |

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

## Progress

- [ ] P1 store, engine, wiring, tests (Mock then Hive)
- [ ] P2 docs, review, full suite, commits
- [ ] Owner check 56 (optional: needs weeks of use; a long-running test watch)

## Assumption Log

- A-1: The outbound frame ordering difference (scout sheet 5, row 13: on Wear a slow first send lets later frames overtake it) is NOT part of this plan: it is unverified and the engine's idempotent apply repairs it on the next sync; it is recorded in the findings file for a later look.
- A-2: Apple's retention numbers (20 sessions, 14 days) are taken as given; Wear's session records are the same size.
- A-3: S-33801..S-33807 and D-33801..D-33804 are unused (grep 2026-11-27).
