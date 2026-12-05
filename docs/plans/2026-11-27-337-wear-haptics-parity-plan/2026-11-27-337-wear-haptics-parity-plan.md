# Plan 337 — The Wear wrist taps for the same events as the Apple wrist: a logged effort, Next, Finish, each kind of countdown ending, and a record (parity sweep 2, gap G)

Status: seeded 2026-11-27; built 2026-11-28 (Dart verified here; how the patterns feel is owner check 55). Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Dart on the wrist; the cue patterns are made of the haptics Flutter exposes. No wire change.

## What the sweep found

Apple's haptic player has distinct cues (`WatchLoggingView.swift` 36-90, `WatchTimerHaptics.swift` 76-93): a success tap when a set is logged (`playLogged`), a record tap instead of it for a personal best (never both), a Next tap on the rest screen (`playNext`), a Finish tap (`playFinished`), a different end-of-countdown feel per kind (round end, hold end, target reached) and a seven-tap click burst for the rest ping. Wear's player has one interface method (`play(milestone)`) and one buzz for every countdown (`screen:51-55` `HapticFeedback.mediumImpact()`), no tap when an effort is logged, none on Next, none on Finish, a single buzz for the rest ping, and it dedupes a milestone by the stored row rather than by the countdown (`watch_timer_haptics.dart` 57), so a pause or stop that writes a new row with the same start can announce twice. A food log has no success tap either (`watch_nutrition_screen.dart` 70; Apple `WatchNutritionView.swift` 332).

## What the user will see

The watch taps when you log an effort or a food, when you press Next or Finish, and a round, a hold and a target ending each feel different; a personal best taps differently from a normal log; the rest ping is a short burst. Nothing changes on screen.

## Goal and acceptance

The Dart haptic interface and its implementation carry Apple's cues. Acceptance: S-33701..S-33708 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: how each pattern feels (owner check 55).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33701 | The Dart `WatchHaptics` interface gains `playLogged`, `playPersonalRecord` (the existing record tap), `playNext`, `playFinished`, and `play(milestone)` keeps its shape with the milestone's kind choosing a cue (`roundEnd`, `holdEnd`, `targetReached` for rounds, holds and elapsed timers); a recording fake like Apple's `RecordingHaptics` records them. | `WatchTimerHaptics.swift` 76-93; `WatchLoggingModel.swift` 216-222; `watch_logging_screen.dart` 37-63 |
| D-33702 | The log cue rule: a record taps the record cue and a normal log the logged cue, never both; Start plays nothing (plan 330). | `WatchLoggingModel.swift` 216-222 |
| D-33703 | Patterns (Dart, from `HapticFeedback` calls with fixed spacing): logged = one heavy impact then one light after 80 ms; record = the existing vibrate then a heavy after 120 ms; Next = one selection click; Finish = two heavy impacts 100 ms apart; round end = three medium impacts 150 ms apart; hold end = two heavy impacts 200 ms apart; target reached = one long vibrate; rest ping = seven light impacts 100 ms apart (Apple's seven-tap burst, spacing 0.1 s). The mapping is the owner-reviewable table in the plan; a native `VibrationEffect` version is a later step if the group finds the feel too weak. | `WatchLoggingView.swift` 36-90; `watch_timer_haptics.dart` |
| D-33704 | The milestone key becomes `sessionId|kind|startedAt` (Apple's `countdownKey`), so a pause or stop that writes a new row for the same countdown is not announced twice, and the next round's countdown (new start) still is. | `WatchTimerHaptics.swift` 57-61; `watch_timer_haptics.dart` 57 |
| D-33705 | A food logged on the wrist plays the logged cue (Apple `.success`). | `WatchNutritionView.swift` 332; `watch_nutrition_screen.dart` 70 |
| D-33707 | Built shape (lead, 2026-11-28): the announced-countdown set lives on the engine (`WatchSessionEngine.announcedCountdownKeys`, Apple's `announcedCountdownKeys`), not per `WatchTimerHaptics` instance, so a rebuilt screen does not repeat a cue already given; `WatchTimerHaptics.cue(kind)` maps round/hold/elapsed to `WatchHapticCue`; the patterns are fired with offset `Timer`s (a widget test must pump the pattern out before it ends: four existing tests got one trailing pump). The Finish tap plays only for Finish, never for Discard. | `WatchTimerHaptics.swift` 40-72; `watch_logging_screen.dart` |
| D-33706 | The Next tap plays on the rest screen's Next button, the Finish tap when the Finish question is confirmed (`_end` in the menu). | `watch_rest_screen.dart` 115-119; `watch_menu_screen.dart` 100-119 |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: a `RecordingHaptics` fake implementing the interface; the existing screen test rigs (`wear_menu_screen_test.dart`, the rest and nutrition screens); `HapticFeedback` calls captured through the `flutter/platform` channel mock with timestamps from a fake async clock. Plain `test()` and `testWidgets` with explicit pumps.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33701 | a set logged normally; a set that beats the standing best | one logged cue; one record cue and no logged cue | the interface has no logged cue |
| S-33702 | the Next button on the rest screen; the Finish confirmed on the menu | one Next cue; one Finish cue | neither plays a tap |
| S-33703 | a round, a hold and an elapsed countdown each reaching zero | three different cues (round, hold, target) in the pattern table | every kind plays one mediumImpact |
| S-33704 | a countdown paused then stopped (a new row, the same start) and the next round's countdown | the first announced once; the next round's announced once more | the key is the row, so the first is announced twice |
| S-33705 | the rest ping due | a burst of seven light impacts 100 ms apart | a single buzz |
| S-33706 | a food logged on the wrist | one logged cue | a food log plays no tap on the wrist today |
| S-33707 | each pattern through the platform channel mock | the exact sequence and spacing of the table, nothing before the first call | the patterns do not exist |
| S-33709 | a source guard on the four screens' `haptics` defaults and the nutrition log order | each declares `this.haptics = const SystemWatchHaptics()`; `await _state.logSelected(); widget.haptics.playLogged();` in that order | a screen built without a shell would not tap |
| S-33708 | Start on a timed effort (after plan 330) | no cue | it guards the silent Start: passes before and after by design |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `lib/watch/logging/watch_timer_haptics.dart`, `watch_logging_screen.dart`, `watch_rest_screen.dart`, `watch_menu_screen.dart`, `lib/watch/nutrition/watch_nutrition_screen.dart`, new `test/wear_haptics_parity_test.dart`; exact code in the brief | serial |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "mediumImpact\|one buzz" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the keeper edits live hits (MODIFIED rows with exact Old markers added before the build).

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 55. (owner) on a real Wear watch: the taps | S-33701 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | test/wear_haptics_parity_test.dart | S-33701 |
| `docs/state_management/watch_surface_wrist_logging.md` | ADDED | - | ## The Wear wrist's taps (plan 337) | S-33707 |
| `docs/state_management/watch_surface_wrist_logging.md` | MODIFIED | (no haptic: a haptic is kept for a countdown's end) | (no haptic: Start is silent) | S-33708 |

## Progress

- [x] P1 interface, patterns, wiring (builder); tests (builder run)
- [ ] P2 docs, review, full suite, commits
- [ ] Owner check 55: a person with a watch names each tap as distinct from the others

## Assumption Log

- A-1: Apple's `WKHapticType` cues are named system effects; Wear has no equivalent set, so the patterns above are an approximation made from impacts. The group's verdict decides whether a native `VibrationEffect` step follows.
- A-2: The rest ping's burst replaces the single buzz of plan 61's Wear twin; plan 336 reuses the same burst through the native scheduler.
- A-3: S-33701..S-33708 and D-33701..D-33706 are unused (grep 2026-11-27).
