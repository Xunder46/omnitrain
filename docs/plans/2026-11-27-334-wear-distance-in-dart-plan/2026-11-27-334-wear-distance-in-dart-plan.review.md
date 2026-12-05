# Review: plan 334

Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 2 · tests: not run (the brief forbids running tests; the lead's suite result and mutation pass are per the brief: 14 mutants, 13 killed, 1 equivalent)
Diff vs Predicted Files: conforms — the plan's phases name `watch_distance_tracker.dart`, `watch_sensor_recording.dart`, `wear_sensor_source.dart`, `WearSensors.kt`, the `DistanceTracker.kt` deletion, the three adapted/new test files and the three docs; the only other file is `test/day_key_repair_test.dart` (the owner's, the brief says ignore) and the plan file itself.

## Findings

1. [Minor] lib/watch/sensors/watch_distance_tracker.dart:81 — the haversine step has no `min(1, ·)` clamp before `asin`, which the Swift original uses (`WatchDistanceTracker.swift`, `asin(min(1, sqrt(a)))`). A fix pair whose `h` rounds above 1 (only constructible with near-antipodal coordinates — no real writer, fused location included, can produce them two seconds apart) makes `distance` NaN; NaN slips through both the speed gate (`NaN > 20` is false) and the floor gate (`NaN < floor` is false), and `_total` stays NaN for the rest of the session — the sensor line would print "NaN". Fix: wrap the sqrt in `math.min(1.0, …)` as Swift does, or reject a non-finite `distance` after the haversine. Guard: a `wear_distance_tracker_test.dart` case with the poisoning coordinates would fail without it. Rated Minor because no real fix source can reach it.
2. [Minor] lib/watch/sensors/watch_sensor_recording.dart:366 — an unnamed behaviour delta against the plan's "Nothing changes on screen": the retired Kotlin tracker returned `0.0` for the first accepted fix, so a `gps` sample of 0.0 existed and the sensor line showed "0.0" as soon as GPS locked; now nothing is stored until the first accepted step (≥ max(2 m, 0.5 × accuracy)), so the distance and pace lines stay hidden for the first seconds of a walk. All downstream readers are safe with no sample: `readings.distanceMeters` resolves to null → labels null; `_windowMeters` totals 0 and the phone payload already guards `covered > 0` (`watch_logging_state.dart:1224-1225`); `stop()` returns without writing a `distance` sample (deliberate); the workout summary reads heart-rate samples only (`watch_workout_summary.dart:159-165`). Fix: none needed for behaviour; optionally one sentence in the docs delta naming the hidden-until-first-step readout so A-2's "the same to the user" is true to the letter. Guard: S-33404's first-fix `isNull` assertion already pins the new behaviour.

Everything else checked clean — per brief question:

1. Tracker vs Swift: gate set, gate order, refusal-keeps-reference, first-fix-is-origin, strict-newer time, 20 m/s, floor `max(2, 0.5 × accuracy)` (measured with the incoming fix's accuracy) all match `WatchDistanceTracker.swift` 72-132. Millisecond UTC fixes are exact through `inMicroseconds / 1e6`; a same-instant fix is refused by `elapsed <= 0`. The only numeric difference is the sphere (6,371,000 vs 6,371,008.8 m), which is D-33401's deliberate one-formula choice, 0.0001% apart — no user would notice.
2. Recorder: the total-only path is unreachable from any real Wear source — `_fixFrom` (`wear_sensor_source.dart:100-124`) never sets `distanceMeters`, so the only producers of a total-only fix are tests and debug surfaces, as the class doc says. A fix with coordinates always goes through the tracker; a fix the tracker refuses stores nothing but can still be a route point (S-33406 pins the 50 m/30 m split).
3. Kotlin: no `tracker` reference, no `DistanceTracker` string anywhere under `android/`, and `WearSensors.kt` never imported `android.location.Location` (the import list is unchanged and every import is still used; `Location.distanceBetween` lived in the deleted file). Skipping a fix with no accuracy is right: the Dart gates and the floor scale with accuracy, the map's `accuracy` key is typed `num` on the Dart side (S-29704), and the old Kotlin skipped the same fixes.
4. Tests: the adapted guards keep or raise their strength — S-29903 now asserts `isNot(contains('tracker'))`, `isNot(contains('"distance" to'))` and the age-gate-before-event order; S-29904 asserts the deletion (`existsSync, isFalse`, no `DistanceTracker`, no `distanceBetween`) and fails before the change (the file existed); S-29704 asserts `hasLength(1)` over a bare number plus key-less maps, failing before the change (the old `_fixFrom` required `distance` and accepted bare numbers); the S-32604/S-32605 groups replace echo-the-source totals with tracker totals (`closeTo`) — stronger. No new test was found that cannot fail. The one equivalent mutant's justification holds: a same-instant fix is refused by `elapsed <= 0` before the speed gate, and under the mutated `elapsed < 0` a zero-distance/zero-time step adds 0.0 — user-identical.
5. Docs: every quoted name exists — group `S-32604 the location event is a raw map over the channel` and tests `the map becomes a raw fix with coordinates and no total`, `a bare number, a total and incomplete maps are dropped`, `S-33405 the WearSensors.kt source sends every fresh fix raw`, `S-33404 the stored gps sample is the tracker total, nothing from a refused fix`, `a new start measures from its own origin, not the last run's reference`, `S-33406 the route keeps a 40 m fix the distance refuses`, `S-29704`, group `S-32605`, and `test/wear_distance_tracker_test.dart`. The sentences about the raw event, the Kotlin's two-drop rule (age, no accuracy), the 30 m/20 m/floor gates and the shared-fix double gate are all true to the code read this run. Check 50 takes a free number (no 47–49, no other 50 in `docs/wear_os_app_parity_checks.md`). The stale-term sweep finds no live hit for `15 m/s`, `50 m accuracy`, `MAX_ACCURACY` or `DistanceTracker.kt` outside `docs/plans|history|releases` (none in history/releases either); remaining `WatchDistanceTracker` hits are the Apple-side Swift type, correctly described in `docs/state_management/watch_sensors.md`.

## Assumption Log rulings

- A-1 (more events over the channel, ~1 per 2 s, negligible): ratify — every fresh fix now travels, including ones the old code suppressed at worse than 50 m, still bounded by the platform cadence (D-33404, `WearSensors.kt` 51-52).
- A-2 (first-fix rule differs in detail; "the same to the user"): ratify with Finding 2 — the total is the same; the readout appears one accepted step later.
- A-3 (the floor is a one-line constant to revisit after owner check 50): ratify — `movementFloorMeters` is that constant.
- A-4 (S-33401..S-33408 and D-33401..D-33404 unused before the plan): not re-checked this run; the brief states the 2026-11-27 grep.

## Scenario coverage

S-33401 → test/wear_distance_tracker_test.dart · group `S-33401` (4 tests, incl. the accuracy-30 boundary and non-finite refusal)
S-33402 → test/wear_distance_tracker_test.dart · group `S-33402` (the reference-stays assertion and a just-over-20 m/s case)
S-33403 → test/wear_distance_tracker_test.dart · group `S-33403` (floor 2 m, creep, half-accuracy floor, reference kept)
S-33404 → test/wear_route_recording_test.dart · `S-33404 the stored gps sample is the tracker total, nothing from a refused fix` and `S-33404 a new start measures from its own origin, not the last run's reference`
S-33405 → test/wear_route_recording_test.dart · `S-33405 the WearSensors.kt source sends every fresh fix raw`; test/wear_distance_native_test.dart · `S-29904 the distance tracker is not native any more`
S-33406 → test/wear_route_recording_test.dart · `S-33406 the route keeps a 40 m fix the distance refuses`
S-33407 → test/wear_route_recording_test.dart · both `S-33407` tests; test/wear_sensor_source_test.dart · `S-29704 the location stream yields raw fixes, never a total`
S-33408 → by design (the contract passes before and after): `watch/contract/watch_sensor_contract.json` untouched in the diff and still read by both suites (`test/watch_sensor_recording_test.dart:149`, `watch/watchos/Tests/.../Fixtures.swift:50`)

## Docs delta

- `docs/wear_os_app_parity_checks.md` ADDED check 50 -> applied
- `docs/wear_os_app_sensors.md` channel contract (cumulative metres → raw fixes) -> applied
- `docs/wear_os_app_sensors.md` 50 m/no-accuracy filter → Dart tracker with Apple's rules -> applied
- `docs/wear_os_app_sensors.md` event "grew from one number" → raw fix (plan 334) -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_distance_tracker_test.dart` entry -> applied
- Doc edits the table does not name: none observed; the stale-term sweep is clean and the quoted test names match the files.
