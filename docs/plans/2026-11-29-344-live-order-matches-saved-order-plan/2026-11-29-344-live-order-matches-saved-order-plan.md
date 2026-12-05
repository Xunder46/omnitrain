# Plan 344 — A newly added exercise lands at the bottom, live and after reopening

Owner 2026-11-29: "Yes at the bottom." Found while building plan 343: the session list shows what the app holds in memory, the saved order lives in the store, and they disagree after some adds. Reproduced: add A, add an exercise X into a new block, then add B loose: the live list reads A, B, Block; after reopening (reload) it reads A, Block, B. Phone only. No wire, watch, schema or storage change.

## Goal and acceptance

A user who adds an exercise sees it at the bottom of the list at once, below any blocks (a loose exercise), or at the bottom of its block (an exercise added with the block's `+`), and the order after leaving and reopening the workout is the same one. Starting a workout from a routine and then adding a loose exercise also lands it last, in the live list and after a reload.

Acceptance: S-34401..S-34404 green (S-34401..S-34403 fail today); analyze not above 174, 0 errors; ui standards and docs contract tests pass; full `flutter test` observed; Docs delta applied.

## Decision Ledger

| ID | Decision | Backed by |
|---|---|---|
| D-34401 | Root cause: the in-memory effort is built by the app (`orderIndex = length`, no top-level index) and the store normalizes it on write (assigns the next top-level place; on a block assignment sets the top-level place of the block and the next block place). `SessionBlockManager.assignEffortToBlock` then rebuilds the cached effort WITHOUT those indexes. The list sorts the cache, so a loose exercise added after a block ties the block at the same place and a loose exercise sorts first. | `session_core_entry.dart: addExerciseToSession`, `session_block_manager.dart: assignEffortToBlock`, `hive_workout_repository.dart: assignEffortToBlock` (3290-) |
| D-34402 | Fix: after each of those writes the cache takes the STORED effort back (re-read of the effort's segment from the repository, `getSegmentEfforts(segmentId)`, pick by id), so the cache carries exactly the indexes the store holds. The old rebuilt effort stays as the fallback when the stored row is not found. No ordering rule changes; no new repository method. | `WorkoutRepository.getSegmentEfforts` |
| D-34403 | `appendSessionSlots` (a wrist snapshot adds slots) is NOT changed: wrist-added slots already read last (S-3513) and the watch path is outside this plan. | `session_core_entry.dart: appendSessionSlots` |
| D-34404 | A routine start (`populateSessionFromManifest`) adds through the same two methods, so it is fixed by the same change; S-34403 proves it. | `session_core_io.dart` 375-420 |

## Scenarios

| S-n | Fixture | Expect | Fails without the change |
|---|---|---|---|
| S-34401 | `test/session_live_order_matches_saved_test.dart` (new, Mock and Hive, plain `test()`): add A, add X, `addSessionBlock`, `assignEffortToBlock(X)`, then add B | the list order the screen derives (blocks and loose exercises by place, a loose one before a block on a tie) reads A, Block, B before AND after `loadSessionData()`, and the two are equal | live order is A, B, Block |
| S-34402 | same file: a block with P and Q assigned, then R added loose and assigned to the same block | the block's order is P, Q, R live and after a reload, equal | the cached block places of R/Q differ from the stored ones |
| S-34403 | same file: a routine-started session (`populateSessionFromManifest`, two template blocks; copy the fixture from `test/move_exercise_to_test.dart` `_routineSession`), then one loose exercise added | the loose exercise reads last at top level; live order equals the reloaded order | live order puts it above the second block |
| S-34404 | existing, unchanged: `test/move_exercise_test.dart`, `test/move_exercise_to_test.dart`, `test/session_drag_reorder_screen_test.dart`, `test/watch_live_refresh_screen_test.dart`, `test/remove_exercise_from_list_test.dart` | green | regression guard for the cache now carrying stored indexes |

The order helper for S-34401..S-34403 is the one `test/move_exercise_to_test.dart` already has (`topLevelOrder`, `blockOrder`): copy it.

## Input-reality checklist

1. Writers: no new writes; one extra read of the effort's segment after each add or assignment (Hive scans the effort box: a few ms; a routine start does this about twice per exercise). 2. Lifecycle: a failed re-read keeps the old cached effort (no throw). 3. Settings: none. 4. Time: none. 5. Load: see 1. 6. Wording: none. 7. Slot competition: the watch's slot ids are efforts created elsewhere; this plan does not touch them.

## Phases

| Phase | Owner agent | Items | Write scope | Parallel? |
|---|---|---|---|---|
| P1 | crew-builder-app | the two cache fixes + `test/session_live_order_matches_saved_test.dart` | `lib/state/workout/session_core_entry.dart`, `lib/state/workout/session_block_manager.dart`, `test/session_live_order_matches_saved_test.dart` | yes (disjoint from 345) |
| P2 | crew-docs-keeper | Docs delta | docs | last |

## Docs delta

Stale-term sweep 2026-11-29: `grep -rIn "added after\|appended to the list\|new exercise" docs | grep -v "docs/plans\|docs/history\|docs/releases"` is done by the keeper; no row is made false by this plan.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` | ADDED | - | A newly added exercise lands at the bottom of the list | S-34401 |

## Progress

- [x] P1  - [x] docs  - [x] mutation pass (N1, N2, N3 killed after the S-34402 reversal)  - [x] review (blocker: `test/save_as_routine_blocks_test.dart` S-27903b, reworked by the lead)  - [x] final full suite `04:57 +10453 ~4: All tests passed!`, analyze 174, contract tests green

## Assumption Log

- A-1 Seed written complete by the lead; no architect run; plan-lint is the check.
- A-2 Owner confirmed the behaviour in chat (2026-11-29): a newly added exercise goes at the bottom.
- A-3 Lead-written (tests only): `test/save_as_routine_blocks_test.dart` S-27903b documented the old live-cache quirk (a loose exercise added after a block tied it at place 0). It now seeds the tie in the store (a legacy row) and reloads, so the loose-before-block tie-break in the draft stays guarded; new S-27903c pins the new contract (a loose exercise added after a block is drafted behind it, the order the list shows); S-27903c fails without the fix (mutant N3).
- A-4 Reviewer minor (fallback row claims the block assignment even when the store did nothing) is pre-existing and left as is.

## Open items

1. (owner) Add an exercise after a block, then reopen the workout: it should stay at the bottom.
2. Wrist-added slots keep their own path (D-34403).
