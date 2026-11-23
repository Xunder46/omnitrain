# Evidence — plan 312b (docs keeper, 2026-11-23)

- What changed: `WatchSessionStartPaths.addableExercises`, a new getter that sorts `fallbackExercises` by lowercase name with the exercise id breaking a tie and returns it unmodifiable (`fallbackExercises` itself keeps its order); `WatchExercisePickerScreen` reads it; the compact picker: under the 260 dp line with at least one exercise it is one scrolling `ListView.separated` of 40 dp compact rows with `WatchStartScreen.compactEdgeInset` (16) and a 4 dp gap, the `SearchOnPhoneHint` its last item; taller screens and the empty state keep the Column.
- Tests: `test/wear_exercise_picker_order_test.dart` 7 tests green (S-31226..S-31230): the S-31226 getter test, S-31227 the A-to-Z order, S-31228 at 192 and 227 dp, the S-31229 regression guard, the two S-31230 tests (tap and empty state).
- Readers green: `test/wear_exercise_list_wiring_test.dart`, `test/wear_menu_screen_test.dart`, `test/wear_start_screen_compact_test.dart` — 45 tests together with the new file.
- Verification the lead observed: `flutter analyze` 174 issues, 0 errors (baseline).
- Mutation pass by the lead over 15 production-line mutants (sort key, tie-break, both directions, the picker reading the sorted list, the compact switch in three forms, row height, edge inset, hint present and last, gap, tap, unmodifiable): all killed, none alive.
- Owner-visible change D-31227: the picker no longer lists recently used exercises first; one line to revert (`addableExercises` back to `fallbackExercises` in the picker).
- Not in this unit: in-workout rows (not reachable on the Wear wrist), Recommended/Other groups (plan 314). Owner check 28 needs a real round watch.
- Docs delta: all four rows applied to `docs/wear_os_app.md` (order rewrite, stale later-unit sentence replaced, compact-picker paragraph, owner check 28).
