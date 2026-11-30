# Plan 348 — The Wear wrist sends a run's heart-rate series on its session end, and the wire accepts it (series 333, PR 333a of 3)

Status: built and verified 2026-11-29. Base commit: `844ec792`. Analyze baseline: 174 issues, 0 errors. Index plan: `docs/plans/2026-11-27-333-wear-health-connect-heart-rate-plan/` (D-33301..D-33305 stand; this plan is 333a, the plan 327 pattern for the route). Owner direction 2026-11-27: everything except the calorie difference matches the Apple Watch (Apple's workout carries its heart-rate samples, `HealthKitWorkoutStore.swift` 194).

## What the audit found

The Wear wrist keeps every heart-rate reading as a `hr` sensor sample (`watch_session_engine.dart` `_sensorSamples`) and sends only summaries (plans 310, 311). The phone has no series to write into Health Connect. The carrier is the same as the route's: the optional field on the wrist's `session_end` entry, which both validators gate by entry kind, so a wrist that sends a field a phone does not know loses the whole `observations_up` frame (install phone and watch together, owner check 49).

## What the user will see

Nothing yet. After this PR a finished run on a Wear watch sends a bounded heart-rate line to the phone, which accepts the frame and ignores the line until 333b.

## Goal and acceptance

A completed Wear session with at least two qualifying heart-rate readings sends `heartRate` on its `session_end`; both validators accept it and reject malformed ones; the phone's importer still imports the end exactly as before. Acceptance: S-34801..S-34806 green and each guard red without its change; the shared fixtures pass in Dart and in Swift (`swift test` in `watch/watchos`); `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: a real run on a watch (owner check 49, with 333b and 333c).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-34801 | The field: optional `heartRate` on a `session_end` entry only: an array of 2 to 360 objects `{tMs, bpm}`, oldest first; `tMs` an integer of at least 0 (milliseconds from the entry's `startedAt`), `bpm` a number from 1 to 300; no other property on a point. The schema adds `heartRate` beside `route` and a `heartRatePoint` definition; both validators add `('heartRate', ['session_end'])` to their capture-field tables (any other kind is the existing `semantic_violation`). Protocol version stays 1; `PROTOCOL.md` gets a field-table row and one `1 (amended)` history row. | `envelope.schema.json` 385, 438; `message_validator.dart` 138-150; `SyncProtocolValidator.swift` 86-97 |
| D-34802 | The wrist builds the series from the session's stored `hr` samples (`WatchSensorSummaries.heartRateSeries(samples, start, end)`): readings that are finite and from 1 to 300 inside `[start, end]` (both ends inclusive, the window `heartRate` uses), ordered by time then sequence. Fewer than 2 readings: null. Up to 360 readings: one point each. More than 360: equal time buckets over `[first reading, last reading]` of width `ceil((last - first + 1) / 360)` ms, bucket index `(t - first) ~/ width`; each non-empty bucket becomes one point at the mean time (rounded to whole ms) and the mean bpm, so the first and last buckets are kept and the line stays ordered. `bpm` is rounded to one decimal; `tMs` is milliseconds from the session's `startedAt` and never negative. | `watch_sensor_summaries.dart` `heartRate`; plan 333 D-33301 |
| D-34803 | The engine adds `'heartRate': ?series` to the `session_end` event only when the status is `completed` (an abandoned or discarded session never sends one), for the wrist's own and a followed session alike, as the route does. No new engine hook is needed: the samples are the engine's own. | `watch_session_engine.dart` 867-945 |
| D-34804 | Phone side in this PR: the validator accepts the field and the importer ignores it (`_End.parse` reads named fields); one test pins that an end carrying `heartRate` still imports its energy and finish. Storing it is 333b. | `watch_session_importer.dart` (plan 327 D-32707) |
| D-34805 | Size: 360 points of `{"tMs":1234567,"bpm":142.5}` is under 12 KB, inside one frame next to the route's 53 KB (the frame limit is 100 KB). | `OmniTrainWatchLinkPlugin.kt` 104 |
| D-34806 | Technical, stated not asked: the 361-point bound is tested in code in Dart and Swift (a 361-point fixture is noise); the shared fixtures carry 4 points. | plan 327 D-32708 |

## Input-reality checklist

- **Writers/units.** One writer per side; milliseconds, beats per minute. The phone clamps against its own session bounds in 333b/333c, not here.
- **Lifecycle.** The series is read when the end is captured; a recovered end after a kill still has its stored samples (they are persisted), so it carries the series. A session whose samples were pruned sends none.
- **Settings changing while open.** Heart-rate permission refused: no samples, no field.
- **Time edges.** UTC arithmetic; readings before the session start are left out, so `tMs` is never negative; a reading after the end is left out.
- **Load cost.** One pass over the session's samples once, at the end.
- **Wording.** None.
- **Slot competition.** None.
- **Mixed versions.** A newer wrist against an older phone loses the whole frame; the older wrist against a newer phone is fine. Written into owner check 49.

## Scenarios

Fixtures: a session created at `DateTime.utc(2026, 11, 25, 10)`; readings at +5 s 96, +15 s 118.5, +25 s 131, +35 s 127.5 give the wire points `{tMs:5000,bpm:96}`, `{tMs:15000,bpm:118.5}`, `{tMs:25000,bpm:131}`, `{tMs:35000,bpm:127.5}`. Dart tests are plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-34801 | `WatchSensorSummaries.heartRateSeries` over: the four readings; one reading; readings outside the window; a NaN, a 0, a 301 and a 100.04 among valid ones; two readings with the same time; 1,000 readings every second from +1 s | the four points above; null; null; the invalid ones dropped and 100.04 sent as 100.0; both same-time readings kept in order; for 1,000 readings at most 360 points, ordered by `tMs`, the first point at or before the first bucket's mean and the last point in the last bucket, each point's bpm between the min and max of its readings, and exactly the readings' mean overall bucket by bucket for a constant 1,000-sample ramp (derive the expected values with a throwaway script) | the function does not exist |
| S-34802 | the engine with a stored `hr` series: a completed own session; an abandoned session; a discarded session; a followed completed session; a completed session with one reading; no readings | the completed end's stored payload has `heartRate` exactly the wire points; abandoned and discarded: no `heartRate` key; followed: present and `followed: true`; one reading and none: no key; every other end field (energy, averages, set blocks) unchanged | the engine never reads the series |
| S-34803 | the shared fixtures: valid `observations_up_session_end_heart_rate.json` (the four points on a completed end); invalid: `heartRate` on a `timed` entry, `bpm` 301, `bpm` 0, `tMs` -1, one point, a point with an extra key, a point with no `bpm`; plus a code-built 361-point array | the valid one passes in Dart and Swift; each invalid one is rejected with the reason the manifest names; 361 points is a constraint violation in both validators | the schema and both tables do not know the field |
| S-34804 | the engine's own `session_end` with a real recorder-free sample set, validated through the emission validator as `test/wear_heart_rate_session_end_test.dart` S-31008 does | the stored frame passes `SyncProtocolValidator` with the field present | the field is unknown to the validator |
| S-34805 | the phone importer (Mock AND Hive harness as `test/watch_energy_import_test.dart` does) given a `completed` `session_end` that also carries `heartRate` (4 points) and `activeEnergyKcal` 412.6 | the session finishes as before and the energy row stores 412.6; nothing else changes | guards the receiver: passes before and after by design |
| S-34806 | the existing exact-payload tests of a completed `session_end` that have two or more heart-rate readings | each adapted on purpose to include or ignore the new key; no other expectation changes | the engine now adds the key |

Readers of the changed code (grep before the build): `test/wear_heart_rate_session_end_test.dart`, `test/wear_calories_test.dart`, `test/wear_route_wire_test.dart`, `test/watch_capture_contract_conformance_test.dart`, the fixture walkers `test/sync_protocol_fixtures_test.dart` and `SyncProtocolFixturesTests.swift` (they walk the manifest), `test/watch_energy_import_test.dart`. Ids: `S-3480`, `D-3480` unused in `test`, `docs`, `watch`, `lib` (grep 2026-11-29).

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `watch/sync_protocol/schemas/envelope.schema.json`, new fixtures and `manifest.json`, `SyncProtocolValidator.swift` table line, the Swift 361-point test | parallel with P2; exact JSON in the brief; the governor runs `swift test` |
| P2 | `crew-builder-app` | `lib/core/sync_protocol/message_validator.dart` table line, new `test/sync_protocol_heart_rate_test.dart`, the importer-ignores case (S-34805) | parallel with P1 |
| P3 | `crew-builder-watch` | `lib/watch/session/watch_sensor_summaries.dart` (`heartRateSeries`), `watch_session_engine.dart`, new `test/wear_heart_rate_series_test.dart`, adapted existing tests | after P1 and P2 |
| P4 | `crew-builder-watch` (docs-only) | `watch/sync_protocol/PROTOCOL.md` | after the lead's mutation pass |
| P5 | `crew-docs-keeper` | `docs/watch_session_capture.md`, `docs/wear_os_app_sensors.md`, plan evidence | after P4 |

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/watch_session_capture.md` | ADDED | - | **The heart-rate series.** | S-34803 |
| `watch/sync_protocol/PROTOCOL.md` | ADDED | - | `heartRate` | S-34803 |
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 49. (owner) on a real Wear watch and an Android phone: heart rate | S-34801 (owner check) |

## Progress

- [x] P1 schema, fixtures, Swift validator and test
- [x] P2 Dart validator, tests, importer-ignores case
- [x] P3 summaries, engine emission, tests
- [x] P4 PROTOCOL.md, P5 docs, review, full suite, `swift test`, commit
- [ ] Owner check 49 (with 333b and 333c; install the phone and watch builds together)

## Assumption Log

- A-1: a wrist newer than its phone loses the whole frame; accepted as for the route (owner installs both from one build).
- A-2: 360 buckets, one decimal of bpm: a default; denser lines move the cap against the 100 KB frame.
- A-3: scope guard: about 90 changed production lines across 4 files plus fixtures and tests; split as the series index says.
- A-4: S-34801..S-34806 and D-34801..D-34806 are unused (grep 2026-11-29).
