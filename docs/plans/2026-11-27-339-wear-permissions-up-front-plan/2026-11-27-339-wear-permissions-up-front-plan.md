# Plan 339 — The Wear watch asks for Health access up front and says when it is off, instead of interrupting the first workout (parity sweep 2, gap I)

Status: built 2026-11-28 (committed; owner check 57 open). Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Dart on the wrist plus one product call the owner already left open: the notifications prompt. The Wear prompts themselves are Android's.

## What the sweep found

Apple asks once, when the Start screen first shows (`ContentView.swift` 564: one HealthKit sheet for workouts, calories, distance and route) and then Location at the first distance exercise; a refused Health shows 'Health access is off. Turn it on in Health on your iPhone.' on Start (`WatchStartView.swift` 255, `WatchHealthAccess.swift` 22). Wear asks at the first workout's begin (`wear_sensor_source.dart` 187-200): heart rate, then physical activity (calories), then notifications, mid-flow, then location at the first distance exercise: up to four system prompts after the user has already tapped Start, and a refused heart rate is explained nowhere on Start. The notifications prompt exists only for the watch-face chip of plan 309; Apple has no counterpart, and keeping or removing it is an owner call left open since plan 309.

## What the user will see

A new Wear watch asks for heart rate and physical activity the first time the app opens (before any workout), the workout then starts without interruptions, and when heart rate access is off the Start screen says so and where to turn it on. The notifications prompt follows the owner's decision below.

## Goal and acceptance

The prompts move to launch and the missing line exists. Acceptance: S-33901..S-33914 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: the real prompt sequence (owner check 57).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33901 | At the first Start screen the shell asks heart rate then physical activity (one after the other, each only if not already decided), once per install; a refusal is remembered for the run by the source's latch (a new heart-rate one beside the calories and notifications ones); nothing is stored (D-33905). The workout's `begin` no longer asks them (it still checks and skips what is refused). | `wear_sensor_source.dart` 187-200, 77-96; `ContentView.swift` 564 |
| D-33902 | The Start screen shows `Health access is off. Turn it on in the watch's settings.` (Apple's sentence with the place changed: a Wear user turns it on in the watch's settings; owner chose this 2026-11-28) when heart rate access was refused; it hides when granted. The Apple wording lives in `WatchHealthAccessCopy`; the Dart copy mirrors it with the one platform word changed, and the sentence is pinned by a copy test. | `WatchStartView.swift` 255-256; `WatchHealthAccess.swift` 22 |
| D-33903 | Location stays at the first exercise with `distance` (Apple the same; plan 319). | `watch_sensor_recording.dart` 190-205 |
| D-33904 | Notifications: **owner confirmed 2026-11-28 (default kept)**. Keep it, asked with the first workout's begin as today (it exists only for the watch-face chip, and asking at launch would add a prompt with no workout to explain it). If the owner drops the chip, this prompt is removed with it. | plan 309; `wear_sensor_source.dart` 210-216 |
| D-33905 | **Deviation from the seed (D-33901 as first written): no stored preference.** Android's own prompt is the memory: it stops showing after a second "Don't allow", and the native question reads the permission live, so a launch simply asks again. A stored refusal would go stale when the user switches the permission on in the system settings (the line would stay and the workout would skip heart rate), and the wrist has no no-prompt status query without Kotlin. Observable difference from Apple: a user who refused once may see the prompt once more at a later launch, never more than Android allows and never mid-workout (the run's latch). Owner to confirm. | `WearSensorSource` latch; `WearApp._askHealthAccess` |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: the Dart shell with a fake `WatchSensorSource` counting permission questions; the existing Start-screen rigs. Plain `test()` and `testWidgets` with explicit pumps.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33901 | a first launch | heart rate and activity are asked once, in that order, before any session exists | they are asked at the first begin |
| S-33902 | a first workout after both were granted | no question is asked at begin (except notifications and a distance exercise's location) | begin asks again |
| S-33903 | heart rate refused at launch | the Start screen shows the Health-access line; after a restart the line still shows (the next launch asks again and is refused again) | no line exists |
| S-33904 | heart rate granted | no line | it guards the hidden half: passes before and after by design |
| S-33905 | the sentence | equals the pinned copy `Health access is off. Turn it on in the watch's settings.` | the copy does not exist |
| S-33906 | a refusal of activity only | calories are skipped, the workout and heart rate run, no Start line (Apple's line is for the workout-level refusal) | the two refusals are conflated |
| S-33907 | the real `WearSensorSource` over a mocked channel: heart rate answers `denied`, then the same source is asked again | the second call does not reach the channel and reads denied; a new source asks again and a `granted` answer reads granted; `unavailable` is not remembered | the refusal is not remembered, so the workout's begin and the recorder re-prompt after the launch's refusal |
| S-33908 | a launch that restores an ACTIVE session | the launch asks nothing of its own (heart rate is asked once, by the session's start) | the launch asks even though the workout's start asks |
| S-33909 | the heart-rate question never answers, then a source that throws | the Start screen is on screen while the question is open, and a throwing source leaves the app standing with no line | the launch awaits the question, or a failure escapes |
| S-33910 | `wear_app.dart` text | `_boot` starts `unawaited(_askHealthAccess());` before `await widget.transport.start();`, the method skips an active session and awaits `sensors.askHealthAccess()`, and the Start screen is handed `healthAccessOff` | no such wiring exists |
| S-33911 | the recorder's `askHealthAccess` with heart rate `denied`, and with activity throwing | activity is still asked after a heart-rate refusal (order heart, activity), the heart-rate answer is kept, and nothing throws | the questions are skipped after a refusal, or a failure escapes |
| S-33912 | heart rate refused, at the roomy size and under 260 dp | the line is reachable on the Start screen in both layouts | the compact list or the roomy list lacks the line |
| S-33913 | the heart-rate question answers `denied` only after the surface has been up for a while | the Health line appears by itself, with no other redraw | the shell does not redraw when the late answer arrives |
| S-33914 | the up-front question throws past the recorder's own guard | the app stays standing, no line, no exception | the launch lets the failure escape |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `lib/watch/sensors/wear_sensor_source.dart`, `lib/watch/sensors/watch_sensor_notice_copy.dart`, `lib/watch/start/watch_start_screen.dart`, `lib/watch/app/wear_app.dart`, the preferences store, new `test/wear_permissions_up_front_test.dart`; exact code in the brief | serial |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "first begin\|asks at the first\|right after the heart-rate one" docs | grep -v "docs/plans\|docs/history\|docs/releases"`, 2026-11-28): one live hit, in `docs/wear_os_app_calories.md` (MODIFIED row below). `docs/state_management/watch_sensors.md` line ~109 is the Apple wrist's own sentence and stays.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_calories.md` | MODIFIED | asks that question right after the heart-rate one and before it starts the exercise | the app asks it when it opens, so begin finds it decided | S-33901, S-33902 |
| `docs/wear_os_app_sensors.md` | ADDED | - | ## Health access is asked when the app opens (plan 339) | S-33901, S-33907, S-33908 |
| `docs/wear_os_app_start.md` | ADDED | - | ## The Health line (plan 339) | S-33903, S-33905 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_permissions_up_front_test.dart` | S-33901..S-33914 |
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 57. (owner) on a real Wear watch with a fresh install: the prompts | S-33901 (owner check) |

## Progress

- [x] P1 prompts, line, tests
- [x] P2 docs, review, full suite, commits
- [x] Owner decision: notifications prompt (2026-11-28: keep at first begin, not at launch)
- [ ] Owner check 57

## Assumption Log

- A-1: Android allows asking runtime permissions at any time while an Activity is in front; asking at launch changes only when the user sees them, not how many.
- A-2: The count cannot reach Apple's two (Android asks per permission); it drops to two before the first workout (heart rate, activity) plus location at the first distance exercise and, by default, notifications at the first begin.
- A-3: S-33901..S-33906 and D-33901..D-33904 are unused (grep 2026-11-27).
