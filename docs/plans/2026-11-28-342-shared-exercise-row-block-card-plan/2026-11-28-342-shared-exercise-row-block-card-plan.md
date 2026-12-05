# Plan 342 — One exercise card and one block card for the live session and the routine editor

Owner 2026-11-28 (screenshots of the live workout, Edit Session and Create Routine): exercise cards in the live workout and Edit Session are narrower than in the routine editor, and the routine editor's look is the better one; consolidate the components. Series: 342 (this plan, shared cards), 343 (drag to reorder in the session list). Phone only. No wire, watch, storage or schema change. Owner reviews everything at once; nothing is committed.

## Goal and acceptance

The session list (live workout, Edit Session, rolling sessions) and the routine editor draw an exercise with ONE shared card and a block with ONE shared block card. A user sees, in the session: the exercise card inside a block as wide as in the routine editor (today it is about 32 px narrower because the session tile carries its own 16 px side margin inside the block's 12 px padding), the same surface, corners and text styles as the routine editor, and the same block header layout. Everything the session cards do today keeps working: tap opens the exercise, the `⋮` menu (Move up, Move down, Remove), the Done check, the progress subtitle, the block's `+` and menu, the empty-block message, back-to-exercise scrolling (plan 139). The routine editor looks the same as today.

Acceptance: S-34201..S-34207 green; the new test files do not compile (or fail) without the change as stated per scenario; `flutter analyze` not above the baseline recorded in the evidence file, 0 errors; `test/ui_standards_contract_test.dart` and `test/docs_indexing_contract_test.dart` pass; full `flutter test` run observed; Docs delta applied.

## Decision Ledger

| ID | Decision | Backed by |
|---|---|---|
| D-34201 | New shared piece `OmniExerciseRow` in `lib/widgets/exercise/omni_exercise_row.dart`. An `OmniSurface(padding: 12)` containing a transparency `Material` + `InkWell(onTap)` + a `Row`: optional `leading` widget (the routine's drag handle goes here; the session passes nothing until plan 343), the text column (`title`, optional `subtitle`, optional `detail`) and, at the right, an optional `status` widget (the session's Done check) then the `⋮` menu. The card carries NO outer margin or bottom gap: the caller spaces it. Text styles are the routine card's today (`titleMedium`/`w600` title, `bodySmall` subtitle, `bodySmall` 0.7 opacity detail). | `routine_setup_screen.dart: ExerciseCard.build`, `workout_session_list_view.dart: _buildExerciseTileCard` |
| D-34202 | The menu is passed in: `menuItems: List<PopupMenuEntry<String>> Function(BuildContext)`, optional `onMenuSelected: ValueChanged<String>`, optional `menuKey`, `menuTooltip` (default `Exercise options`). The card owns no menu wording. | both call sites |
| D-34203 | The routine editor's `ExerciseCard` (same name, same constructor, `Padding(bottom: 12)` around the shared card, drag handle passed as `leading`) STAYS as a thin wrapper, so routine tests that look up `ExerciseCard` and its fields keep working. | `test/screen_widget_test.dart`, `test/routine_back_to_exercise_test.dart`, `test/sports_emphasis_redesign_test.dart` |
| D-34204 | New shared piece `OmniBlockCard` in `lib/widgets/layout/omni_block_card.dart`: `OmniSurface(padding: 12)`; header row = expanded title column (`title`, optional `subtitle`), `headerActions` (list of widgets, the routine's block up/down arrows), a `+` `IconButton` (`onAdd`, tooltip `Add exercise to block`), a menu (`menuItems`, `onMenuSelected`, optional `menuKey`); body = `children`, or a compact `OmniEmptyState` ('No exercises in this block yet.') when `isEmpty`. Block menu wording stays per screen (the session says Edit/Clone/Delete, the routine Edit Block/Clone Block/Delete Block): this plan changes layout, not wording. The caller wraps it in its own outer `Padding` (session: `fromLTRB(16,0,16,16)`, routine: `bottom: 16`). | `_buildSessionBlockCard`, `_buildSegmentCard` |
| D-34205 | Session rows: the tile is replaced by `OmniExerciseRow` with `title` = exercise name, `subtitle` = the existing progress text (`_buildExerciseSubtitle`), no `detail`, `status` = the existing Done check (key `exercise_tile_done_<id>`), `menuKey` `exercise_tile_menu_<id>`, items keep their keys (`exercise_tile_up_`, `exercise_tile_down_`, `exercise_tile_remove_`). A loose row gets `Padding(horizontal: 16)` from its caller; a row inside a block gets no side padding (the block's own 12 px does it). Rows inside a block are separated by the same 12 px gap the routine editor uses. A loose row also sits on that 12 px gap (it was 8), and the session block card's header-to-body gap is 12 (was 8): both now match the routine editor. | `_buildExerciseTileCard`, `_buildSessionBlockCard` |
| D-34206 | The loose row's fill changes from `surface @ 0.7` to the shared opaque surface with the shadow: it now looks like the routine editor's card. (Behaviour for the owner to see; not a bug.) | `_buildExerciseTileCard` |
| D-34207 | Both new pieces are added to the "Shared pieces and rules per job" table in `docs/design_system.md` (jobs: Exercise row card, Block card) and described in `docs/widget_catalog/layout_and_inputs.md`. | `docs/design_system.md` |
| D-34208 | `OmniExerciseRow` and `OmniBlockCard` take no `SettingsState`: colours come from `OmniSurface` and `Theme` like the routine card does today (the session tile read `OmniTheme.colorsForTheme(settingsState.appTheme)`; `OmniSurface` already uses `OmniTheme.activeTheme`). | `omni_surface.dart` |

## Scenarios

| S-n | Fixture | Expect | Fails without the change |
|---|---|---|---|
| S-34201 | `test/omni_exercise_row_test.dart` (new, bare `MaterialApp`): row with title, subtitle, detail, a `leading`, a `status`, three menu items | title/subtitle/detail render; `leading` is left of the title and absent when null; tap calls `onTap`; `status` sits left of the menu button; the menu opens with the passed items and `onMenuSelected` gets the chosen value | the widget does not exist (import fails) |
| S-34202 | `test/omni_block_card_test.dart` (new): block with title, subtitle, two `headerActions`, children; and an empty one | title/subtitle render; actions render before the `+`; `+` calls `onAdd`; menu shows the passed items; `isEmpty` shows 'No exercises in this block yet.' and no children; children render in order | the widget does not exist |
| S-34203 | `test/session_routine_card_width_test.dart` (new, Mock harness, 390 x 844): a live session list with one block holding one exercise, and the routine editor with one block holding one exercise | distance from the block card's left edge to the exercise card's left edge is equal on both screens (12 + border), likewise on the right | the session distance is 28 + border: the tile has a 16 px side margin |
| S-34204 | same file: a LOOSE session row | its left edge is 16 px from the screen's left and its right edge 16 px from the right | guards the caller padding that the old margin supplied (fails if the shared card is used with no wrapper) |
| S-34205 | `test/session_list_progress_test.dart` (existing, finders updated from `ListTile` to `OmniExerciseRow`) | progress subtitle `N of M set(s)` and the Done check are read through the shared row | the updated finders look for a widget that does not exist yet |
| S-34206 | existing, unchanged: `test/move_exercise_test.dart`, `test/remove_exercise_from_list_test.dart`, `test/session_back_to_exercise_test.dart`, `test/routine_back_to_exercise_test.dart`, `test/screen_widget_test.dart` routine groups, `test/sports_emphasis_redesign_test.dart` | all green | regression guard (a menu key, an `ExerciseCard` field or the plan 139 scroll-back lost in the swap goes red) |
| S-34207 | `test/ui_standards_contract_test.dart`, `test/docs_indexing_contract_test.dart` | pass | the shared-piece table and doc markers are read here |

Readers of the touched widgets (grep done 2026-11-28): `ExerciseCard` is used in `lib/features/routine/routine_setup_screen.dart` only and found by type in `test/screen_widget_test.dart` (1351, 1423, 1459), `test/routine_back_to_exercise_test.dart` (139), `test/sports_emphasis_redesign_test.dart` (222). Session tile finders: `test/session_list_progress_test.dart` (267-271, 382-386, `ListTile`); keys `exercise_tile_*` in `test/move_exercise_test.dart`, `test/remove_exercise_from_list_test.dart`, `test/session_list_progress_test.dart`.

## Input-reality checklist

1. Writers and units: none (layout only). 2. Lifecycle: the rows are rebuilt by the existing list; `ListRowFocus.track` wraps the row exactly as before so back-from-detail scrolling (plan 139) is unchanged. 3. Settings changing while open: the theme comes from `OmniSurface`/`Theme`, which already follows the active theme. 4. Time edges: none. 5. Load: no new work per frame. 6. Wording: no label changes. 7. Slot competition: none; the watch is untouched.

## Phases

| Phase | Owner agent | Items | Write scope | Parallel? |
|---|---|---|---|---|
| P1 | crew-builder-app | the two new widgets + S-34201, S-34202 | `lib/widgets/exercise/omni_exercise_row.dart`, `lib/widgets/layout/omni_block_card.dart`, `test/omni_exercise_row_test.dart`, `test/omni_block_card_test.dart` | no (P2 needs it) |
| P2 | crew-builder-app | session list adopts both; routine editor adopts both (`ExerciseCard` wrapper); S-34203..S-34206 incl. updated finders | `lib/features/session/workout_session_list_view.dart`, `lib/features/routine/routine_setup_screen.dart`, `test/session_routine_card_width_test.dart`, `test/session_list_progress_test.dart` (+ any reader the full run shows) | no |
| P3 | crew-docs-keeper | Docs delta rows | docs | after P2 |

## Docs delta

Stale-term sweep run 2026-11-28: `grep -rIn "Move up\|exercise tile\|Move down" docs | grep -v "docs/plans\|docs/history\|docs/releases"` → one hit, `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` line 167 (the `⋮` menu bullet; not made false, it only gains a sentence). The architect completes the table with exact Old markers copied from the docs.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/design_system.md` | ADDED | - | `OmniExerciseRow` | S-34201 |
| `docs/design_system.md` | ADDED | - | `OmniBlockCard` | S-34202 |
| `docs/widget_catalog/layout_and_inputs.md` | ADDED | - | OmniExerciseRow is the one exercise card for the session list | S-34203 |
| `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` | ADDED | - | Exercise cards in the list are the same width as in the routine editor | S-34203 |

## Progress

- [x] P1 widgets  - [x] P2a/P2b adopt in session and routine, tests  - [x] P3 docs  - [x] lead mutation pass (M1 killed)  - [x] review (finding 1: `test/pr4_session_controls_test.dart` reader, fixed in fix round 3)  - [x] final full suite: `05:06 +10363 ~4: All tests passed!`; analyze 174 (baseline), 0 errors; `ui_standards_contract_test` and `docs_indexing_contract_test` green; invariant grep clean

## Assumption Log

- A-1 The seed was written complete by the lead from the code, so no architect run was spent (cost discipline); plan-lint is the check.
- A-2 Block menu wording stays per screen (layout only).
- A-3 Builders cannot format tracked files (`gateway.sh format` refuses them): the lead ran `dart format` on the three edited lib files and reverted the unrelated formatter hunks by hand.
- A-4 The routine editor's Focus Modality dropdown overflows 53 px at a 390 px test surface (pre-existing, found by the width test, not fixed; on a real phone it did not overflow in the owner's screenshot).

## Open items

1. (owner) Look at the live workout, Edit Session and the routine editor: the cards should now line up. Loose rows look slightly different (solid fill, like the routine card).
2. Block menu wording differs between the two screens (Edit vs Edit Block); left as is.
3. Plan 343 adds drag to the session list.
