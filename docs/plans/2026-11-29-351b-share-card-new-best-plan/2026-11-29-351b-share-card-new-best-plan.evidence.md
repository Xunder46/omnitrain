# Evidence: plan 351b (the "New best" card and the New best / Workout switch)

Base: `claude_develop` at c7ace496 (+ plan folders). Nothing committed. Analyze baseline 174 issues, 0 errors (measured before building; unchanged after).

## Runs (crew, glm-5.3-flash)

| Run | What | Result seen by the lead |
|---|---|---|
| Phase 1 | `lib/core/utils/share_card_new_best.dart`, `test/share_card_new_best_test.dart` | 15 + 18 (card A builder) passed; code read |
| Phase 2 | `SessionNewBestCard`, `test/session_new_best_card_test.dart` | 5 + card, palette, UI, docs contracts passed; no raw colours; allowlist untouched |
| Phase 3a | sheet switch, summary wiring (exact text), S-35149 renamed S-35149a | summary share test 16 passed; diff read; formatter side effects reverted (additions only) |
| Phase 3b | `test/session_summary_share_new_best_test.dart` | 12 passed; 6 files together 109 passed |
| Fix 1 | tests only: S-35215, S-35242..S-35245 | 16 + 16 passed |
| Docs | `session_summary.md`, `widget_catalog/session_widgets.md`, `widget_catalog.md` | docs + UI contract tests passed; every cited test name found by grep |
| Review | crew-reviewer | approve: 0 blocker, 0 major, 1 minor, 2 nits (all fixed) |

Final targeted run after the review fixes: 45 passed (both summary share suites + docs contract); full-suite run: `+10706 ~4 -12`. `flutter analyze`: 174 issues = baseline.

## Full suite

The 12 reds are the same as in 351a: `day_planned_start_button_test.dart` (1), `recurring_planned_sessions_sheet_test.dart` (3), and eight in `recurring_planned_sessions_day_list_test.dart`. They also fail on base code (351a evidence); cause unproven.

## Mutation pass (isolated copy, one line at a time)

26 mutants. First pass: 20 killed, 5 alive (also-line keeps a first-ever entry; the screen's rolling flag, energy, heart rate and duration into card B), 1 skipped (ambiguous script string). After fix 1 and the corrected string: all killed. Final: 26 of 26 killed, no equivalent mutant.

## Not tested (known)

- A re-open of the sheet after Edit Session: the card is built from the last load at tap time (same property as card A).
- The real system share sheet and device look in six themes: owner check.
