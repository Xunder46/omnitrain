# Review: plan 349 (wear heart-rate series store) · base 4f3b0c4d..working tree

Verdict: CHANGES
Counts: blocker 0 · major 1 · minor 0 · tests: 10604 passed, 4 skipped, 1 failed (`flutter test` full, gateway run 2026-11-29 21:26)
Diff vs Predicted Files: conforms — the 10 changed files are exactly the plan's scope (models.dart, workout_repository.dart, mock_workout_repository.dart, hive_workout_repository.dart, sqlite_schema.sql, watch_session_importer.dart, session_heart_rate_repository_test.dart [new], watch_heart_rate_import_test.dart [new], db_seed_test.dart, backup_snapshot_repository_test.dart). Nothing outside. models.dart kept CRLF (fact given; diff hunks carry no CR noise).

## Findings

1. [Major] docs/wear_os_app_sensors.md:502-504 — the closing sentence of "The heart-rate series on the session end (plan 348)" still says "the phone accepts the frame and ignores the series until plan 333b stores it and 333c writes it into Health Connect". Plan 333b is this plan: the phone now stores the series, so a maintainer reading the sensors doc is told the wrong current behaviour. The doc is in P4's phase scope but was not edited, and the plan's Docs delta table has no row for it. Fix: one sentence — the phone stores the series with its session (plan 333b, `test/watch_heart_rate_import_test.dart` S-34904); the Health Connect write is still 333c. Guard: none needed; doc-only.

No other findings. The clone is faithful route-for-route; every plan decision read true against the code.

## Answers to the brief's four questions

1. **Route-site parity (lib/data + scripts).** Every `SessionRoute` site has its twin; grep showed 11 model sites, 6 per repository, 3 interface sites each side, and the schema table + contract-comment block each side. Confirmed by reading: box open (hive_workout_repository.dart:330), backup map-box list (:125), deleteSession (:1398), wipe (:2873), put/get/delete (:3626-3655), restore-empty (:3737); Mock store (:182), deleteSession (:624), wipe (:1846), put/get/delete (:2651-2665), backup map list (:2717), restore-empty (:2801), fromMap registration (`_modelStore`, :3027); interface (:928-937); schema table (:1770) and its repository-to-SQL comment block. Export/import are generic over the map-box lists on both repositories, so the one list entry covers export, import validation and import writes. The S-27818-style guard (test/backup_snapshot_repository_test.dart:1141) scans the Hive source for opened boxes against the classification lists, so it covers the new box automatically and stays green. **No site missing.** One intentional asymmetry, correct per plan 341/333c: the heart-rate contract block documents `deleteSessionHeartRate` (333c's seam) where the route block omits its twin — the route's copy was dropped, the series' copy is kept for 333c.
2. **Invariants vs wire vs importer vs SQL.** Consistent. Wire (envelope.schema.json:467-482 heartRatePoint: tMs integer ≥ 0, bpm number 1..300; :392 heartRate array 2..360 items) ↔ model (models.dart:3046-3061: 2..360 points, tMs int ≥ 0 non-decreasing, bpm finite 1..300, non-empty session id, non-negative instants) ↔ importer parse (watch_session_importer.dart:2707-2731: list check, per-point `Map`/`int`/`num` checks, isFinite, 1..300, non-decreasing; anything bad reads as no series). The importer enforces non-decreasing though the wire does not state ordering — that is D-34905's deliberate strictness (the wrist sends non-decreasing); the model's equal-times allowance matches the wire's silence. The SQL table (sqlite_schema.sql:1770-1777) checks only what SQL can see — json_valid, 2..360 length, non-negative instants — mirroring the route table exactly, with bpm shape and ordering left to the model as the table comment states. db_seed_test.dart:1115+ proves table, toMap-key/column identity, refusal of negative instants and of non-JSON/short/long points, and the cascade.
3. **Importer.** All three `routeAttached: pass.routeWritten` sites (:271, :305, :484) gained `heartRateAttached: pass.heartRateWritten`; the default-constructor sites leave it false. `_attachHeartRate()` (:2074-2093) runs after `_attachRoute()` inside `_attachSessionSummary`, guarded by `end.status == completed` and a try/catch on `ArgumentError`; the await is conditional — `if (end.heartRate != null) await _attachHeartRate()` — so an end without a series awaits exactly as before (the replay-corpus invariant), and energy/route code is otherwise untouched (only the comment gained "or a series"). `WatchSessionImport.heartRateAttached` is read by nothing in lib (watch_session_inbox.dart reads `routeAttached` only), per D-34906.
4. **Standards and docs.** No UI touched; no allowlist entry, ratchet or raw piece introduced. Each docs behaviour sentence names a test I verified verbatim in the test files (S-34901..S-34906 groups and names all exist; the SQL group and both import group names exist). The one false sentence is finding 1. The plan's Docs delta rows are applied (see below).

## Assumption Log rulings

- A-1 (in-memory JSON1): **ratified** — the SQL group uses `json_valid`/`json_array_length` checks and they pass in `test/db_seed_test.dart`.
- A-2 (an old backup empties the box): **ratified** — implemented in both repositories and asserted by `S-34906 a snapshot without the collection empties the box and one that carries it keeps the series`.
- A-3 (scope guard: about 160 production lines, cloned from the route's reviewed code, three builder runs): **ratified with an observation** — the production diff is about 287 inserted lines including doc-comment blocks and the SQL contract comment; the clone held and the builder runs were three, but the line estimate ran about 1.8× short. Worth carrying the actual number into the next plan's scope guard.
- A-4 (ids unused before the build): **ratified** — the ids now name exactly this plan's work.

## Docs delta

| Doc | Change | Status |
|---|---|---|
| `docs/db_integration.md` | ADDED `## Session Heart Rate Storage` | applied (line 671; every sentence names an existing test) |
| `docs/data_models.md` | ADDED `## Session Heart Rate Model` | applied (line 612; matches the model) |
| `docs/watch_session_capture.md` | ADDED "The phone's importer stores the series" | applied (line 407; test-tied) |

Doc edit the table does not name: `docs/wear_os_app_verification.md:484-491` gained plan-349 rows naming `test/session_heart_rate_repository_test.dart`, the `app_session_heart_rate contract (plan 349 S-34903)` group and the model group — true and test-tied; fine, just unlisted.

## Scenario coverage

- S-34901 → `test/session_heart_rate_repository_test.dart` · group `S-34901 SessionHeartRate refuses what the contract refuses` (8 tests: fixture, empty id / negative instants, 1 / 361 points, decreasing tMs, equal times allowed, bpm 0/301/NaN/∞ refused, 1/300 bpm and 360 points accepted, toMap/fromMap + absoluteMs)
- S-34902 → same file · group `Session heart rate — ${harness.name}` over Mock AND Hive (put/get, identical false with updatedAtMs kept, different replaces, different start, unknown null, two sessions, deleteSession, deleteSessionHeartRate + no-ops, wipe)
- S-34903 → `test/db_seed_test.dart` · group `app_session_heart_rate contract (plan 349 S-34903)` (5 tests)
- S-34904 → `test/watch_heart_rate_import_test.dart` · group `the wrist's heart-rate series through the watch importer (${harness.name})` (first pass, replay, abandoned, followed, phone-held abandoned/completed, 7 malformed-series cases, equal times, route+series together)
- S-34905 → same file · `S-34905 an end that carries only a series does not trigger the energy hook`
- S-34906 → `test/session_heart_rate_repository_test.dart` (export/restore, snapshot-without-collection) + `test/backup_snapshot_repository_test.dart` · `S-27818 every box initialize opens is classified for the backup`

No scenario MISSING.

## Test run (real counts)

`.github/copilot/scripts/macos/gateway.sh test` (flutter test, 900 s timeout): `+10604 ~4 -1` — 10604 passed, 4 skipped, **1 failed**. The one failure is `test/pre_release_gate_ios_artifact_test.dart`, subcheck "RED: iOS SENTRY_PROJECT is blank — §11o fails" (`pre-release gate — §11n / §11o upload destination must be exactly 'omnitrain'`). That test reads `.github/workflows/release.yml` and `pubspec.yaml`, neither of which this diff touches — pre-existing/environmental, not a regression of this plan. All in-scope files ran inside the green counts.

## Resolution (lead, 2026-11-29)

- Finding 1 (the sensors doc still said the phone ignores the series): fixed in `docs/wear_os_app_sensors.md` (the keeper was told not to edit that file). The reviewer's one red in its own full run did not reproduce: my full run is `+10605 ~4: All tests passed!`. Verdict after the fix: APPROVE.
