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
