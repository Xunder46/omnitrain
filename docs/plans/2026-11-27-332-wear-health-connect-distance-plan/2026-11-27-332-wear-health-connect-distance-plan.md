# Plan 332 — A Wear run's measured distance reaches the Health Connect workout, as an Apple run's distance reaches Fitness (parity sweep 2, gap C part 1)

Status: built, reviewed and committed 2026-11-28; owner check 48 (a real outdoor run in Health Connect) and an Android build (manifest) are open. Seeded 2026-11-27. Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Phone-side Dart plus one manifest line (the lead edits `android/`).

## What the sweep found

Apple's workout carries the distance the watch measured (`HealthKitWorkoutStore.swift` 199: the builder collects `distanceWalkingRunning`). The Health Connect workout the phone writes for a Wear run carries calories and a route but no distance: `HealthWorkoutDraft` has only kind, start, end, title, energy and a type name (`health_platform_service.dart` 16-40) and the gateway passes no distance to `writeWorkoutData`, which does accept `totalDistance` in metres (`health` 13.3.1 `writeWorkoutData`). The phone already holds the measured distance: a Wear timed entry carries `distanceMeters` with `distanceSource` `gps` when the watch measured it (`phone_entries.dart` 426-439, `message_validator.dart` 143, 507-520).

## What the user will see

A run or ride finished on the Wear watch shows its distance in Health Connect and in apps that read it. A lift, a hold or a run with no GPS shows none. Health Connect asks for one more write permission (distance) in the same sheet as calories.

## Goal and acceptance

A wrist-run session's GPS-measured distance is written with the workout, at completion and after every rewrite. Acceptance: S-33201..S-33206 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: Health Connect showing it (owner check 48).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33201 | `HealthWorkoutDraft` gains optional `distanceMeters` (null unless measured); the gateway passes it as `totalDistance` (whole metres, unit METER) with the calories in the same call; a write that carried distance or calories and answers false is retried once without them (the plan 307 D-30705 rule, widened). | `health_platform_gateway_io.dart` 258-319; `health_sync_service.dart` 88-125 |
| D-33202 | The distance is the sum of `distanceMeters` over the session's efforts whose `distanceSource` is `gps` (a distance the user typed on the phone, or an estimate, is never written as measured), only for a session a wrist ran, only when above 0; it is read where the energy is read (`_measuredEnergyKcal`'s neighbour) so completion and every rewrite carry it. | `health_sync_service.dart` 196-215; `phone_entries.dart` 426-439 |
| D-33203 | Permission and manifest: the write request on Android adds `HealthDataType.DISTANCE_DELTA` beside workout and calories; the manifest adds `android.permission.health.WRITE_DISTANCE`. A user who refuses it still gets the workout (the retry above); a user who already has the toggle on re-toggles once, as for calories. | `health_platform_gateway_io.dart` 196-212; `AndroidManifest.xml` 31-36 |
| D-33204 | Not in scope: distance for a phone-only session, an outdoor flag (Health Connect has none), a per-segment or per-lap distance. |  |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: `test/wear_health_write_test.dart`'s recording platform and rig (copy, do not import); the `flutter_health` channel mock for the gateway; a session with a timed entry carrying `distanceMeters` 5,000 and `distanceSource` `gps` through `MockWorkoutRepository`. Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33201 | a wrist-run completed session with timed entries 3,200 m and 1,800 m, both `gps` | the draft carries `distanceMeters` 5,000 | the draft has no distance |
| S-33202 | an entered (`entered`) or estimated distance, a lift, a session no wrist ran | no distance on the draft | distance would be written as if measured |
| S-33203 | the end moves later and then energy arrives (the rewrite paths) | each rewrite's draft carries the same distance | a rewrite would drop it |
| S-33204 | the gateway over the channel mock: a draft with distance and calories | one `writeWorkoutData` call with `totalDistance` 5000 and the kilocalories; a false answer retries once without both | the plugin is never told the distance |
| S-33205 | `requestWritePermission` on Android and iOS | Android's first request names workout, calories and distance with one write access each; iOS is unchanged | the request does not include distance |
| S-33206 | the manifest text (source guard) | contains the whole `WRITE_DISTANCE` line beside the earlier health lines | the line is absent |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-app` | `lib/core/services/health_platform_service.dart`, `health_platform_gateway_io.dart`, `health_sync_service.dart`, new `test/wear_health_distance_test.dart`; exact code in the brief | serial |
| P1b | lead | `android/app/src/main/AndroidManifest.xml` (one line, original line endings) | before P1's tests |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "no distance\|carries no distance" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the keeper checks `docs/wear_os_app_calories.md` and `docs/wear_os_app_sensors.md` for sentences saying the workout carries no distance and adds MODIFIED rows with exact Old markers.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 48. (owner) on a real Wear watch with GPS and an Android phone: finish an outdoor run | S-33201 (owner check) |
| `docs/wear_os_app_calories.md` | ADDED | - | The wrist's measured distance goes into the same workout (plan 332) | S-33201 |
| `docs/wear_os_app_verification.md` | ADDED | - | test/wear_health_distance_test.dart | S-33201 |

## Progress

- [x] P1 service, gateway, tests
- [x] P1b manifest
- [x] P2 docs, review, full suite, commits
- [ ] Owner check 48

## Assumption Log

- A-1: Health Connect's `DistanceRecord` shows beside the session only in apps that read distance; nothing in OmniTrain shows it.
- A-2: Apple writes distance as it is measured; Wear writes one total at the end: the same figure, a coarser series.
- A-3: Whether one write with distance and calories succeeds is read from the plugin's single insert (`HealthDataWriter.kt` 250-275), not run.
- A-4: S-33201..S-33206 and D-33201..D-33204 are unused (grep 2026-11-27).
- A-5 (review, 2026-11-28): a distance row that reaches the phone after the workout was written is rewritten only when measured energy also arrives and differs (`onEnergyAttached` returns before a replace when there is no energy); the wrist sends its timed entries as they are logged, before its `completed`, so the usual order carries the distance at completion. A run with a late distance and no measured energy would keep a distance-less workout until another rewrite trigger: left as a known limit, a follow-up plan if the owner's check 48 shows it.
