# Review: plan 336a

Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 3
Diff vs Predicted Files: conforms — exactly the phase scopes (P1 Dart, P1b Kotlin, P1c the two tests, P2 the three docs, plus the plan doc itself); `test/day_key_repair_test.dart` is the owner's and ignored per the brief. No file outside the plan's scopes.

Method: read every changed file whole (the two big tests in two ranges each) and the unchanged surfaces the diff reads (`watch_rest_ping.dart`, `watch_timer_math.dart`, `timer_derivation.dart`, `watch_records.dart`, `MainActivity.kt`, `watch_logging_screen.dart` `SystemWatchHaptics`). No test run — the brief forbids it and states the full suite passes.

## Findings

1. [Minor] `android/app/src/wear/kotlin/dev/sasha/omnitrain/RestPingScheduler.kt:28` (`MAX_HOLD_MS`) — after 30 minutes of one arming the wake lock expires; with the screen off the timer stops firing, and the Dart half still holds `isArmed == true`, so the rest screen keeps its own tap suppressed too: a wrist-down rest longer than 30 minutes silently loses its taps until the next re-arm. This follows D-33605's explicit cap (a deliberate battery trade-off), but neither the Kotlin doc comment ("The longest the CPU is held for one arming") nor the sensors doc sentence "a wake lock capped at 30 minutes keeps the timer on time" tells the reader the ping stops after the cap. Fix: one sentence in the sensors doc section (and ideally check 53) that a wrist-down rest is tapped only while the wake lock is held, i.e. the first 30 minutes per arming. Guard: doc-only; no test possible without the watch.
2. [Minor] `android/app/src/wear/kotlin/dev/sasha/omnitrain/RestPingScheduler.kt:44` (`MAX_KEPT_FIRES`) — kept fires cap at 50 and the cap drops the oldest, so a wrist-down rest that accumulates more than 50 boundaries before any `takeFires` (e.g. 30 min at a 30 s interval = 60) loses its earliest `rest_ping path=native` lines — exactly the diagnostics check 53 tells the owner to read. Taps are unaffected; only log lines. Fix: none needed, or a word in the Kotlin comment that the bound drops the oldest kept fires.
3. [Minor] `lib/watch/logging/watch_logging_state.dart:294` — the two `rest_ping` writers use different `late` units and formats: the screen's `noteRestPing` writes `late=Ns` (whole seconds) and the native `noteNativeRestPing` writes `late=Xms` (milliseconds, with the `ms` unit). Both are per decision (D-33604 names the native format; the screen's line is unchanged), but a maintainer parsing the log sees the same kind carrying two shapes. Fix: none required; if touched again, align the unit word. Guard: none needed.

## Answers to the brief's five questions

1. **RestPingScheduler.kt** — compiles on minSdk 30: `createWaveform(long[], int[], int)` (API 26), `getSystemService(Class)` (API 23), `vibrate(VibrationEffect, AudioAttributes)` (API 26, deprecated at 31 — a warning, per A-3), `newWakeLock`/`setReferenceCounted`/`acquire(timeout)` (API 1), `Handler(Looper.getMainLooper())` (fine). `WorkoutService.running` is public-read/`private set` in the companion — readable from another file, set only inside the service; `@Volatile` is valid there. The timings array is `[0,25,75,25,...,75,25]` (length 14) with amplitudes `[0,90,0,90,...,0,90]`: seven 25 ms pulses at amplitude 90, 100 ms apart, first entry the 0 initial delay — matches `SystemWatchHaptics.restPingTaps` (7 light impacts at 100 ms). All mutable state is touched only from the main thread (the channel handler, the Handler callbacks, `WorkoutService.onDestroy`). Catch-up is right: an early wake re-posts and waits; a late wake pings once for the multiple reached (`reachedMs`), never for the skipped ones; `scheduleNext` restarts from `now` after each fire. `arm` cancels first, refuses when `running` is false or the interval is not positive.
2. **WorkoutService.kt / WearRestChannel.kt / SensorsRegistrar.kt / manifest** — `running` is set after `startForeground` and cleared in `onDestroy`; the only path that skips `onDestroy` is a process kill, where the scheduler's state dies with the process. `arm` after the service stopped answers false (`running` false). `arm` before the service is up answers false and the Dart retry (below) covers the relaunch. `WearRestChannel` is constructed once per engine in `registerSensors`, which `MainActivity.configureFlutterEngine` calls once; the handler is held by the engine's messenger. The application context is the right one — `arm` re-derives `applicationContext`, so nothing pins the Activity. The wear manifest declares `VIBRATE` and `WAKE_LOCK` exactly once each.
3. **watch_rest_alarm.dart + shell wiring** — the alarm cannot get stuck armed: every end path (`_onFrame`, `_endRest`, `_menuChanged`, `_ratingChanged`, the boot/catch-up path) passes `_syncTicker`, and `_refresh` syncs every second while the session is active; `sync(null)` clears `_armed` synchronously and enqueues the disarm. A paused rest, interval 0, a stopped rest and an inactive session all give a null plan (`restAlarmPlan`). `dispose` syncs null before the engine goes away, and the service's `onDestroy` cancels behind it. The retry is bounded: the first ask plus 5 retries, never sooner than 2 s apart (`_lastAsk` gate), then the screen's own ping; a missing native half costs six failed channel calls over 10 s. The double-play window (a boundary between `arm`/`disarm` being sent and answered, or between `sync(null)` and the native disarm) is at most one channel call — accepted by D-33603.
4. **restAlarmPlan / noteNativeRestPing / screen** — the effective start `startedAt + accumulatedPauseMs` is exactly what `activeElapsedMs` subtracts (`elapsedMs = now - startedAt - accumulatedPauseMs`, `TimerInstants.elapsedMs`), and the plan requires `state == running`, so `pausedAt`/`stoppedAt` are null and the arithmetic agrees. A phone message that restarts or replaces the rest produces a new `recordId`, so the plan differs and one `arm` replaces the native schedule (S-33603). A Dart rule whose `lastPinged` advanced while armed owes no stale ping: `_pingIfOwed` calls `_ping.isOwed` (which advances `lastPinged`) before the `pingArmed()` early return, and `isOwed` only ever pings a boundary above `lastPinged` — S-33607 pins this (disarm at 31 s taps nothing for 30).
5. **Tests and docs** — every quoted name exists verbatim: groups `S-33601 restAlarmPlan`, `S-33607 the rest screen while the alarm is armed`, `S-33611 retries`, `S-33609 native fires into the log`, and the named tests inside them. The tests can fail: S-33601 exercises real `restAlarmPlan` arithmetic (a 4 s pause), S-33602/03/11 exercise `sync` against a scripted fake channel (repeat-silence, drain-before-re-arm, 2 s gaps, the 5-retry cap, in-flight gating), S-33607 pumps the real screen against a recording `WatchHaptics` and a diagnostics log, S-33608 mocks the real `omnitrain/wear_rest` (true/false/null/throwing/missing/malformed), S-33609 checks the log lines, S-33610 drives the real `WearApp` shell through arm/disarm/finish/dispose with the harness built inside the test bodies. The Kotlin source guards assert whole statements and an ordering (`_inOrder`, `earlyWake` before `reached`), so a changed argument or a deleted statement fails. The docs text is true to the code, including "at most five more times two seconds apart", the wake-lock cap, the notification-usage tap and the no-exact-alarm claim. Check 53's number is free (52, then the new 53, then 55; 54 is left for 336b).

## Docs delta

| Doc | Change | Status |
|---|---|---|
| `docs/wear_os_app_sensors.md` | ADDED `## The rest ping with the wrist down (plan 336)` | applied |
| `docs/wear_os_app_verification.md` | ADDED `test/wear_rest_alarm_test.dart` bullet | applied |
| `docs/wear_os_app_parity_checks.md` | ADDED check 53 (owner, wrist down) | applied |

Doc edits the table does not name: none — the diff touches only these three docs plus the plan's own doc.

## Assumption Log rulings

- A-1 (owner check 38 could show the Dart ping on time; owner chose to build) — ratify; the owner decided 2026-11-28.
- A-2 (native vibration strength is the owner's to judge) — ratify; check 53 covers it.
- A-3 (Kotlin guarded as source; no newer API than minSdk 30; the deprecated vibrate overload) — ratify; verified API by API above.
- A-4 (S-33601..S-33610, D-33601..D-33606 unused before) — ratify.
- A-5 (`RestPingScheduler` an object; `arm` false unless `WorkoutService.running`) — ratify; matches the code.

## Scenario coverage

S-33601 → `test/wear_rest_alarm_test.dart` · `S-33601 a running rest with a pause gives row, effective start, interval` (+ five null-case siblings)
S-33602 → `test/wear_rest_alarm_test.dart` · `S-33602 arm once, repeat silently, disarm, re-arm` (+ `S-33602 an answer of false leaves the alarm unarmed`)
S-33603 → `test/wear_rest_alarm_test.dart` · `S-33603 the interval changing mid-rest re-arms with the new interval` (+ `S-33603 a new rest with the same interval re-arms once`)
S-33604 → `test/wear_rest_alarm_native_test.dart` · the seven source guards (`nextDueAt`, `fire`, the wake lock, `arm`, the pattern, the kept fires, the service/channel/registrar/manifest/Dart wiring)
S-33607 → `test/wear_rest_alarm_test.dart` · `S-33607 armed: nothing plays, and letting go does not owe the old boundary` (+ `S-33607 disarmed from the start…`)
S-33608 → `test/wear_rest_alarm_test.dart` · the five S-33608 client tests
S-33609 → `test/wear_rest_alarm_test.dart` · `S-33609 two native fires write two path=native lines in order` (+ drain-on-collect, drain-on-re-arm, no-log sibling)
S-33611 → `test/wear_rest_alarm_test.dart` · `S-33611 a refused plan is asked again 2 s apart until it is accepted` (+ the 5-retry cap, the in-flight sibling)
S-33610 → `test/wear_rest_alarm_test.dart` · the four S-33610 shell tests (arm-once, disarm-on-end, disarm-on-dispose, no-channel)
S-33605, S-33606 → 336b, not built, out of scope.

Tests: not run — the brief forbids it and states the full suite passes.

# Review: plan 336b/336c · sections "336c — the rest ping stops 30 minutes into a rest" and "336b — the always-on rest screen" · base `ce41ce90`..working tree

Verdict: CHANGES

Counts: blocker 0 · major 1 · minor 2 · tests: not re-run (the brief states the lead ran the Wear tests all green, `swift test --filter WatchSessionEngineTests` 1626 tests / 0 failures, and a 38-mutant pass; re-deriving is forbidden)
Diff vs Predicted Files: conforms — all 22 changed paths are the plan's 336b/336c scopes (336c-A/B/K Swift+Dart cap, 336b-D Dart ambient, 336b-K Kotlin/gradle/manifest, 336b-T the four tests, the five docs); nothing outside the brief's scope list.

Method: read all 22 files' diffs whole, plus the unchanged surfaces they read (`RestPingScheduler.kt` whole, `WatchRestPingScheduler.swift` whole, `watch_timer_math.dart`, `watch_personal_record_banner.dart`, `MainActivity.kt`, `ui_standards_contract_test.dart`, `ui_standards_allowlist.dart`, the shell's `_refresh`/`_surface`). The androidx.wear 1.3.0 artifact could not be read (the gradle cache is unreachable from this toolset) — see answer 1.

## Findings

1. [Major] `docs/wear_os_app_sensors.md:178-179` — the sentence "In ambient the rest screen redraws only when the whole-minute count changes, not once a second" is false on the wrist: the shell rebuilds the whole surface every second while a session runs (`lib/watch/app/wear_app.dart:420` the 1 s ticker, `:494` `setState` at the end of `_refresh`, `:640` the shell's own comment "the shell rebuilds every second while a session runs"), and the rest screen is rebuilt as its child (`wear_app.dart:696-703`), so its `build` and the `restLabels` read run per second whatever the gate does. The plan's input-reality line "Load: one rebuild a minute in ambient (none per second)" makes the same false promise; D-33611's battery saving does not land (the gate only stops the screen's own extra `setState`). The tests pass because they pump the screen standalone (`test/wear_ambient_screen_test.dart` `_CountingState`, never the shell). Fix: reword the doc sentence (and the plan line) to what the code delivers — the screen's own tick redraws only at a minute boundary, but the shell's one-second rebuild still runs — or actually gate the shell's per-second rebuild while dimmed (bigger, not needed for correctness). Guard: the `_CountingState` build-count test driven through `_ShellHarness` with the shell ticker active — today it would count one build per second, dimmed or not.
2. [Minor] `lib/watch/logging/watch_rest_screen.dart:250` — the PR banner keeps its accent-filled pill (`scheme.primary`, `lib/watch/widgets/watch_personal_record_banner.dart:64-67`) on the black ambient scaffold: a record logged as the rest begins shows a lit fill in the always-on display for its ~4 s window — exactly what the outline-button choice avoids. D-33611's list does not name the banner, so the code matches the plan; the gap is the plan's. Fix: hide (or mute) the banner when dimmed and say so in the sensors doc's 336b section, or accept and note it in owner check 54. Guard: an S-33618 case with the banner window open while dimmed.
3. [Minor] The plan's `## Docs delta` table misses three real doc edits in the diff: `docs/watch-app-qa-wrist-logging.md:254-255` (item 22's S-33613 mention), and the two extra verification bullets (`test/wear_ambient_screen_test.dart`, `test/wear_rest_ping_cap_test.dart`) beyond the row that names only `test/wear_ambient_test.dart`. All three sentences are true and test-tied; only the table is incomplete. Fix: add the rows.

## Answers to the brief's five questions

1. **`WearAmbientChannel.kt` vs androidx.wear:wear:1.3.0** — the artifact could not be checked (no local gradle cache reachable; only `gateway.sh` is executable and it has no such check). From the 1.3.0 API as documented: the constructor `AmbientLifecycleObserver(activity, callback)` (`WearAmbientChannel.kt:51`), the nested `AmbientLifecycleObserver.AmbientDetails` parameter type (:32), the `isAmbient` val (:52) and the three overrides are right — `onUpdateAmbient` and `onAmbientOffloadInvalid` have default empty bodies, so overriding only three compiles (the empty `onUpdateAmbient` override is redundant but legal). NOT verified against the artifact; a mismatch surfaces only at the Windows build (A-3's accepted risk; the source guards assert text, not compilation). Registration safety: `registerSensors` runs from `MainActivity.configureFlutterEngine` (`MainActivity.kt:12-14`) — main thread, during `onCreate`, lifecycle at CREATED; `addObserver` there is safe and later ON_START/ON_RESUME are delivered. `FlutterActivity` is a `LifecycleOwner`, so the `as? LifecycleOwner` cast (:53) succeeds; the observer is abandoned with the activity when the engine dies — the same one-per-engine pattern as `WearRestChannel`. `invokeMethod` from the callbacks is main-thread: correct.
2. **`WatchRestScreen` dimmed redraw** — no stale screen, for two independent reasons: every displayed value re-reads the state at build (`watch_rest_screen.dart:110, :172, :291`), and the shell rebuilds the screen every second while a session is active (`wear_app.dart:420, :494`), so even a gate-suppressed second renders fresh within one tick. A rest ending and a new one starting in the same minute, a `recordId` change (the gate reads elapsed only, never the row) and a pause (elapsed freezes at the pause instant, `watch_timer_math.dart:15-17`) all render correctly. The 1800 s cap interacts correctly: it sits after `_ping.isOwed` and before the armed suppression and the tap (`watch_rest_screen.dart:129-144`), so the rule's `lastPinged` keeps advancing exactly as D-33603 requires, only the boundary at/past 1800 s is swallowed, and the native half cancels itself by the same rule. No finding.
3. **`RestPingScheduler.kt` limit** — no missing or doubled taps across a re-arm past 30 minutes: `arm` cancels the previous runnable first (`RestPingScheduler.kt:110`); a pause+resume hands a later effective start, so the cap counts rest-elapsed (pauses excluded by construction) and never restarts the 30 minutes of pinged time; `scheduleNext` cancels instead of posting a due-instant at/past the cap (:131-135); `fire` re-checks the reached multiple before vibrating (:149-153). `cancel()` inside `fire`/`scheduleNext` does not lose the kept fire list — `cancel` touches only the pending runnable and the wake lock (:122-127); `kept` survives for `takeFires`, which Dart drains before each re-arm. One note: `arm` answers true even when `scheduleNext` immediately cancels (a plan already past the cap), so Dart reports armed while nothing is scheduled — the outcome is still right (nothing may ping past the cap), and the sensors doc's sentence covers the behaviour. No finding.
4. **`WatchAmbientState.start` / lost `changed(false)`** — no unrecovered dimmed path found: `current` is asked once per state start (`watch_ambient.dart:64-73`, called from the shell's `initState`, `wear_app.dart:288`); a shell restart recreates the state and asks again; a `changed` sent before the Dart handler registers is buffered by the engine and delivered once the constructor handler is set (`watch_ambient.dart:31-35`); a stream value always beats a late `current()` answer (`_heard`, :71-81); anything non-bool or throwing reads false (:41-49). With the engine alive, platform→Dart messages queue rather than drop; the engine-dead case restarts into a fresh `current()`. No finding.
5. **Standards** — nothing in the changed Dart breaks the enforced standards: `lib/watch/` is out of the UI-standards scan's scope (`test/ui_standards_contract_test.dart:21`), and even so there is no raw Card/SnackBar/IconButton, the OutlinedButton sets `shape:` from `OmniTheme.buttonBorderRadius` (`watch_rest_screen.dart:303-309`), and the colour literals are `Colors.black` (:175) and `scheme.onSurfaceVariant` — the frozen neutrals the standards legalise and the plan names. Every behaviour sentence in the five docs names a test that exists (each named group/test was read in the four Dart test files and the S-33613 Swift tests). The one standards-adjacent gap is finding 2.

## Docs delta

| Doc | Change | Status |
|---|---|---|
| `docs/wear_os_app_sensors.md` | a rest pings for its first 30 minutes only | applied |
| `docs/wear_os_app_sensors.md` | ## The rest screen in the always-on display (plan 336b) | applied |
| `docs/wear_os_app_verification.md` | `test/wear_ambient_test.dart` bullet | applied |
| `docs/wear_os_app_parity_checks.md` | 54. (owner) the always-on rest | applied |
| `docs/state_management/watch_surface_wrist_logging.md` | stops pinging 30 minutes into a rest | applied |

Doc edits the table does not name: `docs/watch-app-qa-wrist-logging.md` item 22, and the verification bullets for `test/wear_ambient_screen_test.dart` and `test/wear_rest_ping_cap_test.dart` — finding 3.

## Assumption Log rulings

- No new A-entries were added for the 336b/c seed. The seed's operative assumptions, ruled: the Kotlin-compile deferral extended to `WearAmbientChannel.kt` and the `androidx.wear:wear:1.3.0` dependency (A-3's shape) — ratify (guarded as text; the Windows build and owner check 54 catch a compile break); D-33608 (countdown taps stay on the 1 s timer, not the scheduler) — ratify, owner decision 2026-11-29; "30 minute for both platforms" — ratify, implemented on all three halves (Dart, Kotlin, Swift).

## Scenario coverage

S-33612 → `test/wear_rest_ping_cap_test.dart` · `S-33612: interval 30 pings the last boundary under 30 minutes` (+ the interval-60 sibling, the 7200 s sibling, `S-33612: the cap is 1800 s`)
S-33613 → `watch/watchos/Tests/WatchSessionEngineTests/WatchRestPingSchedulerTests.swift` · `testS33613StepJustBeforeTheLimitStillPings` (+ at-the-limit, exactly-on-the-limit, long-past, `maxPingMsIsThirtyMinutes`)
S-33614 → `test/wear_rest_ping_cap_native_test.dart` · the four source guards (the constant, `scheduleNext` before the post, `fire` before the tap and the kept fire, `MAX_HOLD_MS` intact)
S-33615 → `test/wear_ambient_test.dart` · `S-33615: whole minutes, the second dropped, never negative` (−60 added beyond the plan's six)
S-33616 → `test/wear_ambient_test.dart` · the six S-33616 tests (start, notify-once, repeat silent, throwing, stream-before-answer, post-dispose)
S-33617 → `test/wear_ambient_test.dart` · the seven S-33617 tests (true/false/null/exception current, changed(true), changed(1), changed('yes'))
S-33618 → `test/wear_ambient_screen_test.dart` · the eleven S-33618 tests (clock/button/background, restore, Next in ambient, the minute gate, spoken value, notifier swap, dispose listener, label/clock colours, the build-count pair)
S-33619 → `test/wear_ambient_screen_test.dart` · the four S-33619 shell tests (dimmed, no source, stream false restores, subscription cancelled at teardown)
S-33620 → `test/wear_rest_ping_cap_native_test.dart` · the six S-33620 source guards (channel name both halves, enter/exit relayed, current+observer attached, registrar, gradle+manifest, wear_main)

Every scenario's test asserts behaviour the change introduces (a missing method/constant/guard fails it); the S-33618 build-count tests would pass without the gate only in the not-dimmed group, and the dimmed group's `reads == built` fails without the gate.

## 336b/336c review: resolution (lead, 2026-11-29)

Finding 1 (major, the redraw claim) fixed in `wear_app.dart` `_refresh` and held by `S-33619: dimmed with a rest open, the one-second tick schedules no frame until the whole minute moves` (mutants R01 and R03 killed). Finding 2 (banner on black) fixed in `watch_rest_screen.dart`, held by `S-33618: the record banner is built only while not dimmed` (R04 killed). Finding 3 (Docs delta rows) added. Verdict after the fixes: APPROVE, with the Kotlin compile and owner checks 53 and 54 still open.
