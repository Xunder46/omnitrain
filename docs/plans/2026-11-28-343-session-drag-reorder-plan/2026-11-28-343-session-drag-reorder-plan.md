# Plan 343 — Drag to reorder exercises on the session list

Owner 2026-11-28: the routine editor lets you drag an exercise inside a block, the live workout and Edit Session only Move up / Move down in the menu; the session should drag too. Owner decisions: a loose exercise may be dragged past blocks (as Move up/down already allows); block ordering and Change Tracking stay routine-editor only; "the order of exercises within an active session must have no surprises" because the exercise detail's previous/next follows the list. Series 342 (shared cards) is the prerequisite: the row's `leading` slot carries the drag handle. Phone only. No wire, watch, storage or schema change. Nothing is committed.

## Goal and acceptance

On the standard session list (live workout and Edit Session) each exercise card shows a drag handle on its left. Dragging a handle moves that exercise: inside its block among the block's exercises, or, for a loose exercise, among the page's loose exercises and blocks (a block counts as one item; blocks themselves have no handle and cannot be dragged). A rolling session drags only inside a block. Move up / Move down stay in the menu. After a drop the list redraws in the new order and the exercise detail's previous/next, the "open an exercise" taps and the Done/progress marks follow that order; logged sets stay with their exercise. Drag and the menu write through the SAME state method, so they can never disagree.

Acceptance: S-34301..S-34311 green; analyze not above baseline, 0 errors; ui standards and docs contract tests pass; full `flutter test` observed; Docs delta applied.

## Decision Ledger

| ID | Decision | Backed by |
|---|---|---|
| D-34301 | `SessionCore` gets `moveExerciseTo(String effortId, int toIndex)` (exposed on `WorkoutState` like `moveExercise`): the same grouping, sort order and renumbering as `moveExercise`, with the target index in the SAME list `moveExercise` walks (block group, or the top-level items list where blocks count as one item). `moveExercise(id, delta)` becomes `from = indexOf(id); moveExerciseTo(id, from + delta)` so there is ONE implementation of the ordering and the renumber writes. Returns false and writes nothing for an unknown id, an out-of-range index, or `toIndex == from`. One renumber per call (writes = group size), never one per step. | `session_core_entry.dart: moveExercise` (796-) |
| D-34302 | The drag handle is the shared row's `leading` slot: `ReorderableDragStartListener(index, child: Icon(Icons.drag_indicator, 20, onSurface @ 0.55))`, as the routine card does. Only the handle starts a drag (`buildDefaultDragHandles: false`); tapping the card still opens the exercise. | `ExerciseCard.build` |
| D-34303 | Standard list: the page's `ListView` becomes `ReorderableListView.builder` (same `scrollController: _listScrollController`, same `cacheExtent: _rowFocus.cacheExtent`, same padding) so a long list auto-scrolls during a drag; `footer` carries today's trailing widgets (24 px gap, the Add Exercise / Add Block bar, 8 px gap). Items are the top-level items (`_buildNonRollingTopLevelItems`), keyed `ValueKey('top-<id>')`; a block item has no handle. `onReorder(old, new)`: if `new > old` then `new -= 1`; the item at `old` must be a loose exercise (else ignore); call `_moveExerciseTo(effortId, new)`. | `_buildStandardSessionListView` (774-799) |
| D-34304 | Inside each block the rows are a shrink-wrapped, non-scrolling `ReorderableListView` exactly like the routine editor's (`_buildSegmentCard`), `onReorder` → `_moveExerciseTo`. Known limit, same as the routine editor today: while dragging inside a block the page does not auto-scroll. | `_buildSessionBlockCard`, `_buildSegmentCard` (501-551) |
| D-34305 | Rolling list keeps its `ListView` of block cards (blocks cannot be reordered there) and drags only inside a block. | `_buildRollingSessionListView` |
| D-34306 | `_moveExercise(exercise, delta)` in the list view and the new drag path share one helper `_applyMove(Future<bool> Function())`: on success, in Edit Session set `_hasStructuralChanges = true`, `await _loadExercises()`, redraw. No drag-only bookkeeping. | `workout_session_list_view.dart: _moveExercise` (335-345) |
| D-34307 | No-surprises rule: the focused exercise index is remapped by exercise id after every reload already (`workout_session_screen.dart` ~597-609, `_resyncExercisesFromState`), `_loggedSetKeys`/edit buffer are keyed by effort id, and `_exercises` is rebuilt by `_orderedExercises` which the list and the detail share. Drag adds NO new ordering code on the detail side; S-34308..S-34310 prove it. | `_orderedExercises`, `_buildNonRollingDisplayOrderedExercises` |
| D-34308 | The watch is untouched. Whether the wrist list follows a phone reorder was already an open owner check from plan 270 (item 1); drag changes nothing there. | plan 270 open item 1 |

## Scenarios

| S-n | Fixture | Expect | Fails without the change |
|---|---|---|---|
| S-34301 | `test/move_exercise_to_test.dart` (new, Mock and Hive, plain `test()`): loose A,B,C | `moveExerciseTo(A, 2)` gives B,C,A with `topLevelOrderIndex` 0,1,2; equals two `moveExercise(A, +1)` on a second identical fixture | method does not exist |
| S-34302 | same file: block with P,Q,R | `moveExerciseTo(R, 0)` gives R,P,Q with `blockOrderIndex` 0,1,2; exercises outside the block unchanged | method does not exist |
| S-34303 | same file: top-level [A, Block, B] | `moveExerciseTo(A, 2)` gives [Block, B, A] with the block's `topLevelOrderIndex` renumbered and its exercises carrying it; `moveExerciseTo(A, 1)` gives [Block, A, B] | method does not exist |
| S-34304 | same file: recording repository wrapper | unknown id, `toIndex` < 0, `toIndex` >= length, `toIndex` == from return false and write nothing; one successful call is one renumber (writes <= group size) | method does not exist |
| S-34305 | existing `test/move_exercise_test.dart`, unchanged | green | regression guard for `moveExercise` now delegating |
| S-34306 | `test/session_drag_reorder_screen_test.dart` (new, Mock harness; Hive seeded in `setUp`): standard list, loose A,B,C | each card has a drag handle; dragging A's handle below C (`tester.timedDrag`) reorders the list to B,C,A | no handle exists |
| S-34307 | same file: block with P,Q and a loose exercise | dragging P below Q reorders P/Q only; the loose exercise is unchanged | no handle exists |
| S-34308 | same file: [A, Block, B] | a block card has no drag handle; A dragged past the block lands after it | no handle exists |
| S-34309 | same file: A dragged to the end of [A,B,C] | tapping B opens B; the detail's Next goes C then A; Previous from A goes back to C | no drag exists; guards D-34307 |
| S-34310 | same file: A has one logged set, a rest is open | after dragging A its subtitle still shows `1 of N` and the Done check is unchanged; the rest strip stays | guards logged state keyed by effort id |
| S-34311 | same file: Edit Session; and a rolling session | after a drag Save Changes keeps the new order and the structural flag is set (leaving without saving prompts); a rolling list shows handles only inside blocks | no drag exists |
| S-34312 | same file: [A,B,C] twice | the menu's Move up on B and a drag of B above A end in the identical order and identical stored indices | guards the single write path |

Readers of the changed list widget (grep 2026-11-28 for `WorkoutSessionScreen` + `ListView`): `test/routine_session_modality_test.dart`, `test/pr4_session_controls_test.dart`, `test/screen_widget_test.dart`, `test/interaction_flow_test.dart`, `test/session_back_to_exercise_test.dart`, `test/rest_timer_docked_strip_test.dart`, `test/watch_live_refresh_screen_test.dart`, `test/unified_rest_overlay_test.dart`, `test/session_list_progress_test.dart`, `test/list_row_focus_test.dart`. Any that finds the standard session list `ListView` by type (controller, cache extent) must be moved to the reorderable list; the builder greps each for `ListView` and reports which changed.

## Input-reality checklist

1. Writers and units: `updateEffort` and `updateSessionBlock` per renumbered item (a few writes per drop, group size at most). 2. Lifecycle: reload after the drop; Edit Session uses the existing structural-change guard and the known plan 270 gap D-27004 (snapshot holds efforts but not block positions) applies unchanged. 3. Settings while open: none. 4. Time edges: a drag started while a rest ping or timer tick rebuilds the list: the list rows are keyed by id so the drag survives a rebuild; a drop after the exercise was removed by the watch is ignored (unknown id returns false). 5. Load: one renumber per drop. 6. Wording: no new labels; the handle gets the tooltip/semantic label `Reorder`. 7. Slot competition: a phone reorder while the watch is logging; the watch keys by slot id, not position (plan 270 note); unchanged.

## Phases

| Phase | Owner agent | Items | Write scope | Parallel? |
|---|---|---|---|---|
| P1 | crew-builder-app | `moveExerciseTo`, `moveExercise` delegating, state tests S-34301..S-34305 | `lib/state/workout/session_core_entry.dart`, `lib/state/workout/session_core.dart`, `lib/state/workout/workout_state.dart`, `test/move_exercise_to_test.dart` | yes with 342 P1 (disjoint) |
| P2 | crew-builder-app | session list adopts drag: handles, reorderable lists, `_applyMove`; (after 342 P2 lands) | `lib/features/session/workout_session_list_view.dart` | no (after 342 P2 and 343 P1) |
| P3 | crew-builder-app | screen tests S-34306..S-34312 and reader updates | `test/session_drag_reorder_screen_test.dart` + the readers the full run shows | after P2 |
| P4 | crew-docs-keeper | Docs delta | docs | last |

## Docs delta

Stale-term sweep run 2026-11-28: `grep -rIn "Move up\|exercise tile\|Move down" docs | ...` → `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` line 167 (gains a drag sentence; the Move up/down claim stays true). The architect completes the table with exact Old markers.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` | ADDED | - | Each exercise card has a drag handle | S-34306 |
| `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` | ADDED | - | Dragging and the menu's Move up and Move down use the same state call | S-34312 |
| `docs/state_management/workout_state.md` | ADDED | - | `moveExerciseTo(effortId, toIndex)` | S-34301 |

## Progress

- [x] P1 state (fix 1, fix 2)  - [x] P2 list drag  - [x] P3a/P3b tests  - [x] P4 docs  - [x] lead mutation pass: 12 of 12 mutants killed after fix round 2  - [x] review  - [x] final full suite: `05:06 +10363 ~4: All tests passed!`; analyze 174 (baseline), 0 errors; `ui_standards_contract_test` and `docs_indexing_contract_test` green; invariant grep clean

## Assumption Log

- A-1 Seed written complete by the lead from the code; no architect run (cost discipline); plan-lint is the check.
- A-2 Builds after plan 342 P2 (the shared row carries the handle).
- A-3 Deviation D-34301: the first state build read ONE segment from the repository; wrong (the list is the in-memory cache of every segment, a routine-started session has one segment per block). The lead replaced both reads with `[for (final list in _efforts.values) ...list]`; the builder's tests were then rewritten to compare against the order the list shows. Lead-written: that 2-line source edit, and 3 small test edits to `test/move_exercise_to_test.dart` (fixture precondition: the live session's own segment plus 2 template segments = 3; a destination when the loose exercise already reads first).
- A-4 Known and NOT fixed (separate finding for the owner): the in-memory list and the stored indices can disagree. A loose exercise added after a block reads ABOVE the block in the live list and BELOW it after a reload (`SessionBlockManager.assignEffortToBlock` caches the effort without its order indexes; `addExerciseToSession` caches a new effort with no top-level index). Probe on the Mock repository: live [A, B, Block], after `loadSessionData` [A, Block, B]. A drag rewrites the moved group so both agree afterwards.

## Open items

1. (owner) Try dragging in a real workout: a loose exercise past a block, an exercise inside a block, and inside Edit Session; then open exercises and press Next to confirm the order is what the list shows.
2. (owner) Dragging inside a block does not scroll the page; a long block near the screen edge needs Move up/down or two drags.
3. Plan 270 owner checks (wrist list order with the watch paired) still apply.
