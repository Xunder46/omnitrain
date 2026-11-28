# Plan 330 evidence (330a: the work-clock state)

Observed 2026-11-27 on the Mac; nothing here is inferred.

## Scope built

330a only: the state half. The screen half (330b) is not built.

- The logging state gained the work clock: `workTimer`, `isWorkRunning`, `workElapsedSeconds`, `workRemainingSeconds`,
  `startWork()`, `primaryTitle` (`Start` / `Log`), `workReadout`, `periodLine`, the per-kind metric table, the round-length
  chain (dial, then slot, then 3:00), the distance window from GPS samples inside the effort.
- A timed, hold or round `log()` before Start throws `StateError('start the effort first, then log it')`.
- The engine exposes `isTimerFromMessage` (slot rule for a phone-started clock).
- The catalog carries `roundDurationSecs` for round efforts only.

## Verification

| Check | Result |
|---|---|
| `flutter test test/wear_work_clock_test.dart test/watch_menu_state_test.dart test/docs_indexing_contract_test.dart` | +82, all passed |
| Full `flutter test` | +10085 ~4, all passed (4 skipped, as before) |
| `flutter analyze` | 174 issues, equal to the plan baseline, 0 errors |
| `plan-lint after` | clean (13 scenarios, 3 docs-delta rows) |

## Mutation pass (lead)

Script: `mutate_330a.py` (scratchpad). 19 mutants; 17 killed on the first pass, M16 and M19 survived and gained tests
(second Start is a no-op; a set has no clock), M11 is equivalent (the clamp is also applied by the dial). After the fixes
every non-equivalent mutant is killed.

## Review (independent)

CHANGES REQUESTED: 2 Major, 2 Minor. All four handled:

1. The catalog keeps a local copy of the effort-kind resolution: pinned to the state's by twelve `S-33010` cases.
2. Between 330a and 330b the unchanged screen only offers `Log`, so a timed effort cannot be logged from the watch: recorded
   in the plan Status and in the commit message; the two must be released together. Sets are unaffected.
3. Stale doc comment in `watch_menu_state.dart`: corrected.
4. `docs/wear_os_app.md` pointer to the parity checks 44-46: added.

## Owner-side

Parity checks 44-46 and 59 (`docs/wear_os_app_parity_checks.md`) need a real watch.

# 330b evidence (the screen)

Observed 2026-11-28 on the Mac.

- **Production:** `watch_logging_screen.dart` (button text from `primaryTitle`, silent Start, readout in both layouts, period line, hidden `left` line), `watch_menu_state.dart` (`logging`, `hasRunningEffort`, log-first in `finish()`), `wear_app.dart` (hands the logging state to the menu). Built by `crew-builder-watch` from exact text (4 min 38 s); it removed the unneeded `dart:ui` import (the analyzer flagged it).
- **Tests:** new `test/wear_work_clock_screen_test.dart` (39 tests, S-33021..S-33028, written by the lead) plus the shell arm S-33027 in `test/wear_menu_screen_test.dart`. Five existing screen tests (19 cases) that looked for `Log` on a timed or round slot were adapted with the same assertion strength: the layout test's worst-header pair now runs the started period with no rows (S-28204) and the not-started period with its one row (S-28204b).
- **Full suite** (before the last three small tests): +10123 ~4, all passed; analyze 174 (baseline), 0 errors. The new screen file alone afterwards: +39 passed.
- **Mutation pass (lead):** 16 mutants over the screen, menu state and shell. 13 killed first time; B07 (roomy period line), B08 (roomy readout) and B14 (tabular figures) survived and were killed by the S-33028 tests; B15 (log after the rating) and B16 (readout label) were added after the review and killed by new arms. None survive.
- **Review:** `...plan.review-b.md`: APPROVE, 0 blockers, 0 majors, 3 minors (an ambiguous Discard sentence in the doc, an untested readout label, an untested rating-plus-running-clock Finish): all three fixed.
- **Not proven here:** how it feels on a real watch (owner checks 44-46, `docs/wear_os_app_parity_checks.md`).
