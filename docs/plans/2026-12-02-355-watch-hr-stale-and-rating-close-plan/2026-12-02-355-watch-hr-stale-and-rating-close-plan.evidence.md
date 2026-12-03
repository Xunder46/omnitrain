# Plan 355 evidence — a stale heart rate shows "--"

Docs keeper P3 ran the three doc edits (watch_sensors.md, wear_os_app_sensors.md, watch-app-qa-wrist-logging.md step 54) and this evidence file; the code facts and the verification below were observed by the lead.

## Verification observed by the lead

- `flutter analyze lib/watch` plus the two touched test files: No issues found
- full `flutter test`: +10766, 2 skipped, 0 failed
- `swift test`: Executed 1634 tests, 0 failures
- Swift filtered `WatchHeartRateStaleTests`: 6 of 6 pass (S-35511 added by the lead after the mutation pass; the whole-package run above was before it)
- Dart `test/watch_heart_rate_stale_test.dart`: 6 of 6 pass (S-35512 added by the lead)

## Premise tests changed

- `WatchLoggingStatusTests.testS7513TheStatusLineJoinsTheCaptionAndTheBeat`
- `WatchSensorRecordingTests.testS003TheLoggingSurfaceShowsTheLiveHeartRateAndDistance` (and its subclass)
- Dart `test/watch_sensor_recording_test.dart` S-003 widget test: each stores a fresh beat after the clock moves more than 15 s, assertions unchanged

## Mutation pass

14 mutants, 14 killed. First pass 12 killed, 2 alive (an `abs()` of the age, Swift and Dart: a clock moved back made the beat look old); closed by S-35511 and S-35512 (lead-written tests), both killed on the re-run. Mutants: boundary `>=`, never `--`, nil prints `--`, no stamp, window 60 s, `abs` age, label ignores the rule (each in Swift and Dart, except the Swift-only list order). Restored files `cmp`-identical after every mutant.
