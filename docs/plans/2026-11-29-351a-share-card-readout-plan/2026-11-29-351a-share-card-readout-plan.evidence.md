# Evidence: plan 351a (the Share button, the readout card and its preview sheet)

Base: `claude_develop` at 2bfb5500. Nothing committed. Analyze baseline 174 issues, 0 errors (re-measured 2026-11-29; unchanged after the build).

## Runs (crew, glm-5.3-flash)

| Run | What | Result seen by the lead |
|---|---|---|
| Phase 1 | side action on `OmniBottomCTA`, `dimension` on `OmniUtilityIconButton`, share gateway + web stub | 5 files re-run by the lead: 22 passed |
| Phase 2 | summary text helpers, `buildShareCardContent` | 9 files re-run: 93 passed; residue grep for the old private helpers empty |
| Phase 3A | `SessionShareCard`, Check 20 | card + palette + UI + docs contracts: 62 passed |
| Phase 3B-1 | `SessionShareSheet`, the summary's Share button | diff read in full; 9 suites passed (124) |
| Phase 3B-2 | `test/session_summary_share_test.dart` | 10 passed |
| Docs | 7 docs + `services_and_utils.md` | `docs_indexing_contract_test` + `ui_standards_contract_test`: 54 passed; design_system.md 51,172 bytes |
| Fix 1 | tests only: S-35150..S-35154 (survivors of the first mutation pass) | share_card_content 18, screen 14 passed |
| Review | crew-reviewer: 0 blocker, 1 major, 2 minor | see `.review.md` |
| Fix 2 | tests only: post-workout Done after Share; S-35142 fixture (a) | screen file 16 passed; docs sentence on the start date fixed by the lead |

Final targeted run (15 files: all new test files, the dependents, the UI and docs contracts): `+157: All tests passed!`. `flutter analyze`: 174 issues = baseline.

## Full suite (before fix 2, which only added tests)

`+10667 ~4 -12`. The 12 reds: `test/day_planned_start_button_test.dart` (1), `test/recurring_planned_sessions_day_list_test.dart` (8), `test/recurring_planned_sessions_sheet_test.dart` (3). The lead re-ran those three files in an isolated copy with the BASE versions of the three production files this plan changed (`session_summary_screen.dart`, `omni_bottom_cta.dart`, `omni_utility_button.dart`): `+16 -12`, the same 12. So they are red without this plan's code. The cause is not established; the run date was the last day of a month, and all 12 are planned-session or "tomorrow" cases, which is a guess, not a finding.

## Mutation pass (isolated copy, one line at a time)

26 mutants. First pass: 14 killed, 6 alive (calories cap, the screen's distance sum, the distance estimate flag, the unit label, the rolling flag, the energy argument, the weight formatter), 3 skipped for an indentation mismatch in the script. After fix 1 and the corrected script: all of those killed. Fix 2 added M25 (post-workout Share closes the summary) and M26 (a skipped-only exercise counted as work): both killed. Final: 26 of 26 applicable mutants killed; no equivalent mutant.

Guards shown red by a mutation: S-35101 (side height), S-35102 (no Row without a side action), S-35109 (`dart:io` in the web stub), S-35124 (row cap), S-35116 (spare-slot cap), S-35122 (rolling no TIME), S-35130 (card ignores the theme), S-35131 (`textDisabled` pairing), S-35143 (share writes a note; post-workout share closes the summary), S-35146 (no busy guard), S-35145, S-35144 (sheet not closed; pixel ratio; origin), S-35141 (enabled before figures), S-35142 (skipped-only counted as work), S-35148 (heart rate not passed), S-35150 (distance sum, estimate flag, unit label), S-35151 (rolling flag), S-35152 (energy), S-35153 (weight formatter), S-35154 (calories cap), file-name day.

## Not tested (known)

- S-35141's second half: the button disabled again during the reload after Edit Session. No existing test drives Edit Session on this screen; the guard is `_figuresReady = _hasLoadedOnce && !_isLoading`, which the first half exercises.
- The real system share sheet and a real device: the gateway is tested with an injected function only. Owner check.
