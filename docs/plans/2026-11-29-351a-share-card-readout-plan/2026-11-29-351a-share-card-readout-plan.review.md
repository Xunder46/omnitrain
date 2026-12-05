# Review: plan 351a · phases 1, 2, 3A, 3B · working tree vs claude_develop@2bfb5500
Verdict: APPROVE WITH FIXES
Counts: blocker 0 · major 1 · minor 2 · tests: not re-run — the lead's suites and 24-mutant pass stand (Phase 1 files 22; Phase 2 18 + summary 93; Phase 3A card 5 + legibility/UI/docs 62; screen 14; analyze 174 = baseline, 0 errors)
Diff vs Predicted Files: conforms (git-status: all 24 changed files are in the union; every predicted file touched; the two untracked plan dirs are the plan/review files themselves)

## Findings

1. [Major] test/session_summary_share_test.dart:650 (S-35143) — the plan's fixture is the
   post-workout summary and its Done expectation is "back to the first route plus the saved
   message"; the test pumps a calendar-opened summary and instead asserts "Done on a
   calendar-opened summary only pops the screen" with no saved message. The post-workout
   Done-after-Share flow (saved message + first route) is never asserted at screen level, so the
   invariant "Done after Share behaves exactly as Done without it" is only half-exercised.
   Failing input: share a just-finished post-workout session, tap Done. Fix: add the post-workout
   variant (pump without `openedFromCalendar`, tap Done, expect the saved message and the first
   route). Guard: a post-workout S-35143 test.
2. [Minor] test/session_summary_share_test.dart:611 (S-35142) — the written fixture is S-35123 (a)
   (one skipped set, one set with reps 0); the test seeds a session with zero exercises, i.e. (b).
   The screen-level disabled state for a session whose exercises carry no logged work is
   unexercised; (a) is covered only at builder level (S-35123 in test/share_card_content_test.dart).
   Fix: seed (a) in this test instead of an empty session.
3. [Minor] docs/session_summary.md:452 ("named `omnitrain-workout-<local date>.png`") and
   docs/widget_catalog/session_widgets.md:553 — neither says whose date: the file is named by the
   session's START date, so a session that crosses midnight is filed under the day it began.
   Behaviour is self-consistent (the summary's info header shows the same start date; D-35112
   states it), but the doc sentence is ambiguous. Fix: write "named from the session's start
   date, local" in one of the two places.

## Assumption Log rulings
- (planner) D-35104 free-training fallback, the rolling no-Time rule, the 4-row limit, the
  normal-size image text: RATIFY — owner accepted 2026-11-29, implemented as written and guarded
  (fallback: S-35119/S-35120/S-35121; rolling: S-35122, S-35151; 4-row limit: S-35124;
  no-scaling text: S-35132). Log is not empty.

## Input-reality
(a) Card built once at sheet open, stale if the wrist's summary lands while the sheet is open —
ACCEPTABLE. The button opens only when `_figuresReady` is true (`_hasLoadedOnce && !_isLoading`,
session_summary_screen.dart:291); a later wrist update redraws the summary behind the sheet but
the preview keeps tap-time figures, and reopening re-reads everything. No session write is
involved on either side.
(b) `_exerciseRows()` in every Done-bar build — ACCEPTABLE. It already runs once per build for the
EXERCISES card (session_summary_screen.dart:929 now delegates to the same method); the Done bar
adds a second in-memory pass per build (no I/O, no settings reads beyond the existing ones).
`_distanceTotals()` runs only when the sheet opens, not per build.
(c) Midnight-crossing sessions name the file by the start date — FINDING 3 above.
(d) 24-hour phones — CONFIRMED. The card's date line is `formatSummaryDateTime` (the summary's
own helper) fed `MediaQuery.alwaysUse24HourFormatOf(context)` from the summary
(session_summary_screen.dart:333-335); S-35128 pins both `6:05 PM` and `18:05`.
(e) Web build — CONFIRMED from the imports: `share_image_file_stub.dart` imports only
`dart:typed_data` and `share_plus` (no `dart:io`, no `path_provider`); the conditional import in
`share_image_gateway.dart:8` picks the io variant only when `dart.library.io`; the sheet, card,
content builder and summary_text import neither plugin nor `dart:io`. S-35109 enforces both
halves across `lib/`.

## Scenario coverage
S-35101..S-35106 -> test/omni_bottom_cta_side_action_test.dart, test/omni_utility_button_test.dart
  (fixtures and expectations as written; S-35101 pins geometry, radius, tooltip and taps)
S-35107..S-35109 -> test/share_image_gateway_test.dart (exact three values; false on throw;
  import guard over all of lib/ plus lib/widgets/share)
S-35110..S-35125, S-35128, S-35154 -> test/share_card_content_test.dart (fixtures as written,
  real formatters; S-35128 covers 12 h, 24 h and the null-title fallback)
S-35127, S-35130, S-35132..S-35134 -> test/session_share_card_test.dart
S-35131 -> test/palette_legibility_contract_test.dart Check 20 (dominant/muted/primary ≥ 4.5:1
  over surface, composited, every theme)
S-35126 -> covered through S-35149's fixture (5 × 100 ten days ago calendar-opened; 5 × 110 three
  days ago post-workout), test/session_summary_share_test.dart:970
S-35140, S-35144..S-35147, S-35148, S-35149, S-35150..S-35153 -> test/session_summary_share_test.dart
S-35141 -> loading half covered (gated `getSessionEnergy`); the "disabled again during the reload
  after Edit Session" half is NOT tested — known deviation the lead already holds (no existing
  test drives Edit Session; the guard is `_figuresReady = _hasLoadedOnce && !_isLoading`). Ruled
  accepted; not a new finding.
S-35142 -> present but on fixture (b), not (a) — FINDING 2.
S-35143 -> present but the Done half runs on the calendar path — FINDING 1.
S-35133 note: the plan's fixture says 7 exercises; the test builds the rendered 4-row worst case
  directly (the builder caps at 4, S-35124) — equivalent, conformance OK.

## Checks (brief items)
1. Diff/allowlist/ratchet/colours — conforms; allowlist diff empty; `handBuiltSheetRatchet = 16`
   (test/helpers/ui_standards_allowlist.dart:148); no `Color(0x`/`Colors.` in lib/widgets/share/.
2. Scenario conformance — see above; no scenario missing, two weaker than written (findings 1-2).
3. Production reading — no defect found. `_distanceTotals()` sums metres > 0 with the estimate
   flag from the same `entry.row?.valueSource` the DISTANCE card rows use
   (session_summary_screen.dart:311-330 vs 998-1040), so the tile matches the card; the HOLD TIME
   tile uses `metrics.effortDurationMs`, which is `summary.totalDrillDurationMs` for the isometric
   group (session_summary_service.dart:141); the sheet cannot double-share (`_busy` disables the
   button before the first await, S-35146); a capture failure is caught and becomes the retry
   message; the capture's `currentContext!` is inside the sheet's own try/catch; `_summary` is a
   late field reachable only after the first load, so `_openShareSheet` cannot touch it
   uninitialised; the file name is built from `startedAtMs` and S-35144 derives it, never a typed
   constant. Residue sweep re-run: no `_formatDuration(`/`_formatDateTime(`/`showModalBottomSheet`
   left in session_summary_screen.dart.
4. Input-reality — see the block above.
5. Docs truth — every behavioural sentence in the edited passages of docs/session_summary.md
   ("Share", "Heart rate"), docs/design_system.md (side action; the keeper's split of the
   at-most-one sentence matches the real two-line text), docs/widget_catalog/layout_and_inputs.md,
   docs/widget_catalog/session_widgets.md, docs/navigation_and_screens.md, docs/widget_catalog.md
   and docs/state_management/services_and_utils.md names a test I read this run; no claim left
   untied. The plan has no `## Docs delta` table, so no delta block is required.
