# Review: plan 337

Verdict: CHANGES REQUESTED

Diff: working tree vs `58252a0f`, scoped `lib test docs` (gateway `git-diff --stat`, 18 files, +1263/−19). Conforms to the plan's footprint: the five P1 lib files, `watch_session_engine.dart` (named by D-33707), the new `test/wear_haptics_parity_test.dart`, the four trailing-pump edits and the three-counter additions to the four fakes, the four Docs-delta rows, the plan's own status/progress and the intent-to-add evidence file. `test/day_key_repair_test.dart` ignored per brief. Nothing outside.

Counts: blocker 1 · major 0 · minor 0 · tests: not run per brief (brief states the targeted and full suites pass and the lead's 27-mutant pass killed every mutant — not checked this run).

## Findings

1. [Blocker] `docs/wear_os_app_parity_checks.md:24` — check 55 says "Log a set, log a food, … each is a different tap", but a food log plays the *same* cue as a normal set log: `watch_nutrition_screen.dart:80` calls `playLogged()`, the identical heavy@0/light@80 pattern `watch_logging_screen.dart:255` plays for a set (D-33705; Apple does the same — `WatchNutritionView.swift:310` `.success` = `WristHaptics.playLogged`'s `.success`, `WatchLoggingView.swift:73`). A person running the owner check logs a set then a food, cannot tell them apart, and reads the check as failed. Fix: one reword — "a food plays the set log's tap (Apple's does too)" — or drop "log a food" from the "each is a different tap" list. Guard: none needed (doc-only); the sentences' test citations stand.

## The five questions, checked

1. **When each cue plays** — matches Apple everywhere cited. Record vs logged never both (`watch_logging_screen.dart:245-253`, if/else; Apple `WatchLoggingModel.swift:210-222`); a refused log plays nothing (`WatchLoggingState.log` throws `StateError` before the cue; Apple `try?`-nil — equivalent); Start silent (`_primary`'s `startWork` path taps nothing, `watch_logging_screen.dart:262-267`); Next plays after `leaveRest` lands (`watch_rest_screen.dart:111-113` = Apple `WatchRestView.swift:148-152` order); Finish only when `finish` (`watch_menu_screen.dart:127-132`), Discard and Cancel silent — both menu paths read. A food log is the one cue a user cannot distinguish from a set log — by design, as on Apple (finding 1 rewords the check that overstates it). No missed wrist path: the only `state.log(` is the logging screen (the pager hosts it), the only `logSelected(` the nutrition screen; `watch_session_debug_surface.dart:252` `_finish` and `live_session_mirror_debug_main.dart:405` are QA tools with no Apple counterpart — clear.
2. **`_play`'s offset Timers** — never cancelled, and that is safe: a tap's effect is a static `HapticFeedback` call capturing nothing, so a tap after dispose or after the session ends cannot throw and touches no engine state; the longest pattern is 600 ms (rest ping) and the countdown cues ≤ 300 ms, so only the tail of a cue is felt after a screen change — Apple plays its cues the same fire-and-forget way (`DispatchQueue.asyncAfter`). A rest ping cannot land inside the previous burst: the interval is whole seconds ≥ 1 (`restPingSeconds`, 0 = Off) and the burst is 600 ms. The only cost of a pending timer is a widget test that must pump it out — which the four trailing pumps do.
3. **`countdownKey`** — `watch_records.dart:474-535`: `pauseTimer`/`resumeTimer`/`stopTimer` build each new row with `_timerRowFrom(timer, …)`, which carries `startedAt` unchanged, so the paused/stopped row of one countdown shares the start; a new round calls `startTimer` at a new clock instant. The key is therefore equal for the same-start rows and different for the next round — asserted in `S-33704 the countdown key` (new `recordId`, equal `startedAt`, next round announces). The set lives on the engine, in memory only, never cleared; growth is one short string per announced countdown (bytes per round, same as Apple's `announcedCountdownKeys`) — not a leak worth code. Readers of `poll`: `watch_logging_screen.dart:224-226` (`noteCountdownAlert` then `play`) — `noteCountdownAlert` only logs the milestone's lateness and dedupes nothing itself; the change removes the duplicate second `countdown_alert` line a same-start row used to produce, which is the bug D-33704 fixes; no reader depended on the duplicate. Relaunch replay for an expiry noticed after a process death is pre-existing designed behaviour (file header, "the first poll after the instant fires once"), unchanged by this diff.
4. **Tests** — `test/wear_haptics_parity_test.dart` (967 lines) is at the strength the scenarios ask: S-33707 asserts exact `(method, type, offset)` tuples through the platform-channel mock with a fake-clock recorder (nothing before the first call, nothing after the last), S-33704 asserts recordId/start identity and the rebuilt-`WatchTimerHaptics` case, S-33709 source-scans the four defaults and the nutrition order, S-33702 covers Cancel, the Discard row and a nothing-logged Discard. No test found that cannot fail. The four trailing pumps (`watch_logging_surfaces_test.dart` ×2, `wear_alert_timing_log_screen_test.dart`, `watch_nutrition_quick_log_test.dart`) are necessary — a cue's pending timers would otherwise fail the `testWidgets` — and the three-counter additions to the four fakes are forced by the grown interface; all five Dart implementers of `WatchHaptics` got them (grep), none missed.
5. **Docs** — the `## Docs delta` block below. The new wrist-logging section's every quoted group name exists in the parity test (read, not assumed), and its claims are true to the code: it does not repeat check 55's overstatement. The work-clock sentence marker matches exactly. No live doc (outside `docs/plans`, the sweep's own exclusion) still says a Wear countdown plays one medium impact or the rest ping one buzz — the only "medium impact" left is verification.md:328's correct "an unknown kind one medium impact".

## Docs delta

- `docs/wear_os_app_parity_checks.md` ADDED check 55 -> applied (wording wrong: finding 1)
- `docs/wear_os_app_verification.md` ADDED `test/wear_haptics_parity_test.dart` entry -> applied
- `docs/state_management/watch_surface_wrist_logging.md` ADDED `## The Wear wrist's taps (plan 337)` -> applied
- `docs/state_management/watch_surface_wrist_logging.md` MODIFIED Start-sentence -> applied, marker matches
- Doc edits the table does not name: none — the doc diff is exactly those files plus the plan's own status/ledger rows.

## Assumption Log rulings

- A-1 (patterns are approximations of `WKHapticType`; native `VibrationEffect` deferred to owner check 55's verdict) — RATIFY: Wear has no named system effects; the patterns are the owner-reviewable table D-33703.
- A-2 (the burst replaces plan 61's single Wear buzz; plan 336 reuses it through the native scheduler) — RATIFY for this diff (burst built and tested); the plan-336 reuse claim not checked this run.
- A-3 (S-33701..S-33708, D-33701..D-33706 unused at seed) — RATIFY as a seed-time note, now superseded: the IDs are used by the plan and the code.

## Scenario coverage

S-33701 -> `test/wear_haptics_parity_test.dart` · `S-33701 the log cue rule` (3 tests)
S-33702 -> `S-33702 which taps play` (5 tests)
S-33703 -> `S-33703 round, hold and elapsed ends play three different patterns, each its own` + `S-33703 an unknown kind plays one medium impact`
S-33704 -> `S-33704 the countdown key` (2 tests)
S-33705 -> `S-33705 the rest ping is seven light taps 100 ms apart`
S-33706 -> `S-33706 the nutrition log cue` (2 tests)
S-33707 -> the seven per-pattern tests in `S-33703, S-33705 and S-33707 the platform patterns`
S-33708 -> `S-33708 Start is silent` (guard by design, as the plan states)
S-33709 -> `S-33709 the shell defaults` (2 tests)
None MISSING.

## Resolution (lead, 2026-11-28)

Finding 1 applied: check 55 no longer lists a food log among the taps that differ, and says it plays the same tap as a set log, as on the Apple watch. Re-verified: full suite 10275 passed (4 skipped), `flutter analyze` 174 issues (baseline). One more existing test (`test/wear_logging_layout_test.dart` S-28206) needed the trailing pump, found by the full run and fixed.
