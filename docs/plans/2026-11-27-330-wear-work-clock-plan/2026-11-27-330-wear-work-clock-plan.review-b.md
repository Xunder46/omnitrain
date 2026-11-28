# Review: plan 330b

Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 3
Diff vs Predicted Files: conforms, with two accounted deviations — `watch_menu_screen.dart` (plan 330b P1 named it) needed no edit: the confirm flow already routes through `WatchMenuState.finish()`, which carries the new log-first step; `test/day_key_repair_test.dart` is the owner's, ignored per the brief. Tests were not run: the brief forbids it; the stated counts stand (37 new screen tests and the adapted files green, analyze 174).

## Findings

1. [Minor] `docs/state_management/watch_surface_wrist_logging.md:180` — "a wrist Discard still cannot abandon a running clock" is ambiguous. The menu's Discard Session row (`watch_menu_state.dart:190-199`, deliberately "Not behind [isLocked]") DOES abandon a session with a clock running and loses the unlogged effort; the sentence is true only of `finish()`'s discard fallback (`watch_menu_state.dart:176-178`, where `hasWorkToSave` includes `isLocked`). A maintainer could read the sentence as the Discard button being blocked or saving. Fix: name `finish()` — e.g. "so `finish()` never takes its discard path while a clock runs".
2. [Minor] `lib/watch/logging/watch_logging_screen.dart:277-284` — the readout's `Semantics` label is the bare clock (`1:05`), and no test pins it: `test/wear_screen_reader_labels_test.dart` has no readout arm. It matches Apple's twin (`WatchLoggingView.swift:189-193` is a plain `Text`), so it is parity-faithful, but the repo's spoken-label standard (plan 323) is otherwise test-pinned; a refactor could drop the `Semantics` with no red test. Fix: one screen-reader arm asserting the readout node exists and excludes its child.
3. [Minor] `lib/watch/logging/watch_menu_state.dart:184-188` — the log-first step is never exercised with a wired rating state: every S-33027 arm (`test/wear_work_clock_screen_test.dart` group, `test/wear_menu_screen_test.dart`) has `rating: null`, so the sequence `log()` then `rating.end()` is untested and a mutant that logs after the rating would survive. The plan's S-33027 row does not ask for this arm, hence Minor. Fix: one state-level arm passing a rating fake.

## Answers to the brief's questions (analysis, no findings)

Q1 screen vs D-33006 / `WatchLoggingView.swift` 187-260, 425-437. Structure matches Apple: silent Start, readout above the rows in both branches (`watch_logging_screen.dart:209-210, 246-247`), the small `left` line dropped while the readout is up (`:293`), period line leading the compact merged line (`:302`) and on its own line in the roomy header (`:377`), button text from `primaryTitle` and disabled on `!canLog` like Apple's `.disabled(!model.state.canLog)`. Races:
- A Log tap while the phone clears the clock cannot throw: `_primary`'s branch read (`isAwaitingStart`) and `log()`'s `workTimer == null` guard run in one synchronous stretch with no awaits between, so no message can interleave; the tap either starts (clock already cleared) or logs (clock still there). The 'start the effort first' `StateError` is unreachable from a tap.
- The one reachable throw — `canLog` flipping false between the last build and the tap (session ended by the phone) — is pre-existing (`_log` and the `onPressed` guard are unchanged by this diff); Apple swallows it with `try?`, a divergence that predates 330b.
- Double tap on Start: the second tap sees `isWorkRunning` true (the store write resolves in microtasks before the next pointer event) and logs a zero-length window — blessed by the plan's time-edges, and Apple's unguarded `primaryAction` (`WatchLoggingModel.swift:173-180`) behaves the same.
- Text/action disagreement is bounded by one 1 s tick (label from the last build, action always reads fresh state), same as Apple.

Q2 menu state and shell. `finish()` (`watch_menu_state.dart:171-190`): a rating state gets the log first, then `rating.end()`; a Discard with a clock running is unreachable from `finish()` (`isLocked` ⇒ `hasWorkToSave`), while the explicit Discard row intentionally still abandons; a phone clock for another slot is hidden by the state's slot rule so `hasRunningEffort` is false and it is not logged, but `isLocked` still forces the save path, so the session is not discarded; no double log (the log stops the work timer at its instant, so a second `finish()` finds no running effort); `logging!.log()` is gated by `hasRunningEffort`, which implies `canLog` and a slot, and the gate and the guard are synchronous, so it cannot throw. The shell hands the surface's own instance (`wear_app.dart:147-164`, one `_logging` shared with the pager and rest screen). The confirm text ("This action will save and close the workout session.") stays accurate when the running effort is saved first.

Q3 layout. Overflow at 192/227 is bounded: the compact branch sits inside the `FittedBox` scale-down (`watch_logging_screen.dart:243-259`), the header lines keep their 112/144 constraints and ellipses, and S-33026 measures all twelve kind×state×size cells with real rects plus `takeException`. The roomy branch has no scale-down but S-33028 pins readout, period line and button at 800x600. The period line and readout cannot co-occur with the `left` line, so the worst header is name + merged line + readout + one row — measured (S-28204, S-28204b). Screen reader: reachable as a labelled node, bare label — see finding 2.

Q4 adapted tests, assertion strength. `watch_logging_surfaces_test.dart:916` ('Log'→'Start' for a not-started period), `wear_logging_bezel_test.dart:199-201` (per-kind button text), `wear_sensor_notices_screen_test.dart:122-124` (finder re-pointed, same position guard): equal strength. `wear_logging_layout_test.dart`: S-28204 now runs the started period with no rows and adds no-`left` and readout-present assertions (stronger); S-28204b runs the not-started period with its one length row and keeps both geometry bounds (label below the merged line, step button above the Start button). `wear_set_caption_screen_test.dart:202-207`: one equality became three assertions, and `'1  ·  130 bpm'` distinguishes period-first from the old countdown-first line ('left' does not end in '1'). `wear_menu_screen_test.dart:385-426`: a real shell arm through the confirm dialog, red without the change. No new test that cannot fail was found; S-33028's three tests each fail if the roomy readout, the roomy period line or the tabular figures are missing. `wear_screen_reader_labels_test.dart` pumps sets only and `wear_alert_timing_log_screen_test.dart` starts only a rest timer, so neither needed the adaptation the plan's P2 conservatively listed.

Q5 docs. Every Docs delta row is applied: `watch_surface_wrist_logging.md:118` (ADDED) and `:173` (MODIFIED), `wear_os_app_parity_checks.md` preamble and check 44, `wear_os_app_verification.md:151` (the stale-term row was applied in the 330a commit, outside this diff) and `:293-301` (ADDED), `wear_os_app.md:262`. Quoted ids exist: `S-28202 <kind> at <size> dp: Log and Menu are on screen` (`wear_logging_layout_test.dart:293`), S-28204/S-28204b (same file), `test/wear_work_clock_screen_test.dart`, the S-33027 shell arm. Heights verified: `watch_controls.dart:22` (40), `omni_theme.dart:551` (56). Check 44's sentences match the code (Start silent, Log saves the window, Start ends a rest). Not checked: the byte size of `wear_os_app.md` (no measuring tool) — the plan's 52,223 plus the +24-byte edit arithmetic puts it inside the 52,428 budget.

## Assumption Log rulings

A-1..A-5 were ruled at the 330a review; unchanged. A-6 (the lead wrote `wear_work_clock_test.dart` after the P2 builder wrote nothing): ratified for 330a's file; the same pattern recurred for 330b's screen tests and the brief states it — ratified, the file exists and its 37 tests are enumerated against the scenario table above.

## Scenario coverage

S-33021 → wear_work_clock_screen_test.dart · S-33021 group (4 arms) — covered
S-33022 → wear_work_clock_screen_test.dart · S-33022 group (3 arms) — covered
S-33023 → wear_work_clock_screen_test.dart · S-33023 group (3 arms) — covered
S-33024 → wear_work_clock_screen_test.dart · S-33024 group (4 arms) — covered
S-33025 → wear_work_clock_screen_test.dart · S-33025 group (4 arms) — covered
S-33026 → wear_work_clock_screen_test.dart · S-33026 group (12 cells) — covered
S-33027 → wear_work_clock_screen_test.dart · S-33027 group (4 arms) + wear_menu_screen_test.dart · S-33027 shell arm — covered (rating combination missing: finding 3)
S-33028 → wear_work_clock_screen_test.dart · S-33028 group (3 arms) — covered
