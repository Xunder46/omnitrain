# The Wear OS App

**Scope.** The Android wrist app: its build target, the shell that hosts the
wrist surfaces, and the radio that carries frames between the two devices. The
client it hosts is the shared Dart wrist code in `lib/watch/` — the same engine,
storage and surfaces the watchOS package mirrors — so this page is about the
shell, the transport and the Android build, not about what the wrist logs. What
a wrist session becomes on the phone is
[Watch Session Capture](watch_session_capture.md); which session is whose across
the two devices is [Watch Session Sync](watch_session_sync.md); the models the
wrist stores are in [Data Models — watch](data_models_watch.md); the hands-on
guide to installing and exercising either wrist is
[Wearable App — Setup and QA](watch-app-setup-and-qa.md). The Apple shell and the
Swift client are described in
[State Management — the Wrist's Half](state_management/watch_surface_wrist.md).

## Two devices, one project

The phone app and the wrist app are the same Flutter project. What separates
them is an Android product flavor and a Dart entry point:

| | Phone | Wear OS |
|---|---|---|
| Flavor | `phone` | `wear` |
| Entry point | `lib/main.dart` | `lib/watch/wear_main.dart` |
| Manifest | `android/app/src/main/AndroidManifest.xml` | the same, merged with `android/app/src/wear/AndroidManifest.xml` |
| Advertised capability | `omnitrain_phone` | `omnitrain_wear` |
| Minimum SDK | 26 | 30 |
| It has, the other does not | the whole app | the watch feature in its manifest |

Both flavors keep the application id `dev.sasha.omnitrain`, so one Play listing
is meant to carry both and the watch feature is what routes one of them to a
watch. The wrist bundle's version code is the pubspec build number plus
100000, so the two uploads never collide, and its manifest declares
`com.google.android.wearable.standalone` false (a companion, as on Apple).

```
flutter build apk --release --flavor wear -t lib/watch/wear_main.dart
flutter build appbundle --release --flavor phone
```

Every Flutter build has to name a flavor now, including the release workflow and
the pre-release gate (`scripts/pre_release_check.sh`), which look for the
flavored artifact first and an unflavored one second so an artifact left by an
older build is still inspected.

## The radio

`packages/omnitrain_watch_link/` is one plugin over two platforms:
`WCSession` on iOS, the Wear data layer on Android. The Dart side
(`WatchLink`, two channels) is the same for both, so every layer above it —
`WatchConnectivityChannel`, `WatchConnectivityTransport` and the phone's watch
graph — is platform-blind.

The Android half runs on **both** devices, because both apps compile it. It
learns which role it is playing from the device's own feature set, and it looks
for the peer by the other side's capability. The two capabilities are declared
in each flavor's `res/values/wear.xml`, so a peer that is installed is known
before it ever launches a sync.

The five calls mirror the watchOS plugin: `status`, `sendMessage`,
`transferUserInfo`, `outstandingTransfers`, `cancelTransfers`. The four event
kinds are the same: `message`, `userInfo`, `reachability`, `state`.

Where the two platforms differ is the queue. watchOS has `transferUserInfo` and
`outstandingUserInfoTransfers`; Android has the data layer, so a queued frame
becomes one data item under its own `messageId`, carried when the two devices
next meet. One rule follows from that and is worth knowing when reading the
transport's queue tests: a data item is deleted by whichever side takes it, so
the sender's list of outstanding frames shrinks when the peer receives one, not
only when the sender withdraws it.

A queued frame is read back with its lifecycle state and its sentAt: the plugin
decodes each item's stored frame, so the transport can tell a terminal lifecycle
from a live one and a newer copy from an older one
(`test/watch_link_package_test.dart`, group `S-29414`).

A frame queued while the app was closed is read when the app starts. The data
layer raises a change event only to a listener that is attached when the item
arrives, so each time the plugin attaches it also lists the items waiting and
takes each one the way a change event does: emitted to Dart, then deleted. This
holds on the watch and on the Android phone. The plugin's source guards are in
`test/watch_link_start_up_read_test.dart`; no background service is built, so a
watch whose app is closed updates at its next open, not before.

A frame is serialized as JSON on Android rather than carried as a property list,
with explicit nulls preserved, because the protocol uses a null to clear a
timer.

## The shell

`WearApp` (`lib/watch/app/wear_app.dart`) is what the wrist launches. It is
handed an engine, the start paths, the nutrition state, the orchestrator and the
transport — everything injected, which is what lets a desktop test build it over
an in-memory store and a fake link.

It decides one thing: which surface is on screen. A running session shows the
logging surface; a running rest shows the rest surface; anything else shows the
start surface. Nutrition is pushed over the top, so the platform's own back
gesture returns to the session. The shell reaches its navigator through its own
key (`navigatorKey` on `WearApp`), which is what lets the start surface's
nutrition quick-log open (`test/wear_app_test.dart` `S-28137 the Log food
button opens the nutrition screen through the shell navigator`); before that
repair `Navigator.of(context)` had no navigator above the shell. While a session runs, one rebuild a second keeps
countdowns and the rest clock moving, including for a session restored at
launch; with nothing running — and once a session ends from the menu — there is
nothing to tick (`test/wear_menu_screen_test.dart`
`S-28136 after End the shell stops its one-second ticker`).

The shell owns three things besides layout:

- **The launch sequence.** Restore the engine, the start paths and the nutrition
  state from the wrist's own storage, then start the radio and catch up.
- **Inbound frames.** A request frame asking for the wrist's state is answered
  with the wrist's snapshot; every other frame goes to `WatchSyncOrchestrator`,
  which routes it to the roster catalogue, the food list, or the engine. Frames
  are handled one at a time in arrival order.
- **The app's own lifecycle.** A resumed app catches the wrist up when the phone
  is reachable.

`WearWatchTransport` (`lib/watch/app/wear_watch_transport.dart`) is the wrist's
radio over the link package. Reachability is the platform's answer, re-read
rather than cached; a durable frame — a logged observation, a lifecycle message,
a session start, or the snapshot of a workout still running — is handed to the
OS queue when the radio refuses it, and anything else is reported and dropped
for the next sync to re-send. Only the newest copy of a workout waits: a
snapshot replaces the session's queued snapshots, a lifecycle its non-terminal
lifecycles, and a terminal lifecycle (`completed`, `abandoned`) replaces both and
is never stale; a copy stamped later than the frame wins and the frame is not
queued; a logged observation is never withdrawn; a snapshot or lifecycle that
goes out live withdraws the older copies still waiting
(`test/wear_queue_newest_test.dart`). Its durability table and its
newest-copy rule are the same ones the Swift `WatchConnectivityBridge` uses.

A late phone snapshot cannot pull the wrist back to the exercise it just left
(plan 317). When the wrist has moved itself — a pager jump or the menu —
a snapshot that names the exercise it left and was sent less than
10 seconds after the move keeps the wrist where it is; the rest of the
snapshot still applies. A snapshot naming a third exercise, one sent 10 s or
more later, and a phone lifecycle or structure change still move the wrist.
The wrist remembers its last 8 moves in memory only, so a relaunch forgets
them, and a held position is noted once in the diagnostics log as
`position_kept kept=<slot> echo=<slot>`. Pinned in
`test/wear_position_echo_test.dart`: contract cases `S-31701 an echo of the
slot just left, sent after the move, is held`, `S-31703a just inside the
window the echo is held` and `S-31703b exactly at the window the snapshot is
the phone's own decision and applies`, `S-31716 the most recent time the slot
was left is the one that counts` (groups `S-31701..S-31709, S-31715 the
contract table`, Mock and Hive), `S-31703 the 9th move evicts the first, so
an echo of the slot it left applies`, `S-31713 after restore the echo of a
applies and moves the wrist to a`, `S-31714 the held echo of S-31701 writes
exactly one position_kept with the slot ids and no exercise name`, and
`S-31711 a hold logged on a, the move to b, the echo, then the next hold
logged names sx-b` in the group `S-31711 the owner's chain, from the hold log
to the hold start`.

The wrist stores everything in its own Hive directory (`omnitrain_watch`), so a
watch never shares a box with anything else on the device.

## The Start screen

The Start screen (its layout on a small watch), the planned-workout button and the four modality start buttons moved to [The Wear OS App: the Start screen](wear_os_app_start.md); the exercise list those buttons open is described there and under the exercise menu below.

## The exercise menu

`WatchMenuScreen` (`lib/watch/logging/watch_menu_screen.dart`) is the wrist's
session menu, the Dart counterpart of the Apple client's `WatchMenuView`, built
on `WatchMenuState` in the same directory. It lists one row per exercise in
ladder order — the exercise's name, with `N logged` under it when N is above
zero and never a `0 logged` — and marks the current exercise, which the screen
draws as the prominent row (`test/wear_menu_screen_test.dart`
`S-28122b the current exercise is the prominent row`); the rows and counts are
`WatchMenuState.rows` (verified by `test/watch_menu_state_test.dart`
`S-28110 rows are the ladder in order, with the position and the counts`).
There is no remove control: a removal arrives only when the phone removes an
exercise, and the row is gone within a second
(`test/wear_menu_screen_test.dart`
`S-28122 the menu lists the ladder, the actions, and no remove control`,
`S-28133 a slot the phone removed vanishes, and its stale row tap does nothing`,
`S-28135 a session whose only slot was removed keeps its actions`). The
menu's End
ends through the effort-rating state when the shell wires one (D-28503).
It ends the session and asks the question when one is owed
(`test/wear_effort_rating_screen_test.dart`
`S-28513 the menu's End goes through the rating state`).

While a hold, a round or a timed (elapsed) work clock runs, the exercise rows
are disabled and the caption `An effort is running` says why; a running rest
never locks them, and the three actions are never disabled (the lock's halves
by `test/watch_menu_state_test.dart`
`S-28112a a running elapsed clock locks the menu`,
`S-28112b a running hold locks the menu`,
`S-28112c a running round locks the menu`,
`S-28112d a running rest never locks the menu`,
`S-28112e a stopped work clock never locks the menu`; on the screen by
`test/wear_menu_screen_test.dart`
`S-28127 a running hold shows the caption, locks the rows, spares the actions`,
`S-28127b once the hold stops the menu refreshes and the rows work`).

A tap on a row jumps to that exercise and closes the menu
(`test/wear_menu_screen_test.dart`
`S-28126 tapping a row jumps and closes the menu`; the engine move by
`test/watch_session_menu_engine_test.dart`
`S-28101 selectExercise moves to the named slot and announces it once`).
`Add Exercise` opens the exercise list; the pick is appended at the END of the
ladder and the user stays on the exercise they were on
(`test/wear_menu_screen_test.dart`
`S-28128 Add Exercise appends at the end and keeps the position`; the engine
call by `test/watch_session_menu_engine_test.dart`
`S-28103 addExerciseToEnd appends last and keeps the position`), and the list
ignores a second tap inside the same frame (`S-28134 a double-tap in the Add
list adds exactly one slot`, `S-28134b two picks raced inside one frame add
exactly one slot`: the second tap must not pop the menu under the list either).
The picker's default, which the start screen's free-workout list uses, is
unchanged: its pick still moves to the new exercise (`S-28131 the picker
default follows the pick on a live session`, `S-28131b a keepPosition pick
never moves the session`; the start screen's own call site is not pinned by a
test).

End Session asks Finish Workout? only when a logged effort or a running work clock is there
(verified by `test/wear_menu_screen_test.dart`
`S-28123 End with a logged effort asks Finish, cancels, then finishes`); with
neither it asks the discard question instead (`S-28124 End with nothing logged
asks the discard question`), and the rule's two halves are `hasWorkToSave`
(`test/watch_menu_state_test.dart`
`S-28118a one logged effort gives End something to save`,
`S-28118b a running work clock gives End something to save`,
`S-28118c an untouched session has nothing to save`).
A clock the phone started is not logged by the wrist's End
— the Wear wrist starts no work clock of its own — but a running one still
counts as work to save, so a wrist Discard cannot abandon the phone's copy
(`S-28118b ...` above; the entries a Discard keeps by
`S-28117 Discard abandons the session and keeps the entries`).
`Discard Session` asks `Discard session?` and abandons the session, and the
entries already logged stay in history
(`test/wear_menu_screen_test.dart`
`S-28125 Discard asks first, cancels without change, then abandons`).
The Finish and Discard questions are a full-screen page
rather than a centred dialog, which did not fit a watch (the screen tests above
exercise both questions and their cancel-and-confirm halves; the page is as big
as the app and not a centred dialog: `S-28123c the Finish question is a
full-screen page, not a dialog`; dismissing one
without a button confirms nothing: `S-28123b dismissing the Finish question is
not confirming it`; a phone ending the session closes the question page too:
`S-28129b the phone ending the session closes the question page too`).

The menu closes by the system back gesture, a successful jump, Finish or
Discard, and it closes by itself when the session stops being active — the
phone ended it — after which, and after a Finish or a Discard, the start
surface shows. A refresh once a second is what notices a clock the phone
stopped, a slot the phone removed, or a session the phone ended
(`test/wear_menu_screen_test.dart`
`S-28129 the phone ending the session closes the menu by itself`,
`S-28127b ...`, `S-28133 ...` above).

On a screen under 260 dp tall the logging surface takes a compact look
(the 192 dp and 227 dp watches); a larger screen — the phone-sized
desktop harness, tests at 800x600 — keeps the old layout exactly
(`S-28207 the large layout is unchanged at 800x600`). The compact look:
the value rows are tighter — smaller numerals, step buttons 36 dp, and
the unit joins its label on one line (`Load · kg`,
`S-28208 a compact row joins its label and unit`); the countdown line
and the sensor line share one line (`S-28204 the worst compact header
fits 192x160`); the one button (`Start`, then `Log`) is 40 dp tall (large: 56) and the
shell's `Menu` button 32 dp (the large look: at least 48), with 2 dp
between them (`S-28202 <kind> at <size> dp: Log and Menu are on
screen`, run for all four effort kinds at 227 and 192 dp); if a
crowded header still leaves the rows too little room they scale down
instead of overflowing, the rows never taking the drag away from the
crown or a swipe (`S-28204b the rows scale down inside their space
when the header is crowded`). Nothing overflows on any of the four
effort kinds at 227 or 192 dp
(`S-28201 <kind> at <size> dp lays out without overflow`), `Log` still
logs one set (`S-28206 tapping Log logs exactly one set at 192x192`),
the step buttons and the crown still dial
(`S-28205 the compact rows stay dialable: tap and crown`), and the
rest surface (Next, Menu) fits both sizes
(`S-28207b the rest surface fits at <size> dp`). The compact controls
sit below the 48 dp Wear touch guideline (`Log` 40, `Menu` 32, the
step buttons 36), and the round bezel clips the corners of a
full-width button; both are owner checks on a real watch (item 5 of
"Checks on a watch" below)
(decisions D-28201..D-28207 in plan 282; guarded by
`test/wear_logging_layout_test.dart`). To see the menu without a watch,
`flutter run -d macos -t lib/watch/debug/wear_menu_debug_main.dart`
opens a 227x227 round-clipped window over a running three-exercise session on
an in-memory store, with a Back button and Esc standing in for the watch's
swipe-back; the radio fails quietly there (no native link). It shows layout
and flow, not the round bezel or the watch's pixel density
(verified by `test/wear_os_config_test.dart`, group
`S-28132 the Wear menu harness`,
`is a QA entry point no production file imports`).

## The phone's settings, the effort rating and the accent colour

The phone's settings, the effort rating and the accent colour moved to [The Wear OS App: the phone's settings](wear_os_app_phone_settings.md), with their tests and their owner checks (6, 7 and 8 below).

## The exercise pager

With a session of two or more exercises the logging surface shows one exercise and a small `n/N` counter right after its name. A horizontal swipe moves to the neighbouring exercise: to the left for the next one, which slides in from the right edge, to the right for the previous one, which slides in from the left. A swipe past either end does nothing, a drag shorter than 24 points does nothing, and a vertical drag belongs to the value rows. While a work clock (elapsed, hold or round) runs there is no paging: the swipe gives a short vibration and the words `An effort is running` for 1.5 seconds. A move the user did not make (the phone, the menu, the rest screen's Next) shows the new exercise at once, with no slide, and with the system's reduced-motion setting the slide is a plain fade. The rest surface is not paged.

The rule is the Apple wrist's, described in [The Watch Surface: the Wrist's Exercise Pager](state_management/watch_surface_wrist_pager.md): the pager is a rule over the menu, so a settled swipe is the menu's own jump (`WatchPagerState` in `lib/watch/logging/watch_pager_state.dart`; the widget is `WatchLoggingPager`). Three things differ on Wear, each a decision of [plan 287](plans/2026-11-21-287-wear-swipe-pager-plan/2026-11-21-287-wear-swipe-pager-plan.md). There is no focus: the Apple wrist shows the swiped-to page before the engine has moved, while here the swipe awaits the jump and the logger ignores touches until it lands, so `Log` cannot write to the exercise being left. A second swipe during that jump is ignored. And the pager binds no rotary input: the value rows keep it.

## The personal bests and the water count

The phone's standing bests (`bests_down`, the new-PR banner) and the day's water (the water bar and its taps) moved to [The Wear OS App: the personal bests and the water count](wear_os_app_water_and_bests.md); the sections moved whole.

## The workout summary

When the wrist ends a workout that holds at least one logged effort, and the app saw that workout running, a screen titled `Workout done` follows the effort question (when the phone asks for one; Skip leads to it too): `Time 12:34` (`h:mm:ss` from an hour), `Sets 12` (`Efforts 2` when the workout holds a timed effort, a round or a hold), `Avg HR 128 bpm` only when the wrist holds heart-rate readings stamped inside the workout, and a `Done` button that returns to the start screen (`lib/watch/logging/watch_workout_summary.dart`, plan 292; the rule is the Apple wrist's, plan 66a). A workout ended with nothing logged, an abandoned or discarded one, one the phone ended, and one that ended while the app was closed show nothing; a workout that starts while the summary is up replaces it. The wrist reads the heart rate from Health Services (plan 298), so the heart-rate row shows once a reading has been stored. A heart-rate permission that was refused, or a workout that did not start, adds one line under the summary's rows — `No heart rate, sensor permission is off` or `No heart rate, the workout did not start` (plan 319; [The Wear OS App: sensors](wear_os_app_sensors.md)). The summary is local: nothing is sent or stored, and it does not survive a relaunch.

## The logging screen on a round watch

On a screen shorter than 260 dp the logging screen's header is centred and starts 22 dp from the top: the name row (the exercise name and the `n/N` counter) is at most 112 dp wide, so a long name ellipsizes, and the merged countdown and sensor line is at most 144 dp wide, so both lines have all four corners inside the visible circle of a 192 or 227 dp round face (`WatchLoggingScreen`, plan 301). Before this the header was left-aligned at the top-left, outside the circle, and the first words of the name and the heart-rate number were cut off (seen on the emulator). The value rows, which already scale down to the room they are given, take the 20 dp the header gained; on a taller screen the layout is unchanged (`test/wear_logging_bezel_test.dart`).

On a round watch (the watch says so when the app starts, plan 353a) the logging screen's `Log` / `Start` button and the rest screen's `Next` button are pulled in to the sides of the face's inscribed square, 28 dp from each edge on a 192 dp watch, so their corners are no longer cut by the circle; the rest screen's top line (`<exercise> · Set n done`) gets the same inset and wraps to its second line instead of being cut at both sides. A square or unknown screen keeps the full width (`WatchRoundInset`, plan 353b; `test/watch_rest_surface_test.dart` S-35310). Seen on the 192 dp emulator: no overflow on the set, hold and rest screens, and `Menu` under them is reachable.

## The sensors

The wrist's sensors (heart rate, distance, the platform workout, the watch-face chip) and the calorie count moved to [The Wear OS App: sensors](wear_os_app_sensors.md) and [The Wear OS App: calories](wear_os_app_calories.md); the shell starts them once when a session becomes active and stops them when none is.

## The diagnostics log

The wrist keeps a diagnostics log, the same one the phone keeps (`DiagnosticsLog` in `lib/core/services/diagnostics_log.dart`: one line per event, the newest 3000 kept, the same cut and coalescing, so the two logs read together): a `launch` line naming the last thing the previous run recorded, a `scene` line for each app lifecycle change (`active`, `inactive`, `background`), a `reachability` line each time the phone's reachability changes (never one per tick), a `frame_sent` line for each frame the wrist sends (`live` or `queued`), `frame_not_sent` when the radio refused it (with the error's type), `frame_received` for each arrival and `frame_handler_failed` when its handler threw. The wrist also writes a `rest_ping` line for each rest ping played (`boundary=30s elapsed=31s late=1s`: the multiple of the interval the ping stands for, the rest's elapsed whole seconds when it played, and how many seconds late that was) and a `countdown_alert` line for each countdown tap played (`timer=round late=120ms`: the timer's kind and the whole milliseconds after the countdown ended, never below 0); the line is written just before the tap, so a tap that does not arrive still leaves its line; the lines exist so a test with the wrist down can show whether the pings fired on time next to the `scene` lines (plan 321). A line names the frame's type, the session it names, an outcome word and an error's type, never a payload value. It records in every build. In debug and profile builds (not in release: the phone's `kHideDiagnosticsInRelease` is true from the first public release) the Start screen shows a `Diagnostics` button that opens a screen with the plain sentences (`Started 09:12`, `Before that: last seen on screen at 09:10` or `First run recorded.`) and the newest 40 lines, newest first. The rule is the Apple wrist's (plans 142 and 177) and the plan is [plan 293](plans/2026-11-22-293-wear-diagnostics-plan/2026-11-22-293-wear-diagnostics-plan.md). In those builds the screen ends with a `Send to phone` button ([plan 304](plans/2026-11-22-304-wear-diagnostics-send-plan/2026-11-22-304-wear-diagnostics-send-plan.md)): a tap hands the phone the whole log and the screen then says `Sent. The phone has it when it next wakes.`, `Install the OmniTrain app on the phone.` (no phone declares the app), `Phone link not ready.` (no Play services), `Could not send.` (the platform refused it, or did not answer in 10 s) or `Nothing to send.` (the log is empty); the button is off while a send runs. The carrier is not a sync frame: the plugin's `sendDiagnostics` call puts one data item at `/omnitrain/diagnostics/watch-log` with the log text as an asset (a newer send replaces an older one the phone never took), which the data layer delivers when the phone is next in range, even if the phone app is closed. The Android phone takes it when its plugin is running or next attaches: it writes the asset beside its own log as `watch-diagnostics/watch-received.jsonl` (a temporary name, then a rename, so a failed read leaves the previous file) and deletes the item only after a good write. That is the file the phone's Settings Diagnostics row already reads, so it then shows `N events · watch log M events` and Copy merges both timelines. The log holds names, ids and outcome words only, so the file moves no workout content, and it is sent only when the button is tapped; the send leaves one `diagnostics_send` line (the outcome word) in the wrist log. Not built: the workout, sensor and recovery lines (the platform workout of plan 300 writes none yet), a receipt back to the wrist, and a refresh of an open Settings row when the file arrives (the row reads at build, as on Apple).

## What the wrist shows

The start surface (synced routines, free training, the quick-log entry, a manual
sync), the logging surface (one effort, its values, one Log), the rest surface
(what you just did, the elapsed rest, what comes next and one Next), and the nutrition quick-log.
The Menu button under the logging surface
and the rest surface opens the exercise menu, the Apple wrist's menu without a remove control (D-28102).
A swipe on the logging surface moves between the exercises (the pager, below).

The logging header counts the sets the phone planned for a set exercise it
planned the rows of (`Set 2 of 3` — k the set about to be logged, N the
planned count, or k itself once past the plan), and it shares one status
line with the sensor readings (`Set 2 of 3  ·  130 bpm`). Each set's reps
and weight start from that set's planned row, not from what the last set
logged: the weight 0 when the row has none, a dialled value winning until
the set is logged, the load read as the row's kilograms
(`test/wear_planned_set_values_test.dart`
`S-31801 the caption counts the sets the slot holds`,
`S-31803 a planned set starts from its row, not from the last logged`,
`S-31804 a row with no loadKg is a planned load of 0`,
`S-31807 a dialled value wins and does not persist onto the next set`; the
header by `test/wear_set_caption_screen_test.dart`
`S-31808 192 the caption joins the reading`).

A set always offers its weight row: a set exercise shows two rows, reps
and weight, whatever its capabilities (`test/wear_bodyweight_load_test.dart`
group `S-32001 the field keys a set effort offers`). On an exercise without
`load` (a push-up, an ab wheel) the weight is the added weight, or,
negative, the band assist down to the wire's -200 kg floor, and a weight
left at 0 sends no `loadKg` (`S-32002 the dialled weight reaches the event
and the store; an untouched dial claims no load`, `S-32003 an assisted
dial logs its negative load, sign kept`, `S-32003 a huge negative dial
stops at the wire floor`); a planned added weight from the phone starts
the row (`S-32004 set 1 opens on its row; logging moves to row 2`).
Holds, runs and rounds are unchanged (the plank and run tests of the same
group; the round still logs by `test/watch_logging_surfaces_test.dart`
`S-003 logging a round numbers it and starts the next countdown`). It is
the Apple wrist's rule (plan 52d), plan 320. The screen draws the rows and
the Log button like any loaded set's at 800x600, 227 and 192 dp
(`test/wear_bodyweight_load_screen_test.dart`
`S-32007 800 a bodyweight set draws the same two rows and the same Log
button as a loaded one`, and its 227 and 192 twins).

The rest surface names what you just did and what comes next, top to
bottom: the exercise just done (`Alpha Press · Set 3 done` after a set, the
name alone for a hold), the rest clock with the calories line under it, and
above the Next button one line saying what Next does, its numbers from the
phone's plan (`plannedSets`, `plannedEfforts`): `Next set: Set 2 of 3` while
sets are left, `Next exercise: Bravo Row · Set 1 of 2` once the plan is met.
Next opens the exercise the line names and ends the rest, the session moving
first; with sets left, or when the jump is refused, Next only ends the rest.
On a small round watch Next keeps the 40 dp compact height of `Log` and the
clock block scales down a little to make room
(`S-31601 a set under its plan stays on the slot`,
`S-31602 a met plan moves Next to the following exercise`,
`S-31606 a hold counts holds and reads its own word`, and
`S-31612 leaveRest moves first and ends the rest after`, in
`test/wear_rest_labels_test.dart`; `with the plan met it moves and ends the
rest`, under the group `S-31614 Next opens the exercise the line names`, and
`S-31613 the rest screen draws the two lines at 192 dp`, in
`test/wear_rest_labels_screen_test.dart`).

The exercise picker (`Add Exercise` in the menu, and the list a modality button opens)
lists the phone's whole exercise list
(`S-31217 the picker lists the whole list and adds the pick`,
`test/wear_exercise_list_wiring_test.dart`; over a running workout it leads with the workout's own rows, `S-34003`, `test/wear_picker_session_rows_test.dart`). The order is
A to Z by name, as the Apple wrist's Add Exercise list is —
case-insensitive, the exercise id breaking a tie; the recents no
longer lead and the phone's order no longer decides
(`paths.addableExercises`, plan 312b, `S-31227 800x600 the picker
lists the whole list A to Z, the recent and the phone's order decide
nothing`), and the picker still lists the whole derived fallback
list, deduplicated (`S-31211 the fallback list is recents, the
active list, then the routines` pins it).
The phone sends the list as `exercises_down` batches and the wrist stores each
batch as it arrives (an `exercise_batch` record, `WatchExerciseBatchRecord`),
uses a version once every batch of it has arrived (`S-31201 a version
activates once every batch of it has arrived`,
`test/wear_exercise_list_down_test.dart`) and until then keeps the list it
held (`S-31205 a half version does not replace the active list until its last
batch arrives`); the list is assembled in `batchIndex` order, not arrival
order (`S-31202 activation does not depend on arrival order and the list is
assembled in batchIndex order`). A batch older than the held list is dropped
(`S-31206 a version older than the active list is dropped and nothing is
stored`), a batch whose counts disagree with a stored row of its version is
refused whole (`S-31207 a batch whose counts disagree with the stored rows is
refused whole`), and a newer complete version replaces the held one and its
older batches are pruned (`S-31204 a newer complete version replaces the
active one and prunes the old rows`; `S-31216a pruneExerciseBatches keeps the
named version and no other record type is touched`,
`test/wear_exercise_batch_store_test.dart`). The list survives a relaunch —
the complete version with the latest time wins, the append order breaks a tie
(`S-31208a a relaunch restores the active version over the half one stored
after it`; `S-31208c a generatedAt tie is broken by the append sequence, not
by the version name`) — and two batches of one version that arrive at the same
moment still activate it (`S-31209 two batches of one version interleaved at
the awaits still activate the version`). The exercise's `recommendedFor` list
is what the picker's Recommended and Other groups are made from. The routines request
carries `exercisesVersion`, the version of the held list (the key is left off
when the wrist holds none), so the phone sends the list again only when it
changed (the group `S-31214 the routines request echoes the exercise-list
version`; `S-31215 wear_main wires the exercise-list version into the
transport`). The Apple picker's in-workout rows are built: the Wear
picker opens from a modality button, a free plan's start, or the menu's
Add list, the
same list: two groups, `Recommended` then `Other`, each A to Z, when the button or the workout has a modality and both groups have rows (S-31510, S-31512), otherwise one A-to-Z run (S-31227 above).
The modality that ranks the list is the
pending button's while no live session holds an exercise, the session's
own once it holds one, none for an ended or empty-modality session
(S-31504a..g and S-31504h1..h3); a recent exercise carries the recommendation of its first
mention in the phone's own lists — the synced list, then the routine
catalog's fallback — so it sits in the group the phone gave it
(S-31505, S-31505b, S-31505c, S-31505d; on screen S-31515). The groups
are a stable partition of the A-to-Z list (S-31501, S-31502a..e) and
`carrying` changes only the recommendation (S-31503); the picker draws
the headers, spoken as headers, in both layouts, the compact one at 40 dp
rows (S-31511a, S-31511b), Add Exercise groups by the workout's modality
(S-31513), and a pick in either group starts or adds as before
(S-31514, S-31514b).

The Apple wrist hosts more: spoken
timer cues, which are not on the Wear wrist; the plan that
built this shell
records each one, and the sizes they are (the Apple client is roughly twice the
Dart client), in
[the plan](plans/2026-11-20-280-wear-os-shell-plan/2026-11-20-280-wear-os-shell-plan.md).

Live sensors are the same story. `WatchSensorSource` is the seam a platform
satisfies; on Wear OS the live feed is the health-services exercise client
rather than HealthKit, and the shell passes no source yet, so the wrist logs
without heart rate and distance exactly as it would on a device with no sensor.

## How it is verified without a watch

The list of test files that prove the wrist without a watch (the transport, the queue, the router, the stores, the screens, the sensors) moved to [The Wear OS App: how it is verified without a watch](wear_os_app_verification.md). What none of those tests can prove is that the two devices pair and carry a frame: that is the paired-device level of [Wearable App — Setup and QA](watch-app-setup-and-qa.md), and it needs a watch.

## Checks on a watch

The suite cannot see a round face or a paired phone. These are the owner's
checks, run on real hardware:

1. (owner) on a Wear emulator or watch: the `Menu` button on the logging and
   the rest surface, the menu opens, each of the three exercise rows, jump,
   Add Exercise, End and Discard questions readable on the round screen at the
   watch's size
2. (owner) the system swipe-back returns from the menu without choosing
   anything
3. (owner) with a paired phone: ending the session on the phone closes an open
   menu; removing an exercise on the phone while the menu is open drops its
   row; a phone-started clock locks the rows and shows the caption
4. (owner) the nutrition quick-log opens from the start surface (the navigator
   repair)
5. (owner) the logging surface at 192 dp and 227 dp: every control on screen and big enough to hit
   (the compact controls sit below the 48 dp Wear touch guideline:
   `Log` 40, `Menu` 32, the step buttons 36), and the corners of
   `Log` near the round bezel, which clips the corners of a
   full-width button
6. (owner) with a paired phone set to pounds and miles, sync the watch:
   weights show in lb and distances in miles on the logging surface; set the
   phone's Rest Ping to 30 seconds, sync, and a rest on the watch taps every
   30 seconds
7. (owner) with a paired phone whose effort-rating setting is on: finish a
   workout with a logged set from the menu and the question appears alone; a
   tap or a rotary turn picks a number; Confirm saves it (the phone shows the
   rating); on another workout Skip shows the start screen; closing the app
   on the question and reopening asks again; the question fits the round
   screen
8. (owner) with a paired phone set to a colour theme: sync the watch and
   the buttons and the selected rating number wear the phone's theme colour
   with readable labels; switch the phone to another theme and sync again,
   the colour changes; before any sync the watch's buttons are cyan, not
   purple
9. (owner) on a Wear emulator or watch: swipe between the exercises of a
   three-exercise session; a swipe to the left shows the next exercise
   sliding in from the right with `2/3` beside the name, a swipe to the right
   goes back; check the system does not take the right swipe as "leave the
   app" (if it does, tell the owner: the follow-up is a control, not a silent
   change); a swipe while a clock runs vibrates and shows `An effort is
   running`; `Log` right after a swipe writes to the exercise on screen; the
   counter fits beside a long exercise name at the watch's size
10. (owner) on a Wear watch with a paired phone whose bests are synced: log a
   set that beats your best for that exercise; a small `New PR` capsule in the
   theme colour appears over the top of the screen, stays through the rest
   screen and goes after about 4 seconds, with one vibration unlike the pager's
   click; a set that does not beat it shows nothing and does not vibrate; a
   watch that has never synced shows nothing; `Log`, `Next` and `Menu` work
   under the capsule; tapping `Next` inside the window shows it again on the
   logging screen
11. (owner) on a Wear watch with a paired phone that has water logged today: open
   Nutrition; the bar sits at the bottom, also before any food has synced, and
   shows the phone's count after a sync; `+` and `-` change it at once with a
   click, the minus is greyed at 0; a glass tapped on the phone shows after the
   next sync; the bar fits above the bezel with a food selected
12. (owner) on a Wear watch: start a Cardio workout from its button, pick an exercise, log a set, End Session and
   Finish; after the effort question when the phone asks for one the
   `Workout done` screen shows the time and the set count, and `Done` returns
   to the start screen; a workout ended with nothing logged shows none; ending
   the workout from the phone shows none; the screen fits the round face and
   scrolls on a small one
13. (owner) on a Wear watch in a debug or profile build: the Start screen shows
   `Diagnostics`; it opens a screen that says when the app started and what it
   saw last before that, with the newest log lines under it (a launch, a scene
   change, a reachability change, a frame sent or received); the lines name
   frame types and never a weight, a name or a number you logged
14. (owner) on a Wear watch with the phone out of reach (its Bluetooth off): do a
   workout, adding three exercises and logging sets, and end it; turn Bluetooth
   back on; the phone shows the workout once, complete, with every logged set,
   not one copy per change (the watch's Diagnostics lines show one queued
   snapshot per change, the phone's history one workout)
15. (owner) on a paired watch and phone: close the watch app (swipe it away),
   start a workout on the phone and add an exercise, then open the watch app; it
   shows the workout without pressing `Sync`. Then close the phone app, finish a
   workout on the watch with the phone out of reach, bring the phone back and
   open its app; the workout is in its history
16. (owner) on a real small round watch: the Start screen scrolls as one list;
   the four modality buttons are on screen first; the first routine starts; `Sync` and
   `Nutrition` can be scrolled to and pressed; no word of the first line is
   clipped by the bezel; no overflow banner in a debug build
17. (owner) on a real Wear watch (Wear OS 5 and, if you have one, Wear OS 6): start
   a workout; the system asks to allow access to vital-sign sensor data; allow
   it and the logging screen shows a heart rate that follows your pulse; end the
   workout and the `Workout done` screen shows `Avg HR`; deny it and logging works
   with no heart rate
20. (owner) on a real Wear watch: start a workout; a `Workout in progress`
   notification appears and the heart rate keeps updating when you lower your
   wrist for a minute and raise it; end the workout and the notification goes;
   force-stop the app mid-workout and reopen it: no workout is left running in
   the watch's own workout list
19. (owner) on a real Wear watch with GPS: start a run (an exercise with a
   distance); the system asks to allow location; allow it and walk or run in the
   open; the logging screen's sensor line shows a distance that grows with you in
   the phone's unit, and the `Workout done` screen's figures agree; deny it and
   logging works with no distance; an exercise without a distance never asks
18. (owner) on a real small round watch: the logging screen's exercise name and
   heart-rate line are whole and centred at the top, the `n/N` counter shows with
   a long name, and `Log` and `Menu` are where they were
21. (owner) on a real Wear watch paired with an Android phone, in a debug or
   profile build: open `Diagnostics`, tap `Send to phone` and read `Sent. The
   phone has it when it next wakes.`; on the phone open Settings, the watch
   row's Diagnostics line reads `N events · watch log M events` (open the
   screen again if it was already open), and Copy puts both logs on the
   clipboard, lines tagged `[phone]` and `[watch]`; send with the phone out of
   range and bring it back: the file arrives when it is next in range, with the
   phone app closed too (it is read when the app next starts); with no phone
   app installed the screen says `Install the OmniTrain app on the phone.`
22. (owner) on a real Wear watch: start a workout; after the heart-rate question
   the watch asks to allow your physical activity; allow it, log a set and rest:
   `N kcal burned` appears under the rest clock and grows while you move; the
   number is the platform's total (it includes your resting burn, so it reads
   higher than an Apple watch's active energy); with a paired phone the phone's
   active-session bar follows it, and the saved workout carries the total;
   decline the question and the workout, the heart rate and logging all work
   with no calorie line, and the question is not asked a second time in that
   run
23. (owner) on a real Wear watch paired with an Android phone that has
   Write workouts on: finish a workout on the watch; once the phone has it, Health
   Connect shows ONE workout with the session's start, end, calories and type
   (a run as Running, a lift as Strength training, as the Apple watch would; no
   second copy, even after the watch syncs again); with the setting off nothing
   is written; deleting the session on the phone removes the workout
24. (owner) on a real Wear watch: start a workout; the third question of the
   first workout (after heart rate and physical activity) is "Allow OmniTrain to
   send you notifications?"; allow it, go to the watch face: an icon shows and
   opens the app when tapped, and the recents list shows `<activity> m:ss`
   counting up; end the workout and it goes; decline the question and the
   workout works with no chip, and the question is not asked again in that run
25. (owner) on a real Wear watch paired with an Android phone: end a workout
   that logged two sets of one exercise and then two of another, with heart
   rate allowed; on the phone the saved session shows an average and a maximum
   heart rate for the whole session and one for each exercise block, matching
   the `Workout done` screen's `Avg HR` on the watch; with heart rate refused
   the session shows none and nothing else changes
26. (owner) on a real Wear watch paired with an Android phone: run a timed
   effort and a round effort on the watch with heart rate allowed, pausing the
   round's countdown for a few seconds in the middle; on the phone the saved
   timed entry and the round show an average and a maximum heart rate, and the
   round shows how long it was paused; the round's heart rate does not dip or
   jump because of the paused seconds; with heart rate refused none is shown
   and nothing else changes
27. (owner) on a real Wear watch paired with a phone: sync the watch, open
   a modality button, and the list shows the phone's exercises, including ones
   that are in no routine, all A to Z; the ones used recently no longer
   come first; pick one and it is
   added; turn the phone off and relaunch the watch app, the list is still
   there; add an exercise on the phone's exercise list, sync, and the new
   one appears
28. (owner) on a real small round Wear watch: open a modality button and Add
   Exercise with a long list; the list is A to Z; the first and last rows
   and the `Search on phone` line are not clipped by the round bezel; a
   row is easy to hit
29. (owner) on a real Wear watch paired with a phone: plan a routine
   workout for today on the phone (and, in a second try, a free one), sync
   the watch, the Start screen shows a button with the plan's name above
   the routines; tapping it starts the routine's exercises and the phone
   shows that plan as started and linked to the workout; with two plans
   for today the button says `Planned` and the picker lists both; on a
   small round watch the button and the picker rows are not clipped by
   the bezel
30. (owner) on a real Wear watch paired with a phone: the Start screen
   shows four coloured buttons first (Cardio green, Resistance blue,
   Sports red, Isometric orange) and no `Free workout`; tap Cardio and
   the exercise list opens; pick one and the workout starts, the phone
   shows it as a Cardio workout and the exercise logs as a timed one;
   back out of the list without a pick and nothing is left running on
   the watch or the phone; plan a free workout for today on the phone,
   start it from the Planned button, back out of its list: the watch
   shows the Start screen and the plan can be started again; on a small
   round watch the four buttons are not clipped by the bezel and the
   first routine is a short scroll below them
31. (owner) on a real Wear watch paired with a phone: tap Cardio and the
   exercise list shows `Recommended` over the cardio exercises the phone
   recommends, then `Other` over the rest, each A to Z; the same for
   Sports and Resistance; tap Isometric (or a modality the phone
   recommends nothing for) and the list is one plain run; start a
   Resistance workout, open Add Exercise from the menu and see the
   resistance exercises first; do an exercise recently and see it still
   under the group the phone gave it; on a small round watch the headers
   are not clipped by the bezel and the first header is a short way below
   the top edge
33. (owner) on a real Wear watch paired with a phone: do an exercise on the
   watch with the phone app open and moving between several exercises
   quickly (holds routine); start a hold or log an effort right after each
   jump, and each effort lands on the exercise the watch showed; then copy
   the watch diagnostics: a `position_kept` line may appear and is harmless
34. (owner) on a real Wear watch paired with a phone: start a routine with
   two exercises (3 planned sets on the first) from the phone or the watch,
   log a set and see the rest screen read `<name> · Set 1 done` and
   `Next set: Set 2 of 3`; log the third set and see
   `Next exercise: <second exercise> · Set 1 of 2`, tap Next and the watch is
   on the second exercise; a hold exercise reads `Next set: Hold 2 of 3`; on
   a 192 dp round watch nothing is clipped by the bezel and Next is still easy
   to tap
35. (owner) on a real Wear watch paired with a phone: start from the phone a
   routine whose first exercise has 3 planned sets (different reps and
   weights per set); the header reads `Set 1 of 3` and the tiles show set
   1's planned reps and weight; log it and the header reads `Set 2 of 3`
   with set 2's planned values; a dialled value stays until you log; a
   fourth set reads `Set 4 of 4` and starts from the last set logged; a
   hold shows no set caption; on a 192 dp round watch the status line is
   not clipped

36. (owner) on a real Wear watch paired with a phone: allow the body-sensor
   question and the workout runs (`Workout in progress` appears); deny it and
   logging works with no heart-rate header line, and the `Workout done` screen
   shows `No heart rate, sensor permission is off` under its rows; deny the
   location question on a run and the header shows `No distance, location
   permission is off` while the run is on screen, gone on a lift and back on
   the run; on a 192 dp round watch only the first notice line shows

37. (owner) on a real Wear watch paired with a phone: start a workout whose
   first exercise is a push-up (an exercise without a load); the logging
   screen shows reps and a weight row; dial +10, log, and the phone shows
   10 as the set's added weight; dial a negative value and log, and the
   phone shows it as the band assist; leave the weight at 0 and log, and
   the phone shows no added weight; a plank still shows its own
   extra-weight row; on a 192 dp round watch both rows and the Log button
   are on screen

38. (owner) on a real Wear watch paired with a phone: with the APK
   reinstalled, set the phone's Rest Ping to 30 seconds, start a workout, log
   a set and put the wrist down (screen off) for about three minutes, writing
   down which taps you felt and when; then wake the wrist, open Diagnostics
   and Send to phone; the log shows `rest_ping` lines at the 30 s multiples
   with `late=` near 0 and `scene` lines `inactive` or `background` around
   them. Lines on time but taps not felt means the haptic call does nothing
   with the screen off; lines late or bunched when the screen came back means
   the timer slept; lines on time and every tap felt means nothing is wrong.
   Do the same once with a round countdown (a sports exercise) for the
   `countdown_alert` lines.

39. (owner) on a real Wear watch paired with a phone: with the APK
   reinstalled, open the app with the phone near: the Start list ends with
   `Phone connected`; turn the phone's Bluetooth off: the line becomes
   `Phone not reachable` within a few seconds (write down how long; if it
   never changes, that is a finding, the platform may not report it); tap
   Sync with the phone's OmniTrain app closed: `Syncing…` replaces the
   button, and after about 20 seconds the button returns with `No answer
   from your phone. Open OmniTrain on it and try again.`; turn Bluetooth
   back on and tap Sync: the spinner ends within a few seconds of the
   routines arriving and the sentence is gone; log a set and finish the
   workout with the phone away: Start shows `N entries waiting for your
   phone` at once; bring the phone back and let it sync: the line goes away.

40. (owner) on a real Wear watch paired with a phone, with TalkBack turned on
   (Settings, Accessibility) and the APK reinstalled: open the Start screen:
   the button reads `Nutrition`; start a Resistance workout, pick an exercise:
   swiping through the logging screen reads each value as one phrase (`Load
   0.0 kg`, `Reps 10`) next to its two step buttons, and a second exercise
   gives `Exercise 1 of 2`; log a set: the rest clock reads `Rest time` and
   the elapsed time in words (write down whether TalkBack reads it sensibly
   while it counts); end the workout with the rating setting on: the numbers
   read `Rating 1 of 5` and so on, the picked one selected, Confirm says
   `Saves your rating`; open the Menu then End: the question's title is read
   as a heading; open Nutrition and choose a food: its row reads the name and
   the kilocalories and says selected.

41. and 42. (owner) on an Android phone with a paired Wear OS watch: see [the Settings watch row](wear_os_app_phone_settings.md).
43. (owner) on a real Wear watch with GPS and an Android phone: see [the route](wear_os_app_sensors.md).
44.-46. (owner) on a real Wear watch: see [the parity checks](wear_os_app_parity_checks.md).

> **Doc freshness** — Derived from `lib/watch/`, `android/app/` and
> `packages/omnitrain_watch_link/` on 2026-11-25. If a claim here disagrees with
> the source, the source wins.
