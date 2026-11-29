# Review: 2026-11-28-342-shared-exercise-row-block-card-plan · all phases · base..working tree
Verdict: APPROVE WITH FIXES
Counts: blocker 1 · major 0 · minor 1 · tests: 10345 passed, 4 skipped, 16 failed (`05:27 +10345 ~4 -16: Some tests failed.`)
Diff vs Predicted Files: conforms (19 files: 7 lib, 8 tests, 4 docs — exactly the brief's list)
## Findings
1. [Blocker] test/pr4_session_controls_test.dart:136,138,170,298,417 — the full run is red: 16 failures, all in this file, all `Found 0 widgets with type "ListTile"`. The `ListTile` the tests wait for and tap is the session row that D-34205 replaced with `OmniExerciseRow`; the file was not updated (it is in plan 343's named reader list, and 342's S-34206 regression guard demands all green). A maintainer cannot land this as is: every Rest-tile, Discard and Watch-authority scenario in the file fails at the first list interaction. Fix: same finder move session_list_progress_test.dart already got — `find.byType(ListTile)` -> `find.byType(OmniExerciseRow)` (and any `ListView`-by-type finder to `ReorderableListView`), then re-run the file. Guard: the file's own 16 tests.
2. [Minor] lib/features/session/workout_session_list_view.dart:210-213 — a LOOSE row's trailing gap silently grew from 8 px to 12 px: the old standard list wrapped loose rows in `Padding(fromLTRB(0, 0, 0, 8))`, the new `_buildExerciseTile` pads every row with `kExerciseRowGap` (12). D-34205 names only the 16 px side padding for loose rows and the 12 px gap for rows inside a block, so the loose-row change is an owner-visible spacing decision the ledger does not record. Fix: none to code — one line in D-34205 (or the plan's Open items) saying loose rows also sit on the 12 px gap. Guard: none (spacing constant).

## Assumption Log rulings
- A-1 (seed written by the lead, plan-lint is the check): ratify.
- A-2 (block menu wording stays per screen): ratify — the diff keeps Edit/Clone/Delete in the session and Edit Block/Clone Block/Delete Block in the routine.
## Scenario coverage
S-34201 -> test/omni_exercise_row_test.dart · renders title, subtitle and detail; leading sits left of the title; absent when null; tap calls onTap; status sits left of the menu button; opening the menu shows the passed items; selection is reported | ok
S-34202 -> test/omni_block_card_test.dart · renders title and subtitle; headerActions render before the + button; tapping + calls onAdd; the menu shows the passed items; selection is reported; isEmpty shows the empty message and builds no children; children render in order | ok
S-34203 -> test/session_routine_card_width_test.dart · 'S-34203 the block-to-row inset is the same on both screens and equals 12 + the surface border width' | ok
S-34204 -> test/session_routine_card_width_test.dart · 'S-34204 a loose session row keeps its 16 px side margins' | ok
S-34205 -> test/session_list_progress_test.dart · finders moved from ListTile to OmniExerciseRow (subtitle + Done key read through the row) | ok
S-34206 -> RED: test/pr4_session_controls_test.dart still finds the rows by ListTile — 16 failures (finding 1) | FAILS
S-34207 -> test/ui_standards_contract_test.dart, test/docs_indexing_contract_test.dart in the full run | ok
## Docs delta
- docs/design_system.md ADDED OmniExerciseRow -> applied (table row + paragraph; file exists; cites S-34203, whose test name exists)
- docs/design_system.md ADDED OmniBlockCard -> applied
- docs/widget_catalog/layout_and_inputs.md ADDED 'OmniExerciseRow is the one exercise card for the session list' -> applied (prop table matches the code; all cited test names exist)
- docs/modality_based_exercise_ui/set_navigation_and_list_view.md ADDED 'Exercise cards in the list are the same width as in the routine editor' -> applied (cites S-34203 and S-34204, both exist)
- Doc edit the table does not name: docs/widget_catalog/layout_and_inputs.md also gains an OmniBlockCard section (consistent with D-34207; no row names it).
## Standards seen, not fixed
None — no raw Card, SnackBar, bare IconButton, colour literal or allowlist growth in the diff.
## The five questions
1. The top-level order `_orderedItemsFor` builds equals the screen's for equal places, for a block versus a loose exercise, and for two loose exercises: both sort by (`topLevelOrderIndex ?? orderIndex`, loose exercise before a block on a tie, then id) — the screen's `executionOrder ?? 0` fallback is the same value (session_summary_builder.dart:486 maps `'executionOrder': effort.orderIndex`); the block branch matches `_compareExercisesByBlockOrder` likewise. No differing input found.
2. No off-by-one case found: the screen list and `moveExerciseTo`'s list hold the same items from the same cache and sort identically; the adjusted `newIndex` is an insertion index in the list without the dragged item, exactly what `items.insert(toIndex, removeAt(from))` consumes; a drop on the last slot gives `items.length - 1`, within the bound check; the footer is not an item, so indices never count it.
3. No behavioural difference: the `⋮` menu tooltip is pinned to 'Show menu' (Flutter's default before the change); `Key('move_to_block_…')`, the handle's `index`, the empty-block message, the block up/down arrows, the `+` tooltip and all menu items are unchanged; the session block card's header-to-body gap moves 8 -> 12 px and the loose row 8 -> 12 px (finding 2) — both adopt the routine look, which the plan's goal states.
4. No hard-coded colour or raw piece: both widgets use `OmniSurface`, `Theme`/`OmniTheme` tokens and `withOpacity` only; both take no `SettingsState` (D-34208 holds).
5. Nothing scrolls wrong: `reveal()` uses `Scrollable.ensureVisible` on the tracked row context (its own doc anticipates a ReorderableListView; the `top-ex-`/`top-block-` keys live outside the `list-row-focus-` key namespace, no clash); `_scrollListToBottom` only needs `hasClients`/`maxScrollExtent` on the controller passed to `ReorderableListView.builder`, and the footer stays inside the scroll extent as the old children did.

## Resolution (lead, 2026-11-29)

- 342 finding 1 / 343 finding 1 (Blocker, `test/pr4_session_controls_test.dart` row finder): fixed in fix round 3, 16 of 16 green. The final full run then showed two more readers of the old widgets (`test/move_exercise_to_block_test.dart` found `PopupMenuButton` without its type argument, `test/watch_live_refresh_screen_test.dart` found `ListTile`); both finders moved by the lead. Final full run `+10363 ~4`, all green.
- 342 finding 2 (Minor, loose-row gap 8 -> 12): recorded in D-34205.
- 343 finding 2 (Major, wrong comments): reworded in fix round 3.
- 343 findings 3 and 4 (Minor, S-34310 rest strip, S-34309 identity): strengthened in fix round 3.
