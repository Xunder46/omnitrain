# Plan 326 — A run on the Wear watch leaves its route map in Health Connect, as the Apple watch leaves it in Apple Health (audit item 8; index plan, first PR 326a seeded)

Status: 326a built, reviewed and committed 2026-11-25 (326b and 326c not seeded yet); the series is seeded 2026-11-25. Base commit: `ed15bfd1`. Analyze baseline: 174 issues, 0 errors (re-measure before each build). Owner default taken 2026-11-25 ("Plan item 8"): match the Apple watch, the route lands in the platform's health store only. Series of three PRs (326a, 326b, 326c); this file is the index and carries 326a in full. 326b and 326c get their own seeds when 326a has landed (the budget rule: index plus the first PR's plan, never a grown plan).

## What the audit found

On an iPhone, an outdoor run finished on the Apple watch saves its GPS route into Apple Health, so Fitness draws the map on the workout (plans 68 and 76: `WatchRouteKeeper.swift` accepts fixes within 50 m accuracy, never before the start, strictly later than the last one and at most 20 m/s from it; the route is kept only with two or more points and one at least 50 m from the first, so a treadmill, a lift or a standing workout saves no map). The Wear watch gets the same fixes (`WearSensors.kt`, fused location, every 2 s or 3 m) and throws them away: `DistanceTracker.kt` reduces them to one running total, the event sent to Dart is that single number (`wear_sensor_source.dart` 93-95, `WatchLocationFix(distanceMeters)`), and the code says on purpose "route geometry is out of scope" (`watch_sensor_recording.dart` 42-44). The phone then writes the workout to Health Connect (plan 307) with start, end, type and calories and no route. So a run on a Wear watch shows no map anywhere.

Three facts decide the shape:

1. **Health Connect is phone-side** (plan 307 D-30701: the wrist cannot write it), so unlike Apple (route goes watch → Health, nothing to the phone) the route must travel watch → phone → Health Connect. That makes it three PRs: record it, carry and keep it, write it.
2. **The phone needs no new native code to write it.** The `health` plugin already in use (13.3.1) has a route builder on Android: `startWorkoutRoute`, `insertWorkoutRouteData`, `finishWorkoutRoute(builderId, workoutUUID)`, which reads the written `ExerciseSessionRecord` by uuid and updates it with an `ExerciseRoute`; its permission request for the `WORKOUT_ROUTE` type adds `PERMISSION_WRITE_EXERCISE_ROUTE` (`HealthDataWriter.kt` 964-1021, `HealthDataOperations.kt` 316-340). The wrist needs one small native change: its location event must carry the coordinates it already holds.
3. **The energy path is the template.** Plan 307 D-30704 and plan 134c already do "a wrist fact arrives on `session_end` after the workout was written, is stored by the importer (`SessionEnergy`), and rewrites the Health workout once" (`watch_session_importer.dart` 1958-1990, `health_sync_service.dart` `onEnergyAttached` 167-185). The route follows the same road with its own record.

## What the user will see once the series lands (326c)

With "Write workouts to Health" on, an outdoor run (or ride, or a run inside a routine that began on a lift) finished on the Wear watch appears in Health Connect with its route; an app that reads routes (Fitbit, Samsung Health and similar) draws the map. A treadmill run, a lift, a standing workout, a run with location refused, or a run with no GPS fix shows no map and is otherwise unchanged. Health Connect's permission sheet asks once more, for "exercise routes"; refusing it keeps the workout without a map. OmniTrain's own screens show no map (as on iOS, plan 68 D-13). 326a and 326b change nothing the user can see.

## Goal and acceptance (326a)

The Wear wrist records the route of a session it ran, by the Apple rules, in memory, and can hand it over when the session ends: `WatchRouteKeeper` (Dart, `lib/watch/sensors/`), the location event carrying latitude, longitude, accuracy and time, and the recorder feeding the keeper only while a session measures distance. Nothing is sent, stored or shown yet.

Acceptance: S-32601..S-32605 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied; the wear APK still builds (the lead cannot build it on the Mac: no Android SDK, the same limit as plan 325, so owner check 43 and a build on a machine with the SDK stand in). Not provable here: the real fused-location fixes on a watch (owner check 43).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32601 | Where the route shows: Health Connect only, as Apple shows it in Apple Health only; OmniTrain draws no map. **Owner to confirm** (a map inside OmniTrain would be a separate, larger series). | plan 68 D-13; plan 307 D-30707 |
| D-32602 | The rules are Apple's, ported unchanged into Dart: a fix enters when its coordinates are valid (latitude -90..90, longitude -180..180), its accuracy is within 0..50 m, it is not before the workout began, it is strictly later than the last accepted fix, and it is at most 20 m/s from it (the first fix is exempt from the speed rule); at close the route is kept when at least 2 points were accepted and one is at least 50 m (exactly 50.0 counts) from the first, else it is discarded. A rejected fix never becomes the reference. | `WatchRouteKeeper.swift` 12-14, 33-37, `watch_sensors.md` 430-445 |
| D-32603 | New pure class `WatchRouteKeeper` in `lib/watch/sensors/watch_route_keeper.dart`: `open(DateTime beganAt)`, `accept(WatchRoutePoint)`, `close()` returning `WatchRouteVerdict.none/save/discard` and, for `save`, the thinned points; the distance between two points is an injectable function (default haversine on a 6,371,000 m sphere) so the exact-50.0 edge is testable. It keeps the whole accepted route in memory (about 1,800 points an hour at the 2 s / 3 m cadence), unlike Apple's batches of ten, because the phone gets the route in one piece at the end. | `WatchRouteKeeper.swift`; D-32605 |
| D-32604 | The location event grows from one number to a map: `{distance, latitude, longitude, accuracy, timeMillis}`, built in `WearSensors.kt`'s fix loop from the same fix the tracker accepted (a fix the tracker refused has no event, so the 50 m accuracy gate is shared). Dart's `WatchLocationFix` gains optional `latitude`, `longitude`, `accuracyMeters`, `at`; `WearSensorSource.location()` accepts the map and, for safety, a bare number (no coordinates, route skipped). The distance behaviour is byte-for-byte unchanged. | `WearSensors.kt` 341-352; `wear_sensor_source.dart` 93-95; `watch_sensor_recording.dart` 45-51 |
| D-32605 | Thinning: a saved route longer than 1,500 points keeps the first, the last and every k-th point in between with the smallest k that fits, in order; so a three-hour ride stays near 50 KB on the wire later (the data layer carries 100 KB a frame). | `OmniTrainWatchLinkPlugin.kt` 104 |
| D-32606 | The recorder owns the keeper: it opens it when distance measuring starts, feeds it every fix that carries coordinates, closes it when measuring stops, and exposes `takeRoute()` (returns the saved route once and clears it). A process kill mid-run loses the in-memory route: the workout still saves, with no map (the Apple recovery path is also best-effort, plan 68 D-9). | `watch_sensor_recording.dart` 125-150, 285-300 |
| D-32607 | The comment "Route geometry is out of scope on purpose" is replaced by the new rule. Technical, stated not asked. | `watch_sensor_recording.dart` 42-44 |
| D-32608 | Series split, recorded for the next seeds. **326b**: one optional field `route` on the `session_end` entry (points as `[secondsSinceStart, latitude, longitude]`, 6 decimals, at most 1,500, validated like `setBlockHeartRates`), the schema and `PROTOCOL.md` amendment, and a stored `SessionRoute` record per session (model, `WorkoutRepository`, Hive, Mock, schema SQL documentation) deleted with its session. **326c**: `HealthWorkoutDraft.route`, the Android gateway writes it with the plugin's route builder after reading back the written workout's uuid, `WRITE_EXERCISE_ROUTE` in the manifest and in the permission request, `onRouteAttached` rewrite (the `onEnergyAttached` shape), delete with the workout. Unverified until a device: that Health Connect lets the app read its own written session without a read permission (326c may need `READ_EXERCISE`, a second permission line). | plan 307 D-30704, D-30705 |

## Input-reality checklist (326a)

- **Writers/units.** One writer, the recorder's fix handler. Latitude and longitude in degrees, accuracy in metres, time as the fix's own UTC wall-clock milliseconds (`timeMillis`, parsed in the source; the keeper compares only ordering and the `beganAt` bound).
- **Lifecycle.** Opened when distance measuring starts (a session that starts on a lift and reaches a run starts measuring later, plan 319d), closed when it stops; a second session opens it afresh and drops the old route (Apple `open` does the same).
- **Settings changing while open.** Location permission refused: measuring never starts, so the keeper never opens, no route. Permission granted late: points begin then.
- **Time edges.** Fixes older than 10 s are already dropped in Kotlin (`MAX_FIX_AGE_NANOS`); a fix at or before the last accepted time is rejected; a fix before `beganAt` is rejected.
- **Load cost.** At most about 1,800 points an hour held in memory, one list; a haversine per fix.
- **Wording.** None (no user-visible string in 326a).
- **Slot competition.** None: no screen changes.

## Scenarios (326a)

Fixtures: new test files read nothing from the repo except the sources under test; the keeper tests are plain `test()`; coordinates start at latitude 51.5, longitude -0.1 and move due north (derived with a throwaway haversine script, sphere radius 6,371,000 m: 0.00009 degrees = 10.01 m, 0.00035 = 38.92 m, 0.00040 = 44.48 m, 0.00044 = 48.93 m, 0.00045 = 50.04 m). Fix times are `beganAt` plus whole seconds.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32601 | `open(beganAt)`; one fix each: accuracy 50.0 (in), 50.1 (out), -1 (out), latitude 91 (out), longitude -181 (out), a time before `beganAt` (out), a time equal to the last accepted (out), a time earlier than the last accepted (out); then two fixes 2 s apart 38.92 m north (19.46 m/s, in) and 44.48 m north (22.24 m/s, out); the first fix far from any reference (exempt from the speed rule) | each row accepted or rejected as listed; `acceptedCount` counts only the accepted; a rejected fix does not become the reference (the next fix is measured from the last accepted one) | the keeper does not exist |
| S-32602 | the close verdict: no fix; one fix; two fixes 10.01 m apart; two fixes 48.93 m apart; two fixes whose injected distance returns exactly 50.0; two fixes 50.04 m apart; a closed keeper closed again | `none`; `discard`; `discard`; `discard`; `save`; `save`; the second close answers the same verdict and returns no second copy of the points | every verdict is missing |
| S-32603 | 4,000 accepted points, then 1,500, then 1,499 | thinned to at most 1,500, first and last kept, still strictly increasing in time; 1,500 and 1,499 unchanged | no thinning exists |
| S-32604 | `WearSensorSource.location()` over an `EventChannel` mock sending a map `{distance: 12.5, latitude: 51.5, longitude: -0.1, accuracy: 8.0, timeMillis: ..}` and a bare number `12.5`; and the plugin source text | the map becomes a fix with distance and coordinates, the number a fix with distance and no coordinates; `WearSensors.kt` contains the exact statement that sends the map with the five keys, and still sends only after `tracker.accept(...) ?: continue` (source guard, whole statements) | the event is one number and the fix carries no coordinates |
| S-32605 | a `WatchSensorRecorder` with a fake source: a session whose exercise covers distance receives three fixes with coordinates 20 m apart and one 60 m from the first; then it stops; then `takeRoute()` twice; a session that never measures distance; a fix with no coordinates | the route is saved with the accepted points, taken once, the second take is null; no keeper activity without distance measuring; a coordinate-less fix adds nothing to the route and still records its distance sample exactly as before (the gps sample list is unchanged) | the recorder never feeds a keeper |

Readers of the changed code: `test/watch_sensor_recording_test.dart` and the other tests that build a `WatchSensorSource` or `WatchLocationFix` (grep on 2026-11-25 found: `test/wear_location_reask_test.dart`, `wear_sensor_notices_screen_test.dart`, `wear_logging_bezel_test.dart`, `wear_sensor_notices_state_test.dart`, `wear_calories_test.dart`, `wear_sensors_shell_test.dart`, `wear_sensor_source_test.dart`, `wear_ongoing_activity_test.dart`, `wear_logging_layout_test.dart`, `wear_location_reask_shell_test.dart`; re-run all of them), `test/wear_sensor_source_test.dart` if present, `test/wear_os_config_test.dart`. Grep `S-3260` and `D-3260` in `test`, `docs`, `watch`, `lib`, `packages`, `android`: empty on 2026-11-25.

Mutation pass by the lead (the guards must kill each): accuracy gate `> 50` to `>= 50`; the speed rule off; the first-fix exemption removed; the strict-later rule to non-strict; the before-start rule dropped; the spread threshold `>= 50` to `> 50`; thinning dropping the last point; the recorder feeding a keeper outside distance measuring; `takeRoute` not clearing; the Kotlin event sending the pre-fix number; the Kotlin event sent before the tracker's accuracy gate.

## Phases (326a)

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | new `lib/watch/sensors/watch_route_keeper.dart`; new `test/wear_route_keeper_test.dart` (S-32601..S-32603); exact code in the brief; no full suite | serial |
| P2 | `crew-builder-watch` | `lib/watch/sensors/watch_sensor_recording.dart`, `lib/watch/sensors/wear_sensor_source.dart`, `android/app/src/wear/kotlin/dev/sasha/omnitrain/WearSensors.kt` (the builder cannot touch `android/` by its ceiling: the lead applies the Kotlin edit by hand from the brief's exact text, then the source guard runs), new `test/wear_route_recording_test.dart` (S-32604, S-32605), the callers the grep names | after P1; the lead's mutation pass after |
| P3 | `crew-docs-keeper` | `docs/wear_os_app_sensors.md`, plan evidence | after the lead's mutation pass |

## Docs delta (326a)

Stale-term sweep (`grep -rIn "route geometry\|not a map\|polyline" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): empty (the one live hit is a code comment, replaced by D-32607). `docs/state_management/watch_sensors.md` 233-234 ("No route or map is stored on the wrist's own log") describes the Apple watch and stays.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_sensors.md` | ADDED | - | The route (plan 326a) | S-32601 |

`docs/wear_os_app.md` is 52,118 bytes of its 52,428 byte band: 326a adds nothing there; the owner check (43) lands in 326c's pass in the sensors page with one pointer line.

## Progress

- [x] 326a P1 keeper and its tests
- [x] 326a P2 location event, recorder wiring, Kotlin edit (lead), tests; mutation pass 28 of 28 killed after two tests-only fix rounds
- [x] 326a P3 docs, review (1 Major, 3 Minor, all fixed), full suite, commit
- [ ] 326b is split: plan 327 (wire field `route` on `session_end`, both validators, the wrist sends it; seeded 2026-11-26) and plan 328 (the phone stores it as `SessionRoute`, like `SessionEnergy`; seeded 2026-11-26)
- [ ] 326c seed (Health Connect write, permission, rewrite, delete), is plan 329 (seeded 2026-11-27)
- [ ] Owner check 43 (a real Wear watch with GPS: a 10-minute outdoor walk saves a route; a standing workout saves none) after 326c

## Assumption Log

- A-1 (lead, 2026-11-25): the `health` plugin's Android route builder works as read in its source (13.3.1); not run. If `finishWorkoutRoute` needs a read permission the app does not hold, 326c adds `READ_EXERCISE` to the manifest and the permission request (a visible extra line in Health Connect's sheet; owner to confirm then).
- A-2: Fitbit, Samsung Health and Strava-class apps draw a Health Connect route; which one the owner uses decides how the check is seen. Health Connect itself shows no map.
- A-3: the route is precise location history: 326b stores it on the phone with its session (so a rewrite can re-attach it) and deletes it with the session; no copy is kept elsewhere. **Owner to confirm** (privacy). The wrist keeps nothing after the end is sent.
- A-4: the Wear fix cadence (2 s or 3 m) is the existing one; the route does not change it, and no extra battery cost beyond keeping the points.
- A-5: scope guard (`pr-scope-guard`): 326a is one new pure class, about 20 changed lines in two files, one Kotlin statement, and two new test files; one unit. The whole series is three such units.
- A-6: S-32601..S-32605 and D-32601..D-32608 are unused (`grep -rn "S-3260\|D-3260" test docs watch lib packages android` empty, 2026-11-25).
- A-7: the Mac has no Android SDK, so the Kotlin edit in P2 is guarded as source text and read by eye, as in plan 325; an APK build on a machine with the SDK is owed before any Android release.
