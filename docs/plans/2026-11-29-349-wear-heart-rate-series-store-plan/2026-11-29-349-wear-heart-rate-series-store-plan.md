# Plan 349 — The phone keeps the heart-rate series a Wear run sent, with its session (series 333, PR 333b of 3)

Status: built and verified 2026-11-29. Base commit: `4f3b0c4d`. Analyze baseline: 174 issues, 0 errors. Index plan: `docs/plans/2026-11-27-333-wear-health-connect-heart-rate-plan/`; plan 348 (333a, the wire and the wrist's sending) is committed. The pattern is plan 328's `SessionRoute` as it stands after plan 341 (a stored copy that the Health write deletes once Health Connect has it): this plan is that record cloned for the heart-rate series. Owner default carried from 333, **owner to confirm**: heart-rate readings are health data, so the phone keeps them only with their session, wipes them with it, and they are part of a backup (D-34902).

## What the audit found

Plan 348 delivers the series on the `session_end` entry; the phone's importer reads named fields only, so it drops it. The Health Connect write (333c) happens at completion and again after every rewrite, so the series must outlive the import. The route solved the same problem: a one-row-per-session Hive record mirrored by an SQL table, removed with its session, filled by the importer, reported on its own flag. Two differences from the route: the point times may repeat (two readings in one millisecond) and so are non-decreasing, not strictly increasing; and the numbers are one beats-per-minute value per point.

## What the user will see

Nothing. The series is stored and no screen, export or share shows it. A backup file grows by up to about 10 KB per run that had a series; deleting a session, or wiping the app's data, deletes its series.

## Goal and acceptance

A completed Wear session's heart-rate series, once imported, is stored as a `SessionHeartRate` keyed by the session id on the Hive and Mock repositories identically; deleting the session or wiping data removes it; a backup carries it and a restore returns it; the SQL contract documents it and `test/db_seed_test.dart` proves the table. A malformed series, an abandoned end, or a re-delivered end changes nothing. Acceptance: S-34901..S-34906 green and each guard red without its change (Mock AND Hive); `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: owner check 49 (a real run, after 333c).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-34901 | New model `SessionHeartRate` and `SessionHeartRatePoint(tMs, bpm)` in `lib/data/models/models.dart` after `SessionRoute`: `sessionId`, `startedAtMs` (the wrist's start the offsets count from), `points`, `updatedAtMs`; constants `minPoints = 2`, `maxPoints = 360`. Invariants at construction (`ArgumentError`): a non-empty session id; `startedAtMs` and `updatedAtMs` not negative; 2 to 360 points; each `tMs` an integer of at least 0 and NOT smaller than the one before (non-decreasing: the wire allows equal times); each `bpm` finite and from 1 to 300. `toMap`/`fromMap` use `session_id`, `started_at_ms`, `points` (a list of `[tMs, bpm]`), `updated_at_ms`; `absoluteMs(index)`; `hasSameSeries(other)` ignoring `updatedAtMs`. | `models.dart` 2851-2995 |
| D-34902 | Storage: its own Hive box `session_heart_rates` keyed by session id, classified in the backup's map-box list so a backup carries it and a restore returns it (a snapshot that lacks the collection empties it); `deleteSession` removes the row; the full wipe clears the box; no data-version step. The Mock keeps a map of the same shape and handles delete, clear and the backup stores the same way. | `hive_workout_repository.dart` 124, 248, 324, 3585-3620, 3697; `mock_workout_repository.dart` 175-177, 2627-2645, 2692, 2774, 2994 |
| D-34903 | Interface (`workout_repository.dart`, after the route's methods): `Future<bool> putSessionHeartRate(SessionHeartRate series)` (true when it wrote something: no row or a row that differs, ignoring `updatedAtMs`; false for an identical row), `Future<SessionHeartRate?> getSessionHeartRate(String sessionId)`, `Future<void> deleteSessionHeartRate(String sessionId)` (333c deletes the stored copy once Health Connect has it, as plan 341 does for the route). | `workout_repository.dart` 895-940 |
| D-34904 | SQL contract: `app_session_heart_rate` in `scripts/sqlite_schema.sql` beside `app_session_route`: `session_id TEXT PRIMARY KEY`, `started_at_ms INTEGER NOT NULL CHECK (started_at_ms >= 0)`, `points TEXT NOT NULL` (a JSON array of `[tMs, bpm]`, with the JSON checks the route table uses and the bound 2 to 360), `updated_at_ms INTEGER NOT NULL CHECK (updated_at_ms >= 0)`, `FOREIGN KEY (session_id) REFERENCES app_training_session(id) ON DELETE CASCADE`; the repository-to-SQL comment mirrors the route block. `test/db_seed_test.dart` gets a contract group beside the route's. | `sqlite_schema.sql` 1696-1740; `db_seed_test.dart` |
| D-34905 | Importer: `_End.parse` reads `heartRate` strictly: a list of 2 to 360 maps with `tMs` an integer of at least 0, not smaller than the one before, `bpm` a finite number from 1 to 300; anything else (not a list, too short or long, a bad point, a decreasing time) reads as no series, never as an error, and the rest of the end imports as before. `_attachHeartRate()` runs after `_attachRoute()` inside `_attachSessionSummary`, for a `completed` end only, builds the record from the end's `startedAtMs` and `loggedAtMs` inside a try/catch for `ArgumentError`, calls `putSessionHeartRate` and sets the pass's `heartRateWritten` when it answered true. | `watch_session_importer.dart` 2003, 2041-2060, 2564, 2635-2665 |
| D-34906 | `WatchSessionImport` gains `final bool heartRateAttached` (default false), set at the three places `routeAttached: pass.routeWritten` is set. It is NOT part of `sensorSummaryAttached` and nothing reads it in this plan; 333c hangs the Health write on it. | `watch_session_importer.dart` 47, 75, 264, 297, 475; `watch_session_inbox.dart` 566 |
| D-34907 | Not in this plan: reading the series anywhere, the Health Connect write and its permission (333c), clamping the points into the phone's session window (333c), deleting the stored copy after the write (333c). | |

## Input-reality checklist

- **Writers/units.** One writer, the importer. Offsets in milliseconds, beats per minute; absolute time is `startedAtMs + tMs` on the wrist's clock.
- **Lifecycle.** A re-delivered end is a no-op (false for an identical row); the session being deleted, discarded by an abandoned end, or the data wiped removes the row.
- **Settings changing while open.** None.
- **Time edges.** The wrist start may differ from the phone's session start; the skew is 333c's to clamp.
- **Load cost.** One Hive put of at most about 6 KB per run; a backup grows by up to about 10 KB of JSON per run with a series.
- **Wording.** None.
- **Slot competition.** The same `_attachSessionSummary` call that stores energy and the route; the series stores separately and sets its own flag.

## Scenarios

Fixtures: Mock AND Hive through `test/helpers/repository_harness.dart` (`harnessFactories`) as `test/session_route_repository_test.dart` does. Series fixture: `startedAtMs = fixtureStart`, points `(5000, 96)`, `(15000, 118.5)`, `(25000, 131)`, `(35000, 127.5)`. Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-34901 | `SessionHeartRate` built with: the fixture; an empty session id; `startedAtMs` -1; 1 point; 361 points; `tMs` -1; a decreasing `tMs`; `bpm` 0, 301, NaN; equal `tMs` twice (allowed); then `toMap`/`fromMap` | the fixture constructs; each bad one throws `ArgumentError`; equal times construct; the round trip returns equal points, start and update; `absoluteMs(1)` is `fixtureStart + 15000` | the model does not exist |
| S-34902 | both repositories: put then get; put identical; put different; unknown session; two sessions; `deleteSession`; `deleteSessionHeartRate`; a full wipe | first put true and reads back equal; identical put false and `updatedAtMs` unchanged; a different series true and replaces; unknown null; sessions independent; `deleteSession` removes only that row; `deleteSessionHeartRate` removes the row and is a no-op when absent; the wipe removes all | no methods, no box |
| S-34903 | the SQL schema in the in-memory database: table exists; every `toMap` key is a column; a valid row inserts; `started_at_ms` -1 refused; deleting the `app_training_session` row cascades | each as stated | the table does not exist |
| S-34904 | the importer through Mock AND Hive, a `completed` wrist `session_end` with the fixture series and `activeEnergyKcal` 412.6: first pass; the same end again; an `abandoned` end; series of 1 point, a decreasing `tMs`, `bpm` 301, `heartRate: 'x'`; a followed completed end; a `route` and a `heartRate` together | the first pass stores the series (start = the end's `startedAt`, four points), `heartRateAttached` true, the energy row and the route exactly as before; the second pass: false and `updatedAtMs` unchanged; abandoned: nothing; each bad series: nothing stored, energy and session import normally; followed: stored; both route and series stored from one end | the importer ignores the field |
| S-34905 | `sensorSummaryAttached` for an end that carries only a series | false: a series alone does not trigger the energy hook | guards D-34906: fails only if the series is wired into `summaryWritten` |
| S-34906 | the backup: export after a put, import into a fresh repository; import of a snapshot with no `session_heart_rates` collection into a repository holding one; the box classification guard (S-27818) | the export carries `session_heart_rates`, the restore returns the same series; a snapshot without the collection empties the box; the guard stays green | the box is not classified and the snapshot does not carry it |

Readers of the changed code (grep before the build): `test/session_route_repository_test.dart` (template), `test/backup_snapshot_repository_test.dart` (the wipe's box list), `test/db_seed_test.dart`, `test/watch_route_import_test.dart` (template), `test/watch_energy_import_test.dart`, `test/wear_route_copy_dropped_test.dart`, `test/pr4_session_controls_test.dart`, every test class extending `MockWorkoutRepository` (they inherit). Only two classes implement `WorkoutRepository` (`MockWorkoutRepository`, `HiveWorkoutRepository`). Ids `S-3490`, `D-3490`, `session_heart_rates`, `SessionHeartRate` unused in `lib`, `test`, `docs`, `scripts` (grep 2026-11-29).

Mutation pass by the lead: `putSessionHeartRate` always true; the identical check comparing `updatedAtMs`; `deleteSession` not removing the row (Mock and Hive); `deleteSessionHeartRate` a no-op; the wipe not clearing; the model without the non-decreasing rule (and with a strict one); without the 360 bound; the bpm range; the importer storing an abandoned end's series or a malformed one; `heartRateAttached` folded into `summaryWritten`; the backup without the box; the restore not clearing an absent box; `absoluteMs` without `startedAtMs`.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-data` | `lib/data/models/models.dart`, `lib/data/repositories/workout_repository.dart`, `mock_workout_repository.dart`, `hive_workout_repository.dart`, `scripts/sqlite_schema.sql`; a clone of the route's code | serial |
| P2 | `crew-builder-data` | new `test/session_heart_rate_repository_test.dart`, a group in `test/db_seed_test.dart`, the box name in `test/backup_snapshot_repository_test.dart` | after P1 |
| P3 | `crew-builder-app` | `lib/core/services/watch_session_importer.dart`, new `test/watch_heart_rate_import_test.dart` | after P2 |
| P4 | `crew-docs-keeper` | `docs/db_integration.md`, `docs/data_models.md`, `docs/watch_session_capture.md`, `docs/wear_os_app_sensors.md`, plan evidence | after the lead's mutation pass |

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/db_integration.md` | ADDED | - | ## Session Heart Rate Storage | S-34902 |
| `docs/data_models.md` | ADDED | - | ## Session Heart Rate Model | S-34901 |
| `docs/watch_session_capture.md` | ADDED | - | The phone's importer stores the series | S-34904 |

## Progress

- [x] P1 model, interface, Mock, Hive, SQL
- [x] P2 repository, SQL and backup tests
- [x] P3 importer, import tests
- [x] P4 docs, review, full suite, commits
- [ ] Owner check 49 (after 333c)

## Assumption Log

- A-1: the in-memory test database may lack JSON1; whatever the route's SQL test does for the JSON checks, this one does the same.
- A-2: a restore of an OLD backup empties `session_heart_rates` (the snapshot lacks the collection); such a backup could not have held a series.
- A-3: scope guard: about 160 production lines, cloned from the route's reviewed code; three builder runs.
- A-4: S-34901..S-34906 and D-34901..D-34907 are unused (grep 2026-11-29).
