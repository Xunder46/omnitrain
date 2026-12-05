# The Wear OS App: sensors

> Split from [The Wear OS App](wear_os_app.md) on 2026-11-22 to keep that page under the indexing band; the section below moved whole.

## The sensors

The wrist wires the session's sensors in the shell (plan 297, the Dart half of plan 280 item 9), and the platform side is built for the heart rate (plan 298), the distance (plan 299) and the workout itself (plan 300). `WearApp` takes the session's `WatchSessionSensors`; the shell starts them once when a session becomes active and stops them when none is, on every path that starts or ends a session, because each of those paths already passes through the shell's once-per-change `_syncTicker`: a session started from the Start screen or a routine, one the phone started, one restored at launch, an End or a Discard from the menu, and a session the phone ended. Starting and stopping run one at a time on one lane and each step gives up after 5 seconds, so a native call that never answers cannot keep a later session's sensors from starting. The heart-rate readings go through the recorder that already existed, into the session's own store, and the logging surface's sensor line shows the newest one (`91 bpm`). Logging never depends on a sensor (`test/wear_sensors_shell_test.dart`): a refused permission or a workout that did not start says so on the logging header and the summary (plan 319; the exact rule is `A silent sensor says why` below).

`WearSensorSource` (`lib/watch/sensors/wear_sensor_source.dart`) is the contract the native half will answer: a method channel `omnitrain/wear_sensors/methods` with `heartRatePermission` and `locationPermission`, each answering `granted`, `denied` or `unavailable` (a call asks the user first when the state is undetermined), and two event channels, `omnitrain/wear_sensors/heart_rate` (beats per minute) and `omnitrain/wear_sensors/location` (raw fixes: latitude, longitude, accuracy and time, plan 334). Any failure, including no native half at all, reads as `unavailable` (`test/wear_sensor_source_test.dart`).

The heart rate comes from Health Services' `MeasureClient` (`WearSensors` in `android/app/src/wear/kotlin/`, plan 298): a watch with no heart-rate sensor answers `unavailable`; otherwise the first question asks the system for the body-sensor permission (`BODY_SENSORS`, or `READ_HEART_RATE` from Wear OS 6) unless it is already held, and answers `granted` or `denied`; with it, each reading is sent to Dart and the platform subscription ends with the workout. The phone build carries none of this. The Kotlin side has no test harness, so its guards are source checks (`test/wear_heart_rate_native_test.dart`), and on the emulator the prompt, the grant, the denial and live synthetic readings were seen. The distance comes from the fused location provider (`WearSensors` in `android/app/src/wear/kotlin/`, plan 299): a watch with no GPS answers `unavailable`; otherwise the first question asks the system for the location permission (fine and coarse together) unless it is held; with it, the stream asks for high-accuracy fixes every 2 seconds with a 3 metre minimum step and sends every fresh fix itself (plan 334): the platform drops only a fix more than 10 seconds old (a cached fix from earlier) or one with no accuracy, and the wrist measures the distance in Dart with Apple's rules (`WatchDistanceTracker`, `lib/watch/sensors/watch_distance_tracker.dart`): a fix worse than 30 metres is refused, so is a step above 20 metres a second, and so is a step under the larger of 2 metres and half the fix's accuracy; a refusal keeps the old reference, so a jump adds nothing and a standing wrist adds nothing (`test/wear_distance_tracker_test.dart`, `S-33401` to `S-33403`). The existing sensor line shows the total in kilometres or miles, and, as on the Apple wrist, only from the first accepted step: the first fix is only an origin, so the distance and pace lines appear a few seconds into a walk. The Dart side subscribes for an exercise with the `distance` capability, and a session that began on a lift subscribes when the user reaches an exercise with the `distance` capability (plan 319d; `test/wear_location_reask_test.dart`, `test/wear_location_reask_shell_test.dart`), so a lift alone never wakes the radio. On the emulator the prompt, the grant, and a simulated walk (about 5.5 metres every 2 seconds adding up to the metres walked) were seen; the guards are source checks (`test/wear_distance_native_test.dart`). The platform workout is a Health Services exercise (`WearWorkout` and `WorkoutService` in `android/app/src/wear/kotlin/`, plan 300): when the session's sensors start the wrist asks the body-sensor permission (the heart-rate question, once) and, only if it is held, starts an exercise of the type the workout calls for (running for distance work, strength training for lifts, stretching for holds, otherwise a generic workout; the shared type table's watchOS name is translated to the Health Connect name by `WatchActivityTypes.wearFor`) with heart rate as its data type, then a foreground service of type `health` whose ongoing notification says `Workout in progress` and opens the app, so the system keeps the process while the wrist is down. Ending the workout, discarding it or the phone ending it ends the exercise and then stops the service; at launch the wrist first asks whether an exercise of its own is still running and, only when the stored session is not active or the exercise cannot be continued, ends it before the restored session registers a fresh one; an active stored session adopts the same workout instead (`A workout survives the app being killed (plan 331)` below). A refused permission still registers nothing; `WearWorkout.begin` answers whether the exercise started (plan 319: `true` started, `false` failed, `null` nothing asked because the body-sensor permission is not held; the exact rule is `A silent sensor says why` below). On the emulator the exercise started, the foreground service ran as a health service with its notification channel, the exercise reported in progress, and both ended with `end`; the real app's restored session started the service; the emulator ended the exercise itself when the app was force-stopped, so a stranded exercise was not seen (`test/wear_platform_workout_store_test.dart`, `test/wear_workout_native_test.dart`).

On the logging screen a beat older than 15 s shows as -- (plan 355, `test/watch_heart_rate_stale_test.dart`), and the header line then reads `-- bpm`; the next beat brings the number back, and a session that never stored a beat shows no heart rate at all.

**A silent sensor says why (plan 319).** The recorder remembers what each
permission question answered: `heartRateAccess` is asked at every session start
and kept after the stop until the next start, because the workout summary is
built after the session ends, and `locationAccess` is asked only for an
exercise with the `distance` capability and is cleared at stop
(`test/wear_sensor_access_test.dart`, groups `S-31901 the recorder keeps the
permission answers` and `S-31902 stop clears location, keeps heart rate`). The
platform workout remembers whether it started: the Kotlin `WearWorkout.begin`
answers `true` when the exercise started, `false` when starting it threw or its
future failed, and `null` when nothing was asked because the body-sensor
permission is not held (`test/wear_workout_native_test.dart`, source guard
`S-31905 the native begin answers tell the Dart half what happened`); the Dart
store's `lastBeginFailed` is true only for the `false` answer, so a `null`, a
`true`, an exception and a missing native half are not failures
(`test/wear_platform_workout_store_test.dart`, `S-31903 lastBeginFailed
remembers only a real failure`), and `WatchPlatformWorkout.openFailed` keeps
the store's answer after the workout ends, so the summary built right after End
can still read it (`test/wear_sensor_access_test.dart`, group `S-31904 the
platform workout remembers a failed start`). The logging header draws the lines
the state derives: `Workout didn't start` first, then `No distance, location
permission is off` while the location permission was refused and the exercise
on screen can cover distance; the roomy layout draws every line and a round
layout under 260 dp draws only the first (`test/wear_sensor_notices_state_test.dart`,
the `S-31906` group; `test/wear_sensor_notices_screen_test.dart`, the `S-31911`
screens). The workout summary draws one line under its rows when no heart rate
was recorded: `No heart rate, sensor permission is off` when the permission was
refused, `No heart rate, the workout did not start` when the workout failed to
start — the permission wins, and a recorded average says nothing
(`test/wear_workout_summary_state_test.dart`, `S-31909 the missing-heart-rate
line`; `test/wear_sensor_notices_summary_test.dart`, the `S-31912` screens); a
refused heart rate is never a header line
(`test/wear_sensor_notices_state_test.dart`, `S-31906 a refused heart rate
alone says nothing here`). A granted answer, an `unavailable` one and one never
asked say nothing (`test/wear_sensor_notices_state_test.dart`, `S-31906 a
granted or unavailable location answer says nothing`). The words are the four
constants of `lib/watch/sensors/watch_sensor_notice_copy.dart`
(`test/wear_sensor_access_test.dart`, `S-31908 the notice words`).

**Location when the user reaches a run (plan 319d).** A session that started on
a lift asks for location the first time the exercise on screen has the
`distance` capability: the shell's `_syncSensors` hands the engine's session to
`WatchSessionSensors.sessionChanged` on the sensor lane, and the recorder's
`sessionChanged` runs the same private ask `start` does
(`test/wear_location_reask_test.dart`, `S-31914 starting on a lift asks
nothing; reaching the run asks once and a fix is stored`;
`test/wear_location_reask_shell_test.dart`, `S-31916 a jump from the lift to
the run asks location once and shows the refusal`). A refusal is asked once per
session, a session already measuring never asks again, and `start` and `stop`
clear the latch, so the next session can ask again
(`test/wear_location_reask_test.dart`, the `S-31915` arms (a) to (d);
`test/wear_location_reask_shell_test.dart`, `S-31916 a session that starts on
the run asks at start, not again on a poke`).

Verified by `test/wear_sensor_access_test.dart` (S-31901, S-31902, S-31904,
S-31908), `test/wear_platform_workout_store_test.dart` (S-31903),
`test/wear_workout_native_test.dart` (S-31905) — the Kotlin side has no test
harness, so the Kotlin answer is proven only by source guards and owner check
36 in [The Wear OS App](wear_os_app.md) — `test/wear_sensor_notices_state_test.dart`
(S-31906, S-31907), `test/wear_sensor_notices_screen_test.dart` (S-31911),
`test/wear_sensor_notices_summary_test.dart` (S-31912, S-31913),
`test/wear_workout_summary_state_test.dart` (S-31909, S-31910),
`test/wear_location_reask_test.dart` (S-31914, S-31915) and
`test/wear_location_reask_shell_test.dart` (S-31916).

The calorie count (plans 305 and 306) is on its own page: [The Wear OS App: calories](wear_os_app_calories.md).

## What the wrist keeps and what it retires (plan 338)

Nothing shows on the wrist the day this lands; over weeks of use the store stops growing and launches stay quick (owner check 56 in [the owner checks](wear_os_app_parity_checks.md)). At launch, before the wrist reads its stored workouts, every finished workout beyond the newest 20 whose entries the phone has fully acknowledged retires with its session, timer, rating-prompt, reading and observation rows; a wrist-started workout also waits for its end to be acknowledged, an unsynced or still-running workout is never retired, and the day's water taps and food quick-logs stay (they have their own cutoff) (`test/wear_store_prune_test.dart`, `S-33801 the newest 20 settled sessions stay, the rest retire with their rows`, `S-33805 the launch prune keeps the newest 20 settled sessions`).

Raw readings of a finished workout (heart rate, GPS, energy samples) are dropped once the phone has acknowledged every entry of it — and, for a wrist-started workout, its end — at launch after the restore and again after every receipt that acknowledged something (`S-33803 the receipt of the entries holds the readings until the end is acknowledged`, `S-33808a readings stay while a wrist-created end is owed`, `S-33808b acknowledging the end releases the readings`); a workout the phone never takes keeps its readings 14 days after its newest row and drops them after that anyway (`S-33804 raw readings of an unacknowledged ended session outlast 13 days and drop at exactly 14`). The older confirmed-tap prune stays out of production wiring, as plan 96 decided: it would drop water taps the water count still reads.

## The watch-face chip (plan 309)

While a workout runs the watch face shows a small icon (a dumbbell) that opens the app when tapped, and the recents list shows a chip reading the activity and a running stopwatch (`Strength training 12:34`). It is the Wear Ongoing Activity API (`androidx.wear:wear-ongoing`, wear flavor only) attached to the notification the workout's foreground service already posts (plan 300): `WorkoutService` builds it with `NotificationCompat.Builder` (ongoing, workout category, opens the app), attaches `OngoingActivity.Builder(...)` with the white vector icon `ic_workout`, the same open intent as its touch intent and a status template `#type# #time#` (a text part and a stopwatch part counting from the moment the service started, on the elapsed-realtime clock), applies it, and posts the notification as before (type `health`, not sticky). The words come from the Health Connect name `WearWorkout.begin` passes as an intent extra: `exercise_type_strength_training` reads `Strength training`, a missing or unfamiliar name reads `Workout`. Nothing updates the chip after the first post, and a service started again for a workout the launch adopted seeds its stopwatch from the session's start instant, not zero (`test/wear_continue_on_kill_test.dart`, S-33106 `the service seeds the chip stopwatch from the real start`, a source guard).

**The chip needs the notification permission.** On Android 13 and later the system blocks the workout's notification without it, and no icon or chip shows (observed on the emulator: denied gives a running service and no chip; granted gives the notification, its Ongoing Activity data and the icon on the watch face, and a tap opens the app). So the third question of a first workout, after heart rate and physical activity, is "Allow OmniTrain to send you notifications?": `WearPlatformWorkoutStore.begin` asks `notificationPermission` (a separate optional `WatchNotificationSource`, implemented by `WearSensorSource`; the Kotlin answer is `granted` at once before Android 13) after the calories question and before the workout starts. A refusal is remembered for the process and the workout, its heart rate and its calories all work without the chip. Taking this prompt out is the removal of that one call.

Not done: live heart rate or calories in the chip, a paused state, the rest countdown, a watch tile or complication.

Verified by `test/wear_ongoing_activity_test.dart` (plan 309): the dependencies (wear flavor only), the service's builder, activity, status and order, the words, the extra, the icon, the store's asking order and the remembered refusal, and source guards on the Kotlin answer and the manifest (there is no Kotlin test harness). Owner check 24 in [The Wear OS App](wear_os_app.md) "Checks on a watch".

## Health access is asked when the app opens (plan 339)

When the app first opens with no workout running it asks two questions,
heart rate then physical activity, and the first workout then begins
with no prompt for either (`test/wear_permissions_up_front_test.dart`,
`S-33901 a first launch asks heart rate then activity`); a launch
restoring a running workout asks nothing of its own (S-33908 `a launch
restoring an active session asks nothing of its own`). A question that
fails or throws never stops the app (S-33909 `a source that throws
leaves the launch standing`, S-33914 `an up-front question that throws
leaves the app standing`); a refused heart rate is remembered for the
run (S-33907 `the real source remembers a refusal and not an
unavailable`, same file). Nothing is stored (D-33905): the next launch
asks again, which Android allows until a second refusal, and a
permission switched on in the watch's settings is found. Owner check 57
in [the parity checks](wear_os_app_parity_checks.md) runs the real prompts.

## The rest ping with the wrist down (plan 336)

With the wrist down during a rest nothing ticks the rest screen, so the rest
ping no longer depends on it: while a workout runs the app keeps a native
scheduler in step with the running rest — its row, its effective start and
the phone's Rest Ping interval — and the watch taps at each multiple of the
interval, on time, with the screen off. No rest, a paused rest, an ended
session or the interval Off leaves the scheduler unarmed
(`test/wear_rest_alarm_test.dart`, group `S-33601 restAlarmPlan`, test
`S-33601 a running rest with a pause gives row, effective start, interval`).
While the native half holds the ping the screen's tick stays silent, so
nothing taps twice, and the screen pings as before when the native half is
missing or refuses (group `S-33607 the rest screen while the alarm is
armed`, test `S-33607 armed: nothing plays, and letting go does not owe the
old boundary`); a plan the native half did not accept (the workout service
may not be up yet after a relaunch) is asked again, at most five more times
two seconds apart, then the screen's own ping stays (group `S-33611
retries`). The diagnostics log keeps both paths: the native taps are
written as `rest_ping` lines with `boundary=Ns late=Xms path=native`
(group `S-33609 native fires into the log`, test `S-33609 two native fires
write two path=native lines in order`), the screen's own lines look as
before. The tap has a battery bound on every half: a rest pings for its first 30 minutes only — the last tap is the last multiple of the interval before the cap, and a multiple that lands exactly on the cap is not tapped
(`test/wear_rest_ping_cap_test.dart`, group `S-33612 the 30-minute limit`;
`test/wear_rest_ping_cap_native_test.dart`, group `S-33614 the 30-minute
ping limit in the Kotlin scheduler`), and Apple's scheduler ends its loop
the same way (`WatchRestPingSchedulerTests`, S-33613). The wake and vibrate policy is the owner's to confirm: a wake lock
capped at 30 minutes keeps the timer on time (a wrist-down rest longer than
that loses its taps until the next arming), the tap is the on-screen
ping's pattern played with notification usage, so do-not-disturb silences
it, and no exact-alarm permission is used (owner check 53 in [the parity
checks](wear_os_app_parity_checks.md)).

## The rest screen in the always-on display (plan 336b)

In the always-on (ambient) display only the rest screen is dimmed: a black
background, the effort name, the rest as whole minutes —
`WatchLoggingState.dimmedRestClock`, Apple's `dimmedRestClock` — and the
next line in the theme's muted colour on black, the Next button an
outline instead of the filled one, and the m:ss clock returns when the
wrist is raised (`test/wear_ambient_screen_test.dart`, group `S-33618 the
dimmed rest screen`, tests `S-33618: a true flag dims to \`2 min\` on
black with an outlined Next` and `S-33618: the flag going false restores
the clock, the filled button and the theme surface, and true dims again`);
the spoken label and value are unchanged (`S-33618: in ambient the spoken
value is unchanged`). The whole-minute text is
`WatchLoggingState.dimmedRestClock`
(`test/wear_ambient_test.dart`, group `S-33615 dimmedRestClock`, test
`S-33615: whole minutes, the second dropped, never negative`).

The ambient flag reaches Dart from the platform over the method channel
`omnitrain/wear_ambient`: `WearAmbientChannel` reads `current` once and
the native `changed` calls, over `WearAmbientChannel.kt` whose observer is
`AmbientLifecycleObserver` from `androidx.wear:wear`, and any error or
non-bool answer reads "not ambient"
(`test/wear_ambient_test.dart`, group `S-33617 WearAmbientChannel`, tests
`S-33617: a native changed(true) lands on the stream` and `S-33617: a
PlatformException on current reads false`). `WatchAmbientState`
(`lib/watch/ambient/watch_ambient.dart`) holds the flag, ignores
repeats and survives a throwing source
(`test/wear_ambient_test.dart`, group `S-33616 WatchAmbientState`, test
`S-33616: start() with current true turns it true and notifies once`),
and the shell takes the source and passes the flag down
(`test/wear_ambient_screen_test.dart`, group `S-33619 the shell`, test
`S-33619: a source answering true dims the shell rest`). The Kotlin half
cannot be compiled on the Mac, so it is guarded as source text in
`test/wear_rest_ping_cap_native_test.dart`, group `S-33620 the ambient
channel of the Wear rest screen`. In ambient the rest screen redraws only
when the whole-minute count changes, not once a second
(`S-33618: in ambient, a tick inside one minute redraws no new minute and
the minute boundary does`), and so does the shell around it: its
one-second rebuild waits for the minute to move while the display is dimmed
and a rest is open (`S-33619: dimmed with a rest open, the one-second tick
schedules no frame until the whole minute moves`). The record banner, an
accent-filled pill, is not shown while dimmed (`S-33618: the record banner
is built only while not dimmed`). The countdown-end taps were not moved to the
scheduler: on Apple they come from the logging model's own one-second
timer kept alive by the workout session, and the Wear rest screen has the
same shape under the foreground service; whether they need a native timer
waits for owner checks 38 and 53.

## A workout survives the app being killed (plan 331)

If the watch kills the app mid-workout (the system does it under memory
pressure, or you force-stop it from the app list), reopening the app carries
the workout on instead of starting a new one: the wrist reads the stored
session at launch and, when it is still active and Health Services still holds
that exercise, the same workout keeps running — nothing is ended, no second
exercise is begun, the chip and the calories keep counting from the session's
start, and Health shows one workout. A session already finished, abandoned or
absent, or an exercise that cannot be continued, ends the stranded exercise as
before; the route and readings recorded before the kill are not restored.
`test/wear_continue_on_kill_test.dart` covers it: S-33101a `the platform holds
the workout for its session`, S-33102 `a refused adoption ends it and the
session starts anew`, S-33103 `a completed stored session ends the stranded
exercise`, S-33104 `a second recovery after an adoption changes nothing`,
S-33105a `the session consumes the adoption, then ends it once`, and the
Kotlin source guard S-33106 `the adopt body takes the exercise over without
ending it`. Owner check 47 in [the owner checks](wear_os_app_parity_checks.md)
runs it on a real watch.

The session end carries the heart rate: when the workout ends, the
`session_end` entry gains the average and the maximum over the whole session —
every stored heart-rate reading from the session's start to its end, both ends
included, with a reading below 1 bpm or not a number ignored — and
one pair for each set block. A set block is the sets logged for one exercise
slot: it spans from the last effort logged before its first set (or the
session's start, when none is logged) to its last set; a block with no reading
in its span is left out; a session with no readings sends none of it (never a
zero). A session the wrist created and one the phone ended carry it alike, and
the phone already reads these fields for any watch
(`lib/core/services/watch_session_importer.dart`), so nothing changes there.
`test/wear_heart_rate_session_end_test.dart` proves it: the window, the 1 bpm
floor, the non-number and the other kinds by S-31001 `the window keeps the
readings at both ends and ignores the rest` and `each non-qualifying reading
alone gives null`; the set block and its span by S-31003 `blocks come out in
the order they began, each over its span` and S-31004 `the tie at 10:20 breaks
by entryId, and each block leads from its own effort`; the pair and the block
pairs on the entry by S-31005 `a wrist-created session with readings over
every span`; the absences by S-31006 `a session with no heart-rate samples
sends none of the keys` and `readings outside every block span keep the
session pair only`; the followed end and the phone's deletions by S-31007 `a
followed session carries the pair and followed: true` and `a set the phone
deleted is not a block member`; the validator's acceptance by S-31008 `a
session_end the engine builds passes its own validator` and `a hand-built pair
above its maximum is refused`; the pair's bounds and the session's isolation
by S-31009 `equal readings average to exactly their value` and `an earlier
session's sets and a skewed reading never reach the next session's end`. `test/wear_heart_rate_per_effort_test.dart` (plan 311) proves what follows.

Each timed, round and hold entry carries its own heart rate — the average and
the maximum over that entry's own window, measured from the readings stored at
the moment it is logged and never again; a set carries none; an entry with no
reading in its window carries none (`S-31105 a timed effort carries its
window's heart rate` `readings inside the window land on the entry`,
`a window nothing was measured over adds nothing` and `a set has no window of
its own and carries nothing`; `S-31106 a hold carries its window's heart rate
too` `the pair sits beside the extra load the hold carried`).

a round leaves its paused stretches out — the round's heart rate skips the
stretches its countdown was paused (a pause lasts from the moment it began to
the moment the countdown ran again; the instant it resumes counts again:
`S-31101 the pause interval is half-open` `readings inside the pause are left
out, the resume instant is kept`, the pauses read from the timer's rows by
`S-31102 the pauses of one timer, read from its rows` `a pause ends where the
timer next ran again`), and the round also carries `pausedMs`, the time the
countdown spent paused — an open pause counted up to the round's end, never
longer than the round, absent when zero or when no countdown ran
(`S-31103 a round's pausedMs` `an accumulated pause alone is what it
accumulated`, `an open pause is counted up to the window's end` and `the pause
is never longer than the window`; `S-31107 a round leaves its paused stretches
out` `a paused round keeps only the readings outside the pause and sends
pausedMs`, `a never-paused round counts every reading and sends no pausedMs`
and `a round paused for the whole window sends no pair and a full pause`;
`S-31109 the corners the mutation pass found` `rows handed over out of order
read the same pauses`, `a later resume wins over the paused row's own stop`,
`an open pause is counted up to the stop, not to the window's end` and
`a negative accumulated pause counts as none`). The engine hands the summary
a timer's rows (`S-31104 the engine's timerRows` `one timer kind of the
current session, in append order`), and the emission validator accepts every
logged entry and refuses a `pausedMs` above its window (`S-31108 the emission
validator accepts every logged entry` `the entries of S-31105..S-31107 pass
the shared schemas` and `a round whose pausedMs exceeds its window is
refused`). Steps go on a timed entry only, on Wear as on Apple (plan 340
group D: `test/wear_steps_test.dart`,
`S-34009 only a timed entry carries steps`; the steps section below).

## The route (plans 326a, 327, 328 and 329)

The Wear wrist now records the GPS route of a run, for the Apple wrist's own
rules (a port of `WatchRouteKeeper.swift`, plans 68 and 76), in
`lib/watch/sensors/watch_route_keeper.dart` (`WatchRouteKeeper`,
`WatchRoutePoint`, `WatchRouteVerdict`, `WatchRouteResult`). A fix enters when
its coordinates are valid, its accuracy is within 0 to 50 metres, it is not
before the session began, it is strictly later than the last accepted fix, and
it is at most 20 metres per second from that fix — the first fix is exempt from
the speed rule, and a rejected fix never becomes the reference
(`test/wear_route_keeper_test.dart`, group `S-32601 gates`, each test name starting with `S-32601`: `accuracy 50.0
enters; 50.1, -1 and NaN refused`, `coordinates out of range or NaN refused`,
`a fix before began refused; began itself accepted`, `a fix not later than the
last accepted refused`, `19.46 m/s enters; 22.24 m/s refused`, `the speed is
measured from the last accepted fix, not the first`, `a refused fix never
becomes the reference`, `the first accepted fix is exempt from the speed
rule`). When measuring stops, the route is kept only with at least 2 accepted
points and one at least 50 metres from the first (exactly 50 counts) — a
stationary or treadmill workout (any route that never gets that far from its
first point), a single fix, or no fix saves nothing — and a kept route longer
than 1,000 points is thinned, first, last and every k-th between
(`test/wear_route_keeper_test.dart`, group `S-32602 verdicts`, each name starting with `S-32602`: `never opened or
opened with no fix: none`, `one fix: discard, points empty`, `two fixes 48.93 m
apart: discard`, `injected distance exactly 50.0: save; 49.999: discard`, `a
second close answers the same verdict with no points`; group `S-32603
thinning`, each name starting with `S-32603`: `4000 points thinned to at most 1000, first and last kept`, `1001
points thinned, first and last kept`, `1000 points unchanged; 999 unchanged`,
`a 3000-point saved route closes save, thinned to 1000`).

The location event from the watch app is a raw fix (plan 334): `latitude`,
`longitude`, `accuracy` and `timeMillis` (the fix's own UTC time in
milliseconds), built in `WearSensors.kt`
(`android/app/src/wear/kotlin/dev/sasha/omnitrain/WearSensors.kt`) from every
fresh fix, with no total and no accuracy gate there: the route keeper's 50 metre
gate and the distance tracker's 30 metre gate are both applied in Dart, to the
same fix
(`test/wear_route_recording_test.dart`, group `S-32604 the location event is a
raw map over the channel`, test `the WearSensors.kt source sends every fresh fix
raw` — a source guard on the Kotlin text only: no test compiles it and
this Mac has no Android SDK, so an Android build on a machine with the SDK is
still owed, and what real fused-location fixes do on a watch is an owner check
recorded with plan 329 (check 43), not claimed here). `WearSensorSource.location()`
accepts that map and drops a bare number, a total and a map missing a key
(`test/wear_route_recording_test.dart`, group `S-32604`, tests `the map becomes
a raw fix with coordinates and no total` and `a bare number, a total and
incomplete maps are dropped`; `test/wear_sensor_source_test.dart`, `S-29704`).
The recorded `gps` sample is the tracker's total: a fix the tracker refuses
stores nothing, and the first fix of a start is only the origin
(`S-33404` tests `the stored gps sample is the tracker total, nothing from a
refused fix` and `a new start measures from its own origin`; `S-33406 the route
keeps a 40 m fix the distance refuses`).

The recorder (`WatchSensorRecorder`) owns the keeper: it opens it when distance
measuring starts, at the session's start time, feeds it every fix that carries
all four of latitude, longitude, accuracy and time, closes it when measuring
stops, and `takeRoute()` returns the saved points once — a second call, and a
route that did not qualify, answer null
(`test/wear_route_recording_test.dart`, group `S-32605 the recorder feeds the
route keeper`: `a moving run saves the route, taken once`, `a standing workout
saves no route`, `a session that never measures distance touches no keeper`,
`a coordinate-less fix records its total and joins no route`, `takeRoute is
null while the session is still measuring`, `a new start clears the untaken
route`, `a fix taken before the session started never enters the route`, `a fix
worse than the accuracy gate never enters the route`). The route is held in
memory only: a process kill mid-run loses it and the workout still saves, with
no map.

What this does not do yet: nothing shows the route. The route is now
sent: when the engine captures a `completed` session's end it asks the
recorder's `routeFor(sessionId)` — while distance is still being measured the
answer comes from the keeper's `peek()`, after `stop()` from the saved route —
and puts the points on the end's optional `route` field (`routeSource`, with a
point before the start dropped and a route of fewer than 2 points left over not
sent at all), thinned to the keeper's 1,000-point cap. The phone accepts the
field and stores it with the session (plan 328) and the phone writes it into Health Connect (plan 329)
— so a Wear run on an Android phone with Write workouts on is meant to show its
route in Health Connect, in an app that reads routes (OmniTrain itself still
draws no map); that is not yet proven on a device (owner check 43, below), and
the phone and watch builds must be installed together: a phone that
does not know the field refuses a whole frame carrying it as
`unexpected_field`.

The stored copy is temporary: once Health Connect has the route the phone
deletes it (`WorkoutRepository.deleteSessionRoute`, plan 341;
`test/wear_route_copy_dropped_test.dart`:
`S-34101 a stored route attached at completion leaves no copy`); a route
Health Connect could not take — the route permission declined, Health Connect
unavailable, Write workouts off, or a platform with no route support — stays
stored for a later `onRouteAttached`, and so does a route whose points all fall
outside the phone session's own window (it never attaches, so its copy stays
until a rewrite widens the window).

Verified by `test/wear_route_keeper_test.dart` (S-32601 gates, S-32602
verdicts, S-32603 thinning, S-32703 peek) and `test/wear_route_recording_test.dart`
(S-32604 the location event and its source guard on the Kotlin text, S-32605 the
recorder), `test/wear_route_wire_test.dart` (`S-32701 the engine asks the route
source for a completed end`: `a completed own session carries the route,
validator accepted`, `an abandoned session carries no route key`, `a point
before the start is dropped, a short or empty route none`, `the source is asked
with the ended session's id`; `S-32705 the recorder and the engine wired as
wear_main wires them`: `the end carries the route while the sensors are still
running`, `the route survives the sensors being stopped first`, `a standing run
sends no route`, `wear_main.dart builds the recorder as a variable and wires
it`), `test/sync_protocol_route_test.dart` (`S-32704 a route of 1,000 points
conforms`, `S-32704 a route of 1,001 points is one constraint violation`,
`S-32704 a route of 2 points conforms; 1 point does not`, `S-32704 the
unchanged valid route fixture conforms`), `test/sync_protocol_fixtures_test.dart`
(group `S-001 fixtures`, one test per manifest fixture, including the route
fixtures) and `test/watch_energy_import_test.dart` (group
`measured energy through the watch importer (${harness.name})`, test `S-32706 a
completed end that also carries a route still imports its finish and its
energy`); the Swift half of the 1,000-point bound is
`SyncProtocolValidatorTests.testS32704ARouteOverOneThousandPointsIsRefused`.
The phone's stored route is verified by `test/watch_route_import_test.dart`
(group `the wrist's route through the watch importer (${harness.name})`:
`S-32804 a completed wrist-created end with the route and the measured energy
stores both`, `S-32805 an end that carries only a route stores the route
without the summary`); the copy's life after the attach is verified by
`test/wear_route_copy_dropped_test.dart` (`S-34102 an attach answered false
keeps the copy and a later onRouteAttached deletes it`,
`S-34103 a delete that throws keeps the copy and nothing throws`,
`S-34104 a moved end after the copy was dropped writes without a route`,
`S-34106 write disabled or a non-sink platform keeps the route`).

43. (owner) on a real Wear watch with GPS and an Android phone, the phone and
watch builds installed together: switch Write workouts off and on once after
installing this build — the extra Health Connect sheet appears (exercise
routes, reading exercise). A 10-minute outdoor walk or run saved on the watch
shows in Health Connect with its route, in an app that reads routes; a standing
workout has none; declining the second sheet keeps the workout without a
route. If the route does not appear there, the plugin's route builder may need
a small Kotlin writer in the phone app: a separate plan.

## Steps on the Wear wrist (plan 340, group D)

The Wear wrist counts steps in every session the user allows physical
activity for, as the Apple wrist does, and a timed effort — a run, a timed
block — reaches the phone with the steps taken during its own window
(`test/wear_steps_test.dart`, `S-34009 a timed effort carries the step total
of its own window`). Nothing on the wrist's screen shows a step total and no
live frame carries one: the steps stream feeds the recorder alone
(`test/wear_steps_test.dart`, `S-34019 the recorder stores each count and
stops listening at stop`). A set, a hold and a round carry none, because the
wire accepts `steps` for a timed entry only, and a watch or exercise type
that does not report steps sends none (`test/wear_steps_test.dart`,
`S-34009 only a timed entry carries steps`;
`test/wear_steps_native_test.dart`, `S-34010 the workout asks for the step
total (source guards)`).

In Dart, `WatchSensorSummaries.steps`
(`lib/watch/session/watch_sensor_summaries.dart`) sums the platform's
cumulative counter the Apple way: the chain starts at the last count before
the window (zero when there is none), a count smaller than the one before is
a restart so the new count is itself the steps since, a measured zero is
zero and is sent, a window with no count inside it is null, and non-finite
and negative counts are ignored (`test/wear_steps_test.dart`, group
`S-34009 the steps chain`, tests `S-34009 steps sums a window from the
cumulative counter`, `S-34009 a smaller count is a restart`,
`S-34009 a measured zero is zero and no sample is null`,
`S-34009 no step sample inside the window sends no steps`).
`WatchLoggingState._sensorSummary` puts the total on a timed entry when its
window has one (same file, `S-34009 a timed effort carries the step total of
its own window`).

The recorder stores each count as a `steps` sensor sample and cancels the
subscription at `stop`; the source is `WatchStepsSource`
(`lib/watch/sensors/watch_sensor_recording.dart`), a separate optional
interface like `WatchEnergySource`, and no count is asked of a source
without the interface or with the permission refused
(`test/wear_steps_test.dart`: `S-34019 the recorder stores each count and
stops listening at stop`, `S-34019 a refused or absent steps source records
none`). `WearSensorSource` (`lib/watch/sensors/wear_sensor_source.dart`)
streams the event channel `omnitrain/wear_sensors/steps` and answers
`stepsPermission` through `activeEnergyPermission`, so there is one prompt
and one remembered refusal for calories and steps together
(`test/wear_steps_test.dart`: `S-34019 the Wear source streams the numbers
of its steps channel`, `S-34019 the Wear source asks for steps through the
activity permission and remembers one refusal`).

The Kotlin half clones the calories' one and is guarded as source text
(`test/wear_steps_native_test.dart`, groups `S-34010 the Kotlin steps stream
(source guards)`, `S-34010 the workout asks for the step total (source
guards)` and `S-34010 the registrar builds the stream (source guards)`):
`StepsStream.kt` is a clone of `EnergyStream.kt` on the steps channel,
`WearWorkout.kt` requests `DataType.STEPS_TOTAL` with the calories only when
the physical-activity permission is held and the exercise type supports it,
one `metricsCallback` forwards calories and steps, and an adopted exercise
reports both. One limit to say plainly: because steps share the calories'
permission answer, a watch whose Health Services does not support the
calorie total answers `unavailable` for steps too.

Not proven here: the Kotlin has never been compiled on this Mac (no Android
SDK; it is built on the Windows machine), and the `androidx.health.services`
names (`DataType.STEPS_TOTAL`, `getData(...)?.total`) are unchecked against
the library. How Health Services reports steps on a real watch, and the
number the phone shows for a run, are owner check 58 in
[the parity checks](wear_os_app_parity_checks.md).

## The heart-rate series on the session end (plan 348)

A completed Wear `session_end` now also carries `heartRate`: 2 to 360 points
`{tMs, bpm}`, oldest first, `tMs` whole milliseconds from the session's start
and `bpm` a number from 1 to 300, built by
`WatchSensorSummaries.heartRateSeries`
(`lib/watch/session/watch_sensor_summaries.dart`) and added by the engine's
`_sessionEndEvent` (`lib/watch/session/watch_session_engine.dart`) — the
window, the 1-to-300 bounds, the two-reading minimum, the absences for an
abandoned or discarded session and the thinning of more than 360 readings
into 360 equal buckets at their mean time and mean bpm are
`test/wear_heart_rate_series_test.dart` (groups `S-34801 the series the
summaries build` and `S-34802 the engine sends the series on a completed end
only`: `S-34802b an abandoned session sends no series`, `S-34802c a session
the phone discarded sends no series`, `S-34802e one reading or none sends no
series`, `S-34802d a followed completed session carries its series`). The
wire takes the field on a `session_end` alone, 2 to 360 points and 1 to 300
bpm (`test/sync_protocol_heart_rate_test.dart`, the `S-34803` tests;
`test/sync_protocol_fixtures_test.dart`, group `S-001 fixtures`; the Swift
half `SyncProtocolValidatorTests.testS34803AHeartRateOf361PointsIsOneConstraintViolation`),
and the emitted frame of a completed end passes the schemas
(`test/wear_heart_rate_series_test.dart`, group `S-34804 the emission
validator accepts a completed end with a series`). Nothing is drawn in
OmniTrain: the phone accepts the frame and, since plan 349, stores the series
with its session (`test/watch_heart_rate_import_test.dart`, group `S-34904`),
and since plan 350 writes it into Health Connect (the next section), and an
end that carries one still imports its energy and its finish
(`test/watch_energy_import_test.dart`, test
`S-34805 a session_end that carries a heart-rate series still imports its
energy and its finish`). Not
seen on a real watch: owner check 49 in
[the parity checks](wear_os_app_parity_checks.md), with plans 333b and 333c,
and the phone and watch builds installed together — a receiver that does not
know the field refuses the whole frame.

## The heart-rate line in Health Connect (plan 350)

On an Android phone with Write workouts to Health on, the phone writes a Wear
run's stored heart-rate series into Health Connect for the workout's span:
the series a session completes with is written right after the workout and
the route, and the stored copy is deleted once the write succeeded, while a
write that fails or is refused keeps the copy for a later write
(`test/wear_heart_rate_health_sync_test.dart`, group `S-35004 onSessionCompleted
writes the stored series`, test `a completed session writes its stored series
after the workout and deletes the copy`, and test `no stored series, write
disabled, a failed workout write and a refusing sink write nothing or keep
the copy`), and a series that arrives after the session is written once for
the session, from the inbox pass, without the pass waiting for the write
(`test/wear_heart_rate_health_inbox_test.dart`, group `S-35006 the inbox
hands the series on`, tests `a pass that stored a series calls
onHeartRateAttached once` and `the inbox does not wait for the write`;
`test/wear_heart_rate_health_sync_test.dart`, group `S-35005
onHeartRateAttached`, tests `writes once for a ledgered session` and `two
concurrent calls write once`). The write is one Health Connect record per
reading, made sequentially: the value is rounded to a whole bpm, each record
spans one second from its reading, and the record carries the deterministic
id `omnitrain-hr-<sessionId>-<index>` with version 1, so a repeated write
updates the records in place; the first failed call stops the rest, and
fewer than two points and iOS write nothing
(`test/wear_heart_rate_health_gateway_test.dart`, group `S-35001 writeHeartRate
over the channel mock`, tests `S-35001 writeHeartRate on Android writes one
record per reading in order`, `S-35001 the first failed write stops the rest`
and `S-35001 fewer than two points and iOS write nothing`). Switching the
toggle on asks one more Health Connect sheet, Android only, for heart-rate
write after the workout and route ones, and its answer never decides the
toggle — declining it keeps everything else working and writes no line
(`test/wear_heart_rate_health_gateway_test.dart`, group `S-35003
requestWritePermission asks the heart rate third`, test `S-35003 Android
asks the heart rate third and never lets it decide`, and test `S-35003 the
manifest declares the heart-rate write`); someone who already had the toggle
on must switch it off and on once, the step owner check 49 in
[the parity checks](wear_os_app_parity_checks.md) asks for. Points outside
the session's window are dropped and fewer than two remaining points write
nothing (`test/wear_heart_rate_health_sync_test.dart`, group `S-35004
onSessionCompleted writes the stored series`, test `points outside the
window are dropped`), and a rewrite of the workout — the end moved, measured
energy arrived — writes the series no second time, because the copy is gone
and the records update in place (`test/wear_heart_rate_health_sync_test.dart`,
group `S-35007 the delete paths`, test `a rewrite does not write the series
again`). Deleting the session deletes this app's heart-rate records of its
span, whether or not the ledger names the session, and a session without an
end or the toggle off deletes neither
(`test/wear_heart_rate_health_sync_test.dart`, group `S-35007 the delete
paths`, tests `deleting a session deletes the workout and its heart-rate
records`, `deleting a session the ledger does not name still deletes both`,
`a session without an end and a disabled toggle delete neither`). Nothing is
drawn in OmniTrain, and the iPhone is unchanged — the Apple watch saves its
own heart rate to Apple Health. Not proven here: Health Connect accepting
360 one-second records, the speed of 360 sequential plugin calls, the
heart-rate chart in an app that reads the line, and the manifest in a build
(no Android SDK on this Mac) — owner check 49 in
[the parity checks](wear_os_app_parity_checks.md).

> **Doc freshness** - Derived from `lib/watch/` and `android/app/src/wear/` on 2026-11-27. If a claim here disagrees with the source, the source wins.
