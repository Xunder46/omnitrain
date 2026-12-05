# Plan 350 — The phone writes a Wear run's heart-rate series into Health Connect (series 333, PR 333c: the user-visible end of the series)

Status: built and verified 2026-11-29 (base `fe9fdf6f`). Analyze baseline: 174 issues, 0 errors. Index plan: `docs/plans/2026-11-27-333-wear-health-connect-heart-rate-plan/`; plans 348 (the wire) and 349 (the phone stores the series) are committed. The pattern is plan 329's route attach, with one difference read from the plugin (`health` 13.3.1, not run): the plugin writes ONE heart-rate sample per `writeHealthData` call, as its own `HeartRateRecord` (`HealthDataWriter.kt` 644-658: `samples = [one sample at startTime]`, `startTime`..`endTime`), so the series is a sequential best-effort write of up to 360 calls, and the records are independent of the workout (no uuid lookup, no route builder). Owner defaults carried from 333, **owner to confirm**: the extra Health Connect permission (heart rate write) is asked in a second sheet like the route's.

## What the audit found

Plan 349 stores the series and reports `heartRateAttached`; nothing writes it. Health Connect's heart-rate chart for a workout is drawn from `HeartRateRecord`s inside the session's window, written by this app. Three facts shape the work:

1. **One call per sample.** `writeHealthData(type: HEART_RATE, value, startTime, endTime)` makes one record with one sample at `startTime` (the plugin truncates the value to a whole number). Health Connect requires an interval record's `startTime` to be before its `endTime`, so each record spans one second from its sample's time.
2. **A rewrite would duplicate them.** The workout is deleted and rewritten when the end moves or energy arrives (`_replaceWorkout`); heart-rate records are not workouts, so the delete leaves them. A deterministic `clientRecordId` per sample (`omnitrain-hr-<sessionId>-<index>`, version 1) makes a repeated write an in-place update, never a second copy; and since the stored copy is deleted once written (as the route's is, plan 341), a rewrite does not re-send anything.
3. **Deleting the session must remove them.** The session delete path deletes the workout; it now also deletes this app's heart-rate records in the session's window (`delete(type: HEART_RATE, ...)` removes only the calling app's records).

## What the user will see

On Android, with "Write workouts to Health" on: after a run on the Wear watch the heart-rate line appears in Health Connect and in apps that read it (Fitbit, Samsung Health and similar) for the workout's span. **One more permission sheet:** switching "Write workouts" on asks, after the workout and the route, once more for "heart rate" write (Android only); declining keeps everything else working and writes no line. Someone who already has "Write workouts" on gets the line only after switching it off and on once (the same step plans 307 and 329 needed). iPhone: nothing changes (the Apple watch saves its own heart rate to Apple Health).

## Goal and acceptance

A session with a stored series gets it written to Health Connect when the session completes (if the series is already stored) or when it arrives, once; the stored copy is deleted after a successful write; deleting the session deletes the records. Acceptance: S-35001..S-35007 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied; the existing Health tests green with only the permission-count assertions adapted. Not provable here: the plugin and Health Connect on a real device (owner check 49) and the Android manifest in a build (no Android SDK on this Mac: guarded as source text).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-35001 | New plugin-free types in `health_platform_service.dart` after the route's: `HealthHeartRatePoint(DateTime at, double bpm)`, `HealthHeartRateDraft(String sessionId, DateTime start, DateTime end, List<HealthHeartRatePoint> points)` and a separate interface `abstract class HealthHeartRateSink { Future<bool> writeHeartRate(HealthHeartRateDraft draft); Future<bool> deleteHeartRate(DateTime start, DateTime end); }`. `HealthPluginPlatformService` implements it; `UnavailableHealthPlatformService` and every test fake do not, so no existing implementer needs an edit; the sync service tests the platform with `is HealthHeartRateSink`. | `health_platform_service.dart` 60-86; plan 329 D-32901 |
| D-35002 | Permission: after the route request, on Android only and only when the first request was granted, the gateway asks once for `HealthDataType.HEART_RATE` with `HealthDataAccess.WRITE`; its answer is ignored and never fails the toggle (a throw is swallowed). The manifest adds `android.permission.health.WRITE_HEART_RATE` beside the existing health lines. | `health_platform_gateway_io.dart` 196-225; `AndroidManifest.xml` 31-47 |
| D-35003 | Write (`HealthPluginPlatformService.writeHeartRate`, Android only; iOS answers false and calls nothing; fewer than 2 points answers false): for each point in order `writeHealthData(value: bpm.round().toDouble(), unit: HealthDataUnit.BEATS_PER_MINUTE, type: HealthDataType.HEART_RATE, startTime: at, endTime: at + 1 s, clientRecordId: 'omnitrain-hr-<sessionId>-<index>', clientRecordVersion: 1)`; stops at the first call that answers false or throws and answers false; answers true when every call succeeded. Never throws. | plugin `writeHealthData` 529-600; `HealthDataWriter.kt` 644-658 |
| D-35004 | Delete (`deleteHeartRate(start, end)`, Android only): `delete(type: HEART_RATE, startTime: start, endTime: end)`; false on iOS, on an error and on a false answer; never throws. | plugin `delete` 652-666 |
| D-35005 | `HealthSyncService`: `_heartRateDraftFor(session)` reads `getSessionHeartRate`, converts each point to `startedAtMs + tMs`, keeps those inside the session's `[startedAtMs, endedAtMs]` (inclusive), and returns null when none is stored or fewer than 2 remain. `_attachHeartRate(session)` calls the sink when the platform is one, best-effort; after a successful write it adds the session to `_heartRateAttached` and deletes the stored copy (`deleteSessionHeartRate`; a failed delete only keeps the copy). `onHeartRateAttached(session)` does nothing unless write is enabled, the session ended, the ledger names it as written by this phone and it is not already in `_heartRateAttached`, and is guarded so two calls for one session never run at once. | `health_sync_service.dart` 55-75, 196-270 |
| D-35006 | Where it runs: in `onSessionCompleted` after a successful workout write (and after the route attach), so a series already stored goes with a phone-ended session; and from the inbox when a pass reports `heartRateAttached`: `if (pass.heartRateAttached) { unawaited(_sendHeartRateToHealth(sessionId)); }` after the route block, a method shaped like `_sendRouteToHealth`, swallowing errors. Not awaited: up to 360 sequential plugin calls must not hold the inbox pass. `_replaceWorkout` does not re-attach (D-35005: the copy is gone, the records stay). | `watch_session_inbox.dart` 548-570 |
| D-35007 | Session delete: where the service deletes a session's workout it also calls the sink's `deleteHeartRate(start, end)` for the session's span, best-effort, after the workout delete, whether or not the ledger names the session (the plugin deletes only this app's own records, as it does for workouts). | `health_sync_service.dart` 463-500 |
| D-35008 | Technical, stated not asked: gateway tests mock the `flutter_health` channel as `test/wear_route_health_gateway_test.dart` does and assert the exact call order and arguments; the manifest and the inbox wiring get whole-statement source guards. The lead edits the manifest (builders may not write `android/`). | `test/wear_route_health_gateway_test.dart` |

## Input-reality checklist

- **Writers/units.** The sync service is the only writer. Times are epoch milliseconds converted to `DateTime`; bpm rounded to whole numbers for the plugin.
- **Lifecycle.** The usual order: the wrist's `completed` ends the session on the phone, the workout is written, then the `session_end` entry (energy, route, series) is imported a moment later; the series then arrives after the first write and `onHeartRateAttached` writes it. A phone closed when the end arrives imports at next launch. An app kill mid-write leaves the stored copy (it is deleted only after success) and a later call writes again; the deterministic ids make that an update, not a duplicate.
- **Settings changing while open.** "Write workouts" off: nothing is written; on later: nothing backfills. Declining the heart-rate permission: `writeHeartRate` answers false at the first call and the copy stays (a later write after granting works).
- **Time edges.** Points outside the phone session's window are dropped; fewer than 2 left writes nothing. A wrist clock skew loses edge points, never errors.
- **Load cost.** Up to 360 sequential plugin calls once per run, off the inbox's path.
- **Wording.** None in the app; Health Connect's sheet carries the permission name.
- **Slot competition.** Independent of the workout write, the route and the effort; none of their calls change.

## Scenarios

Fixtures: the `flutter_health` channel mock as in `test/wear_route_health_gateway_test.dart`; `test/wear_route_health_sync_test.dart` and `test/wear_route_health_inbox_test.dart` rigs (copy, do not import); `MockWorkoutRepository`; a `SessionHeartRate` with `startedAtMs = fixtureStart` and points `(5000, 96)`, `(15000, 118.5)`, `(25000, 131)`, `(35000, 127.5)`; a session from `fixtureStart` to `+3,600,000`. Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-35001 | the gateway over the channel mock, Android: `writeHeartRate` with four points; then the 2nd call answering false; then a throw on the 3rd; then 1 point; then iOS | four `writeHealthData` calls in order with type `HEART_RATE`, value 96, 119 (118.5 rounds to 119), 131, 128, `startTime` the point, `endTime` one second later, unit `BEATS_PER_MINUTE`, record ids `omnitrain-hr-<id>-0..3`, version 1, answer true; a false on the 2nd: exactly 2 calls, false; a throw: 3 calls, false, no exception; 1 point: no call, false; iOS: no call, false | no `writeHeartRate` exists |
| S-35002 | `deleteHeartRate` over the channel mock: Android granted, Android false answer, Android throw, iOS | one `delete` call with `HEART_RATE` and the two instants then true; false; false and no exception; iOS no call and false | the method does not exist |
| S-35003 | `requestWritePermission`: Android first request granted; denied; iOS; the manifest text | granted: the first request unchanged (`WORKOUT`, `TOTAL_CALORIES_BURNED`, `DISTANCE_DELTA`, write each), then the route request, then ONE more request for `HEART_RATE` with WRITE access, and the method returns the first answer even when the later ones are denied or throw; denied: no further request; iOS: one request as before. The manifest contains the whole line for `WRITE_HEART_RATE` | the permission is not asked |
| S-35004 | `HealthSyncService` with a recording sink: `onSessionCompleted` with a stored series of 4 points inside the window; points outside (2 inside, 1 before the start); 1 point inside; no stored series; write disabled; the workout write failing | the first writes the workout, then the draft with the 4 absolute times, the session id and the session's start and end, then the stored copy is deleted; the second writes the 2 inside; the third and fourth write nothing and keep the copy; disabled and a failed workout write write nothing; a sink answering false keeps the copy | the service never writes the series |
| S-35005 | `onHeartRateAttached`: a session the ledger names written; the same call twice; two concurrent calls; a session not in the ledger; write disabled; a platform that is not a sink; a session with no end | the first writes once and deletes the copy; the second writes nothing; two concurrent calls write once; the others write nothing and do not throw | no such method exists |
| S-35006 | the inbox with a fake health sync: a pass reporting `heartRateAttached` only; one reporting energy, route and series together; one reporting none; and a source guard on `watch_session_inbox.dart` | `onHeartRateAttached` is called once for the series-only pass without the inbox waiting for it (a fake that never completes does not stop the pass from finishing); for the combined pass the order is energy, route, series; none for the third; the source contains the whole statement `if (pass.heartRateAttached) {` with `unawaited(_sendHeartRateToHealth(sessionId));` after the route block | the inbox ignores the flag |
| S-35007 | session delete through the service for a ledgered session; for a session not in the ledger; for an unfinished session; with write disabled; and the existing Health tests | a delete calls `deleteWorkouts` then `deleteHeartRate` for the span, ledgered or not; a session still in progress or write disabled: neither; existing Health tests green with only the permission-count assertions adapted (`test/wear_health_write_test.dart` "Android asks the workout and its calories with one access each, then the route" and `test/health_effort_native_test.dart` "Android (not iOS) never calls the effort channel") | the delete leaves the records behind |

Readers of the changed code (grep before the build): `test/wear_health_write_test.dart`, `test/health_effort_native_test.dart`, `test/wear_route_health_gateway_test.dart`, `test/wear_route_health_sync_test.dart`, `test/wear_route_health_inbox_test.dart`, `test/wear_route_copy_dropped_test.dart`, `test/health_platform_test.dart`; every `HealthPlatformService` fake (the sink is a separate interface: none should need an edit). Ids `S-3500`, `D-3500` unused (grep 2026-11-29).

Mutation pass by the lead: the write not stopping at the first failure; the record id without the index; the end time equal to the start; the value not rounded; iOS calling the plugin; the permission request dropped; the answer of the extra request deciding the toggle; the manifest line removed; the service not deleting the stored copy; deleting it before the write succeeds; the window clamp; the in-flight guard; the inbox awaiting; the delete path not deleting the records; the ledger check.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-app` | `lib/core/services/health_platform_service.dart`, `lib/core/services/health_platform_gateway_io.dart`, the two permission-count assertions; exact code in the brief | serial |
| P2 | `crew-builder-app` | new `test/wear_heart_rate_health_gateway_test.dart` (S-35001..S-35003 gateway part) | after P1; parallel with P3 |
| P3 | `crew-builder-app` | `lib/core/services/health_sync_service.dart`, `lib/state/watch/watch_session_inbox.dart`; clone of the route's code | after P1 |
| P4 | `crew-builder-app` | new `test/wear_heart_rate_health_sync_test.dart` (S-35004, S-35005, S-35007), new `test/wear_heart_rate_health_inbox_test.dart` (S-35006) | after P3 |
| lead | the lead | `android/app/src/main/AndroidManifest.xml` (one line), the manifest guard in P2's file | with P1 |
| P5 | `crew-docs-keeper` | `docs/wear_os_app_sensors.md`, `docs/watch_session_capture.md`, `docs/wear_os_app_parity_checks.md`, plan evidence | after the lead's mutation pass |

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_sensors.md` | ADDED | - | ## The heart-rate line in Health Connect (plan 350) | S-35001 |
| `docs/wear_os_app_parity_checks.md` | ADDED | - | Once plans 333b and 333c land | S-35004 (owner check) |

## Progress

- [x] P1 types, gateway, manifest line
- [x] P2 gateway tests
- [x] P3 service and inbox
- [x] P4 service and inbox tests
- [x] P5 docs, review, full suite, commits
- [ ] Owner check 49 (a real run on a Wear watch and an Android phone)

## Assumption Log

- A-1: a series of 360 records at one second each is accepted by Health Connect as written; if it refuses overlapping records the write stops at the first refusal and the copy stays. Unmeasured: speed of 360 sequential plugin calls (guessed under 20 s) and acceptance on a real device (owner check 49).
- A-2: the plugin truncates the value to a whole number, so the gateway rounds first (118.5 becomes 119).
- A-3: scope guard: about 200 production lines across 4 files plus a manifest line; five builder runs (code twice, tests twice) and a docs run. At the edge of the budget; it stays one unit because a write without its permission or its delete would leave a half-feature.
- A-4: S-35001..S-35007 and D-35001..D-35008 are unused (grep 2026-11-29).
