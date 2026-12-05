# Plan 345 — Drag polish: no solid band while dragging, no flicker on release

Owner 2026-11-29 (screenshot of a drag on a phone, after plans 342/343): (1) a dragged loose exercise is drawn on a solid lighter band that spans the whole screen width; (2) when an exercise is dropped inside a block the names flicker for a split second. Phone only. No wire, watch, storage or schema change. Nothing committed.

## Goal and acceptance

While dragging an exercise card (session list: loose or inside a block; routine editor: inside a block) the card is drawn on its own, with no band behind it, slightly lifted. When the finger lets go, the list shows the dropped order at once and stays there; it never shows the old order for a moment. If the move cannot be saved the list shows the real order again.

Acceptance: S-34501..S-34505 green (S-34501..S-34504 fail today); analyze not above 174, 0 errors; ui standards and docs contract tests pass; full `flutter test` observed; Docs delta applied.

## Decision Ledger

| ID | Decision | Backed by |
|---|---|---|
| D-34501 | Cause of the band: Flutter's default drag proxy wraps the lifted item in a `Material` with elevation; the item is the full-width list row, so the elevated Material is a full-width tinted rectangle behind the card. New shared piece `omniReorderProxyDecorator` in `lib/widgets/layout/omni_reorder_proxy.dart`: `Material(type: MaterialType.transparency, child: Transform.scale(scale: 1 + 0.02 * Curves.easeInOut.transform(animation.value), child: child))` (no elevation, no fill; the card keeps its own `OmniSurface` shadow). Passed as `proxyDecorator:` to every `ReorderableListView` that holds exercise cards: the session page list, each block's list in the session list, each block's list in the routine editor. | `workout_session_list_view.dart` (3 lists: page, block), `routine_setup_screen.dart: _buildSegmentCard` |
| D-34502 | Cause of the flicker: on release `ReorderableListView` calls `onReorder` and shows the OLD order until the screen has saved the move (`moveExerciseTo` awaits repository writes, then `_loadExercises`) and rebuilt, so the rows snap back and then jump. The routine editor does not flicker because its state reorders in memory before any await. Fix in the session list only: the list view keeps an optimistic drop order (`_dropScope`, `_dropIds`, fields on the screen state): `onReorder` sets it and redraws at once, then starts the move; `_applyMove` clears it after the reload (also when the move failed, so the true order shows again). The displayed rows of the dropped scope (a block's rows, or the page's top-level items) are sorted by it while it is set. Nothing outside the list view's drawing reads it (the detail's order still comes from state). | `workout_session_list_view.dart: _applyMove`, `_buildSessionBlockCard`, `_buildStandardSessionListView` |
| D-34503 | Two overlapping drops: the second replaces the first drawn order (`_dropScope`/`_dropIds` hold one); `_applyMove` clears only if the ids it started with are still the current ones. Moves started by drops run one after another (`_moveQueue` on the screen state), so a second drop's index, taken in the drawn order, is applied to the order the first move leaves behind (review finding 1). | list view |

## Scenarios

| S-n | Fixture | Expect | Fails without the change |
|---|---|---|---|
| S-34501 | `test/omni_reorder_proxy_test.dart` (new): a bare `ReorderableListView` with `proxyDecorator: omniReorderProxyDecorator`, hold a drag with a gesture | no `Material` that is an ancestor of the dragged item has elevation above 0 and none paints a colour; the item is scaled by 1.0 to 1.02 | the widget does not exist (and the default proxy Material has elevation above 0) |
| S-34502 | `test/session_drag_settle_screen_test.dart` (new, Mock harness, 390 x 844): hold a loose card mid-drag in the session list; then the same for a card inside a block; then a card in the routine editor | no elevated Material above the held card in any of the three | the default proxy is used |
| S-34503 | same file, a repository whose `updateEffort` waits on a completer: drop a loose card two places down; pump one frame without completing | the screen already shows the dropped order while the write is pending; after completing the write the order is unchanged | the screen shows the old order until the write ends |
| S-34504 | same file: the same for a card inside a block | the dropped order shows at once; stays after the write completes | same |
| S-34505 | same file: a repository whose `updateEffort` throws | the dropped order shows at once, then the real (old) order shows when the move fails and the override is cleared | an override that is never cleared |

## Input-reality checklist

1. Writers: none new. 2. Lifecycle: the override is cleared in `_applyMove` on success AND failure, and when the screen unmounts nothing is left behind (fields on the state). 3. Settings: none. 4. Time: a rebuild from a tick or a watch refresh while the override is set keeps the dropped order until the move ends (the override is applied where rows are sorted for drawing). 5. Load: none. 6. Wording: none. 7. Slot competition: a watch add arriving mid-drop changes the id set of the scope; then the override no longer matches and is ignored (ids compared as sets), so the list shows the real order.

## Phases

| Phase | Owner agent | Items | Write scope | Parallel? |
|---|---|---|---|---|
| P1 | crew-builder-app | shared proxy decorator + `test/omni_reorder_proxy_test.dart` | `lib/widgets/layout/omni_reorder_proxy.dart`, `test/omni_reorder_proxy_test.dart` | yes (disjoint from 344) |
| P2 | crew-builder-app | session list: decorator on 3 lists, optimistic drop order; routine editor: decorator | `lib/features/session/workout_session_list_view.dart`, `lib/features/session/workout_session_screen.dart` (two fields), `lib/features/routine/routine_setup_screen.dart` | after P1 |
| P3 | crew-builder-app | `test/session_drag_settle_screen_test.dart` S-34502..S-34505 | that file | after P2 |
| P4 | crew-docs-keeper | Docs delta | docs | last |

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/widget_catalog/layout_and_inputs.md` | ADDED | - | `omniReorderProxyDecorator` | S-34501 |
| `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` | ADDED | - | The dropped order shows at once | S-34503 |

## Progress

- [x] P1  - [x] P2  - [x] P3  - [x] P4 docs  - [x] mutation pass (all 15 mutants killed after fix rounds 1-3)  - [x] review (2 Majors, fixed in fix rounds 2-3)  - [x] final full suite `04:57 +10453 ~4: All tests passed!`, analyze 174

## Assumption Log

- A-1 Seed written complete by the lead; no architect run; plan-lint is the check.
- A-2 The flicker cause (snap-back until the save ends) is derived from the code and from the owner's description (names flicker on release in a block), not yet seen on a device; S-34503/S-34504 reproduce the snap-back with a slow write, and the owner's device check confirms it.
- A-3 The routine editor gets only the decorator: its state reorders in memory first (no snap-back).
- A-4 Lead decision: a reload after a FAILED move (review minor 3) was tried and removed again, because no test could tell it from not reloading and a half-written move has no better true order to show.
- A-5 S-34507 holds the first write of each move by call number (`_SlowRepo.holdAtCall`), because a single gate cannot show the state between the first move's end and the second's.

## Open items

1. (owner) Drag a loose exercise and one inside a block: no band behind the card, no flicker on release.
