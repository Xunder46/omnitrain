# Review: plan 312b (Wear picker lists A to Z) · P1-P3 · 039cb860..working tree

Verdict: APPROVE
Counts: blocker 0 · major 0 · minor 1 · tests: not run (brief forbids; lead's counts quoted)
Diff vs Predicted Files: conforms

## Findings

1. [Minor] plan `## Scenarios` S-31230 row (test/wear_exercise_picker_order_test.dart, both `S-31230 192dp` tests) — the plan's "Fails without the change because" column overstates: at the base the wide layout at 192 dp is also tappable with 60 rows and shows the empty sentence with the pinned hint, so both tests likely pass at `039cb860` too. They are regression guards like S-31229 (which the plan honestly labels one), not red-without-change guards. Fix: relabel the S-31230 row as a regression guard, or have test (a) assert the 40 dp compact row height so it pins the new layout. Guard: an S-31230(a) assertion on row height.

## Answers to the brief's five questions

1. **Order vs Apple — OK.** Dart (`watch_session_start_paths.dart:130`) sorts `[...fallbackExercises]` by `name.toLowerCase().compareTo(...)` with `exerciseId.compareTo` as tie-break, unmodifiable; Swift (`WatchStartPaths.swift` ~896) sorts by `lowercased()` with `<` on the id. Same key, same direction, `fallbackExercises` keeps its order (pinned by the S-31226 test). Dart's `compareTo` orders by UTF-16 code units and Swift's `<` by canonically normalised graphemes: they can order two names differently only when the names are canonically equivalent but differently composed (precomposed `é` vs `e`+U+0301) or astral, where Swift calls them equal and falls to the id. That cannot occur with real exercise names (plain names pushed from the phone's catalog); even then each device's own list stays internally consistent.
2. **Picker branches — OK.** The compact branch engages only when `WatchLayout.isCompact(context) && exercises.isNotEmpty` (`watch_exercise_picker.dart:61`), so with no exercises the Column (empty sentence + pinned hint when reachable) always runs; the sentence can never be hidden. The compact list carries the hint only `if (widget.paths.phoneReachable)` — the same condition as the wide Column. For ≥260 dp the wide branch is byte-for-byte the removed Column (same Expanded/empty/list/hint, same `surfaceInset`, `rowGap`); only <260 dp with rows switches to `_compactList`, which is the intended change. `isCompact` is `height < 260` (`watch_controls.dart:27-28`), matching D-31228.
3. **Constants and cost — OK.** Same pieces as `WatchStartScreen._compactBody` (`watch_start_screen.dart:131-180`): vertical `compactEdgeInset` = 16, `rowGap` = 4 separators, rows are `WatchUtilityButton(compact: true)` → `WatchLayout.compactButtonHeight` = 40 (`watch_controls.dart:22`), hint last, the same eager `items` list + `ListView.separated` shape. Cost: every row widget is *constructed* eagerly per build (per open/per setState, not per frame), but `ListView` mounts, lays out and paints only visible rows; a few hundred lightweight `OutlinedButton` widget instances per open is negligible and the same pattern the Start screen established. An index-based `itemBuilder` would be the fix if catalogs ever reached thousands.
4. **Other fallbackExercises readers — OK.** Grep of `lib/`: `fallbackExercises` is read only by the paths class itself (`watch_session_start_paths.dart:116` getter, feeding `addableExercises`), the catalog record encode/decode (`watch_routine_catalog.dart:287,301,321`) and sync validation/serialisation (`message_validator.dart`, `watch_records.dart`, `watch_reference_sync.dart`) plus debug fixtures. No other UI surface reads it; the picker is the sole display consumer and now reads `addableExercises`. Nothing can disagree with the picker's order.
5. **Docs delta — reads true.** "The exercise picker" paragraph: the A-to-Z claim matches the getter; "deduplicated" is true (`deriveFallbackExercises`, `watch_fallback_list.dart:23-34`, dedupes by id) and pinned (S-31211 expects the recent `e3` once in `['e3','e1','e2','r1','r2']`; S-31227 expects `[r1,e1,e2,e3]` with the recent `e3` once). "The same rule holds for" paragraph matches S-31228/S-31229/S-31230 and marks the bezel clearance unproven (owner check 28). The replaced in-workout-rows sentence matches D-31229 and S-31227 pins the list content. Every named test exists: S-31211 (`wear_exercise_list_wiring_test.dart:186`), S-31217 (`:430`), S-31227/S-31228 ×2/S-31229/S-31230 ×2 in the new file — 7 tests, matching the lead's count. No sentence claims something neither a test pins nor a marker calls unproven.

## Out-of-scope diff items

- None: the diff is exactly the plan's four predicted files.

## Owner-visible change D-31227

- Visible and not hidden: the docs say plainly "the recents no longer lead and the phone's order no longer decides", the code doc comment says the same, and the evidence file carries the one-line revert. Nothing to fix.

## Docs delta

- `docs/wear_os_app.md` order rewrite (A to Z by name) -> applied
- `docs/wear_os_app.md` removed "The A-to-Z order and in-workout rows ... later unit" -> applied
- `docs/wear_os_app.md` added compact-picker paragraph (<260 dp) -> applied
- `docs/wear_os_app.md` added owner check 28 -> applied

No doc edit outside the table.

## Tests run

None (brief forbids). Quoted from the brief/evidence: new file 7 tests green; readers 45 tests green; `flutter analyze` 174 issues, 0 errors (baseline); mutation pass 15 mutants, none alive.

## Scenario coverage

- S-31226 -> test/wear_exercise_picker_order_test.dart · "S-31226 addableExercises is A to Z by lowercase name, id as the tie break, unmodifiable, and recents stay first in fallbackExercises"
- S-31227 -> test/wear_exercise_picker_order_test.dart · "S-31227 800x600 the picker lists the whole list A to Z, the recent and the phone's order decide nothing"
- S-31228 -> test/wear_exercise_picker_order_test.dart · "S-31228 192dp ..." and "S-31228 227dp ..."
- S-31229 -> test/wear_exercise_picker_order_test.dart · "S-31229 regression guard 800x600 ..."
- S-31230 -> test/wear_exercise_picker_order_test.dart · "S-31230 192dp a compact row still adds the pick" and "S-31230 192dp no exercises ..."

## Assumption Log rulings

- D-31227 (owner-visible, recents no longer first): **ratify** — stated in docs, code comment and evidence; revert line recorded.
- D-31229 (in-session rows unreachable on the wrist): **ratify** — matches how the picker is opened; list content pinned by S-31227.

## Files read

Brief; plan; evidence; diff of all four changed files; `WatchStartPaths.swift` 880-935; `watch_controls.dart` (Layout/`WatchUtilityButton` constants); `watch_start_screen.dart` 125-205 and 279-315; `watch_session_start_paths.dart` 80-145; `watch_fallback_list.dart` (getter); `wear_exercise_list_wiring_test.dart` 186-280.
