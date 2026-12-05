# Plan 342 evidence — docs keeper run (2026-11-28)

Docs delta applied, row by row.

| Row | Doc | Where |
|---|---|---|
| ADDED `OmniExerciseRow` | `docs/design_system.md` | "Shared pieces and rules per job" table, row `Exercise row card` (line 543, after the `Card surface` row), plus one sentence under the table citing `test/omni_exercise_row_test.dart`, `test/omni_block_card_test.dart` and `test/session_routine_card_width_test.dart` (`S-34203 the block-to-row inset is the same on both screens and equals 12 + the surface border width`) |
| ADDED `OmniBlockCard` | `docs/design_system.md` | same table, row `Block card` (line 544) |
| ADDED `OmniExerciseRow is the one exercise card` | `docs/widget_catalog/layout_and_inputs.md` | new `### OmniExerciseRow` section after `### OmniSurface` (marker line 110), parameters, callers, behaviour sentences cited to `test/omni_exercise_row_test.dart` (`leading sits left of the title; absent when null`, `status sits left of the menu button`, `tap calls onTap`, `opening the menu shows the passed items; selection is reported`) and to `test/session_routine_card_width_test.dart` (`S-34203 ...`) |
| ADDED `Exercise cards in the list are the same width as in the routine editor` | `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` | List View bullet (line 167, after the "Tap exercise" bullet), cited to `test/session_routine_card_width_test.dart` (`S-34203 ...`, `S-34204 a loose session row keeps its 16 px side margins`) |

Facts checked this run: `lib/widgets/exercise/omni_exercise_row.dart` (`OmniExerciseRow`, `kExerciseRowGap`), `lib/widgets/layout/omni_block_card.dart` (`OmniBlockCard`), callers `lib/features/session/workout_session_list_view.dart` and `lib/features/routine/routine_setup_screen.dart`; every test name read from `test/omni_exercise_row_test.dart`, `test/omni_block_card_test.dart`, `test/session_routine_card_width_test.dart` before it was cited.

Stale-term sweep (`exercise tile`, `ListTile`, `docs/` minus `docs/plans`/`docs/history`/`docs/releases`): no hits outside `docs/plans/` — nothing stale to report.

Not run (brief): no tests; the lead runs `test/docs_indexing_contract_test.dart`. `docs/design_system.md` was 50,244 bytes before this run; the two table rows and one sentence add roughly 0.6 KB, well under the 52 KB target (hard 64 KiB limit enforced by the docs contract test).
