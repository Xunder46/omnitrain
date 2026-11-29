# Review: 344 live-order-matches-saved-order · P1, docs · HEAD..working tree (uncommitted)
Verdict: APPROVE WITH FIXES
Counts: blocker 1 · major 0 · minor 1 · tests: 10412 passed, 4 skipped, 19 failed (gateway test, 6:15; failure list below)
Diff vs Predicted Files: conforms — the plan's write scope is exactly `session_core_entry.dart`, `session_block_manager.dart`, `test/session_live_order_matches_saved_test.dart`, docs. The tree also holds plans 342/343 changes in the same files (brief says out of scope) and the watch session's files (another session; not reviewed).

## Findings

1. [Blocker] `test/save_as_routine_blocks_test.dart:439` (S-27903b, Mock AND Hive) — the full suite is red: `S-27903b a loose exercise and a block at the same top-level key: the loose one comes first` fails with `Expected: <0> Actual: <1>` on the fixture precondition (`:468-474`: the tie sits at 0). The test documents the pre-344 cache contract verbatim ("a loose effort added after it keeps an in-memory row without one, so its top falls back to orderIndex 0"); plan 344 removes exactly that: the cached loose effort now carries the store's `topLevelOrderIndex` (1, the next top-level place behind the block at 0), so the tie cannot arise from the real writers and the test fails before its draft assertion. The plans' acceptance "full `flutter test` observed" is unmet. Fix: rework S-27903b to the new contract — a loose exercise added after a block is drafted behind it (live order = saved order, S-34401); if the loose-before-block tie-break in `buildTemplateDraftBlocks` must stay guarded for legacy rows, seed the tie at the store level (so the re-read carries it) instead of relying on the removed in-memory fallback. Guard: the updated S-27903b must fail if the cache stops carrying stored indexes.
2. [Minor] `lib/state/workout/session_block_manager.dart:204-211` — on the fallback path (store read failed or the effort missing from the box), the rebuilt cache row claims the assignment landed (`blockId: blockId`, fresh `updatedAtMs`) even when `assignEffortToBlock` in the repository silently did nothing (Hive `hive_workout_repository.dart:3291` returns early when the effort is not in the box). The cache then disagrees with the store until the next reload. Pre-existing behaviour, equal to the old code; the fallback does not make it worse. Fix (smallest, optional): only rebuild from `stored` and leave the old row untouched when the read fails. Guard: none today; a test with a repository whose read throws would pin it.

## Brief questions

1. `_storedEffort` round-trip: yes — both stores write a normalized copy on `createEffort` (keeps `effort.updatedAtMs`) and on `assignEffortToBlock` (sets `updated_at_ms` to the write time, the block's top-level place, the next block order); `getSegmentEfforts` returns those rows whole, so the replaced cache entry is exactly the stored row, fields included. Fallback: on a failed read the cache gets the same entry the old code built (`effort` in `addExerciseToSession` at `session_core_entry.dart:69-70`; the hand-rebuilt row in the block manager) — not worse. Cost: one extra segment read per add/assign, as the plan's input-reality item 1 says.
2. `_applyMove` on a failed menu move: one extra `_updateUi(() {})` rebuild and no-op clears of null `_dropIds`/`_dropScope`; `_loadExercises` is still skipped (`moved && mounted`), `_hasStructuralChanges` still only set when moved. No behaviour change beyond the rebuild.
3. n/a for 344 (`_withDropOrder` is 345's; answered there).
4. n/a for 344 (the index mismatch lives in 345's `_dropOnList`; 344 only supplies the state order).
5. n/a (routine editor decorator belongs to 345).

## Assumption Log rulings

- A-1 (seed complete, no architect run, plan-lint is the check): ratify — every scenario carries a concrete fixture and a fails-without claim.
- A-2 (owner confirmed "at the bottom", 2026-11-29): ratify — matches S-34401..S-34403's expectations and the code's ordering rule.

## Scenario coverage

S-34401 -> test/session_live_order_matches_saved_test.dart · `S-34401 a loose exercise added after a block stays behind it` (groups `live order matches saved (Mock)` and `(Hive)`); passes in the run
S-34402 -> same file · `S-34402 an exercise assigned to a block keeps its block place`; passes; assignment order reversed on purpose so a dropped `blockOrderIndex` is seen
S-34403 -> same file · `S-34403 a loose exercise on a routine session reads last`; passes
S-34404 -> regression guards `test/move_exercise_test.dart`, `test/move_exercise_to_test.dart`, `test/session_drag_reorder_screen_test.dart`, `test/watch_live_refresh_screen_test.dart`, `test/remove_exercise_from_list_test.dart`; none of the 6 identified failures is in these files; the remaining 13 of the 19 failures are not identifiable within this brief's read restrictions (full log under `.work/`, not read)

## Tests (pasted)

`gateway.sh test` → exit 1, 6:15. Final line: `06:15 +10412 ~4 -19: (tearDownAll)` — "Some tests failed."
Identified failures: S-27903b Mock + Hive (`save_as_routine_blocks_test.dart`, the Blocker above); S-27809 (`backup_service_test.dart`, Expected 22, Actual 21); S-12215 Mock + Hive and S-12213 (`routine_session_modality_backfill_test.dart`, Expected 22, Actual 21 / interrupted back-fill). Those four are pending-data-step registry counts — neither 344 nor 345 touches a step list; attributed to the tree's other in-flight work, not checked further. The 344/345 scenario files themselves pass.

## Docs delta

- `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` ADDED "A newly added exercise lands at the bottom of the list..." -> applied — sentence true (cache takes the stored effort; ordering rule unchanged), tied by name to S-34401..S-34403, which exist verbatim.
- `docs/state_management/workout_state.md` `addExerciseToSession` row rewrite (cached effort is the stored one) -> applied — true as coded; names `WorkoutRepository.getSegmentEfforts` (exists) and S-34401/S-34402. NOT named in this plan's Docs delta table (the table lists only set_navigation_and_list_view.md) — a doc edit the table does not name.
- Extra doc edits in the diff belong to 342/343 (`OmniExerciseRow`, `OmniBlockCard`, drag-handle bullets, `moveExerciseTo` rows) — out of this review.

## Standards seen, not fixed

None in this plan's files: no allowlist entry touched, no raw Card/SnackBar/IconButton/colour literal added by 344's hunks (`_storedEffort` and its two call sites only). The ui-standards and docs contract tests ran inside the full suite and are not among the identified failures.

## Resolution (lead, 2026-11-29)

- Finding 1 (Blocker, `test/save_as_routine_blocks_test.dart` S-27903b): reworked by the lead as in A-3; the whole file passes (+33). The full run then also passed: `04:57 +10453 ~4`. The four other reds the reviewer listed (backup and back-fill registry counts) belonged to another session's in-flight work and are green now.
- Finding 2 (Minor, fallback row): pre-existing, left (A-4).
