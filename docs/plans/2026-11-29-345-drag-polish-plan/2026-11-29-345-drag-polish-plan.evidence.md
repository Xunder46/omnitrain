# Evidence — plan 345, docs delta (P4, crew-docs-keeper) 2026-11-29

| Docs delta row | What was written |
|---|---|
| `docs/widget_catalog/layout_and_inputs.md` ADDED — marker `omniReorderProxyDecorator` | New `### omniReorderProxyDecorator` section after `### OmniBlockCard`: what it is (the drag proxy decorator of the exercise-card lists), where it is passed (the session page list, each block's rows in the session list, the routine editor's per-block list), why (no elevated Material band behind the held card; Flutter's default proxy drew the full-width row as a solid band). Cites `test/omni_reorder_proxy_test.dart` (`held drag with omniReorderProxyDecorator has no elevated Material and lifts up to 1.02`, `control: default proxy (no proxyDecorator) lifts with an elevated Material`) and `test/session_drag_settle_screen_test.dart` S-34502a/S-34502b/S-34502c. |
| `docs/modality_based_exercise_ui/set_navigation_and_list_view.md` ADDED — marker `The dropped order shows at once` | New bullet in the List View list, after the two drag bullets (beside the plan-344 bullet): the dropped order shows at once, stays while the move is saved, the real order shows again when the move fails. Cites `test/session_drag_settle_screen_test.dart` (`S-34503 a slow effort write: the dropped loose order shows while the write is pending and stays after it completes`, `S-34504 a slow effort write: the dropped in-block order shows while the write is pending and stays after it completes`, `S-34505a a failed effort write: the true order comes back when the override is cleared`, `S-34505b a failed effort write: the true order comes back when the override is cleared`). |

Stale-term sweep (docs minus `docs/plans`, `docs/history`, `docs/releases`):
`snap` — only `snapshot` compounds, the `snap-` id prefix and
`navigation_contract.md:37` "visibly snaps out" (route bleed-through, not the
drag list); `elevat` near "drag" — none; `added after` — only set-, category-
and focus-inheritance claims. No stale claims found.