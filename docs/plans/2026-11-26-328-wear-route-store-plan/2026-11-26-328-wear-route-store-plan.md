# Plan 328 — The phone keeps the route a Wear run sent, with its session (series 326, PR 326b part 2 of 2)

Status: built, reviewed (APPROVE, three Minors fixed) and committed 2026-11-26; seeded 2026-11-26. Base commit: `6787dc36`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Index plan: `docs/plans/2026-11-25-326-wear-route-to-health-connect-plan/`; plan 327 (the wire and the wrist's sending) is committed. Owner defaults carried from plan 326, **owner to confirm**: the route is precise location history, so the phone keeps it only with its session and wipes it with the session (A-3 there), and it is part of a backup (D-32802 here).

## What the audit found

Plan 327 delivers a Wear run's route to the phone on the `session_end` entry, and the phone's importer reads named fields only, so the route is dropped. The Health Connect write (plan 326c) happens at the session's end and again whenever a workout is rewritten (the end moved, plan 146c; the calories arrived, plan 307 D-30704), so the route has to outlive the import and be there each time. The calories solve the same problem and are the template: `SessionEnergy` is one row per session in its own Hive box, mirrored by an SQL table, removed with its session, filled by the importer from the end (plan 134, `watch_session_importer.dart` `_attachMeasuredEnergy` 1958-1990). The route follows that road with its own record.

Two facts shape the record:

1. **The times are offsets from the wrist's start.** `tMs` counts from the end's `startedAt`, which is the wrist's clock; the phone's own session may start a little earlier or later. The row therefore keeps that start instant beside the points, and plan 326c clamps points into the phone's session window (Health Connect refuses route times outside it).
2. **The importer must not trigger the calories hook.** `sensorSummaryAttached` makes the inbox re-read screens and rewrite the Health workout for energy (`watch_session_inbox.dart` 548-551). The route reports on its own flag, `routeAttached`, which nothing reads in this plan; plan 326c hangs the rewrite on it.

## What the user will see

Nothing. The route is stored and no screen, export or share shows it. A backup file grows by about 50 KB per run that had a route; deleting a session, or wiping the app's data, deletes its route.

## Goal and acceptance

A completed Wear session's route, once imported, is stored as a `SessionRoute` keyed by the session id on the Hive and Mock repositories identically; deleting the session or wiping data removes it; a backup carries it and a restore returns it; the SQL contract documents it and `test/db_seed_test.dart` proves the table. A malformed route, an abandoned end, or a re-delivered end changes nothing. Acceptance: S-32801..S-32806 green and each guard red without its change (Mock AND Hive); `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: owner check 43 (a real run, after plan 326c).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32801 | New model `SessionRoute` in `lib/data/models/models.dart` beside `SessionEnergy`: `sessionId`, `startedAtMs` (the wrist's start instant the offsets count from), `points` (a list of `SessionRoutePoint(tMs, lat, lon)`), `updatedAtMs`. Invariants checked at construction (an `ArgumentError`, the `SessionEnergy` way): a non-empty session id; `startedAtMs` and `updatedAtMs` not negative; 2 to 1,000 points; `tMs` an integer of at least 0 and strictly increasing; `lat` finite in -90..90, `lon` finite in -180..180. `toMap`/`fromMap` use `session_id`, `started_at_ms`, `points` (a list of `[tMs, lat, lon]` lists), `updated_at_ms`; the model offers `int absoluteMs(int index)` = `startedAtMs + points[index].tMs`. | `models.dart` 2747-2860 |
| D-32802 | Storage: its own Hive box `session_routes` keyed by session id, classified in the backup's map-box list (`_backupMapBoxes`) so a backup carries it, a restore returns it, and a snapshot that lacks the box empties it (the restore replaced the sessions, so their routes go with them). `deleteSession` removes the row; `clearAll`/the full wipe clears the box. No data-version step: the box starts empty. The Mock keeps a map of the same shape, deletes and clears it the same way, and lists it in its backup stores. | `hive_workout_repository.dart` 86-127, 317, 1376, 2849, 3572-3640; `mock_workout_repository.dart` 172, 605, 1825, 2949 |
| D-32803 | Interface (`workout_repository.dart`, after the energy methods): `Future<bool> putSessionRoute(SessionRoute route)` — stores it, replacing an existing row, and answers `true` when it wrote something (no row, or a row that differs in session, start, or points, ignoring `updatedAtMs`), `false` when an identical row was already stored and nothing was written; `Future<SessionRoute?> getSessionRoute(String sessionId)`. | `workout_repository.dart` 871-890 |
| D-32804 | SQL contract: `app_session_route` in `scripts/sqlite_schema.sql`: `session_id TEXT PRIMARY KEY`, `started_at_ms INTEGER NOT NULL CHECK (started_at_ms >= 0)`, `points TEXT NOT NULL` (a JSON array of `[tMs, lat, lon]`, with `CHECK (json_valid(points) AND json_array_length(points) BETWEEN 2 AND 1000)` if the test database has JSON1, else those two checks are documented as model-only), `updated_at_ms INTEGER NOT NULL CHECK (updated_at_ms >= 0)`, `FOREIGN KEY (session_id) REFERENCES app_training_session(id) ON DELETE CASCADE`; the repository-to-SQL comment mirrors the energy block. `test/db_seed_test.dart` gets a contract group beside the energy one. | `sqlite_schema.sql` 1645-1692; `db_seed_test.dart` 805-945 |
| D-32805 | Importer: `_End.parse` reads `route` strictly: a list of 2 to 1,000 maps whose `tMs` is an integer of at least 0 and strictly increasing, `lat` and `lon` finite numbers in range; anything else (not a list, a short list, a bad point, decreasing time) reads as no route, never as an error, and the rest of the end imports as before. `_attachRoute()` runs after `_attachMeasuredEnergy()` inside `_attachSessionSummary`, for a `completed` end only, builds `SessionRoute(sessionId, startedAtMs: end.startedAtMs, points, updatedAtMs: end.loggedAtMs)` inside a try/catch for `ArgumentError`, calls `putSessionRoute`, and sets the pass's `routeAttached` when it answered `true`. | `watch_session_importer.dart` 1937-1990, 2455-2540 |
| D-32806 | `WatchSessionImport` gains `final bool routeAttached` (default false), set from the pass at the three places `sensorSummaryAttached: pass.summaryWritten` is set (256, 288, 465). It is NOT part of `sensorSummaryAttached` ("What the audit found", fact 2): no energy hook runs for a route alone. Nothing reads it in this plan; plan 326c does. | `watch_session_importer.dart` 36-75, 256, 288, 465; `watch_session_inbox.dart` 548-551 |
| D-32807 | Not in this plan: reading the route anywhere (no screen, no export file, no share), the Health Connect write and its permission (plan 326c), and clamping points into the phone's session window (326c, which sees the phone's session). | |

## Input-reality checklist

- **Writers/units.** One writer, the importer (the phone never records a route). Offsets in milliseconds, coordinates in degrees; absolute time is `startedAtMs + tMs`, the wrist's clock (D-32801).
- **Lifecycle.** A re-delivered end is a no-op (`putSessionRoute` answers false for an identical row); a later end with a different route (cannot happen: the end is held once) would replace it. The session being deleted, discarded by an abandoned end, or the data wiped removes the row; a session never created from an empty consumed end gets none (the call sits in the paths that attach the summary).
- **Settings changing while open.** None.
- **Time edges.** A route whose wrist start differs from the phone session's start is stored as sent; the skew is 326c's to clamp.
- **Load cost.** One Hive put of about 24 KB (1,000 points) per run, read only when 326c writes; the backup grows by about 50 KB of JSON per run with a route.
- **Wording.** None.
- **Slot competition.** The same `_attachSessionSummary` call that stores heart rate and energy; the route stores separately and sets its own flag.

## Scenarios

Fixtures: `MockWorkoutRepository` and the Hive harness through `test/helpers/repository_harness.dart` (`harnessFactories`), as `test/session_energy_repository_test.dart` does; a session seeded with `seedSession`. Route fixture: `startedAtMs = fixtureStart`, points `(tMs 5000, 51.5, -0.1)`, `(15000, 51.50018, -0.1)`, `(25000, 51.50036, -0.09965)`. Plain `test()` (no `testWidgets`).

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32801 | `SessionRoute` built with: the fixture (ok); an empty session id; `startedAtMs` -1; 1 point; 1,001 points; `tMs` -1; equal `tMs` twice; decreasing `tMs`; `lat` 91; `lat` NaN; `lon` -181; then `toMap()`/`fromMap()` of the fixture | the first constructs; each bad one throws `ArgumentError`; the round trip returns equal points, start and update; `absoluteMs(1)` is `fixtureStart + 15000` | the model does not exist |
| S-32802 | both repositories: `putSessionRoute` then `getSessionRoute`; put again identical; put a different route; get an unknown session; two sessions; `deleteSession`; a full wipe | the first put answers true and reads back equal (unrounded doubles); the identical put answers false and leaves `updatedAtMs` as it was; a different route answers true and replaces; unknown is null; sessions are independent; `deleteSession` removes only that row; the wipe removes all | no methods, no box |
| S-32803 | the SQL schema in the in-memory database: table exists; every `SessionRoute.toMap` key is a column; a valid row inserts; a row with `started_at_ms` -1, and (if JSON1 is available) 1 point or invalid JSON, is refused; deleting the `app_training_session` row cascades | each as stated | the table does not exist |
| S-32804 | the importer through Mock AND Hive, a `completed` wrist `session_end` with the fixture route and `activeEnergyKcal` 412.6: first pass; the same end again; an `abandoned` end with a route; routes with 1 point, `tMs` decreasing, `lat` 91, `route: 'x'`; a followed completed end with a route | the first pass stores the route (its start is the end's `startedAt`, three points), `routeAttached` true, and the energy row is stored exactly as before; the second pass: `routeAttached` false, `updatedAtMs` unchanged; abandoned: nothing stored; each bad route: nothing stored, the energy and the session import normally; followed: stored; an `abandoned` end with a route on a phone-held session (`S-32804b`, applied with `phoneOwnsSession: true`, the only path where an abandoned end reaches the attach): nothing stored, and the same end `completed`: stored | the importer ignores the field |
| S-32805 | `sensorSummaryAttached` for an end that carries only a route (no heart rate, no energy) | false: a route alone does not trigger the energy hook | it guards D-32806: it fails only if the route is wired into `summaryWritten` |
| S-32806 | the backup: `exportSnapshot` after a put; `importSnapshot` into a fresh repository; `importSnapshot` of a snapshot with no `session_routes` collection into a repository holding a route; the S-27818 classification guard | the export carries `session_routes`, the restore returns the same route; a snapshot without the collection empties the box; the guard (every opened box is classified) stays green with the new box | the box is not classified (the guard fails) and the snapshot does not carry it |

Readers of the changed code (grep before the build, list every file): `test/session_energy_repository_test.dart` (the template), `test/backup_snapshot_repository_test.dart` (line ~487 lists the boxes a wipe empties: `session_routes` joins it; S-27818), `test/db_seed_test.dart`, `test/watch_energy_import_test.dart` (S-32706 now asserts the route IS stored; its comment "there is no route store yet" goes), `test/wear_route_wire_test.dart`, every test that extends `MockWorkoutRepository` (they inherit; none should need an edit), `test/watch_session_import_test.dart`. Only two classes implement `WorkoutRepository` (`MockWorkoutRepository`, `HiveWorkoutRepository`; checked 2026-11-26). Grep `S-328`, `D-328`, `session_routes`, `SessionRoute` in `test`, `docs`, `watch`, `lib`, `packages`, `android`, `scripts`: empty on 2026-11-26 outside plans 326 and 327.

Mutation pass by the lead: `putSessionRoute` always true; the identical-row check comparing `updatedAtMs`; `deleteSession` not removing the row (Mock and Hive separately); the wipe not clearing; the model without the increasing-time rule; without the 1,000 bound; the importer storing an abandoned end's route; storing a malformed route; `routeAttached` folded into `summaryWritten`; the backup without the box (classification); the restore not clearing an absent box; `absoluteMs` without `startedAtMs`.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-data` | `lib/data/models/models.dart`, `lib/data/repositories/workout_repository.dart`, `lib/data/repositories/mock_workout_repository.dart`, `lib/data/repositories/hive_workout_repository.dart`, `scripts/sqlite_schema.sql`; exact code in the brief; no full suite | serial |
| P2 | `crew-builder-data` | new `test/session_route_repository_test.dart` (S-32801, S-32802, S-32806 part), a group in `test/db_seed_test.dart` (S-32803), one box name in `test/backup_snapshot_repository_test.dart` and the restore cases | after P1 |
| P3 | `crew-builder-app` | `lib/core/services/watch_session_importer.dart` (parse, `_attachRoute`, `routeAttached`), new `test/watch_route_import_test.dart` (S-32804, S-32805), the S-32706 edit in `test/watch_energy_import_test.dart` | after P2 |
| P4 | `crew-docs-keeper` | `docs/db_integration.md`, `docs/data_models.md`, `docs/watch_session_capture.md`, `docs/wear_os_app_sensors.md`, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "plan 328\|ignores it for now" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): two live hits, `docs/wear_os_app_sensors.md` 220 and `docs/watch_session_capture.md` 328 (MODIFIED).

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_sensors.md` | MODIFIED | field and ignores it for now — plan 328 will store it and plan 326c will write | field and stores it with the session (plan 328); plan 326c will write | S-32804 |
| `docs/watch_session_capture.md` | MODIFIED | the field for now — plan 328 will store it and plan 326c will write it to | the route into `session_routes` (plan 328); plan 326c will write it to | S-32804 |
| `docs/db_integration.md` | ADDED | - | ## Session Route Storage | S-32802 |
| `docs/data_models.md` | ADDED | - | ## Session Route Model | S-32801 |

`docs/data_models.md` is 48,091 bytes and `docs/db_integration.md` 39,423 of the 64 KiB ceiling; each new section is about 1.5 KB. `docs/wear_os_app.md` (52,118 of its 52,428 band) is not edited.

## Progress

- [x] P1 model, interface, Mock, Hive, SQL
- [x] P2 repository, SQL and backup tests
- [x] P3 importer, import tests
- [x] P4 docs, review, full suite, commits
- [ ] Owner check 43 (after plan 326c)

## Assumption Log

- A-1 (lead, 2026-11-26): the in-memory test database for `test/db_seed_test.dart` may lack JSON1; if `json_valid` is unavailable the two JSON checks stay in the SQL comment as model-only invariants and the contract test does not assert them.
- A-2: a restore of an OLD backup (made before this plan) empties `session_routes`, because the snapshot lacks the collection (D-32802). Such a backup could not have held routes, so nothing is lost.
- A-3: a backup file grows about 50 KB per run with a route (a hundred such runs add about 5 MB); acceptable for a file the user keeps; if the owner finds it heavy, 326c can drop a route once its Health write has settled (then a later rewrite would lose it: a product trade-off, not taken here).
- A-4: scope guard (`pr-scope-guard`): about 150 production lines across 5 files plus a new test file, a schema contract group and one importer file; three builder runs. At the edge of the budget; it stays one unit because splitting the storage from the importer would leave a dead store.
- A-5: S-32801..S-32806 and D-32801..D-32807 are unused (grep above, 2026-11-26).
