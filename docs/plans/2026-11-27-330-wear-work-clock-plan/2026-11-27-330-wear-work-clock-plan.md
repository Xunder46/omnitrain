# Plan 330 — The Wear wrist runs timed, held and round efforts with a clock: one Start button that turns into Log (parity sweep 2, gap A; index plus 330a the state and 330b the screen)

Status: 330a and 330b built, reviewed and committed 2026-11-27/28 (the screen half landed on top of the state half: the Start/Log button, the readout, the period line, Finish logging a running effort first); owner checks 44-46 on a real watch open. Seeded 2026-11-27. Base commit: `55ca621f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Owner direction 2026-11-27: "everything else should match between the two platforms". This is a user-visible change of how a Wear watch is used for cardio, holds and periods; the owner confirms the words at acceptance, they are Apple's.

## What the sweep found

Apple's wrist logs a timed (cardio), held (isometric) or round (sports and martial-arts period) effort with a clock: the one big button reads **Start**, the effort runs against a stored timer, and the same button then reads **Log** and saves exactly the window the clock ran (Apple plan 21, `docs/plans/2026-10-09-21-watch-timed-work-plan/`, later plans 23a, 34, 35, 60, 63, 201). The Wear wrist never got it: Apple plan 21 scoped itself to Swift on purpose ("the Dart Wear client is not changed"). So on Wear the button is always `Log` (`watch_logging_screen.dart:492`), a timed effort is logged as a dialled duration ending at the tap (`watch_logging_state.dart:1010-1020`), a round log starts the next countdown by itself (`:1051-1064`), and none of the clock members exist (`grep isTimedWork|isWorkRunning|startWork|primaryTitle|workReadout|periodLine lib/` is empty). The wire, the engine rules and the shared contracts are unchanged: the Dart engine already stores the `elapsed`, `hold` and `round` timers, the countdown haptic already fires, and the menu and pager already lock while a work timer runs, so the port is the logging state and screen. Two scout port maps cite every Swift member and every Wear line (`.work/crew/2026-11-27-330-scout-a/sheet-full.md` state, `.../scout-b/sheet-full.md` screen).

## What the user will see

On a Wear watch, for a run, a ride, a plank or a period: before the effort the screen shows a big `0:00` (a period shows its length) and one **Start** button; Start begins the clock (count-up for a run or a hold, countdown for a period); the button then reads **Log**; Log saves the window from Start to the tap (a period that ran past zero ends at zero) and returns to Start; a period header names the next period ("Period 2", "Interval 2", "Round 2"). No duration, distance or round steppers remain for these efforts (a hold keeps its Extra load row; a period shows its length row only before Start). Starting an effort ends a running rest. A set (reps and load) looks and works exactly as today. The phone starting or clearing a timer is reflected: a phone clock for this exercise shows as running, a phone clear returns the button to Start.

## Goal and acceptance

Acceptance: S-33001..S-33013 (330a) and S-33021..S-33028 (330b) green and each guard red without its change; every existing Wear logging test either still passes or is rewritten to the Start-then-Log flow with the same assertion strength (listed per file in the evidence; never loosened); `flutter analyze` at most 174 issues, 0 errors; Docs delta applied; the phone's own `EffortDefaults`, the wire and the schema untouched. Not provable here: how it feels on a real watch (owner checks 44-46 on the new parity-checks page).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33001 | Port Apple's work-clock members to `WatchLoggingState` (Dart idiom): `isTimedWork` (effort kind is not `set`), `workTimerKind` (`timed` to `elapsed`, `drill` to `hold`, `round` to `round`), `workTimer` (the newest stored timer of that kind that is not stopped, only while `canLog`; a timer that came from a phone message is hidden when it names another slot, a wrist-started one survives a jump), `isWorkRunning`, `workElapsedSeconds`, `workRemainingSeconds` (round only; the preset before Start), `startWork()` and `periodLine`. All derived from stored timer rows, never counted in memory, so a rebuilt state after a relaunch reads the same clock. | `WatchLoggingState.swift` 675-752, 703-713; `watch_logging_state.dart` 320, 511-518 |
| D-33002 | `log()` for a timed kind requires a running work timer (else it throws and stores nothing: "start the effort first, then log it"); the payload is the clock's window: `timed` start to log with `distanceMeters` only when the watch measured it inside that window and it is above 0; `drill` the same window plus `extraLoadKg` when dialled non-zero; `round` the existing countdown window (ending at the completion instant when it reached zero), `roundNumber` = next number, `pausedMs` as today. The work timer is stopped at the log instant, after the observation is stored. The dialled-duration path (`_windowPayload`) is removed. | `WatchLoggingState.swift` 1156-1218; `watch_logging_state.dart` 867-1020 |
| D-33003 | The wrist keeps its own row table per kind (Apple's `metricKeysByKind`): set `[reps, weight]`, timed `[distance]` shown only while measured, round `[roundDuration]` before Start only, drill `[extraWeight]` only. The phone's shared `EffortDefaults` is NOT changed (the phone session screen uses it). A round's length: the wrist's per-slot dialled value, else the slot's `roundDurationSecs` from the phone (never below 1 s), else the 3:00 preset; the row is dropped once Start runs. | `WatchLoggingState.swift` 290-341, 796-799; `lib/core/constants/effort_defaults.dart` |
| D-33004 | Follow-on timers: every logged effort starts a count-up rest with no length (a set, a timed entry, a hold, a period); the automatic next round countdown is removed; `startWork` ends a running rest at the Start instant (one clock read serves both), as Log already does. | `WatchLoggingState.swift` 1399-1406, 740-752; `watch_logging_state.dart` 1051-1064 |
| D-33005 | The engine gains a public `isTimerFromMessage(WatchTimerRecord)` (today the prefix test is private: `_timerPrefix`, `_senderWroteTimer`). No wire, schema, store or timer-kind change. A phone clear of a work kind stops the clock whoever started it and the state then offers Start (the engine clear exists). | `watch_session_engine.dart` 80, 1259-1260, 1319; `WatchSessionEngine.swift` 2604-2606 |
| D-33006 | 330b, the screen: the primary button reads `Start` while a timed kind has no running clock and `Log` otherwise (always `Log` for a set); Start is silent; one large monospaced readout (`m:ss`, `h:mm:ss` past an hour, `OmniDateUtils.formatClock`) replaces the value rows for the three kinds (a hold keeps its Extra load row beside it; a period shows its length row before Start); the header gains the period line for a round; the small "N left" line is hidden while the readout is up; both layouts (roomy and the compact one under 260 dp) carry the readout inside the round bezel. The crown handlers go with the rows that go. | `WatchLoggingView.swift` 187-260, 425-437; `watch_logging_screen.dart` 171-176, 248-256, 471-492 |
| D-33007 | 330b, the menu: Finish with a running effort clock logs that effort first, then finishes (Apple plan 201); `WatchMenuState` learns `hasRunningEffort` from the logging state the shell hands it (today `finish()` has no log-first step). Out of scope here: distinct countdown-end haptics and the Log, Next and Finish taps (parity plan "haptics"), the dimmed rest clock and wrist-down pings (parity plan "rest"). | `WatchMenu.swift` 254-285; `watch_menu_state.dart` 120-177 |
| D-33008 | Technical, stated not asked: the Start guard `isFocusAheadOfEngine` has no Dart twin because the Dart pager has no focus (`watch_pager_state.dart` 2-3, D-28703): the Dart `startWork` has no such guard and the plan records why. The F-CAP contract timeline carries `startWork` ops Swift replays; the Dart conformance test still reads only `preferences` and `answer`; a Dart replay of the whole timeline is a follow-up, listed in the Assumption Log. | `test/watch_capture_contract_conformance_test.dart` 248-256 |

## Input-reality checklist

- **Writers/units.** The clock is the engine's stored timer rows (UTC instants); the wrist is the writer for wrist-started clocks, the phone for message timers. Seconds on screen, milliseconds in the store; the period length in whole seconds, never below 1.
- **Lifecycle.** Killing and reopening the app keeps a running clock (derived from rows) and the button reads Log; Finish with a running clock logs it first (330b); a session ended elsewhere drops the clock (`canLog` false); the phone clearing the timer returns the button to Start.
- **Settings changing while open.** Units do not touch the clock; the phone's period length arriving mid-session changes only the next Start's length (the running one keeps its stored plan).
- **Time edges.** Log in the same millisecond as Start stores a zero-length window (the schema allows it); a period logged after zero ends at the completion instant; a clock running across midnight or a DST change is arithmetic on UTC instants; the 24-hour readout formats as `h:mm:ss`.
- **Load cost.** A readout redraw per second, which the existing 1 s ticker already does.
- **Wording.** `Start`, `Log`, `0:00`, `Period N`/`Interval N`/`Round N` (Apple's); the lock caption and notice stay `An effort is running`.
- **Slot competition.** Two clocks of one kind cannot exist on the wire (one timer per kind): a phone clock for another exercise is not this exercise's clock (hidden), and starting a wrist clock supersedes it as on Apple.

## Scenarios 330a (state; Apple's named tests are the spec, copy their fixtures)

Fixtures: the Dart wrist engine over `InMemoryWatchSessionStore` with the injected clock (as `test/watch_logging_surfaces_test.dart` builds it); slots `sx-run` (`time`, `distance`), `sx-plank` (`hold`, `time`), a `rounds` slot; times are UTC the same day. Plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33001 | `sx-run`: Start at 10:00:00, Log at 10:12:34 (Apple `testS1300`) | one `timed` observation, `startedAt` 10:00:00, `endedAt` 10:12:34, no `distanceMeters` with no GPS; the elapsed timer is stopped at 10:12:34; the schema validator accepts the event | the state has no clock and logs a dialled duration |
| S-33002 | Log with no Start on a timed, a hold and a round slot (`testS1301`) | each throws, nothing stored, nothing emitted | there is no guard |
| S-33003 | `sx-plank`: dial Extra load -10, Start, Log (`testS1302A`) | a `hold` event with the clock window and `extraLoadKg` -10, no `loadKg`; `fields` is only the Extra load row | the hold keeps a duration row and a dialled window |
| S-33004 | a round slot, preset 3:00: Start; Log early; a second period Log after zero; `periodLine` for sports, cardio and lifting modalities (`testS1303`, `testS1303` line, `testS1304`) | the countdown starts from the length; an early log ends at the tap; a late log ends at the completion instant; `roundNumber` is 1 then 2; no countdown starts by itself; the line reads `Period 2`, `Interval 2`, `Round 2` | there is no start and Log restarts a countdown |
| S-33005 | a set logged (rest running), then Start on a timed slot (`testS1305`, `testS3504`) | the rest ends at the Start instant and is reported once; every kind's Log starts a count-up rest with no length (`testS3502`, `testS3503A`, `testS3503B`, `testS3505`) | Start does not exist; rounds start a countdown, not a rest |
| S-33006 | a state rebuilt over the same engine and store after Start (`testS1306`, `testS1312`) | `isWorkRunning` true, `workElapsedSeconds` 180 after 3 minutes | nothing derives the clock |
| S-33007 | a phone `timer_state` for another slot; for no slot; a wrist clock then a jump to another exercise (`testS6004A-D`) | the other slot's phone clock is not this clock; a no-slot phone clock shows for the current slot; the wrist's clock survives the jump | no slot rule exists |
| S-33008 | the phone clears the elapsed, hold and round timers; a clear of another kind (`testS6331A-E`) | the clock stops even when the wrist started it; the state offers Start again; another kind's clear leaves it running | the state cannot offer Start |
| S-33009 | rows per kind before and while running (`testS3403`, `testS3404`, `testS3406`, `testS3408`) | set `[reps, weight]`; timed `[]` (distance only while measured); drill `[extraWeight]` labelled `Load`; round `[roundDuration]` before Start, `[]` while running; the phone's `EffortDefaults` unchanged | the Wear table is the phone's |
| S-33010 | a round slot with `roundDurationSecs` 240; a dialled override; a value of 0 (`testS3405`, `testS3407`) | Start counts down from 240 s; the dialled value wins for that slot only; the length never falls below 1 s | the slot's number is never read |
| S-33011 | Start on a slot names it on the wire; the rest after Log carries no slot (`testS6002A-C`) | `timer_state` carries `sessionExerciseId` for the three kinds and keeps the round's planned length; the rest's does not | `startWork` sends nothing |
| S-33012 | the old path (a source guard) | `_windowPayload`'s dialled duration and `_startFollowOnTimer`'s round case are gone; `effort_defaults.dart` is unchanged | the dials remain |
| S-33013 | a replay of Apple's pinned arms: an expired period announced once across rebuilt states (`testAnExpiredPeriodIsAnnouncedOnceAcrossRebuiltModels`) | the existing Dart haptic poll announces it once | it guards the haptic already built: passes before and after by design |

### Scenarios 330b (screen; `testWidgets` with explicit pumps at 227 and 192 dp, and the default 800x600 for the roomy layout)

Built in `test/wear_work_clock_screen_test.dart`; the existing screen tests that looked for `Log` on a timed or round slot were adapted with the same assertion strength (`wear_logging_layout_test`, `wear_logging_bezel_test`, `wear_sensor_notices_screen_test`, `wear_set_caption_screen_test`, `watch_logging_surfaces_test`), and `wear_menu_screen_test` gained the shell arm of S-33027.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33021 | a timed, a hold, a period and a set slot on the logging screen | the button reads Start then Log after a tap on the first three; a set always reads Log | the screen's button is the constant text Log |
| S-33022 | a run: tap Start, 12:34 later tap Log; a recording haptics fake | the stored elapsed clock runs, no effort and no haptic after Start; one timed effort and a stopped clock after Log; the button is Start again | the button only logs, so Start never starts the clock |
| S-33023 | a run, then a period with a 90 s slot length | 0:00 then 1:05 then 1:01:05 after an hour; the period reads 1:30 (readout and length row) then 1:10 after 20 s; a set shows no 0:00 | the screen draws no readout |
| S-33024 | the four kinds, rows counted by their plus icons | a run has none; a hold keeps one; a period has its length row only before Start; a set keeps two | the screen draws every field the state hands it with no readout above them |
| S-33025 | a period header before and after one logged period; a set with a phone round countdown | the header names Period 1 then Period 2; a running period has no left line; a set keeps its 1:00 left line | the header has no period line and always adds the countdown line |
| S-33026 | each of the three kinds, before and running, at 227 and 192 dp | no exception; readout, button and name inside the view, readout above the button | the readout does not exist, so the layout was never measured with it |
| S-33027 | the menu state over a run with its clock running; the shell with the Start tapped then End and Finish; a set; nothing logged | End logs the running effort first then completes; a set finishes with no extra effort; nothing to save still discards; a menu built without the surface never logs | the menu's Finish has no log-first step |
| S-33028 | the default 800x600 layout | the readout sits between header and button, a period shows its own line under the name, the readout is in tabular figures | the roomy branch has no readout and no period line |


Readers of the changed code (grep before each phase, list every file): the ten core files `test/watch_logging_surfaces_test.dart` (33), `watch_logging_timers_test.dart` (22), `watch_dialled_per_exercise_test.dart` (5), `watch_logging_stepping_test.dart` (17), `watch_logged_hold_stays_stopped_test.dart` (24), `wear_calories_test.dart` (41), `wear_heart_rate_per_effort_test.dart` (26), `wear_bodyweight_load_test.dart` (12), `wear_planned_set_values_test.dart` (17), `wear_alert_timing_log_state_test.dart` and `..._screen_test.dart` (6 each) and the peripheral timer, menu, pager and rest tests in the scout sheet (A, lists 1 and 2); `watch_metric_stepping.dart` (duration, round-duration and distance step cases stay for the shared stepping contract), `watch_timer_haptics.dart`, `watch_menu_state.dart`, `watch_pager_state.dart`. Grep `S-330`, `D-330`, `S-3302`, `S-3303` in `test`, `docs`, `watch`, `lib`, `packages`, `android`: empty on 2026-11-27.

Mutation pass by the lead (330a): `log` without the running-clock guard; the window taken from the dial; the clock not stopped at Log; the round window ending at the Log instant after zero; the distance measured over the session not the window; `workTimer` ignoring the slot rule (phone clock for another slot shown); a wrist clock hidden after a jump; Start not ending the rest, or ending it at a later instant; the round follow-on countdown kept; the rest not started after a timed log; the length floor removed; the slot's `roundDurationSecs` ignored; the phone's `EffortDefaults` edited; `isTimerFromMessage` inverted. (330b: Start/Log text swapped; Start playing a haptic; the readout shown for a set; the small "left" line kept; Finish not logging first.)

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| 330a P1 | `crew-builder-watch` | `lib/watch/logging/watch_logging_state.dart`, `lib/watch/session/watch_session_engine.dart` (`isTimerFromMessage`); exact code in the brief; no full suite | serial |
| 330a P2 | `crew-builder-watch` | new `test/wear_work_clock_test.dart` (S-33001..S-33013), a port of Apple's `WatchTimedWorkTests.swift` arms | after P1 |
| 330a P3-P5 | `crew-builder-watch` | the ten core test files above, three batches of at most four files (surfaces + dialled; timers + stepping + hold; calories + heart rate + bodyweight + planned sets + alert timing), each timed or round arm rewritten to Start then Log with the same assertion strength | serial |
| 330b P1 | `crew-builder-watch` | `lib/watch/logging/watch_logging_screen.dart`, `watch_menu_state.dart`, `watch_menu_screen.dart`, the shell hand-over in `lib/watch/app/wear_app.dart`; exact code in the brief | after 330a |
| 330b P2 | `crew-builder-watch` | new `test/wear_work_clock_screen_test.dart` (S-33021..S-33027) and the screen tests that pump a timed or round slot (`wear_logging_layout_test.dart`, `wear_screen_reader_labels_test.dart`, `wear_set_caption_screen_test.dart`, the alert-timing screen test) | after P1 |
| P3 | `crew-docs-keeper` | docs (below), plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "a timed slot its duration alone\|dialled duration\|documented divergence" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): one live hit, `docs/wear_os_app_verification.md` 150 (MODIFIED); the Apple QA scripts describe Apple and stay.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_verification.md` | MODIFIED | a timed slot its duration alone | a timed slot no rows until its clock is distance-measured | S-33009 |
| `docs/state_management/watch_surface_wrist_logging.md` | ADDED | - | The work clock on the Wear wrist (plan 330) | S-33001 |
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 44. (owner) on a real Wear watch: a run | S-33001 (owner check) |
| `docs/state_management/watch_surface_wrist_logging.md` | MODIFIED | The screen half of the plan | The screen half of the work clock (plan 330b, | S-33021 |
| `docs/wear_os_app_parity_checks.md` | MODIFIED | The next three checks need the plan 330b screen, which is not built yet | Checks 44 to 46 run on the plan 330b screen | S-33021 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | test/wear_work_clock_screen_test.dart | S-33026 |
| `docs/wear_os_app.md` | MODIFIED | `Log` is 40 dp tall (the large look: 56) and the | the one button (`Start`, then `Log`) is 40 dp tall (large: 56) and the | S-33026 |

A new page `docs/wear_os_app_parity_checks.md` carries owner checks 44 onwards for the whole parity series (this plan: 44 a run, 45 a plank, 46 a period); it is indexed in `docs/README.md` and `docs/wear_os_app.md` gets ONE pointer line under 150 bytes (52,223 of 52,428 bytes today: the keeper reports the byte size).

## Progress

- [x] 330a P1 state and engine
- [x] 330a P2 ported tests
- [x] 330a P3-P5 existing tests adapted
- [x] 330b P1 screen, menu, shell; P2 screen tests (lead wrote the new test file and adapted the five existing ones)
- [x] P3 docs, review, full suite, commits (330b review: APPROVE, 3 minors fixed)
- [ ] Owner checks 44-46

## Assumption Log

- A-1 (lead, 2026-11-27): the port follows Apple's CURRENT behaviour (plans 21, 23a, 34, 35, 60, 63, 201), not plan 21's first text: the round-length row before Start and the count-up rest after every effort were added later.
- A-2: Apple plan 21's decision to leave the Dart client dialled was a scope choice, not a product reason; the owner's direction (2026-11-27) is parity.
- A-3: the Dart replay of the F-CAP contract timeline (`startWork` ops) becomes possible after this plan and would be a strong parity test; not in this plan.
- A-4: scope guard (`pr-scope-guard`): 330a is about 150 production lines in two files plus a ported test file and ten adapted test files (the largest cost); 330b about 100 production lines in four files plus screen tests. Two PRs, each with serial builder runs of at most 8 items.
- A-5: S-33001..S-33013, S-33021..S-33027 and D-33001..D-33008 are unused (grep above, 2026-11-27).

- A-6 (lead, 2026-11-27): `test/wear_work_clock_test.dart` was written by the lead after the P2 builder run ended with nothing written (it read about 3,000 lines of Swift and hit the no-first-write limit); P3 ran as three parallel batch briefs (two live writers at most). The catalog's local copy of the effort-kind resolution (to avoid an import cycle) is pinned to the state's by twelve `S-33010` tests.
