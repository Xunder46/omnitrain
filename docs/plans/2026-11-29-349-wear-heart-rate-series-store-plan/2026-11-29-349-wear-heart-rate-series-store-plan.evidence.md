# Plan 349 evidence

Built and verified 2026-11-29 (base `4f3b0c4d`); the lead appends counts and
mutants below.

## What was built (the lead's facts)

1. **Model.** `SessionHeartRate` / `SessionHeartRatePoint(tMs, bpm)` in
   `lib/data/models/models.dart`: one row per session; `startedAtMs` is the
   WRIST's start instant the offsets count from; 2 to 360 points; `tMs` at
   least 0 and non-decreasing (equal times allowed, unlike the route); `bpm`
   finite from 1 to 300; `absoluteMs(i)`; `hasSameSeries` ignores
   `updatedAtMs`. Held by `test/session_heart_rate_repository_test.dart`
   (group `S-34901 SessionHeartRate refuses what the contract refuses`).
2. **Storage.** Hive box `session_heart_rates` keyed by session id, carried
   by a backup, a snapshot without the collection empties it,
   `deleteSession` and the full wipe remove it;
   `WorkoutRepository.putSessionHeartRate` (true when it wrote, false for an
   identical series), `getSessionHeartRate`, `deleteSessionHeartRate` (333c
   will delete the stored copy once Health Connect has it); Mock identical.
   SQL `app_session_heart_rate` in `scripts/sqlite_schema.sql` (same shape as
   `app_session_route`, `json_array_length(points) BETWEEN 2 AND 360`),
   proved by the new group in `test/db_seed_test.dart`; backup by
   `test/backup_snapshot_repository_test.dart`. Held by the `S-34902` and
   `S-34906` groups in `test/session_heart_rate_repository_test.dart` and the
   `S-34903` group in `test/db_seed_test.dart`.
3. **Importer** (`lib/core/services/watch_session_importer.dart`): a
   `completed` wrist `session_end` carrying a valid `heartRate` (2 to 360
   `{tMs, bpm}`, `tMs` non-decreasing, `bpm` 1 to 300) is stored from the
   end's `startedAt`/`loggedAt`; a malformed series, an abandoned end or a
   re-delivered end stores nothing new; `WatchSessionImport.heartRateAttached`
   reports a write and is NOT part of `sensorSummaryAttached` (nothing reads
   it until plan 333c). Held by `test/watch_heart_rate_import_test.dart`
   (`S-34904 ...`, `S-34905 ...`, Mock and Hive). Not equivalent-tested: the
   importer's own bpm and point-count checks are shadowed by the model's
   constructor (a bad value is refused either way).
4. **Nothing shows it anywhere**; the Health Connect write is plan 333c
   (owner check 49).

## Lead's counts and mutants

(appended by the lead)

## Observed output (lead, 2026-11-29, base `4f3b0c4d`)

- Repository, SQL, backup, importer and neighbouring tests (8 files): `+334 All tests passed`.
- Mutation pass: 27 one-line mutants (model rules and bounds, put identity, delete and wipe on both repositories, series delete, restore, importer gates, flag plumbing, start instant). 23 killed at once; two (the model's minimum and `absoluteMs`) hit the route's twin by a first-match mistake in my script and were killed when pointed at the heart-rate class; two survive as equivalent (the importer's own 301 bpm and 361-point checks are shadowed by the model constructor, which refuses them too).
- Full suite `+10605 ~4: All tests passed!`; `flutter analyze` 174 issues (baseline); docs contract tests green. models.dart keeps its CRLF line endings (my first mutation script had rewritten them to LF; restored, diff is 132 added lines).
- Not seen: a real run (owner check 49 after 333c).
