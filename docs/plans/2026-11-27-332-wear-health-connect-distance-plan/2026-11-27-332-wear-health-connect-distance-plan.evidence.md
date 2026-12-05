# Plan 332 evidence

Observed 2026-11-28 on the Mac.

- **Production** (`crew-builder-app` from exact text, 4 min): `health_platform_service.dart` (`HealthWorkoutDraft.distanceMeters`), `health_platform_gateway_io.dart` (whole metres as `totalDistance`, Android only, one retry without calories and distance, `DISTANCE_DELTA` in the write permission), `health_sync_service.dart` (`_measuredDistanceMeters`: sum of `gps`-source distance rows of a wrist-run session, passed at completion and on every rewrite; `_wasRanOnWrist` factored out of `_wristTypeNameOf`). Manifest line `WRITE_DISTANCE` by the lead (CRLF kept, 2 lines).
- **Tests (lead):** new `test/wear_health_distance_test.dart` (15 tests, S-33201..S-33206); three existing guards adapted (`wear_health_write_test.dart` two, `wear_route_health_gateway_test.dart` one) to the new permission list and retry signature, same strength.
- **Full suite:** +10169 ~4 all passed; analyze 174 (baseline), 0 errors.
- **Mutation pass (lead, `mutate_332.py`):** 11 mutants, all killed (iOS writes distance, distance not passed, retry keeps distance, source ignored, not wrist-gated, rewrite drops it, completion drops it, permission not asked, distance-only write not tried, half metre written, sum of the first effort only).
- **Review:** `...plan.review.md`: APPROVE, 0 blockers, 0 majors, 2 minors (late distance with no energy is not rewritten: A-5; three whole-store reads per write, as the existing path does).
- **Not proven here:** Health Connect actually showing the distance (owner check 48) and an Android build.
