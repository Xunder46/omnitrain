# Plan 334 evidence

Observed 2026-11-28 on the Mac.

- **Production:** new `lib/watch/sensors/watch_distance_tracker.dart` (Apple's rules), `watch_sensor_recording.dart` (`WatchLocationFix` raw, a tracker per measured session, `_onFix` feeds the keeper and the tracker), `wear_sensor_source.dart` (raw map only). Built by `crew-builder-watch` from exact text (2 min). Kotlin by the lead: `WearSensors.kt` sends `{latitude, longitude, accuracy, timeMillis}` for every fresh fix with an accuracy; `DistanceTracker.kt` deleted. The Kotlin is guarded as source text only; no Android SDK on the Mac.
- **Tests:** new `test/wear_distance_tracker_test.dart` (11, a port of Apple's `WatchDistanceTrackerTests`), recorder arms S-33404/S-33406/S-33407 and the Kotlin guard S-33405 in `test/wear_route_recording_test.dart`, `S-29903/S-29904` rewritten in `test/wear_distance_native_test.dart`, `S-29704` in `test/wear_sensor_source_test.dart`.
- **Full suite:** +10139 ~4, all passed; analyze 174 (baseline), 0 errors.
- **Mutation pass (lead, `mutate_334.py`):** 14 mutants; 13 killed; T05 (a same-instant fix accepted) is equivalent (zero elapsed time makes the speed infinite and the gate still refuses); T11 (tracker not reset per start) survived first and was killed by `a new start measures from its own origin`.
- **Review:** `...plan.review.md`: APPROVE, 0 blockers, 0 majors, 2 minors (see A-5).
- **Not proven here:** real fused-location fixes on a watch and an Android build of the Kotlin (owner check 50 and a Windows build).
