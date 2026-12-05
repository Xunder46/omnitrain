# Review: plan 351b · Phases 1, 2, 3a, 3b (+ tests-only fix round, docs run) · c7ace496..working tree
Verdict: APPROVE
Counts: blocker 0 · major 0 · minor 1 · nits 2 · tests: not run by reviewer — the brief forbids the full `flutter test` and the lead's run was in progress. Lead's observed counts (brief facts): `test/share_card_new_best_test.dart` 16 green, `test/session_new_best_card_test.dart` 5, `test/session_summary_share_new_best_test.dart` 16, `test/session_summary_share_test.dart` 16; `flutter analyze` 174 = baseline, 0 errors; 26/26 mutants killed; hive-import invariant empty.
Diff vs Predicted Files: conforms — `git diff --stat` over the union shows exactly the 11 predicted files (2328 insertions, 21 deletions); the only other change is the series-index plan file `docs/plans/2026-11-29-351-session-share-card-plan/...` (expected per brief).

## Findings
1. [Minor] docs/session_summary.md:~473 — the bullet "The `New best` card is offered only on a post-workout summary with a record" claims "Share builds it from the records the summary's last load returned" and cites `S-35241 the record reads the last load; no title reads Free Training`. The S-35241 test (test/session_summary_share_new_best_test.dart) only opens Share after the first load and asserts the `Free Training` fallback title and `132 kg`; it never exercises a second load (Edit Session / `_refreshSummary`) and so proves nothing about "last load". A reader maintaining the reload path gets no guard and a false sense of one. Fix: reword the citation to what S-35241 shows (title fallback; record present), or add a reload test that proves an older record list is replaced. Failing input: none today (code is correct — `_loadAsyncData` always reassigns `_newBestRecords`); the gap is the doc claim's test tie.
- [Nit] test/session_summary_share_test.dart:1120 — the banner comment above the renamed test still reads `// S-35149 — no record claim`; the test is S-35149a. One-line comment fix.
- [Nit] test/session_summary_share_new_best_test.dart:~295 — `_pumpSummary`'s doc comment documents a `[pushed]` parameter ("pushes the screen over a home route") that the signature does not have. Delete the sentence.

## Check 1: diff vs predicted files — no findings
- `git diff --stat` (scoped): exactly the union; `test/helpers/ui_standards_allowlist.dart` prints nothing.
- `handBuiltSheetRatchet` is still `const int handBuiltSheetRatchet = 16;` (test/helpers/ui_standards_allowlist.dart:148); no ratchet raised in the diff.
- `Color(0x` / `Colors.` over `lib/widgets/share/*.dart` and `lib/core/utils/share_card_new_best.dart`: no matches (the card and sheet take every colour from `OmniTheme` tokens).
- `git diff -- lib/features/session/session_summary_screen.dart` shows additions only: one import, `_newBestRecords` field + its doc comment, one assignment in `_loadAsyncData`'s setState, and the `_isHistoricalView ? null : buildNewBestContent(...)` block plus `newBestContent:` in `_openShareSheet`. No deleted or reformatted line.
- Residue: `S-35149 the card claims no record` prints nothing outside the plan files; `showModalBottomSheet` prints nothing in session_summary_screen.dart.

## Check 2: scenario conformance — no missing scenarios
- S-35201..S-35214 → test/share_card_new_best_test.dart, one `test()` each, fixtures and expected texts as written (kg and lbs figures 291.0/264.6/2381.0, date `Nov 30 at 6:05 PM`, tiles, null cases). Weaker than written: none.
- Extra builder scenarios, not in the plan's Scenarios section: S-35215 (also-line skips a previousBest-0 entry; hero unaffected) and S-35214a (`~` tilde for an estimate + the three-tile cap). Both assert real builder behaviour; the mutant pass used them.
- S-35220..S-35224 → test/session_new_best_card_test.dart. S-35221's mutation (a `textDisabled` was-line) would fail the per-text colour assert; S-35222 asserts `textScalerOf == noScaling` and the 360 x 450 size; S-35223 runs the 62-char name, 99999.9 lbs hero/was/also ×5, 999 sets on all six themes and asserts maxLines 2 + ellipsis + no exception; S-35224 asserts the boundary key is a 360 x 450 `RenderRepaintBoundary`.
- S-35230, S-35242, S-35243, S-35244, S-35245, S-35231, S-35232, S-35233, S-35234, S-35235, S-35236, S-35237, S-35238, S-35239, S-35240, S-35241 → test/session_summary_share_new_best_test.dart, Mock repo, captures inside `tester.runAsync`.
  - S-35232 conforms: two gateway calls, `listEquals(bytes0, bytes1) isFalse`, both PNGs decoded to 1080 x 1350, pixel (5,5) = theme `surface` ±1 on both, file name = the seeded start date, `id`/`endedAtMs`/`note` unchanged.
  - S-35238 conforms: gateway parks on a `Completer`; with the share pending, tapping `Workout` leaves `New best` selected and `SessionNewBestCard` in the tree, one gateway call; after `gate.complete(true)` the sheet is gone.
  - S-35233 proves the calendar gate: the same seeded record pair, `openedFromCalendar: true`, card A, no `share_sheet_card_switch`, no `New best`/`est. 1RM`/`record` text inside the sheet.
- S-35149a → test/session_summary_share_test.dart: renamed calendar-only (the `run(false, 's-110kg')` line removed), asserts card A, no record words, no `SegmentedButton`/`ToggleButtons`/`ChoiceChip`, dismisses.
- S-35241 (extra scenario) is weaker than its own name: see Finding 1.

## Check 3: production reading — no findings
Read in full: `lib/core/utils/share_card_new_best.dart`, `lib/widgets/share/session_new_best_card.dart`, `lib/widgets/share/session_share_sheet.dart`, and the added lines of `session_summary_screen.dart`.
- Hero pick: gain on stored values, `previousBest <= 0` skipped, e1RM-over-reps then earlier-index ties exactly as D-35203; a zero-gain entry can only be picked as the first candidate, and `computePRs` never emits one (strictly-greater guard), so no reachable "record that is not a record".
- Reps hero path calls no `formatWeight` — no `kg` possible in hero value/label/was-line (S-35209, S-35237 assert; S-35237 asserts no `kg` anywhere in the B card for its fixture).
- Tiles cap at three on every path (TIME/SETS/VOLUME, then CALORIES, then AVG HEART RATE, each guarded by `tiles.length < 3`).
- Double share impossible: `_busy` guards both the button (`onPressed: _busy ? null : _share`) and the switch (`onSelectionChanged: _busy ? null : …`); on failure `_busy` resets and the sheet stays open; on success it pops; the `!mounted` guard covers a dismiss during a pending share.
- The captured card is the one on show: one shared `_boundaryKey`, one card in the tree (`?:`), switch locked while busy.
- No overflow found: the card is a fixed 360 x 450 with FittedBoxes on hero value and tile values; the sheet is a `SingleChildScrollView`; S-35239 exercises 280 x 653 at scale 2.0.
- The session is untouched: the sheet writes nothing; `_openShareSheet` reads only.

## Check 4: input-reality — no findings
(a) The B content is built once at Share tap, exactly like card A's content; a wrist-summary landing or an Edit Session reload while the sheet is open leaves the shown card stale until reopened — same property card A has, acceptable, and the sheet itself is rebuilt fresh on every open.
(b) `_newBestRecords` is reassigned unconditionally in `_loadAsyncData`'s setState whenever `currentSession != null`, so a reload returning no records replaces the list with an empty one; the only path that keeps an old list (`currentSession == null`) cannot reach `_openShareSheet`, which returns early on a null session.
(c) A post-workout summary of a session a later finished session beat: `_isHistoricalView` is false but `computePRs` excludes only the current session id, so the later session's better mark kills the record — card A only, no switch. Proven by S-35234.
(d) Weighted bodyweight: `computePRs` skips the e1RM pass for any exercise with `bestReps > 0` (any bodyweight set) and emits a `reps` record instead (lib/core/services/session_summary_service.dart, the axis rule comments); the hero is therefore reps as D-35204 says. Proven on the real screen by S-35237 (extra-weight row present, hero `15` / `reps` / `was 12 reps`).
(e) `kg` in a reps hero's texts: impossible from the builder (no `formatWeight` call on the reps path); asserted by S-35209 and S-35237.

## Check 5: docs truth
Read: docs/session_summary.md `## Share` (intro/Done-bar paragraph and the whole bullet list), docs/widget_catalog/session_widgets.md (`SessionNewBestCard`, `SessionShareSheet`), docs/widget_catalog.md (index line).
- Every behavioural sentence ties to code read this run and to a test that exists with the cited name: S-35230..S-35240, S-35149a, S-35201..S-35214, S-35214a, S-35215, S-35220..S-35224, S-35241, plus the 351a S-35130/S-35132/S-35134/S-35140..S-35148 set unchanged.
- No stale claim found: the old "No record claim" bullet and the session_widgets "has no A/B switch" sentence are gone; remaining `readout card` wording describes card A correctly ("the readout card prints no record text — only the `New best` card carries a record", true of `SessionShareCard`/`buildShareCardContent` being untouched).
- Colour and layout claims in the catalog entry match the widget (`surface` background, `primary` badge/hero/tile values, `textDominant` title/name/footer, `textMuted` date/label/was/also, `divider` outlines; 360 x 450, `noScaling`, own `RepaintBoundary`).
- One claim not fully tied to a test: Finding 1 (the "last load" wording under S-35241).

## Docs delta
- docs/widget_catalog/session_widgets.md `SessionNewBestCard` entry + `SessionShareSheet` switch text -> applied
- docs/widget_catalog.md index line (`SessionNewBestCard`) -> applied
- docs/session_summary.md `## Share` rules + Done-bar paragraph -> applied
- (Phase 1 "Docs delta: none" -> correct, nothing owed)
- Doc edits the table does not name: none found.

## Assumption Log rulings
- (planner) D-35207 (B tiles ignore the modality's group) and D-35208 (B keeps A's header) derived from O-11, vetoable before Phase 1 — **ratify**: implemented as written (S-35213, S-35207), stated in both docs, no owner answer supersedes them.

## Scenario coverage
S-35201..S-35214 -> test/share_card_new_best_test.dart (one test per id)
S-35215, S-35214a -> test/share_card_new_best_test.dart (extras)
S-35220..S-35224 -> test/session_new_best_card_test.dart
S-35230..S-35245 (every listed id) -> test/session_summary_share_new_best_test.dart
S-35149a -> test/session_summary_share_test.dart
No MISSING rows.

## Open questions
- The `grep` file-tool intermittently dropped my output_mode/line-number parameters this run; every verification above was eventually completed by re-issuing the search or reading the file range directly, so no check was skipped.
- Byte-size ceilings for the edited docs (session_summary.md ≤ 48.5 KB etc.) were not measured this run (no permitted byte-count command); `test/docs_indexing_contract_test.dart` was green in the lead's suites per the brief facts.
