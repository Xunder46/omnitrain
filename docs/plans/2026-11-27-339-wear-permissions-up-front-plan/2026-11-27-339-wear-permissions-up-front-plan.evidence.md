# Plan 339 evidence

Status: built (P1) and the docs pass written (P2, 2026-11-28). The lead appends the pass counts below; this file records what changed and the commands that verify it, from the plan's own facts.

## What changed

The Wear watch asks for Health access up front and says when it is off, instead of interrupting the first workout (the Apple wrist's one HealthKit sheet at the Start screen). When the app first opens and the launch finds no workout running, the shell asks heart rate and then physical activity, one after the other, before any workout (`WearAppState._askHealthAccess`, started from `_boot` and not awaited, so the surface never waits for the user's answer; it calls `WatchSessionSensors.askHealthAccess` → `WatchSensorRecorder.askHealthAccess`). A launch that restores a workout still running asks nothing of its own — the workout's start asks. A question that fails, a source that throws, or a missing sensor never stops the app.

Notifications keep their moment (asked at the first workout's begin, plan 309, owner confirmed D-33904) and location keeps its (the first exercise that carries distance, plan 319). `WearPlatformWorkoutStore.begin` is unchanged: it still asks, but heart rate and activity are by then decided, so it shows no prompt for them.

A heart-rate refusal is remembered for the run (`WearSensorSource._heartRateRefused`, like the calories and notification ones): the launch, the workout's begin and the recorder ask at most once per run. Nothing is stored (D-33905, the deviation from the seed): the next launch asks again, which Android allows until the user has refused twice, and a permission switched on in the system settings is found. `unavailable` is not a refusal and is not remembered.

The Start screen ends its list with `Health access is off. Turn it on in the watch's settings.` (`WatchSensorNoticeCopy.healthAccessOff`, key `wear-start-health-access`, `WatchStartScreen.healthAccessOff`, in both the roomy and the compact layout, after the status, problem and entries-waiting lines) when heart rate access was refused, read from `WatchSessionSensors.healthAccessOff`. It is hidden when heart rate is granted, when it is unavailable on the hardware, and when only physical activity was refused (that only skips the calories). The words are Apple's sentence with the place changed to the watch's settings (owner choice, 2026-11-28).

- `lib/watch/sensors/wear_sensor_source.dart` — the heart-rate refusal latch (`_heartRateRefused`)
- `lib/watch/sensors/watch_sensor_notice_copy.dart` — the pinned sentence `healthAccessOff`
- `lib/watch/start/watch_start_screen.dart` — the Health line at the end of both layouts
- `lib/watch/app/wear_app.dart` — `_boot` starts `unawaited(_askHealthAccess())` before the transport starts; the method skips an active session and awaits `sensors.askHealthAccess()`
- `test/wear_permissions_up_front_test.dart` — S-33901..S-33914 (the launch asks, the first begin asks only notifications, the Health line shown and hidden, the pinned sentence, the real source's latch, the restore and failure arms, the wiring scan, the recorder, both layouts, the late answer)
- `test/wear_sensor_source_test.dart` — the permission mapping builds one source per answer (a denied heart-rate answer latches for the run)
- `test/wear_sensors_shell_test.dart` — the three ask counts now include the launch's question

## Docs pass (P2)

- `docs/wear_os_app_calories.md` — the calorie question is asked when the app opens, so begin finds it decided
- `docs/wear_os_app_sensors.md` — new section `## Health access is asked when the app opens (plan 339)`
- `docs/wear_os_app_start.md` — new section `## The Health line (plan 339)`
- `docs/wear_os_app_verification.md` — a bullet for `test/wear_permissions_up_front_test.dart` beside the other sensor/shell tests
- `docs/wear_os_app_parity_checks.md` — owner check 57 added between check 56 and check 59

## Commands (for the lead to append the observed counts)

- `flutter test test/wear_permissions_up_front_test.dart test/wear_sensor_source_test.dart test/wear_sensors_shell_test.dart`
- `flutter analyze`

## Observed results (lead, 2026-11-28)

- `flutter test test/wear_permissions_up_front_test.dart`: 16 tests pass (S-33901..S-33914).
- Full suite (`with-timeout.sh 900 flutter test`): `+10291 ~4: All tests passed!` (before this plan: +10275 ~4).
- `flutter analyze`: 174 issues, 0 errors (baseline unchanged). The `hive_workout_repository` invariant grep prints nothing. `test/ui_standards_contract_test.dart` and `test/docs_indexing_contract_test.dart`: `+54: All tests passed!`.
- Mutation pass: 23 mutants (latch, answer kept, order, throwing arms, line in both layouts, wording, awaited launch, ask order against the transport start, active-session skip, wiring, redraw, begin's notifications). 21 killed at once; the two survivors (no redraw after a late answer, an error escaping the launch ask) were killed by S-33913 and S-33914.
- Independent review: APPROVE, 0 blockers, 0 majors, 4 minors (the wording, which is the owner's call under check 57; the stale "(the preference)" and the scenario ranges, fixed).
- Owner check 57 (a real Wear watch, fresh install) is open; nothing was seen on a watch and the Kotlin is unchanged.
