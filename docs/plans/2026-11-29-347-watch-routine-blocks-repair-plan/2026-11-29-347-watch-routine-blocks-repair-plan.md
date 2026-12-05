# Plan 347 — Routine sessions the watch already brought to the phone loose get their blocks (one-time repair)

Follow-up of plan 346 (owner 2026-11-29: "implement the fix", which includes the repair). Plan 346 stops new watch-made routine sessions from being stored loose. This plan repairs the ones already stored: the owner saw three this month.

## Goal and acceptance

Once, on the first launch after the update, every stored routine session that has no block at all gets the routine's blocks over the exercises the watch wrote into it, exactly as plan 346 builds them for a new one (block per routine block with an exercise in the session, named as the routine names it or `Block n`, exercises in routine order, anything the routine does not list stays loose after the blocks). A session the phone built itself, a free session, a session that already has any block, and a session whose routine was deleted are left exactly as they are. Running it twice changes nothing.

Acceptance: S-34701..S-34708 green (S-34701..S-34703, S-34705, S-34706 and S-34708 fail today: there is no repair); analyze not above the baseline, 0 errors; ui standards and docs contract tests pass; full `flutter test` observed; Docs delta applied.

## Decision Ledger

| ID | Decision | Backed by |
|---|---|---|
| D-34701 | The repair is `WatchRoutineBlocksRepair` in `lib/core/services/watch_routine_blocks_repair.dart`, data-migration step 22 `repairWatchRoutineBlocks` (version 21 -> 22), registered in both stores like steps 18 and 21 (`_MethodStep` in Hive, `_MockMigrationStep` in Mock). A throw propagates so the version does not advance and the next launch retries (the pattern of `RoutineSessionModalityBackfill`). | `routine_session_modality_backfill.dart`, `data_version.dart` |
| D-34702 | Selection: `intent == 'routine'`, a non-empty `routineTemplateId`, the routine still exists, and `getSessionBlocks` is empty. Only the watch's two creation paths left routine sessions with no block (the phone's own start always makes one), so this selects them; a session the user ended up with no block on by deleting blocks is the one accepted false match (a block delete also deletes its exercises, so it has no exercises left to give a block). | plan 346 D-34601 |
| D-34703 | An effort's wrist slot id is recovered from its stored id: the adoption bridge writes the effort with the slot id itself (`sx-...`), the importer writes `effort-<sessionId>-<slotId>-<exerciseId>-<effortKind>`; the slot id is the text between the known prefix and the known suffix, kept only when it starts with `sx-`. A phone-made effort id (`effort-<ms>-<n>`) matches neither form and stays loose. | `WatchSessionImporter.effortIdFor`, `_Pass._effort` |
| D-34704 | The repair calls `WatchRoutineBlocks.apply` (plan 346) with the session's own efforts in their stored top-level order and `atMs = session.startedAtMs`; nothing else is written (no session field changes). | `watch_routine_blocks.dart` |
| D-34705 | Version bump to 22: `currentDataVersion`, the two registrations, and the five assertions in `test/data_migration_test.dart` that pin `equals(21)` (lines 549, 558, 560, 787, 789) move to 22. | `grep -rn "equals(21)" test` |
| D-34706 | Retirement follows the other one-offs: replace the step body with a no-op, keep the version and name, delete the service and its test. | `routine_session_modality_backfill.dart` header |

## Scenarios

Mock AND Hive (`harnessFactories` from `test/helpers/repository_harness.dart`), plain `test()`, fixtures seeded straight through the repository (copy `_seedRoutine346` and `_seedSession` from `test/watch_routine_blocks_test.dart`: the routine has segment `Push` with `eff-a`, `eff-b` and an unnamed segment with `eff-c`; the session needs `intent: 'routine'` and `routineTemplateId: 'tpl-346'`).

| S-n | Fixture | Expect | Fails without the change |
|---|---|---|---|
| S-34701 | importer-shaped loose session `s-1`: efforts `effort-s-1-sx-eff-a~tokw-ex-bench-set`, `...eff-b~tokw-ex-squat-set`, `...eff-c~tokw-ex-row-set` with matching `exerciseId` and `effortKind: set` | after `run()`: blocks `Push` and `Block 2`; a, b in block 1 in routine order; c in block 2 | there is no repair, no block is made |
| S-34702 | bridge-shaped loose session: efforts with ids `sx-eff-a~tokw`, `sx-eff-b~tokw`, `sx-eff-c~tokw` | same blocks and membership | no repair |
| S-34703 | `run()` twice, and a routine session that already has a block | the second run changes nothing; the session with a block is untouched (same block ids, the same efforts loose or not) | a repair that rebuilds would double blocks |
| S-34704 | left alone: (a) a phone-made loose routine session with ids `effort-1730000000000-0`...; (b) a free session (`intent` null, no template id) whose effort ids look like `sx-...`; (c) a routine session whose template was deleted; (d) a session whose routine is not the one its slot ids name (`sx-gone`) | no block is made in any of them | n/a guard (green today, must stay green; each is a separate expect so one mutant cannot hide behind another) |
| S-34705 | extra effort in an importer-shaped session whose exercise the routine does not list (`...-sx-gone~tokw-ex-bench-set`) beside the three | the three are in blocks; the extra is loose with top-level place 2 | no repair |
| S-34706 | `test/data_migration_test.dart` + the new test file: both stores' step lists end with version 22 named `repairWatchRoutineBlocks`; running that step directly on a seeded loose session repairs it (Mock and Hive) | step present and repairs | no step 22 |
| S-34707 | left alone, each its own session: (e) `templateId` set but no `intent`, effort `sx-eff-a~tokw`; (f) routine session, id `effort-s-f-sx-eff-a~tokw-ex-other-set` on an effort of exercise `ex-bench`; (g) routine session, id `legacy-s-g-sx-eff-a~tokw-ex-bench-set` | no block in any | n/a guard (found by the lead's mutation pass: the intent check and each half of the id check had no test) |
| S-34708 | the S-34701 fixture after `run()` | every block's `createdAtMs` and `updatedAtMs` equal the session's `startedAtMs` | a block stamped with another instant (found by the lead's mutation pass) |

## Input-reality checklist

1. Writers and units: only block and effort rows through the repository. 2. Lifecycle: runs inside `initialize()` before the UI; a throw leaves the version at 21 and it retries next launch; a crash after some blocks stops those sessions being selected (they have blocks) and retries the others. 3. Settings: none. 4. Time: block stamps are the session's start. 5. Load: one pass over all sessions with a block read each (a store of a few hundred sessions: milliseconds in Hive; recorded, not measured on a device). 6. Wording: block names are the routine's; no new text. 7. Slot competition: none.

## Phases

| Phase | Owner agent | Items | Write scope | Parallel? |
|---|---|---|---|---|
| P1 | crew-builder-app | the repair service (exact code) + `currentDataVersion` 22 | `lib/core/services/watch_routine_blocks_repair.dart`, `lib/core/constants/data_version.dart` | first |
| P2 | crew-builder-data | step 22 registered in both stores; the five 21 -> 22 pins in `test/data_migration_test.dart` | `lib/data/repositories/hive_workout_repository.dart`, `lib/data/repositories/mock_workout_repository.dart`, `test/data_migration_test.dart` | after P1 |
| P3 | crew-builder-app | `test/watch_routine_blocks_repair_test.dart` S-34701..S-34705 | that file | after P2 |
| P4 | lead | docs (three sentences) | docs | last |

## Docs delta

Stale-term sweep 2026-11-29: `grep -rIn "mergeDuplicateFoodGroups\|latest step\|currentDataVersion" docs` outside plans/history/releases: `docs/constants_reference.md:605` (the value 21 and "the last step is a one-off merge"), `docs/db_integration.md:467` ("Their latest step is `mergeDuplicateFoodGroups` (version 21...") and the step list after line 285.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/db_integration.md` | ADDED | - | `ONE-OFF (plan 347) — retire after launch` | S-34706 |
| `docs/db_integration.md` | MODIFIED | `Their latest step is `mergeDuplicateFoodGroups` (version 21` | `Their latest step is `repairWatchRoutineBlocks` (version 22` | S-34706 |
| `docs/constants_reference.md` | MODIFIED | the last step is a one-off merge of same-name food categories | the last step is a one-off repair of routine sessions the watch stored without blocks | S-34706 |

## Progress

- [ ] P1  - [ ] P2  - [ ] P3  - [ ] docs  - [ ] mutation pass  - [ ] review  - [ ] final full suite

## Assumption Log

- A-1 Seeded by the lead with exact code; no architect run.
- A-2 The repair cannot tell a session the user un-blocked by hand from one the watch made; see D-34702 (a deleted block deletes its exercises, so the case has nothing to give a block).
- A-3 No store of the owner's was inspected; the repair is proved on fixtures shaped like the two code paths.

## Open items

- Owner check: after updating, open the three sessions that showed loose and confirm each now shows its routine's blocks.
