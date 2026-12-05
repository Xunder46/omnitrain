# Plan 338 evidence

Status: built (P1) and the docs pass written (P2, 2026-11-28). The lead appends the pass counts below; this file records what changed and the commands that verify it, from the plan's own facts.

## What changed

The Wear wrist stops hoarding (plan 338, Apple plan 207). On launch, before it reads its stored workouts, the wrist retires every finished workout beyond the newest 20 whose entries the phone has fully acknowledged — a wrist-started workout also needs its end acknowledged, and an unsynced or still-running workout is never retired. A retired workout loses its session, timer, rating-prompt, reading and observation rows, and the receipts that named only those observations; the day's water taps and food quick-logs stay (they have their own cutoff). The rule is shared by both stores (`retiredSessionIds` / `retiredRows` in `lib/watch/session/watch_session_store.dart`), exposed as `WatchSessionStore.pruneSettledSessions` and `WatchSessionEngine.pruneSettledSessions`, and called from `WearAppState._boot` before `engine.restore()`.

Raw readings (heart rate, GPS, energy samples) of a finished workout are dropped once the phone has acknowledged every entry of it (and, for a wrist-started workout, its end): at launch after `engine.restore()`, and right after a receipt that acknowledged something (`_applyReceipt`). A finished workout the phone never takes keeps its readings 14 days after its newest row, then they are dropped anyway (`WatchSessionEngine.pruneSettledSensorSamples`). `pruneConfirmed` stays unwired in production on purpose: it would drop water taps the water count still reads.

- `lib/watch/session/watch_session_store.dart` — the shared retire rule and the store contract
- `lib/watch/session/in_memory_watch_session_store.dart`, `lib/watch/session/hive_watch_session_store.dart` — the prune on both stores
- `lib/watch/session/watch_session_engine.dart` — the engine's prunes, the end hold and the 14-day retention
- `lib/watch/app/wear_app.dart` — the launch wiring (sessions prune, then restore, then readings prune); the receipt's readings release is in the engine's `_applyReceipt`
- `test/wear_store_prune_test.dart` — the retire rule on the in-memory and the Hive store, the readings prune with the end hold and the 14 days, the launch under the shell, a source guard on the call order
- `test/watch_session_engine_test.dart` — the store contract guard S-004 now names `pruneSettledSessions`

## Docs pass (P2)

- `docs/wear_os_app_parity_checks.md` — owner check 56 added between check 52 and check 59
- `docs/wear_os_app_verification.md` — a bullet for `test/wear_store_prune_test.dart` beside the other prune tests
- `docs/wear_os_app_sensors.md` — new section `## What the wrist keeps and what it retires`

## Commands (observed 2026-11-28)

- `flutter test test/wear_store_prune_test.dart` — 51 passed (Mock and Hive groups), before and after the review fixes.
- `flutter test test/watch_session_engine_test.dart test/watch_sensor_recording_test.dart test/wear_app_test.dart test/ui_standards_contract_test.dart test/docs_indexing_contract_test.dart` — 192 passed.
- `flutter analyze` — 174 issues, 0 errors (baseline 174).
- Mutation pass (lead, 31 mutants over the retire rule, the owed kinds, the end hold, the 14 days, the receipt and launch calls, the Hive sample delete): all killed. Two tests were added after the first pass (S-33808d: an end never stored; the owed hold, timed and round kinds), and the S-33805 relaunch arm was made a real relaunch (the shell unmounted between boots).
- Review (independent): CHANGES REQUESTED once, three findings (a contradicting header comment, the Hive delete order, a missing doc sentence), all applied.
- Full suite: see the commit note.
