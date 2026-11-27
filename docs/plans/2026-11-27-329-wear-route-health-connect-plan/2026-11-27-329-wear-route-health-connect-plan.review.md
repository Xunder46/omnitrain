# Review: plan 329 · P1, P1b, P2, P3 · bb2bf91c..working tree

Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 4 · tests: not run per brief (lead's counts: the seven affected test files pass, +197; analyze 174 issues, 0 errors — baseline)
Diff vs Predicted Files: outside: `test/wear_route_health_inbox_test.dart` (new, unplanned, see finding 4); the plan file itself (self-update of the S-32907 row and the theme_and_settings delta row — benign); the manifest's whole-file rewrite (finding 1). All other files conform to the plan's phases and Docs delta.

## Findings

1. [Minor] android/app/src/main/AndroidManifest.xml:1 — the two permission lines plus comment are the only content change, but the diff rewrites all 103 lines (215 +/-): the working tree file has no CR at EOL (checked with `\r$`), so the base file's line endings were normalised. A maintainer's `git blame` on any manifest line now points at this change. Fix: the lead re-applies the two `uses-permission` lines on the original line endings (the lead owns `android/`). Guard: the manifest source guard in `test/wear_route_health_gateway_test.dart` does not catch this (it is content-only); not guarded, cosmetic.
2. [Minor] docs/wear_os_app_sensors.md:220-222 — "a Wear run on an Android phone with Write workouts on shows its route in Health Connect, in an app that reads routes" is stated as fact; no test can prove it and the plan's A-1/A-6 plus owner check 43 say the plugin's route builder was never run on a device. The hedge ("If the route does not appear there, the plugin's route builder may need a small Kotlin writer") lives only in the check-43 paragraph below. This doc hedges the wrist-side unknown at line ~190 ("an owner check recorded with plan 329 (check 43), not claimed here") — the body sentence should do the same. Fix: add "an owner check (43), not claimed here" or a "not yet proven on a device" clause to the body sentence. Guard: none possible (device claim).
3. [Minor] docs/watch_session_capture.md:327-328 — "The phone's importer stores the route into `session_routes` (plan 328) and writes it into Health Connect (plan 329)": the Health write is `HealthSyncService` (`lib/core/services/health_sync_service.dart`), not the importer; a maintainer debugging a missing route map would look in the wrong file. Fix: "…and the phone writes it into Health Connect (plan 329)" (the sensors doc's wording).
4. [Minor] test/wear_route_health_inbox_test.dart:1 (new file) — a third new test file, outside the plan's Predicted Files; P2 predicted S-32906 inside `wear_route_health_sync_test.dart` and A-4 says "two new test files". The coverage itself is correct and wanted (S-32906 needs the inbox fixture); only the plan's bookkeeping is stale. Fix: the plan's P2 row and A-4 record the third file. Guard: not applicable (scope accounting).

Not findings, checked and clean: `attachRoute` never throws (every await inside the try, the discard itself wrapped), leaks no builder (discard on insert false/throw and on finish throw; no id when `startWorkoutRoute` throws), answers false and calls nothing on iOS and under 2 points (both tested); the second permission request runs only after the first is granted, Android only, and its answer never reaches the toggle (order and conditionality both asserted); `_routeAttached` is removed exactly when the delete succeeds, before the re-attach, so a failed rewrite leaves the session free to attach later (tested); no existing call is reordered by the new awaits — in `onSessionCompleted` and `_replaceWorkout` the attach is appended after the write, and in the inbox between the energy block and the end-moved rewrite; when a pass carries both a route and a moved end, the route is attached, the rewrite deletes and re-attaches — extra work, no lost route; the window clamp is inclusive at both ends (points exactly at start and end kept, tested); `_sendRouteToHealth` swallows everything and runs for every pass the importer reports `routeAttached` (the importer sets it from `pass.routeWritten` at all three of its return sites, `watch_session_importer.dart:263,296,474`); only `HealthPluginPlatformService` implements `HealthWorkoutRouteSink` in `lib/`; the two edited existing assertions are tightened, not loosened (exact two-request lists, first request's types and access still asserted). The plugin's Dart-side signatures (`startWorkoutRoute`, `insertWorkoutRouteData(builderId:, locations:)`, `finishWorkoutRoute(builderId:, workoutUuid:)`, `WorkoutRouteLocation(latitude:, longitude:, timestamp:)`, `READ_WRITE` serialising as access `2`) are proven by the passing analyze and the `permissions: [2]` assertion; the Kotlin side (which Android permissions `WORKOUT_ROUTE`+`READ_WRITE` expands to, whether `metadata.id` returns as `uuid`) is not checked — the plugin source under `~/.pub-cache` is unreadable from this session — and is covered by A-1 and owner check 43.

## Assumption Log rulings

- A-1: ratify — the device-side unknowns are exactly what the tests cannot reach; owner check 43 records them.
- A-2: ratify — implemented as stated; the second answer is ignored (tested for denial and throw).
- A-3: ratify — every new path is catch-wrapped, no new string.
- A-4: amend — "two new test files" is stale; three landed (finding 4).
- A-5: ratify (seed-time grep; the ids are now used by tests and docs as intended).
- A-6: ratify — no Android SDK here; the manifest is guarded as source text only.

## Docs delta

- `docs/theme_and_settings.md` ADDED "On Android it then asks Health Connect once more for exercise routes and reading exercise" -> applied (sentence true to the code; the retoggle sentence's cited groups exist)
- `docs/state_management/services_and_utils.md` ADDED "The route of a Wear run (plan 329)" -> applied (every quoted test name exists; the "implemented only by the plugin gateway" claim verified)
- `docs/wear_os_app_sensors.md` "(plan 328); plan 326c will write" -> "(plan 328) and the phone writes it into Health Connect (plan 329)" -> applied (see finding 2 for the overclaim)
- `docs/wear_os_app_sensors.md` "recorded with plan 326c (check 43)" -> "recorded with plan 329 (check 43)" -> applied
- `docs/watch_session_capture.md` "(plan 328); plan 326c will write it to" -> "(plan 328) and writes it into Health Connect (plan 329);" -> applied (see finding 3 for the attribution)
- `docs/wear_os_app.md` ADDED "43. (owner) on a real Wear watch with GPS and an Android phone" -> applied (one line, clearly owner-labelled)

Doc edits the table does not name, all benign: the sensors doc's heading now reads "The route (plans 326a, 327, 328 and 329)"; the capture doc's verified-by paragraph gained the `wear_route_health_sync_test.dart` pointer and its doc-freshness date moved to 2026-11-27 (the sensors doc's too); the sensors doc gained the full check-43 text and the services doc a verified-by block.

## Scenario coverage

S-32901 -> test/wear_route_health_gateway_test.dart · group `S-32901 attachRoute over the channel mock` (match and exact call order, closest-of-two, 1.5 s off start/end, no workout, insert false/throw, finish throw, discard throws, iOS, under 2 points) | covered
S-32902 -> test/wear_route_health_gateway_test.dart · groups `S-32902 requestWritePermission asks the route second` and `S-32902 the manifest (source guard)` | covered
S-32903 -> test/wear_route_health_sync_test.dart · group `S-32903 onSessionCompleted attaches the stored route` | covered
S-32904 -> test/wear_route_health_sync_test.dart · group `S-32904 onRouteAttached` | covered
S-32905 -> test/wear_route_health_sync_test.dart · group `S-32905 the rewrite paths attach again` | covered
S-32906 -> test/wear_route_health_inbox_test.dart · group `S-32906 the inbox hands the route on` + the wiring source guard | covered
S-32907 -> test/wear_health_write_test.dart · "Android asks the workout and its calories with one access each, then the route"; test/health_effort_native_test.dart · the two-request assertion; no other existing test or fake touched (verified in the diff) | covered
