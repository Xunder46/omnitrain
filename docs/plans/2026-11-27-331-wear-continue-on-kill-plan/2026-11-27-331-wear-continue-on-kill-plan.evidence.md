# Plan 331 evidence — phase P2 (docs keeper, 2026-11-28)

Docs-only run; no test or command beyond reads and a scoped `git-diff --stat`.

- `docs/wear_os_app_parity_checks.md`: check 47 added between check 46 and
  check 48 (the kill on a real watch: one workout carries on, the chip and the
  calories keep counting from the real start, Health shows one workout; needs
  the Android build of the Kotlin change).
- `docs/wear_os_app_verification.md`: one bullet for
  `test/wear_continue_on_kill_test.dart` beside the platform-workout and native
  bullets, naming the scenario groups it covers (S-33101a/b/c, S-33102,
  S-33103, S-33104, S-33105a, S-33106, S-33107, S-33108).
- `docs/wear_os_app_sensors.md`: new section
  `## A workout survives the app being killed (plan 331)` after the watch-face
  chip section, in user words, citing the scenario ids and their test names in
  `test/wear_continue_on_kill_test.dart` and owner check 47; the launch
  sentence in the plan-300 paragraph rewritten (the wrist ends the stranded
  exercise only when the stored session is not active or the exercise cannot
  be continued; an active session adopts the same workout); the chip
  paragraph's stale "a service started again for a recovered workout restarts
  its stopwatch at zero" rewritten (an adopted workout's service seeds the
  stopwatch from the session's start instant, S-33106
  `the service seeds the chip stopwatch from the real start`).
- Verify with: `flutter test test/wear_continue_on_kill_test.dart`
  (the recovery rule, the channel call, the shell boot, the stored-session
  peek, the Kotlin and `_boot` source guards) and the pass counts the lead
  appends below; owner check 47 runs on a real watch.

## Lead's pass counts

(appended by the lead)

## Verification (observed 2026-11-28)

- `flutter test test/wear_continue_on_kill_test.dart` - 30 passed.
- Full suite: 10250 passed (4 skipped). `flutter analyze`: 174 issues, 0 errors (baseline 174).
- Mutation pass (lead): 22 mutants over the recovery rule, the adoption hand-over, the channel call, the stored-session peek, the boot wiring and the Kotlin source text; all killed after tests S-33103e and S-33105d were added (one equivalent: `end()` clearing the adopted id).
- Review (independent): CHANGES REQUESTED once (one Major, three Minor); the Major and the docs-table Minor applied, two Minors recorded as known limits (A-6).
- Not proven here: Health Services keeping the exercise alive across the process death, and the Kotlin compiling (no Android SDK on the Mac): owner check 47 and an Android build.
