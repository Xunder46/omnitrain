# Review: plan 328
Verdict: APPROVE
Counts: blocker 0 · major 0 · minor 3 · tests: not re-run (brief forbids); per the brief's
governor run: the six affected test files pass (+181), analyze 174 issues 0 errors (baseline),
mutation pass 17/21 killed at once, M12 killed after a tests-only fix, M14/M15/M18 equivalent
Diff vs Predicted Files: conforms — 15 files, all within P1..P4's scope; nothing outside the
plan's predicted files.

## Findings

1. [Minor] lib/data/repositories/hive_workout_repository.dart:3578-3581 — `putSessionRoute`
   parses the stored raw row with `SessionRoute.fromMap` unguarded, so a stored value that
   fails to parse makes every later put (and `getSessionRoute`, 3587-3591) throw instead of
   writing. The template it copies, `putSessionEnergy` (3555-3567), deliberately never builds
   a model from the stored row (it reads `stored['source']` only), so the route put is less
   robust than the pattern it follows. Reachable only through a hand-edited backup: the Hive
   restore writes `session_routes` rows raw without parsing (3656-3666), while the Mock parses
   at restore (2977-2984); after such a restore, `_attachRoute`
   (lib/core/services/watch_session_importer.dart:2021, which catches `ArgumentError` around
   the constructor only) propagates the throw into `apply`, and that session's import pass
   fails on every retry. No shipped writer can produce such a row, hence Minor. Fix: wrap the
   compare's `fromMap` in a try/catch that treats an unparseable stored row as "differs"
   (overwrite). Guard: a repository test putting over a corrupt stored row on the Hive harness.
2. [Minor] scripts/sqlite_schema.sql:1703-1704 — the comment "tMs strictly increasing from 0"
   reads as "the first point sits at tMs 0", but the model, the importer's parse and the
   plan's own fixture (first tMs 5000, inserted by the contract test at
   test/db_seed_test.dart:1004-1040) allow a first offset above 0. A maintainer implementing
   the comment as a CHECK would refuse rows the code stores. Fix: reword to "tMs an integer of
   at least 0 and strictly increasing" (the model doc in lib/data/models/models.dart:2881
   already says exactly that).
3. [Minor] test/watch_route_import_test.dart:458, 491 — scenario ids `S-32804b` exist in the
   tests but not in the plan's scenario table (S-32801..S-32806; A-5 greps `S-328` as unused).
   The two arms are the only killers of the removed-status-guard mutant on the merge path (the
   test comment at 455-457 says so), so they belong in the plan. Fix: add the two S-32804b
   rows to the plan's scenario table (or fold them into S-32804's expectation column).

No Blocker, no Major. Behaviour, boundaries and docs check out; the three minors are
robustness, wording and bookkeeping.

## Question 1 — repository coverage

Every place that enumerates the boxes is covered. Hive: open (323), `deleteSession` (1383),
full wipe (2857), `_backupMapBoxes` (123 — export iterates it, restore validates against it),
restore carve-out (3672-3676). Mock: field (175), `deleteSession` (610), `clear` (1831),
`_backupMapBoxes` (2679), restore carve-out (2758-2763), `_backupMapStores` (2977-2984).
`session_routes` is in no `_backupListBoxes`. No `deleteBoxFromDisk` enumeration exists.
A grep of `session_energy|_sessionEnergyBox|session_routes|_sessionRoutesBox` under lib finds
no fifth site.

The Hive put has no await between the read (3578) and the write (3583) — race-free, the same
shape `putSessionEnergy` documents. The parse-failure gap is finding 1.

The restore carve-out does not contradict the interface: `workout_repository.dart:929-933`
documents the exception in the same diff, and the pre-existing test that a smaller snapshot
leaves other boxes alone (`test/backup_snapshot_repository_test.dart:54-68`) was adjusted with
a comment naming D-32802 — the S-27818 classification list gained the box (500).

## Question 2 — SessionRoute model

Invariants (models.dart:2898-2950) match D-32801 exactly: non-empty id, non-negative instants,
2..1000 points, tMs integer ≥ 0 strictly increasing, finite coordinates in range. No gap
either way against the SQL CHECK: the table checks only what the database can see
(`json_valid`, count 2..1000, non-negative instants), and the schema comment says the rest are
model-only; no row the model builds is refused by SQL. `fromMap` accepts the exact shape
`toMap` writes (both repositories write only `toMap`), is lenient on int/double in JSON, and
re-validates through the constructor, so a corrupt row fails fast on read. `points` is
`List.unmodifiable` and the points are immutable; `hasSameRoute` compares session, start,
length and each point, ignoring `updatedAtMs` — all asserted by tests that would fail without
the change.

## Question 3 — watch session importer

Paths reaching `_attachSessionSummary`: the wrist-created import (634, 762 — only for a
completed end; abandoned and empty-consumed ends return `_consume` at 190-196 and 227-233
before any pass), the phone-held merge (384, guarded on the end being unapplied, no status
check — the status guard inside `_attachRoute` is what blocks it, proven by the S-32804b
abandoned-merge arm), and the followed end (287-289, completed + session exists). A route is
stored exactly where the energy would be: `_attachRoute` (2002-2022) mirrors
`_attachMeasuredEnergy`'s `status != _completed` return, catches `ArgumentError` from the
constructor (every invariant violation is one), and sets `routeWritten` only when the put
answered true — a re-delivered identical end answers false and `routeAttached` stays false
(S-32802 + the w-route-2 arm). The only throw that can escape is finding 1's corrupt-row case.
`routeAttached` is set at all three result sites that carry `sensorSummaryAttached` (263, 296,
474); the const default sites (178, 184, 279, 320, 508) correctly answer false. No reader of
`sensorSummaryAttached` changed (watch_session_inbox.dart:548 untouched) and nothing in lib
reads `routeAttached` yet, per D-32806.

## Question 4 — tests and docs

No test that cannot fail: every new test asserts state the diff introduces (methods, box,
model, flag), and S-32805 fails only if the route were wired into `summaryWritten`. No
pre-existing assertion was loosened: the backup test's `otherCollections` carve-out is required
by the new restore rule and commented; the S-32706 edit strengthens the test (route asserted
stored, stale "no route store yet" comment removed). `json_valid` really runs:
test/db_seed_test.dart:1062-1084 inserts `'not json'` and a one-point array and expects
`DatabaseException`, so A-1's fallback was not needed. All four docs state no more than the
code does — neither sensor doc claims anything shows, exports or writes the route to Health
Connect (both say plan 326c *will* write it), and every quoted test/group name exists (each
checked in its file this run).

## Docs delta

- docs/wear_os_app_sensors.md MODIFIED -> applied (marker matches; new test pointer quoted exists)
- docs/watch_session_capture.md MODIFIED -> applied (marker matches; new test pointer quoted exists)
- docs/db_integration.md ADDED -> applied (`## Session Route Storage`, all quoted tests exist)
- docs/data_models.md ADDED -> applied (`## Session Route Model`, all quoted tests exist)
- Doc edits the table does not name: none (the diff touches exactly these four docs).

## Scenario coverage

S-32801 -> test/session_route_repository_test.dart · group `S-32801 SessionRoute refuses what
the contract refuses` (every refusal arm, round trip, unmodifiable, hasSameRoute)
S-32802 -> test/session_route_repository_test.dart · group `Session route — ${harness.name}`
(put/get unrounded, identical put, replace, unknown, two sessions, deleteSession ±, wipe)
S-32803 -> test/db_seed_test.dart · group `app_session_route contract (plan 328 D-32804)`
(columns, insert/read-back, negative instants, bad points, cascade)
S-32804 -> test/watch_route_import_test.dart · both harnesses (first pass, re-delivery,
abandoned, ten malformed routes, followed end, phone-held completed/abandoned, consumed end)
+ test/watch_energy_import_test.dart · S-32706
S-32805 -> test/watch_route_import_test.dart · `S-32805 an end that carries only a route
stores the route without the summary`
S-32806 -> test/session_route_repository_test.dart · the two S-32806 tests; classification
list updated in test/backup_snapshot_repository_test.dart:500
S-32804b -> present in tests, MISSING from the plan's scenario table (finding 3)

## Assumption Log rulings

- A-1: ratify as resolved — JSON1 is available, the CHECKs are asserted live, no comment-only
  fallback was used.
- A-2: ratify — implemented in both repositories, documented in the interface doc and the
  backup test's carve-out, asserted by S-32806.
- A-3, A-4: product/scope notes, nothing verifiable in code; no ruling needed.
- A-5: stale — the S-328 ids are now used and S-32804b was added (finding 3); the plan should
  record both when P4 closes the evidence.
