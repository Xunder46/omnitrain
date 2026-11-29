# Review: 2026-11-28-343-session-drag-reorder-plan · all phases · base..working tree
Verdict: APPROVE WITH FIXES
Counts: blocker 1 · major 1 · minor 2 · tests: 10345 passed, 4 skipped, 16 failed (`05:27 +10345 ~4 -16: Some tests failed.`)
Diff vs Predicted Files: conforms (19 files: 7 lib, 8 tests, 4 docs — exactly the brief's list; `lib/state/workout/session_core.dart` untouched is correct, `moveExerciseTo` lives in the part file's extension)
## Findings
1. [Blocker] test/pr4_session_controls_test.dart:136,138,170,298,417 — the full run is red: 16 failures, all in this file, all `Found 0 widgets with type "ListTile"`. Plan 343's reader list names this file ("any that finds the standard session list ListView by type... must be moved"), and P3's job is the reader updates, but the diff never touched it: it waits for and taps the `ListTile` that plan 342 replaced with `OmniExerciseRow`, so every Rest-tile, Discard and Watch-authority scenario fails at the first list interaction and the acceptance gate (full run observed) is unmet. Fix: same finder move `test/session_list_progress_test.dart` already got — `find.byType(ListTile)` -> `find.byType(OmniExerciseRow)` (and any `ListView`-by-type finder to `ReorderableListView`), then re-run the file. Guard: the file's own 16 tests. (Same root cause as plan 342's finding 1.)
2. [Major] lib/state/workout/session_core_entry.dart:826-830 and :895-897 — both doc comments claim the move list is "a fresh read" from the store ("the cached efforts can be stale where the store normalized them"), but the code flattens the in-memory `_efforts` cache (`final fresh = [for (final list in _efforts.values) ...list];` at :815 and :840). A maintainer debugging the known live-order/reload-order discrepancy (the lead's report) would trust a store read that does not exist. Fix: reword both comments to say the cached efforts are re-sorted into the store's canonical order — no behaviour change. Guard: none (comment-only; the ordering is covered by test/move_exercise_to_test.dart).
3. [Minor] test/session_drag_reorder_screen_test.dart:501-524 — S-34310's clause "the rest strip stays" is not asserted: the test records the rest (`recordRestStart` at :505) and checks the subtitle and the Done key after the drag, but never checks the strip is still showing. Fix: one `RestTimerStrip` visibility expectation after the drag. Guard: the same test.
4. [Minor] test/session_drag_reorder_screen_test.dart:478-499 — S-34309 asserts detail positions only (`Exercise 1 / 3` … `3 / 3`): a detail that opened or walked to the wrong exercise would still pass, so "tapping B opens B; Next goes C then A" is unproven by identity. Fix: assert `find.text(c.name)` (and B's name on open) inside the detail alongside the counters. Guard: the same test.

## Assumption Log rulings
- A-1 (seed written by the lead, plan-lint is the check): ratify.
- A-2 (builds after 342 P2; the shared row carries the handle): ratify — the session handle rides `OmniExerciseRow.leading`.
## Scenario coverage
S-34301 -> test/move_exercise_to_test.dart · 'S-34301 a loose exercise lands at the position given' (incl. the two-step moveExercise twin) | ok
S-34302 -> same file · 'S-34302 inside a block the exercise lands at the position given' (outside efforts pinned) | ok
S-34303 -> same file · 'S-34303 a loose exercise passes a block and lands behind it' (stored places 0..n-1 reloaded) | ok
S-34304 -> same file · 'S-34304 rejected moves return false and change nothing', 'S-34304 a rejected move writes nothing, a loose move is one renumber', 'S-34304 inside a block a successful move is one renumber' (recording repo) | ok
S-34305 -> test/move_exercise_test.dart unchanged (S-27001..S-27004 present) | ok
S-34306 -> test/session_drag_reorder_screen_test.dart · 'S-34306 three loose exercises…' | ok
S-34307 -> same file · 'S-34307 dragging P below Q reorders the block only' | ok
S-34308 -> same file · 'S-34308 the block card has no handle and A dragged past it lands behind it' | ok
S-34309 -> same file · 'S-34309 the detail walks Next and Previous Set along the dragged order' | partial — positions only, no exercise identity (finding 3)
S-34310 -> same file · 'S-34310 a logged set keeps its subtitle and done mark through a drag' | partial — the rest-strip clause is unasserted (finding 2)
S-34311 -> same file · 'S-34311 Edit Session keeps the dragged order with Save Changes; a rolling list has handles only inside blocks' | ok (the leaving-without-saving prompt is the in-flight fix round)
S-34312 -> same file · 'S-34312 the menu Move up and a drag of the same exercise end in the same order and stored indices' | ok
Extra: 'S-34306a a routine session keeps both segments through a move' (cross-segment blocks) — beyond the plan, welcome.
## Docs delta
- docs/modality_based_exercise_ui/set_navigation_and_list_view.md ADDED 'Each exercise card has a drag handle' -> applied (key name `exercise_tile_drag_<effortId>` matches the code; cites S-34306/07/08/11, all exist; the in-block no-autoscroll limit matches D-34304)
- docs/modality_based_exercise_ui/set_navigation_and_list_view.md ADDED 'Dragging and the menu's Move up and Move down use the same state call' -> applied (true: `moveExercise` delegates to `moveExerciseTo`; both paths end in `_applyMove`; cites S-34312 and S-27001, both exist)
- docs/state_management/workout_state.md ADDED 'moveExerciseTo(effortId, toIndex)' -> applied (rejection rules match the code; all cited test names exist)
- Doc edit the table does not name: docs/state_management/workout_state.md also gains a `moveExercise(effortId, delta)` delegation row (true claim, cites existing S-27001..S-27004).
## Standards seen, not fixed
None — the drag handle uses `Semantics` + a colour token alpha, the menu/button pieces are unchanged; no allowlist growth in the diff.
## The five questions (343 items)
1. `_orderedItemsFor` matches `_buildNonRollingTopLevelItems` on every input I could construct (see plan 342's review, question 1): same keys, same loose-before-block tie, same id tie; `executionOrder` in the row map IS the effort's `orderIndex` (session_summary_builder.dart:486).
2. No case lands one place off (see plan 342's review, question 2): identical item lists, identical sort, the adjusted `newIndex` semantics match `items.insert(toIndex, removeAt(from))`; the footer is not an item; a drop on the last slot survives the `toIndex >= length` bound.
3. n/a for 343's own files — see plan 342's review, question 3 (no behavioural difference; the handle is new in the session only, as decided).
4. `OmniExerciseRow`/`OmniBlockCard` are clean (see plan 342's review, question 4).
5. Nothing scrolls wrong (see plan 342's review, question 5): `Scrollable.ensureVisible` reveal, controller-based bottom scroll, footer inside the extent; the nested in-block `ReorderableListView` keeps its own indices block-local, and the rolling list never passes a top-level `dragIndex`, so blocks have no handle there (S-34311 proves it).

## Resolution (lead, 2026-11-29)

- 342 finding 1 / 343 finding 1 (Blocker, `test/pr4_session_controls_test.dart` row finder): fixed in fix round 3, 16 of 16 green. The final full run then showed two more readers of the old widgets (`test/move_exercise_to_block_test.dart` found `PopupMenuButton` without its type argument, `test/watch_live_refresh_screen_test.dart` found `ListTile`); both finders moved by the lead. Final full run `+10363 ~4`, all green.
- 342 finding 2 (Minor, loose-row gap 8 -> 12): recorded in D-34205.
- 343 finding 2 (Major, wrong comments): reworded in fix round 3.
- 343 findings 3 and 4 (Minor, S-34310 rest strip, S-34309 identity): strengthened in fix round 3.
