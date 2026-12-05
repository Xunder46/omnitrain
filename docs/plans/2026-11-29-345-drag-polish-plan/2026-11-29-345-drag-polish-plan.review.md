# Review: 345 drag-polish · P1-P4 · HEAD..working tree (uncommitted)
Verdict: APPROVE WITH FIXES
Counts: blocker 0 · major 2 · minor 1 · tests: 10412 passed, 4 skipped, 19 failed (gateway test, 6:15; none in this plan's files — the failure list is in the 344 review)
Diff vs Predicted Files: conforms — `omni_reorder_proxy.dart` (new), `workout_session_list_view.dart`, `workout_session_screen.dart` (two fields + import), `routine_setup_screen.dart` (decorator only), the two new test files, docs. The same files also hold plans 342/343 changes (out of scope per brief); the watch session's files were not reviewed.

## Findings

1. [Major] `lib/features/session/workout_session_list_view.dart:384-401` (`_dropOnList`) — a second drop while the first drop's move is still pending computes `next` from the DRAWN order (the first drop's override) but hands `moveExerciseTo` a `newIndex` that only makes sense in that drawn order; `moveExerciseTo` orders by the STATE's list, which still holds the pre-first-drop order until its write and `_loadExercises` finish. Input: top-level A, B, C, D; drop A two places down on a slow write (drawn B, C, A, D; state still A, B, C, D); then drop C one place down — the drawn order wants B, A, C, D, but `moveExerciseTo(C, 2)` hits `toIndex == located.from` (C is still at 2 in state) and returns false: the user's second drop is silently lost, and when the first move ends the screen draws B, C, A, D. With a different overlap the drop lands one place off instead of being lost. The plan names only the drawn-order replacement (D-34503), not the index mismatch. Fix (smallest): while a drop for the scope is pending, either ignore a further drop on that scope (`if (_dropScope == scope && _dropIds != null) return;`) or translate the drawn index into the state's order before calling `moveExerciseTo`. Guard: a settle test with a gated `_SlowRepo` and two overlapping drops asserting the second drop is applied against the state order or visibly rejected.
2. [Major] `lib/features/session/workout_session_list_view.dart:357-361` — the D-34503 guard `identical(_dropIds, dropIds)` (an older move's end must not clear a newer drop's order) is unproven: no test covers two moves whose `_applyMove` calls overlap, and the lead's mutation pass confirms the mutant survives (13/14 killed, this one not). Without it the flicker fix can clear a fresh drop's order mid-move. Fix: a test that starts move 1 gated on a slow repo, drops move 2 (replacing `_dropIds`), completes move 1, and asserts the drawn order is still move 2's override until move 2 ends. Guard: that test must fail when the `identical` check is removed (prove-red it).
3. [Minor] `lib/features/session/workout_session_list_view.dart:348-365` (`_applyMove`) — when the move fails, `_loadExercises` is skipped and the override is cleared, so the drawn rows revert to `_exercises` as last loaded; correct, but a partially applied move (some efforts written, then a throw) can leave the store out of step with the drawn rows until the next reload. Edge of the failure path only; S-34505's repositories fail before any write. Fix (optional): reload on failure too. Guard: a repository that writes the first effort then throws.

## Brief questions

1. n/a (344's `_storedEffort` — answered in the 344 review).
2. `_applyMove` for the menu path: on failure exactly one extra `_updateUi(() {})` rebuild (old code returned before `_updateUi`); the clear of null `_dropIds`/`_dropScope` is a no-op; `_loadExercises` and `_hasStructuralChanges` behave as before. On success identical to the old path plus the clear. No other change.
3. `_withDropOrder` cannot throw: `ids.length == rows.length`, `byId.length == ids.length` (rows dup-free), and `ids.every(byId.containsKey)` together make `_dropIds` a permutation of the row ids, so every `byId[id]` is non-null and of type `T` by construction; `_dropIds` can only hold unique ids (built by remove+insert from a dup-free drawn list). `b:<blockId>` / `e:<effortId>` are unique across the mixed top-level list (prefixes separate the id spaces) and stable during a move.
4. Real — see Finding 1 for the input where the drawn and state orders differ and the drop lands off (or is lost).
5. No visible regression for the routine editor: the diff adds only `proxyDecorator: omniReorderProxyDecorator` to the per-block `ReorderableListView.builder` (`routine_setup_screen.dart`, `_buildSegmentCard`). The decorator adds a transparent `Material` (no elevation, no fill → no band, nothing to clip the card's own `OmniSurface` shadow) and a centred `Transform.scale` ≤ 1.02 (hit testing consistent; the proxy is decorative during the drag; the ≤ ~4 px bleed per side stays inside the 16 px margins). No clipping is introduced; the ink surface the card's `InkWell` used is unchanged inside the child.

## Assumption Log rulings

- A-1 (seed complete, no architect run, plan-lint is the check): ratify — scenarios carry fixtures and fails-without claims.
- A-2 (flicker cause derived from code + owner description; device check pending): ratify — S-34503/S-34504 reproduce the snap-back mechanically with a gated write; open item 1 keeps the owner device check.
- A-3 (routine editor gets only the decorator; its state reorders in memory first): ratified as to scope — the diff adds only the decorator; the no-flicker claim about `RoutineState.reorderExercises` reordering before any await: not checked.

## Scenario coverage

S-34501 -> test/omni_reorder_proxy_test.dart · `held drag with omniReorderProxyDecorator has no elevated Material and lifts up to 1.02` plus the control `control: default proxy (no proxyDecorator) lifts with an elevated Material` (the control makes the scenario fail without the change); both pass
S-34502 -> test/session_drag_settle_screen_test.dart · `S-34502a holding a loose session card mid-drag shows no elevated Material above it`, `S-34502b ...inside a block...`, `S-34502c ...routine editor card...`; pass
S-34503 -> same file · `S-34503 a slow effort write: the dropped loose order shows while the write is pending and stays after it completes`; passes
S-34504 -> same file · `S-34504 a slow effort write: the dropped in-block order shows while the write is pending and stays after it completes`; passes
S-34505 -> same file · `S-34505a ...` and `S-34505b ...the true order comes back when the override is cleared` (loose and in-block), each also asserting the store is untouched; pass
(beyond the plan) S-34506 -> same file · `S-34506 a pending drop whose rows are replaced by the same number of different ids neither throws nor misdraws` — covers input-reality item 7's id-set drift; passes

## Tests (pasted)

Same full-suite run as the 344 review: `+10412 ~4 -19`. None of the 6 identified failures is in this plan's files (`omni_reorder_proxy_test.dart` passes first in the log; the settle tests are not among the failures). The 344-caused S-27903b red is recorded there.

## Docs delta

- `docs/widget_catalog/layout_and_inputs.md` ADDED `omniReorderProxyDecorator` section -> applied — file exists (`lib/widgets/layout/omni_reorder_proxy.dart`), wired on all three lists as claimed (page list `workout_session_list_view.dart:824`, block card's list `:518`, routine editor's per-block list); test names match the files verbatim.
- `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` ADDED "The dropped order shows at once..." -> applied — sentence true as coded (override set in `_dropOnList`, cleared in `_applyMove` on success and failure), tied by name to S-34503/04/05a/05b, which exist verbatim.
- A doc edit this table does not name: none for 345 (the `moveExerciseTo`/`_applyMove` sentences in `docs/state_management/workout_state.md` and the drag-handle bullets in set_navigation belong to plan 343's delta).

## Standards seen, not fixed

None in this plan's files: the decorator adds no colour literal, no raw Card/SnackBar, no unlabelled IconButton; the drag handle's `Semantics`/tooltip live in 343's hunks. No allowlist entry added, no ratchet raised. The ui-standards and docs contract tests ran inside the full suite and are not among the identified failures.

## Resolution (lead, 2026-11-29)

- Finding 1 (Major, overlapping drops land off): moves now run one after another (`_moveQueue`); S-34507 proves the second drop is applied to the order the first leaves.
- Finding 2 (Major, `identical` guard unproven): S-34507 now holds one write per move by call number and kills the mutant (`if (true)`).
- Finding 3 (Minor, reload on failed move): left out on purpose (A-4).
