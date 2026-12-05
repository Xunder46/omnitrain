# Evidence — plan 344, docs delta (P4, crew-docs-keeper) 2026-11-29

| Docs delta row | What was written |
|---|---|
| `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` ADDED — marker `A newly added exercise lands at the bottom of the list` | New bullet in the List View list, after the two drag bullets: a loose exercise lands below the blocks, one added to a block at the bottom of its block, and the order after a reload is the same. Cites `test/session_live_order_matches_saved_test.dart` (groups `live order matches saved (Mock)` and `live order matches saved (Hive)` · `S-34401 a loose exercise added after a block stays behind it`, `S-34402 an exercise assigned to a block keeps its block place`, `S-34403 a loose exercise on a routine session reads last`). `docs/state_management/workout_state.md` — one sentence added to the `addExerciseToSession` row (the row already said what the cache holds): the cached effort is the stored one after the write, same for `assignEffortToBlock`; cites S-34401 and S-34402. |

Stale-term sweep (docs minus `docs/plans`, `docs/history`, `docs/releases`):
`snap` — only `snapshot` compounds, the `snap-` message-id prefix
(`state_management/watch_surface_wrist.md:185`) and
`navigation_contract.md:37` "visibly snaps out" (route bleed-through, not the
drag list); `elevat` near "drag" — none; `added after` / `appended to the
list` / `new exercise` — only set-, category- and focus-inheritance claims.
No stale claims found.