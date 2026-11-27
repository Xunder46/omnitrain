# Plan 341 — OmniTrain stops keeping its own copy of a Wear run's route once Health Connect has it, as the Apple watch keeps none (owner question 2026-11-27)

Status: built, reviewed and committed 2026-11-27; owner confirmed 2026-11-27 ("Yes, drop it"). Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Owner confirmed 2026-11-27: this trades a rare lost map for less stored location data.

## What the sweep found

The owner asked (2026-11-27) whether the route has to be kept on Android when Apple does not. What has to stay: the route in Health Connect (Apple keeps it in Apple Health, which is the feature). What is optional is OmniTrain's OWN copy: plan 328 stores every Wear route with its session (`session_routes`, backed up with the data, deleted with the session) only so the Health write can attach it again after a rewrite (`HealthSyncService._replaceWorkout`, plan 329 D-32905: the end moves later, or the wrist's calories arrive after the first write). The Apple wrist never rewrites its workout, so Apple needs no copy. The rewrites that need the copy are rare: the calories arrive in the same import pass as the route, which attaches it once; only a late end move (a catch-up that extends the session) rewrites after the route was attached.

## What the user will see

No visible change. The phone no longer holds a precise record of where a Wear run went once Health Connect has it, and backups shrink by about 50 KB per run that had a route. If the end of a Wear session later moves (rare), its Health Connect workout is rewritten without the map.

## Goal and acceptance

A stored route is deleted right after a successful attach; a route that could not be attached (the route permission declined, Health Connect unavailable, write off) is kept so that a later toggle or retry can still attach it. Acceptance: S-34101..S-34106 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-34101 | `WorkoutRepository` gains `deleteSessionRoute(String sessionId)` (Mock and Hive); `HealthSyncService._attachRoute` calls it after `attachRoute` answers true, best-effort (a failed delete only keeps the copy). | `health_sync_service.dart` `_attachRoute`; `workout_repository.dart` 929-940 |
| D-34102 | A rewrite whose route was already deleted writes the workout without a route; no error, no retry and no log line (the route is gone by design; an attach with no stored route returns silently). The recorded limit of plan 329 for a failed rewrite stays. | `health_sync_service.dart` `_replaceWorkout` |
| D-34103 | A route not attached keeps its copy and is attached on the next `onRouteAttached` or rewrite, as today; deleting the session or wiping data still removes it. | plan 328 D-32802 |
| D-34104 | Backups: the box stays in the backup allowlist (a copy that has not been attached yet is still user data), but a typical backup now carries no routes. | `hive_workout_repository.dart` `_backupMapBoxes` |
| D-34105 | Owner confirmed 2026-11-27: the rare lost map is accepted (the alternative was keeping the copy, today's behaviour). |  |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: `test/wear_route_health_sync_test.dart`'s recording platform and rig (copy); `MockWorkoutRepository` and the Hive harness for the repository method. Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-34101 | a stored route attached successfully at completion | `getSessionRoute` is then null (the copy was deleted) | the copy stays forever |
| S-34102 | an attach that answers false | the stored route is still there; a later `onRouteAttached` attaches it and then deletes it | the copy would be lost with the failure |
| S-34103 | an attach that succeeds and a delete that throws | nothing throws, the copy is kept and no second attach happens (the route is already in Health Connect) | the delete failure would escape |
| S-34104 | the end moves later after the route was attached and deleted | the rewrite writes the workout without a route (no attach call) and does not throw | it guards the accepted limit: documents the behaviour |
| S-34105 | `deleteSessionRoute` on Mock and Hive | removes only that session's route; an unknown session does not throw | the method does not exist |
| S-34106 | write disabled or the platform not a sink | the stored route is untouched | it guards the copy: passes before and after by design |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-data`, `crew-builder-app` | `lib/data/repositories/workout_repository.dart`, `mock_workout_repository.dart`, `hive_workout_repository.dart`, `lib/core/services/health_sync_service.dart`, tests; exact code in the brief | serial |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "session_routes\|keeps the route\|stored route" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the keeper edits `docs/db_integration.md`, `docs/data_models.md`, `docs/wear_os_app_sensors.md` where they say the copy is kept after the write (MODIFIED rows with exact Old markers added before the build).

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/watch_session_capture.md` | ADDED | - | The stored copy is temporary: once Health Connect has the route the | S-34101 |
| `docs/wear_os_app_sensors.md` | ADDED | - | The stored copy is temporary: once Health Connect has the route the phone | S-34101 |
| `docs/db_integration.md` | ADDED | - | `deleteSessionRoute(String) -> Future<void>`: removes the session's row; a | S-34105 |
| `docs/data_models.md` | ADDED | - | temporary: `WorkoutRepository.deleteSessionRoute` removes it once Health | S-34105 |
| `docs/state_management/services_and_utils.md` | ADDED | - | phone keeps no copy once Health Connect has the route: when an attach answers | S-34101 |
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 59. (owner) on a real Wear watch and an Android phone: the route stays in Health Connect | S-34101 (owner check) |

## Progress

- [x] Owner decision: drop the copy (2026-11-27)
- [x] P1 delete after attach, tests
- [x] P2 docs, review, full suite, commits
- [ ] Owner check 59: after a run, switch the phone offline: the route is still in Health Connect

## Assumption Log

- A-1: If the owner prefers a middle path (keep the copy for 24 hours, then drop it) the rewrite window closes more safely; it needs a stored attach time and a launch-time sweep, one more small plan.
- A-2: Dropping the copy does not remove the route from Health Connect: that is the feature and matches Apple Health.
- A-3: S-34101..S-34106 and D-34101..D-34105 are unused (grep 2026-11-27).

- A-4 (lead, 2026-11-27): the plan 329 tests that assert a rewrite attaches the route again (`test/wear_route_health_sync_test.dart` groups S-32905: a moved end, new energy) describe the old behaviour; they are rewritten to the new one (a rewrite after a successful attach writes without a route) and the assertion strength is kept.

- A-5 (lead, 2026-11-27): a stored route whose points all fall outside the phone session's window never attaches and keeps its copy (an honest fifth case, documented). `test/day_key_repair_test.dart` shows in the working tree as a change by the owner (their separate fix of the failing tests), not part of this plan; it is not committed here.
