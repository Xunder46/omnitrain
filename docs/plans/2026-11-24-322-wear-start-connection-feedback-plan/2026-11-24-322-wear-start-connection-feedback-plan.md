# Plan 322 — The Wear Start screen says whether the phone is connected, shows a sync in progress or unanswered, and says how many entries wait for the phone (series 310-314 follow-up, audit item 7)

Status: built, reviewed and committed 2026-11-25 (seeded 2026-11-24), three units built serially (322a connection line, 322b sync in progress, 322c entries waiting); one plan, one docs pass at the end. Base commit: `dfb2c412`. Analyze baseline: 174 issues, 0 errors (re-measure before each unit). Owner default taken 2026-11-24 ("ok let's continue", after item 6): copy the Apple wrist's rules and words (plans 51d, 55, 60 and the Apple status line), no wire change.

## What the audit found

The Apple Start screen tells the user about the phone link: one status line (`Phone connected` / `Phone not reachable`, said only once the radio has answered), a `Syncing…` row in place of the Sync button while a sync waits for the phone's replies (plan 55: over when the routines have arrived and replies went quiet for 2 s, or at a 20 s cap), a line `No answer from your phone. Open OmniTrain on it and try again.` when a manual Sync ran its whole window with no reply (plan 60), and `N entries waiting for your phone` when logged entries are unacknowledged and the phone is out of reach, or the oldest has waited 90 s (plan 51d). The Wear Start screen has none: one `Sync` button that gives no feedback (`watch_start_screen.dart`), `SearchOnPhoneHint` only when `paths.phoneReachable` is true. Three facts shape the build. (1) Wear reachability is a `bool` (`wear_watch_transport.dart` 72, 98) that starts false, so "the radio has not answered yet" and "unreachable" read the same, and the line would lie on every launch. (2) The idle Start surface does not tick (plan 281: `WearAppState.isTicking` is false with no active session, a test reads it) and the transport's reachability events (`_onEvent`) notify nobody, so nothing would redraw the screen when the phone goes away or a sync window ends. (3) The wrist already owes the data: `WatchSessionEngine.pendingObservations()` and `confirmedAt` carry the unacknowledged entries, and `WatchSyncOrchestrator.receive` sees every reply type.

## Goal and acceptance

On a real Wear watch the Start screen shows, in the same words as the Apple wrist: `Phone connected` or `Phone not reachable` once the platform has answered (nothing before); `Syncing…` with a small progress mark instead of the Sync button while a sync waits for replies, then the button again; `No answer from your phone. Open OmniTrain on it and try again.` after a manual Sync that got no reply of any kind, gone as soon as any reply arrives; and `N entries waiting for your phone` (`1 entry waiting for your phone`) under the Apple rule. The idle Start surface still runs no once-a-second ticker.

Acceptance: S-32201..S-32209 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new red in the watch/wear reader set; Docs delta applied. Not provable here: owner check 39 (a real watch and a phone).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32201 | New `lib/watch/start/watch_phone_status.dart`: `enum WatchPhoneReachability { unknown, reachable, unreachable }`, `WatchPhoneStatus(reachability)` with `String? get sentence` (null for unknown) and the copy class `WatchStartConnectionCopy` holding `connectedLabel = 'Phone connected'`, `unreachableLabel = 'Phone not reachable'`, `syncingLabel = 'Syncing…'`, `syncNoAnswerLabel = 'No answer from your phone. Open OmniTrain on it and try again.'`, and `waiting(int count)`. Words identical to Apple. | `watch/watchos/Sources/WatchSessionEngine/WatchStartPaths.swift` 40-140; `WatchSyncNotice.swift` |
| D-32202 | `WearWatchTransport` gains `WatchPhoneReachability get reachability`: `unknown` until the first successful `refreshReachability` or the first `WatchLinkReachability` / `WatchLinkStateChanged` event; then `reachable`/`unreachable` from `_reachable`. A failed `status()` read leaves it unknown. `isPhoneReachable` is unchanged. A public `VoidCallback? onReachabilityChanged` is called when the reachability (known flag or value) changes, never for a repeat of the same answer. | `wear_watch_transport.dart` 72, 98, 135-155 |
| D-32203 | No idle ticker (plan 281). The shell redraws the Start surface from events: `onReachabilityChanged`, a frame arrival (`_onFrame`), a Sync request, and one-shot timers for the next deadline (D-32206, D-32207). `isTicking` stays false on an idle Start. | `wear_app.dart` 171-190, 262-275, 285-290 |
| D-32204 | `WatchStartScreen` takes four new optional parameters, all default to today's behaviour: `WatchPhoneStatus? phoneStatus`, `bool isSyncing = false`, `String? phoneProblem`, `String? syncNotice`. While `isSyncing`, a row with a small `CircularProgressIndicator` and `Syncing…` (one `Semantics` label `Syncing`, children excluded) replaces the Sync button; otherwise the button as today. The status line, the problem line and the notice line are `bodySmall` centred text items at the END of the scrolling list (both layouts), above `SearchOnPhoneHint`: the pinned buttons of the roomy layout do not grow. | `watch_start_screen.dart` 126-255; `WatchStartView.swift` 215-255 |
| D-32205 | New `lib/watch/start/watch_sync_progress.dart`: a Dart port of `WatchSyncProgress` and `WatchSyncProgressCopy` with the same numbers (quiet 2 s, cap 20 s, the same seven reply types), the same `begin`/`noteArrival`/`isActive`/`endedWithoutAnswer` rules, an injected clock. `WatchSyncOrchestrator` owns one (`progress`): `sync()` calls `begin()`, `catchUp` calls it when it will run (reachable), and `receive()` notes the envelope's type in a `finally`, so a throwing handler cannot skip it. | `WatchSyncProgress.swift`; `watch_sync_orchestrator.dart` 88-127, 160 |
| D-32206 | Shell: `_requestSync` sets a manual-pending flag; while `progress.isActive` the shell holds one repeating 500 ms `Timer` (cancelled when the sync ends and in `dispose`), which sets `isSyncing` and, at the end of a manual sync, `syncNoAnswer = progress.endedWithoutAnswer`. A frame whose type is a reply type clears `syncNoAnswer`. `phoneProblem` is `syncNoAnswerLabel` while `syncNoAnswer`. The 500 ms timer runs only while a sync is active (at most 20 s), so the idle surface still runs none. | `ContentView.swift` 108-146, 420-455 |
| D-32207 | New `lib/watch/start/watch_sync_notice.dart`: `String? deriveSyncNotice({required List<WatchObservationRecord> pending, required WatchPhoneReachability reachability, required DateTime now})`, the Apple rule: rest windows (`WatchObservationKind.rest`) neither count nor age; nothing pending is null; `unreachable` says `waiting(count)` at once; otherwise (unknown or reachable) only when the oldest `recordedAt` is at least 90 s old. `WatchSessionEngine` gains `List<WatchObservationRecord> get unconfirmedObservations` (rows with `confirmedAt == null`, in storage order). The shell computes the line at build and schedules ONE one-shot timer for the instant the oldest pending entry reaches 90 s when the line is not yet showing, re-scheduled on a frame arrival, a reachability change, a Sync and a session start or end. | `WatchSyncNotice.swift`; `watch_session_engine.dart` 2098-2110 |
| D-32208 | Technical, stated not asked: the Apple menu screen's notice (`WatchMenuView.syncNotice`) and `linkUnavailableLabel` (the link cannot start) are NOT built here (candidates for a follow-up); no wire, Kotlin, storage or permission change. | `WatchMenuView.swift` 120; `ContentView.swift` 138-143 |

## Input-reality checklist

- **Writers/units.** Reachability: the transport (one writer per event). Progress: the orchestrator. Notice: derived at build from the engine. Units: seconds for the windows (2, 20, 90), a 500 ms poll while a sync runs.
- **Lifecycle.** The transport starts after the first frame can arrive: unknown until answered, so a cold start says nothing. Backgrounding the app mid-sync: the 500 ms timer may not fire; on `resumed` the shell's existing hook redraws and re-reads `progress` (the window is derived from the clock, never counted). The shell's `dispose` cancels both timers.
- **Settings changing while open.** None read. The phone going away or coming back mid-screen changes the line through `onReachabilityChanged`.
- **Time edges.** A sync begun while one runs continues it (Swift rule). An arrival after the window closed does not revive it. A clock that jumps back makes `isActive` true until the cap measured from `beganAt`: the same as Apple, accepted.
- **Load cost.** One 500 ms timer for at most 20 s per sync, one one-shot per pending-entry deadline, `unconfirmedObservations` a linear pass over the stored rows at a Start build.
- **Wording.** The Apple words verbatim (D-32201); no "iPhone".
- **Slot competition.** The new lines join the scrolling list; the pinned Sync/Log food/Diagnostics buttons of the roomy layout do not grow (D-32204). Measure with a probe at 192, 227 and 300 dp before the brief (rule o).

## Scenarios

Fixtures: a state with `Alpha Press` (`sx-a`, capabilities `['reps','sets','load']`); a fake `WatchLink` as `test/wear_diagnostics_shell_test.dart` builds it (method channel `status`, event stream); a moving clock for the orchestrator and progress; `test/wear_start_screen_compact_test.dart` `_Paths` for screen tests. State tests are plain `test()`; screen and shell tests are `testWidgets` with explicit pumps (the shell owns timers: no `pumpAndSettle`, no real `Future.delayed`).

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32201 | a transport with a fake link: before any answer; after `refreshReachability` with `reachable: false`, then `true`; a `status()` that throws; a `WatchLinkReachability` event flipping the value, and the same value again; a callback counter | `reachability` is `unknown`, then `unreachable`, then `reachable`; the throwing read leaves a fresh transport `unknown`; the callback runs once per change and not for the repeat | the transport only has a bool starting false |
| S-32202 | `WatchPhoneStatus` for each state; `WatchStartScreen` with each status at 300 and 192 dp | sentence null / `Phone connected` / `Phone not reachable`; exactly one of the two lines on screen (none for unknown); no overflow, line reachable by scrolling at 192 dp | the screen has no status parameter |
| S-32203 | the port's arithmetic (cases of `WatchSyncProgressTests.swift`): begin; routines then 2 s quiet; the 20 s cap with no arrival; a second begin while active; an arrival after the end; a non-reply type; `endedWithoutAnswer` after the cap with no routines and not after routines | active, inactive at 2 s quiet after routines, inactive at 20 s, window not restarted, not revived, ignored, true only for the unanswered case | the port does not exist |
| S-32204 | a `WatchSyncOrchestrator` with an injected clock: `sync()`; `receive` of a `routines_down` and of an envelope whose handler throws (read `test/watch_sync_orchestrator_test.dart` or the nearest for a throwing fixture); `catchUp(reachable: true)` and `(reachable: false)` | `progress` active after `sync`; the arrival noted for both the applied and the throwing frame; `catchUp` begins only when reachable | the orchestrator never touches a progress |
| S-32205 | `WatchStartScreen` with `isSyncing: true`; `false`; `phoneProblem: syncNoAnswerLabel`; all three extra lines present at 192 dp | `Syncing…` shown and the `Sync` button absent / the button back; the problem text shown; no overflow and each line reachable by scrolling | the parameters do not exist |
| S-32206 | the shell (`WearApp` with a fake link and an orchestrator with an injected clock the test moves; timers advanced by `tester.pump(duration)`): tap Sync, no reply, pump 20 s; a second run: a `routines_down` reply, then pump 2 s; a third: after the no-answer line, a `preferences_down` frame arrives | the first shows the row, then at 20 s the row is gone and `No answer…` is shown; the second shows the row until the quiet window ends and never shows `No answer…`; the third clears the line | the shell holds no progress or timer |
| S-32207 | `deriveSyncNotice` (cases of `WatchSyncNoticeTests.swift`): nothing pending; one entry and `unreachable`; two entries and `unreachable`; reachable with the oldest 89 s and 90 s old; unknown with 90 s; only rest windows | null; `1 entry waiting for your phone`; `2 entries waiting for your phone`; null at 89 s, the line at 90 s; line at 90 s; null | the function does not exist |
| S-32208 | the shell: a set logged (pending), session ended so Start shows, phone unreachable; then reachable with a receipt applied; then reachable with 89 s and 91 s (the test's clock moved, timers pumped) | `1 entry waiting for your phone` at once; gone after the receipt; no line at 89 s, the line after the one-shot fires at 90 s | the shell computes no notice and schedules no deadline |
| S-32209 | the same shell after each of the above settles | `isTicking` is false and no periodic timer is pending on the idle Start surface | a once-a-second idle ticker (the plan 281 guard) |

Readers of the changed code: `test/wear_start_screen_compact_test.dart`, `test/wear_modality_start_screen_test.dart`, `test/wear_planned_start_screen_test.dart`, `test/wear_exercise_groups_screen_test.dart`, `test/watch_session_start_test.dart`, `test/watch_nutrition_quick_log_test.dart` (build `WatchStartScreen`; the new parameters are optional), `test/wear_diagnostics_shell_test.dart` and the shell tests that count `reachability` log lines (`_trackReachability` is unchanged), `test/wear_*_transport_test.dart` (grep `isPhoneReachable` and `refreshReachability` in `test/` before each unit), the orchestrator tests (grep `WatchSyncOrchestrator(` in `test/`), and any test that asserts `isTicking` (plan 281). Grep `S-3220` in `test`, `docs`, `watch`, `lib` before numbering: empty on 2026-11-24 (the older `S-322` of the finish tests is a different id).

Mutation pass by the lead, per unit: the tri-state (unknown reads as unreachable), the callback fired for a repeat, the two sentences swapped, the spinner replacing nothing, each progress number (2, 20) and each rule, the begin-in-catchUp guard, the `finally`, the no-answer flag not cleared by a reply, the 500 ms timer not cancelled at the end, the notice's three branches (rest windows counted, unreachable ignored, grace 89 vs 90), the one-shot deadline never scheduled, an idle periodic timer added.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| 322a P1 | `crew-builder-watch` | `lib/watch/start/watch_phone_status.dart` (new, D-32201), `lib/watch/app/wear_watch_transport.dart` (D-32202), `lib/watch/start/watch_start_screen.dart` (status line, D-32204), `lib/watch/app/wear_app.dart` (callback, `phoneStatus:`), new `test/wear_phone_reachability_test.dart` (S-32201, S-32202 state), exact code in the brief; no full suite | serial |
| 322a P2 | `crew-builder-watch` | new `test/wear_start_connection_screen_test.dart` (S-32202 screen, later S-32205) | separate run |
| 322b P1 | `crew-builder-watch` | `lib/watch/start/watch_sync_progress.dart` (new), `lib/watch/start/watch_sync_orchestrator.dart`, `lib/watch/start/watch_start_screen.dart` (`isSyncing`, `phoneProblem`), `lib/watch/app/wear_app.dart` (timer, flags), new `test/wear_sync_progress_test.dart` (S-32203, S-32204) | after 322a |
| 322b P2 | `crew-builder-watch` | `test/wear_start_connection_screen_test.dart` (add S-32205), new `test/wear_start_connection_shell_test.dart` (S-32206) | separate run |
| 322c P1 | `crew-builder-watch` | `lib/watch/start/watch_sync_notice.dart` (new), `lib/watch/session/watch_session_engine.dart` (`unconfirmedObservations` only), `lib/watch/start/watch_start_screen.dart` (`syncNotice`), `lib/watch/app/wear_app.dart` (deadline timer), new `test/wear_sync_notice_test.dart` (S-32207) | after 322b |
| 322c P2 | `crew-builder-watch` | `test/wear_start_connection_shell_test.dart` (add S-32208, S-32209) | separate run |
| P3 | `crew-docs-keeper` | `docs/wear_os_app_start.md`, `docs/wear_os_app.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's last mutation pass; the brief names the owner-check list (39) |

## Docs delta

Stale-term sweep (`grep -rIn "Phone connected\|Phone not reachable\|waiting for your phone\|No answer from your phone" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the live hits are the Apple descriptions in `docs/state_management/watch_surface_wrist.md` (95, 125) and `docs/watch-app-qa-wrist-logging.md` (234); they describe the Apple wrist and stay unchanged. No Wear doc names these lines yet.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_start.md` | ADDED | - | The Start screen says whether the phone is connected | S-32201, S-32202 |
| `docs/wear_os_app_start.md` | ADDED | - | a `Syncing…` row in place of the Sync button | S-32205, S-32206 |
| `docs/wear_os_app_start.md` | ADDED | - | entries waiting for your phone | S-32207, S-32208 |
| `docs/wear_os_app.md` | ADDED | - | 39. (owner) on a real Wear watch paired with a phone | S-32206, S-32208 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_phone_reachability_test.dart` | S-32201 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_start_connection_shell_test.dart` | S-32206 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_sync_progress_test.dart` | S-32203 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_sync_notice_test.dart` | S-32207 |

`docs/wear_os_app.md` is about 50.3 KB of its 52,428 byte band; check 39 adds under 1 KB. If the keeper reports it over the band, split a whole section out (the diagnostics log is the largest) before committing.

## Progress

- [x] 322a P1 transport, status line, state tests
- [x] 322a P2 screen tests; mutation pass; docs of 322a deferred to P3
- [x] 322b P1 progress port, orchestrator, spinner, no-answer line
- [x] 322b P2 screen and shell tests; mutation pass
- [x] 322c P1 notice function, engine getter, line, deadline timer
- [x] 322c P2 shell tests; mutation pass
- [x] P3 docs, review, full suite, commit
- [ ] Owner check 39 (real Wear watch and phone, APK reinstalled)

## Assumption Log

- A-1 (lead, 2026-11-24): copy the Apple rules and words; the only Wear-specific choices are the event-driven redraw (D-32203) and the list-end placement (D-32204), both technical. Observable behaviour is Apple's.
- A-2: one plan, three serial units: they share `watch_start_screen.dart`, `wear_app.dart` and one shell test file, so parallel runs would collide.
- A-3: scope guard (`pr-scope-guard`): about 250 production lines in eight files plus five test files; the units are separately green and committable.
- A-4: reachability on a Wear watch may not produce an event when the phone's Bluetooth drops; whether the line follows within seconds is unproven here and is part of owner check 39.
- A-5: S-32201..S-32209 are unused (`grep -rn "S-3220" test docs watch lib` empty, 2026-11-24).
