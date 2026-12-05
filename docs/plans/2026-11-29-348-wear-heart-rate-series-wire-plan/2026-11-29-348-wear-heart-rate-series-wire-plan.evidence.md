# Evidence — plan 348 (the lead appends counts and mutants below)

Built and verified 2026-11-29, base `844ec792`.

## The facts

- A completed Wear `session_end` may carry `heartRate`: 2 to 360 points
  `{tMs, bpm}` oldest first (`tMs` ms from `startedAt`, at least 0; `bpm` 1 to
  300, one decimal), only on `session_end`; absent for an abandoned or
  discarded session, fewer than two qualifying readings, or an Apple wrist.
  More than 360 readings are thinned into 360 equal time buckets, each point
  the bucket's mean time (rounded to whole ms) and mean bpm. Built by
  `WatchSensorSummaries.heartRateSeries`
  (`lib/watch/session/watch_sensor_summaries.dart`) and added by the engine's
  `_sessionEndEvent` (`lib/watch/session/watch_session_engine.dart`). The
  phone's validator and the Apple package's validator accept it and the
  importer ignores it until plan 333b stores it; nothing is shown anywhere
  yet. A receiver that does not know the field refuses the whole frame:
  install the phone and watch builds together.
- Tests: `test/wear_heart_rate_series_test.dart` (groups `S-34801 the series
  the summaries build`, `S-34802 the engine sends the series on a completed
  end only`, `S-34804 the emission validator accepts a completed end with a
  series`), `test/sync_protocol_heart_rate_test.dart` (the `S-34803` tests),
  `test/watch_energy_import_test.dart` (`S-34805 a session_end that carries a
  heart-rate series still imports its energy and its finish`), the shared
  fixtures walked by `test/sync_protocol_fixtures_test.dart` (group
  `S-001 fixtures`) and `SyncProtocolFixturesTests.swift`,
  `SyncProtocolValidatorTests.swift`
  (`testS34803AHeartRateOf361PointsIsOneConstraintViolation`).
- Not seen: a real run on a Wear watch with a phone (owner check 49, with
  plans 333b and 333c; nothing in Health Connect yet).

## Observed output (lead, 2026-11-29, base `844ec792`)

- Dart wire and importer tests (`sync_protocol_heart_rate_test`, `watch_energy_import_test` Mock and Hive, the fixture walkers): `+266 All tests passed`. Swift: `swift test --filter WatchSessionEngineTests`: 1629 tests, 0 failures (fixtures and the 360/361-point tests included).
- Series and engine tests `test/wear_heart_rate_series_test.dart`: `+18`; the six neighbouring files (session end, calories, route wire, capture conformance, per-effort heart rate, engine) `+220` together.
- Mutation pass: 17 one-line mutants (status gate, both bounds, both window ends, the two-reading rule, the 360 cap, bucket width, rounding, absolute time, one-point result, sort, wire key, the Dart table). 14 killed at once; the three survivors (the `<=` 360 cap, the bucket's rounded mean time, the bucket's rounded mean bpm) were killed by two added tests.
- Full suite `+10538 ~4: All tests passed!`; `flutter analyze` 174 issues (baseline); docs contract tests green. Worst-case frame about 75 KB of the 100 KB limit (reviewer's count).
- Not seen: a real watch and phone (owner check 49, with 333b and 333c).
