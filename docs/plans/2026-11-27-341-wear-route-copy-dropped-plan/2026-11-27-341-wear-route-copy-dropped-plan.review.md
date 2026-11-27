# Review: plan 341 · P1+P2 · 1add42fa..working tree

Verdict: CHANGES REQUESTED
Counts: blocker 0 · major 1 · minor 5 · tests: not run (brief forbids); brief-established facts: the eight affected test files pass (+172), `flutter analyze` 174 = baseline
Diff vs Predicted Files: P1 names the three repositories, `health_sync_service.dart` and "tests"; outside that: `test/day_key_repair_test.dart` (finding 2) and the plan file's own status/evidence edits (expected).

## Findings

1. [Major] `docs/watch_session_capture.md:331` and `docs/wear_os_app_sensors.md:228` — "only a route Health Connect could not take — the route permission declined, Health Connect unavailable, Write workouts off, or a platform with no route support — stays stored for a later `onRouteAttached`" is false-exhaustive and makes a wrong promise. A stored route all of whose points fall outside the phone session's window (`_routeDraftFor` returns null below 2 in-window points, `health_sync_service.dart:229-247`) is never attached, keeps its copy indefinitely, and the copy is backed up — a fifth case the privacy audit this plan exists for would miss; and for it "a later `onRouteAttached`" attaches nothing (the draft is null again), so "for a later onRouteAttached" does not hold. Fix: drop "only" and add the out-of-window case (copy stays stored until a rewrite widens the window), in both files. Guard: the expect proposed in finding 5.
2. [Minor] `test/day_key_repair_test.dart:34-40,219-224` — changed outside the plan's scope and unrecorded: the plan and A-4 never name it. The change is correct and load-bearing (at this base `dataMigrationStepsForTest().last` is `mergeDuplicateFoodGroups`, `hive_workout_repository.dart:510-516`, so the old `.last` assertion fails; `repairDayKeys` is step 20 of 21), but a reader of plan 341 cannot tell why the file moved. Fix: one Assumption Log line naming the file and the plan 303 step ordering as the reason.
3. [Minor] Plan, Scenarios table, S-34103 row — "the next call attaches once more" contradicts the test it seeded: `wear_route_copy_dropped_test.dart:149-163` asserts that after a failed delete a later `onRouteAttached` attaches NOTHING (`events == ['write','attach']`), because `_routeAttached` already holds the id (`health_sync_service.dart:256`, guard at `:206`). The test is right (the route is already in Health Connect); the plan text is stale. Fix: reword the row to "nothing throws, the copy is kept, no second attach".
4. [Minor] Plan, D-34102 — "writes the workout without a route and logs why": no log names the missing copy. When the row is gone, `_routeDraftFor` returns null and `_attachRoute` returns silently (`health_sync_service.dart:229-231,253`); the only debugPrints nearby cover exceptions and a failed delete. A maintainer debugging a dropped map sees nothing. Fix: add a `debugPrint` on the draft-null path in `_attachRoute`, or correct D-34102's wording.
5. [Minor] `test/wear_route_health_sync_test.dart:268` — "fewer than 2 points inside the window attaches nothing" asserts no attach but not that the copy survives; a regression that deletes the row on the draft-null path (the exact hazard finding 1 hides) passes the whole suite. Fix: one `expect(await oneInside.repo.getSessionRoute('s'), isNotNull)` in that test.
6. [Minor] `docs/wear_os_app_parity_checks.md:5` (check 59) — "the only case that loses a map is a Wear session whose end later moves" understates: any rewrite after the attach loses it, e.g. a later differing measured energy (`onEnergyAttached` → `_replaceWorkout` → write without route, attach no-op). D-34102 itself is generic over rewrites. Fix: "the only case that loses a map is a rewrite after the attach (the end moving later, or new energy)".

## Question 1 — _attachRoute delete paths

The only delete trigger is `platform.attachRoute(draft)` answering true (`health_sync_service.dart:254-262`), best-effort delete inside its own try/catch. Paths that keep the copy: non-sink platform (checked before any read, `:252-253`), `_routeDraftFor` null (no row, no session end, or fewer than 2 in-window points — the brief's sub-question: yes, such a route never attaches and keeps its copy, which is right, since attach never answered true; it is unguarded, finding 5), attach answering false, any exception in draft build or attach (outer catch), and a delete that throws (S-34103 pins it). Write-disabled never reaches `_attachRoute` (`onRouteAttached:204`, `onSessionCompleted` gate; S-34106 pins both). No path deletes without a true answer.

## Question 2 — ordering hazards

In one pass the order is fixed in `_settleNow` (`watch_session_inbox.dart:561-575`): energy hook, then route hook, then end move. With energy and route together: `onEnergyAttached` → `_replaceWorkout` writes with energy and its own `_attachRoute` (`health_sync_service.dart:349`) attaches from the not-yet-deleted copy and deletes it; `onRouteAttached` then early-returns on `_routeAttached`. Attached exactly once, nothing lost. If the replace's write fails, `_restorePreviousSpan` returns before `_attachRoute`, `_routeAttached` was cleared (`:329`), the copy survives and the route hook attaches it — covered by the third S-32905 test. The reverse order (route hook before energy) cannot occur in a pass. Across passes, any rewrite after the attach writes without a route — the accepted D-34102 limit; only check 59's wording narrows it to the end move (finding 6). The end moving later remains the only common such rewrite; energy and route arrive in one entry in practice.

## Question 3 — deleteSessionRoute on Mock/Hive

Interface doc (`workout_repository.dart:910-914`) matches behaviour: no-op for a session with no row or an unknown id. Mock removes from `_sessionRoutes` (`mock_workout_repository.dart:2630-2632`); Hive deletes only from `_sessionRoutesBox` (`hive_workout_repository.dart:3604-3607`), which both `getSessionRoute` and `putSessionRoute` read/write directly (no cache to invalidate), Hive delete on a missing key is a no-op. Session deletion already removed the row (`:1383`) and wipe/restore clear the box (`:2857,:3690`); the diff touches no other box and not `_backupMapBoxes` (not checked this run; D-34104 keeps it in the allowlist), so backups/export are unaffected apart from carrying fewer rows. Parity covered for both harnesses by the four S-34105 tests (`session_route_repository_test.dart:514-587` under `for (final factory in harnessFactories)` at `:243`).

## Question 4 — tests and docs

The three rewritten S-32905 tests keep their strength: each asserts the full event subsequence and the attached count (`['delete','write']` / `['delete','write','write']` with `hasLength(1)`), the first adds `getSessionRoute` isNull, and each would fail without the change (the old attach event would appear). No test that cannot fail: S-34106 passes without the change by design, as the plan states, and guards the unconditional-delete regression. Every quoted test name exists verbatim in a file read this run (S-34101..S-34106, group `S-32905 the rewrite paths after the route copy is dropped (plan 341)`, `a moved end deletes and writes, with no second attach`, `a rewrite for a session with no route writes without an attach`, group `Session route — ${harness.name}`); `_backupMapBoxes` and OmniTrain's own route display are not checked. No doc sentence implies the copy is kept after a successful write; check 59 is device-honest except for finding 6.

## Assumption Log rulings

- A-1 (24-hour middle path): ratified as a recorded alternative; not needed for this change.
- A-2 (dropping the copy keeps the Health route): ratified by the code — the delete touches only the local row.
- A-3 (ids unused): not re-verified (not checked).
- A-4 (S-32905 rewrites keep assertion strength): ratified, see Question 4.

## Docs delta

- `docs/watch_session_capture.md` ADDED -> applied (but see finding 1)
- `docs/wear_os_app_sensors.md` ADDED -> applied (but see finding 1)
- `docs/db_integration.md` ADDED -> applied
- `docs/data_models.md` ADDED -> applied
- `docs/state_management/services_and_utils.md` ADDED -> applied
- `docs/wear_os_app_parity_checks.md` ADDED -> applied (but see finding 6)

Doc edits the table does not name: the three "Doc freshness" footer date bumps to 2026-11-27 in `docs/data_models.md`, `docs/db_integration.md` and `docs/state_management/services_and_utils.md` (mechanical; harmless).

## Scenario coverage

S-34101 -> test/wear_route_copy_dropped_test.dart · S-34101 a stored route attached at completion leaves no copy
S-34102 -> test/wear_route_copy_dropped_test.dart · S-34102 an attach answered false keeps the copy and a later onRouteAttached deletes it
S-34103 -> test/wear_route_copy_dropped_test.dart · S-34103 a delete that throws keeps the copy and nothing throws
S-34104 -> test/wear_route_copy_dropped_test.dart · S-34104 a moved end after the copy was dropped writes without a route
S-34105 -> test/session_route_repository_test.dart · four S-34105 tests, both harnesses
S-34106 -> test/wear_route_copy_dropped_test.dart · S-34106 write disabled or a non-sink platform keeps the route (passes without the change by design, as the plan states)
