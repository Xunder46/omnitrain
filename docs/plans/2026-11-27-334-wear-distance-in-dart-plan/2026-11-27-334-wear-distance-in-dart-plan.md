# Plan 334 — A Wear run measures distance with Apple's filter: the tracker moves into Dart as a port of `WatchDistanceTracker` and the watch app sends raw fixes (parity sweep 2, gap D)

Status: built, reviewed and committed 2026-11-28; owner check 50 (a real outdoor walk) and an Android build of the Kotlin change (no SDK on the Mac) are open. Seeded 2026-11-27. Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Kotlin edit by the lead (the Mac has no Android SDK); everything else is Dart and testable here.

## What the sweep found

The same run reads different distances on the two watches. Apple's tracker (`WatchDistanceTracker.swift` 72-132) refuses fixes worse than 30 m accuracy, steps faster than 20 m/s, a fix not newer than the last, and any step under a movement floor of the larger of 2 m and half the fix's accuracy, and it keeps the reference where it was after a refusal. Wear's tracker (`DistanceTracker.kt` 16-45) accepts 50 m accuracy and 15 m/s, has NO floor (every accepted step adds, so a still wrist creeps), and adopts an impossible jump as a new starting point. The route keeper reads Wear's tracker-accepted fixes (plan 326a), so the tracker also decides which route points exist. The Kotlin is not testable on the Mac; Swift's tracker has the spec tests (`WatchDistanceTrackerTests`).

## What the user will see

The same walk or run gives the same distance on both watches (within GPS noise); a standing wrist adds nothing; a GPS jump adds nothing; the route keeps every fix Apple's route keeps. Nothing changes on screen.

## Goal and acceptance

The distance total is computed in Dart by a port of Apple's tracker over raw fixes the watch app sends; the Kotlin tracker is retired. Acceptance: S-33401..S-33408 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: real fused-location fixes (owner check 50).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33401 | New pure Dart `WatchDistanceTracker` in `lib/watch/sensors/` with Apple's rules and constants: accuracy within 0..30 m, finite coordinates, the first good fix is the reference and adds nothing, a fix not strictly newer than the reference is ignored, a step above 20 m/s is ignored with the reference kept, a step under `max(2 m, 0.5 x accuracy)` is ignored with the reference kept, otherwise the step is added and the fix becomes the reference; haversine on the same sphere as the route keeper (one formula). | `WatchDistanceTracker.swift` 72-132; `watch_route_keeper.dart` `haversineMeters` |
| D-33402 | The location event becomes raw: `{latitude, longitude, accuracy, timeMillis}` for every fix that passes the 10 s age gate (no tracker, no accuracy gate in Kotlin). The recorder feeds the Dart tracker for the distance total and the route keeper for the route, from the same raw fixes (as Apple's route keeper reads raw fixes); the recorded `gps` sample is the tracker's total, unchanged in meaning. | `WearSensors.kt` 330-360; `watch_sensor_recording.dart` `_onFix` |
| D-33403 | `DistanceTracker.kt` is deleted and the Kotlin source guards of plans 299 and 326a (`test/wear_distance_native_test.dart`, `test/wear_route_recording_test.dart`) are rewritten to the raw event. | `test/wear_distance_native_test.dart` S-29903, S-29904 |
| D-33404 | The fix cadence stays the platform's own (2 s or 3 m): Apple samples at best accuracy continuously; the cadence is a platform setting, not a finding. | `WearSensors.kt` 51-52 |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: the Swift tracker tests are the spec (`WatchDistanceTrackerTests`: the S-3201, S-3202, S-3203, S-3220 families); coordinates start at latitude 51.5 and move due north (0.00009 degrees is 10.01 m, derived with a throwaway haversine script). Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33401 | a first fix; a second 10 m north 3 s later; a third worse than 30 m accuracy; a fourth with an earlier time | the total is 0, then 10.0 m; the bad-accuracy and the older fix add nothing and do not move the reference | there is no Dart tracker |
| S-33402 | a step faster than 20 m/s | adds nothing and the reference stays (the next normal step is measured from the old reference) | Kotlin adopts the jump as a new origin |
| S-33403 | a 1.5 m step at 3 m accuracy; a 2.2 m step at 3 m accuracy; a 4 m step at 10 m accuracy | the first is ignored, the second adds 2.2 m, the third is ignored (floor 5 m) | Kotlin has no floor |
| S-33404 | a recorder with a fake source emitting raw fixes | the gps sample equals the tracker total after each accepted fix; the route keeper receives the same raw fixes (a fix the tracker refused can still be a route point) | the recorder reads a Kotlin-computed total |
| S-33405 | the Kotlin text (source guards) | `WearSensors.kt` sends the four raw keys after the age gate and no longer constructs a tracker; `DistanceTracker.kt` is gone | the Kotlin filters before sending |
| S-33406 | the route after the change: a noisy walk with 40 m accuracy points | the route keeps fixes up to 50 m accuracy (Apple's route gate), unlike the 30 m distance gate | the route would inherit the tracker's gate |
| S-33407 | `WearSensorSource.location()` over the channel mock with raw maps | each map becomes a fix with latitude, longitude, accuracy, time and no distance | the event carries a total |
| S-33408 | the shared sensor contract `watch_sensor_contract.json` | unchanged and still read by both stacks (pace threshold 50 m) | it guards the contract: passes before and after by design |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | new `lib/watch/sensors/watch_distance_tracker.dart`, `lib/watch/sensors/watch_sensor_recording.dart`, `lib/watch/sensors/wear_sensor_source.dart`, new `test/wear_distance_tracker_test.dart` (a port of Swift's tracker tests); exact code in the brief | serial |
| P1b | lead | `android/app/src/wear/kotlin/dev/sasha/omnitrain/WearSensors.kt` (raw event), delete `DistanceTracker.kt`; then a tests-only run rewrites `test/wear_distance_native_test.dart` and `test/wear_route_recording_test.dart` guards | after P1 |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "15 m/s\|50 m accuracy\|MAX_ACCURACY\|DistanceTracker.kt" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the keeper edits every live hit in `docs/wear_os_app_sensors.md` (MODIFIED rows with exact Old markers, added before the build).

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 50. (owner) on a real Wear watch with GPS: a 10-minute outdoor walk | S-33401 (owner check) |
| `docs/wear_os_app_sensors.md` | MODIFIED | `omnitrain/wear_sensors/location` (cumulative metres) | `omnitrain/wear_sensors/location` (raw fixes | S-33407 |
| `docs/wear_os_app_sensors.md` | MODIFIED | A fix with no accuracy or worse than 50 metres is ignored | the wrist measures the distance in Dart with Apple's rules | S-33401 |
| `docs/wear_os_app_sensors.md` | MODIFIED | The location event from the watch app grew from one number (the cumulative | The location event from the watch app is a raw fix (plan 334) | S-33405 |
| `docs/wear_os_app_verification.md` | ADDED | - | test/wear_distance_tracker_test.dart | S-33401 |

## Progress

- [x] P1 Dart tracker, recorder, tests (builder: production from exact text; lead: tests)
- [x] P1b Kotlin raw event, guards (lead)
- [x] P2 docs, review (APPROVE, 2 minors: one not reachable, one documented), full suite, commits
- [ ] Owner check 50: a 10-minute outdoor walk reads the same distance as an Apple watch walking beside it, within noise; standing still adds nothing

## Assumption Log

- A-1: Moving the filter into Dart makes it testable on the Mac and removes Kotlin logic; the cost is more events over the channel (every fix, about one per 2 s), which is negligible.
- A-2: The first-fix rule differs in detail (Kotlin started the total at 0 on the first good fix; Swift sets the reference and returns nothing): the Dart port follows Swift; the total stays 0 until a step is added, the same to the user.
- A-3: Apple's tracker is the spec by decision (owner: match Apple); if a Wear device's GPS cadence makes the 2 m floor drop real walking, the floor is a one-line constant to revisit after owner check 50.
- A-4: S-33401..S-33408 and D-33401..D-33404 are unused (grep 2026-11-27).
- A-5 (review, 2026-11-28): the distance and pace lines now appear from the first accepted step (the old Kotlin stored 0.0 at the first fix); documented in `docs/wear_os_app_sensors.md`. The haversine needs no clamp before `asin`: the one pair found with `h` above 1 (41.62, 72.71 to -41.62, -107.29) still takes `sqrt` to exactly 1.0 in a double, so no NaN can reach the total.
