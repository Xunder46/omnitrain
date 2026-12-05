# Plan 343 evidence — docs keeper run (2026-11-28)

Docs delta applied, row by row.

| Row | Doc | Where |
|---|---|---|
| ADDED `Each exercise card has a drag handle` | `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` | List View bullet (line 174, right after the Move up / Move down bullet): handle key `exercise_tile_drag_<effortId>`, loose drag among loose exercises and blocks (a block counts as one item and has no handle), inside-block drag, rolling list drags only inside a block, block ordering stays in the routine editor, no auto-scroll inside a block. Cited to `test/session_drag_reorder_screen_test.dart` (`S-34306 three loose exercises: every card has a handle and dragging A past C reorders the list to B, C, A`, `S-34307 dragging P below Q reorders the block only`, `S-34308 the block card has no handle and A dragged past it lands behind it`, `S-34311 Edit Session keeps the dragged order with Save Changes; a rolling list has handles only inside blocks`) |
| ADDED `Dragging and the menu's Move up and Move down use the same state call` | `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` | List View bullet (line 187, after the Move up / Move down bullet): `WorkoutState.moveExerciseTo(effortId, toIndex)`, `moveExercise` delegates to it, both end in `_applyMove` in the list view. Cited to `test/session_drag_reorder_screen_test.dart` (`S-34312 the menu Move up and a drag of the same exercise end in the same order and stored indices`) and `test/move_exercise_test.dart` (`S-27001 a loose exercise moves up and down among the others`) |
| ADDED `moveExerciseTo(effortId, toIndex)` | `docs/state_management/workout_state.md` | Exercise Management table, row after `removeExerciseFromSession(effortId)` (line 165), cited to `test/move_exercise_to_test.dart` (`S-34301 a loose exercise lands at the position given`, `S-34302 inside a block the exercise lands at the position given`, `S-34303 a loose exercise passes a block and lands behind it`, `S-34304 rejected moves return false and change nothing`, `S-34304 inside a block a successful move is one renumber`) |

Extra row the brief asked for: the table had no `moveExercise(effortId, delta)` row, so one was added next to the `moveExerciseTo` row (line 166): delegates to `moveExerciseTo`, ends rejected; cited to `test/move_exercise_test.dart` (`S-27001 ...`, `S-27002 the first cannot move up and the last cannot move down`, `S-27003 inside a block the exercises swap places`, `S-27004 a loose exercise can pass a block`).

Facts checked this run: `lib/state/workout/session_core_entry.dart` has `moveExerciseTo(effortId, toIndex)` (line 834) and `moveExercise` delegating to it (lines 809/818); `lib/features/session/workout_session_list_view.dart` has `_applyMove` (line 348) taking both the `moveExercise` and `moveExerciseTo` paths; handle key `exercise_tile_drag_<effortId>` in `test/session_drag_reorder_screen_test.dart`; every test name read from `test/move_exercise_to_test.dart`, `test/session_drag_reorder_screen_test.dart`, `test/move_exercise_test.dart` before it was cited.

Stale-term sweep (`exercise tile`, `ListTile`, `docs/` minus `docs/plans`/`docs/history`/`docs/releases`): no hits outside `docs/plans/` — nothing stale to report.

Not run (brief): no tests; the lead runs `test/docs_indexing_contract_test.dart`.
