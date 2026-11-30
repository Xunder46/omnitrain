# The Wear OS App: how it is verified without a watch

> The test files that stand in for a watch, one line each. A separate page from [The Wear OS App](wear_os_app.md) to keep that page under the indexing band; the section moved here whole.


- `test/wear_watch_transport_test.dart` — reachability, the request frames, the
  durable queue, the non-durable drop, the radio-safe rewrite, arrival order,
  and the durability table.
- `test/wear_queue_newest_test.dart` — the newest-copy rule over a mock data
  layer that keeps a queue: each replacement arm, the stale and equal-stamp
  edges, the unreadable stamp, the live withdraw, the failures, the lane, and a
  source guard on the plugin's read of `state` and `sentAt`.
- `test/watch_link_start_up_read_test.dart` — source guards on the plugin's
  start-up read: its place in the attach, a failed listing, the buffer release,
  and the one rule shared with the change event.
- `test/wear_start_screen_compact_test.dart` — the Start screen at 192, 227 and 300 dp: no
  overflow, the first routine on screen, the order, exact button heights and
  insets, every button reachable by scrolling, and the roomy layout holding
  with the grid, the plan's button and the routines one scrolling list.
- `test/wear_planned_down_test.dart` — the stored plans under the Mock and Hive
  groups: the newest row wins and a relaunch holds the plans, the unchanged
  list stored once, the wrist's own day and its date-then-name-then-id
  order, a routine and a free start with their one `session_started`, the
  refused and fill-in arms, the router's `planned_down` case, the emitter,
  the stored keys, and a refused report does not stop a start.
- `test/wear_planned_start_screen_test.dart` — the Start screen: the planned
  button below the modality grid at 800x600 and 192 dp, the `Planned` picker
  and its order, no button for an unstartable plan, a free plan reaching the
  exercise picker, the exact heights, the missing-routine sentence, the
  picker's compact rule, and the three sentences.
- `test/wear_modality_start_test.dart` — the modality start's data layer over
  the Mock and Hive groups: the cells held to the contract file, the
  modality's effort kinds, a tap creating nothing, the pick starting a
  session that carries the modality, the live and ended session arms, the
  cancel rule's four arms, and the kind an added exercise gets.
- `test/wear_modality_start_screen_test.dart` — the Start screen's grid: the
  labels, colours and spoken names at 800x600, 192 and 227 dp, the exact cell
  sizes and gaps, the start mode and the pick, backing out of the picker, the
  free plan's picker cancel arms, back refused while a pick is stored (a
  gated pick, both arms), no Free workout button, and the 300 dp layout with
  every button.
- `test/wear_exercise_groups_test.dart` — the exercise groups, the stored
  ones under the Mock and Hive groups: the two groups as a stable partition
  carrying the phone's words, the arms of the "titled only when both have
  rows" guard, the modality of a list, and the recommendation a recent
  exercise carries from the phone's own lists.
- `test/wear_exercise_groups_screen_test.dart` — the picker's headers and
  order at 800x600 and at 192 and 227 dp, the headers spoken as headers and
  none for a plain list, Add Exercise in a workout with a modality, a pick
  in either group, a recent sitting in its group, and the row heights.
- `test/wear_sensor_source_test.dart` — the sensor source's channel contract: the
  three permission answers, every failure reading as unavailable, numbers only on
  the streams, and the channel names.
- `test/wear_heart_rate_native_test.dart` — source guards on the Kotlin heart-rate
  client: the permission question, the prompt's answer reaching every waiting
  caller, the stream's gate and cleanup, the activity wiring and channel names,
  and the manifests and dependency.
- `test/wear_distance_native_test.dart` — source guards on the Kotlin distance
  client: the location question, the prompt's answer, the stream's gate,
  filters and cleanup, the tracker's rules, and the manifests and dependency.
- `test/wear_platform_workout_store_test.dart` — the platform workout store: the
  translated type on `begin`, a refused permission starting nothing, every failure
  reading as nothing happened, the in-progress list, `end`, and the translation
  helper.
- `test/wear_workout_native_test.dart` — source guards on the Kotlin exercise
  client and the service: the permission gate, the type table and its generic
  default, the config, the service only after a successful start and stopped
  after the end, and the manifests.
- `test/wear_continue_on_kill_test.dart` — the workout that survives the app
  being killed (plan 331): an active stored session adopting the stranded
  exercise with no second exercise begun (S-33101a, S-33101b), the Wear store
  asking the native half to adopt and reading every other answer as refused
  (S-33101c), a store that cannot continue ending it as before (S-33102), only
  an active stored session adopting (S-33103), recovery running once per open
  workout (S-33104), the adoption consumed once and tied to its session
  (S-33105a), the peek of the stored session before the restore (S-33107), the
  shell recovering before the engine restores (S-33108), and source guards on
  the Kotlin adopt path (S-33106).
- `test/wear_sensor_access_test.dart` — the recorder keeping the two permission
  answers across start and stop (S-31901, S-31902), the platform workout's
  failed start and its reporting (S-31904), and the four notice words (S-31908).
- `test/wear_sensors_shell_test.dart` — the shell's sensor wiring: start, stop, a
  restored session, an abandoned one, denial, a throwing source, two sessions in
  a row, a stop that never answers, and the entry point.
- `test/wear_permissions_up_front_test.dart` — the two Health questions asked
  when the app opens, before any workout (plan 339): heart rate then activity at
  a first launch, a begin after both were granted asking only notifications, a
  launch restoring an active session asking nothing of its own, the Start
  screen's Health line after a heart-rate refusal — again after a relaunch, in
  both layouts, and drawn by itself when the answer comes late — hidden when
  heart rate is granted or only activity was refused, the pinned sentence, the
  real source's refusal latch with `unavailable` not remembered, a
  never-answering or throwing source leaving the launch standing, the
  recorder's `askHealthAccess` keeping the heart-rate answer, and the launch
  wiring (S-33901..S-33914).
- `test/wear_rest_alarm_test.dart` — the wrist's native rest ping (plan 336):
  the plan the logging state derives from the running rest (S-33601), the
  alarm arming and disarming once per change and re-arming on an interval or
  a new rest (S-33602, S-33603), the retries two seconds apart with a cap of
  five (S-33611), the rest screen silent while the native half holds the ping
  and pinging once it is let go (S-33607), the real channel client over a
  mocked `omnitrain/wear_rest` (S-33608), the native fires written into the
  timing log as `path=native` lines (S-33609), and the shell keeping the
  alarm in step and disarming on dispose (S-33610). The Kotlin half cannot
  be compiled on the Mac, so its behaviour is guarded as source text in
  `test/wear_rest_alarm_native_test.dart` (S-33604).
- `test/wear_ambient_test.dart` — the always-on rest's plumbing (plan 336b):
  the whole-minute dimmed clock (`WatchLoggingState.dimmedRestClock`,
  S-33615), the shell-held ambient state over a fake source — starts false,
  one notification per real change, a throwing answer, a stream value before
  the answer, no throw after dispose (S-33616) — and the real channel client
  over a mocked `omnitrain/wear_ambient`: current, native `changed` calls,
  and any error or non-bool reading as "not ambient" (S-33617). The Kotlin
  half cannot be compiled on the Mac, so it is guarded as source text in
  `test/wear_rest_ping_cap_native_test.dart` (S-33620), the same file that
  guards the 30-minute cap in the native `RestPingScheduler` (S-33614).
- `test/wear_ambient_screen_test.dart` — the dimmed rest screen and the
  shell: without ambient the m:ss clock with the filled Next, with it the
  whole minutes on black with an outlined Next, flipping the flag back
  restores the clock and the filled button, Next still ends the rest, an
  ambient redraw only at a minute boundary, the spoken value unchanged, and
  the shell with a fake source, with none, and with a stream change back
  (S-33618, S-33619); the `Rest` caption above the effort name, in the
  always-on look too, in the muted colour when not dimmed (S-34002).
- `test/wear_rest_ping_cap_test.dart` — the rest screen stops pinging 30
  minutes into a rest (plan 336c): the last boundary under the cap still
  pings, a boundary exactly at the cap and a rest already past it ping
  nothing, and the cap constant itself (S-33612).
- `test/wear_sensor_notices_state_test.dart` — the logging state's notice lines:
  the refused location naming the distance line on a distance exercise and
  nothing on a lift, the workout failure first even with no recorder, a refused
  heart rate saying nothing in the header, and the jump removing and restoring
  the line (S-31906, S-31907).
- `test/wear_sensor_notices_screen_test.dart` — the logging header at 800x600,
  227 and 192 dp: the distance line found once inside the view under the name,
  both causes in the roomy layout in workout-then-distance order with the
  compact layouts keeping only the first, no cause drawing no notice, and no
  overflow (S-31911).
- `test/wear_location_reask_test.dart` — the recorder's `sessionChanged`: a
  lift-first session asking nothing until the run is reached and then asking
  once, measuring or a refusal never asking again, lift-only changes asking
  never, and the latch cleared by `start` and `stop` (S-31914, S-31915).
- `test/wear_location_reask_shell_test.dart` — the shell handing the engine's
  session to the recorder on a jump: one ask and the refusal line shown, a
  granted answer starting to measure, a start on the run asked at start and not
  again on a poke, and finished or replaced sessions asking nothing (S-31916).
- `test/wear_logging_bezel_test.dart` — the logging header at 192, 227 and 300 dp:
  every corner of the name and of the sensor line inside the circle, a long name
  and the counter, no overflow on every effort kind with `Log` where it was, and
  the roomy layout unchanged.
- `test/wear_app_test.dart` — the shell's choice of surface and the two ways it
  handles an arriving frame, over an in-memory store, and the picker's cancel
  returning the shell to the Start screen (S-31416 backing out of a picker
  that left an empty session returns the shell to the Start screen).
- `test/watch_session_menu_engine_test.dart` — the jump, the append-at-end add
  and the slot ids.
- `test/wear_position_echo_test.dart` — the position echo: the shared contract
  table `watch/contract/watch_position_echo_contract.json` run on a real engine
  under the Mock and Hive groups (cases S-31701..S-31709, S-31715 and S-31716),
  the owner's chain ending in the next logged hold naming the right exercise
  (S-31711), a phone lifecycle never held (S-31712), the relaunch limit
  (S-31713), the diagnostics note (S-31714), the 8-move memory and its edges
  (S-31703, S-31717), a no-op pick (S-31718) and moves bound to their session
  (S-31719a/S-31719b).
- `test/watch_menu_state_test.dart` — the menu's rows and counts, the
  work-clock lock, and what End has to save.
- `test/wear_menu_screen_test.dart` — the menu over the shell: the ladder rows,
  the three actions, the Finish and Discard questions, the add path and the
  phone-side removal; the divider between the exercise rows and `Add
  Exercise`, the empty Add list telling you to sync with the phone, and the
  Finish and Discard questions listing the action above `Cancel` (S-34002,
  S-34015, S-34016).
- `test/watch_pager_state_test.dart` — the pager rule: page, count and label,
  the lock, the neighbour page with no wrap, the jump a settled swipe makes,
  and the notice window.
- `test/wear_pager_screen_test.dart` — the pager as a widget: both swipe
  directions, the ends, the short and vertical drags, the locked notice, `Log`
  after a swipe, the held landing, the slide side and its absence, reduced
  motion, the counter at 192 and 227 dp, and the shell wiring.
- `test/wear_rest_labels_test.dart` — the rest screen's two lines as a pure
  rule and through the engine, under the Mock and Hive groups: a set under its
  plan stays on the slot, a met plan moves Next to the following exercise, the
  wrap, the hold, interval and round words, the plan keys of the two effort
  kinds never mixing, `leaveRest` moving first and ending the rest after, and
  the plan keys surviving the store after a restore (S-31601..S-31612,
  S-31615).
- `test/wear_rest_labels_screen_test.dart` — the rest screen as a widget: the
  two lines and their order around the clock at 800x600, 227 and 192 dp, Next
  opening the exercise the line names (with sets left it stays and a refused
  jump still ends the rest), the Next button carrying the next line as its
  hint, and the shell passing the menu's jump (S-31613, S-31614, S-31616).
- `test/wear_planned_set_values_test.dart` — the Wear logging state reads the
  phone's planned sets, under the Mock and Hive groups: the caption's
  `Set k of N` (the planned count, or the set's own number once past the
  plan), no caption for a slot with no plan or a hold, timed or round
  effort, each set's reps and weight starting from that set's planned row
  (a row without `loadKg` a planned 0, a row without `reps` keeping the
  kind default, past the rows the old chain stands), a dialled value
  winning until the set is logged, the values derived on read, the plan
  surviving a restore, the planned values reaching the wire, per-slot
  plans and dials, and a bodyweight set with a caption, reps and a weight row
  from its plan (S-31801..S-31813, S-32008).
- `test/wear_bodyweight_load_test.dart` — a set effort always offering its
  weight row, over the engine through the real surfaces: the field keys per
  slot alone in a session (a push-up and a reps-only free-training slot
  joining the bench's two rows, a plank keeping only its extra load, a run
  its distance only while measured,
  a timed slot no rows until its clock is distance-measured), the dialled weight
  logged as `loadKg` with a weight left at 0 sending none, the negative
  assist logged with its sign and a huge dial stopped at the wire's -200 kg
  floor, a planned bodyweight set starting from its row and advancing to the
  next, the last logged weight carrying to the next set, and the pound
  display with the canonical kilograms it was dialled to (S-32001..S-32006).
- `test/wear_bodyweight_load_screen_test.dart` — the logging screen at
  800x600, 227 and 192 dp: a bodyweight set draws the same two rows and the
  same Log button as a loaded set's (the same label counts and the same
  rects, the Log button inside the view, no exception), and the weight row
  showing its value and unit (S-32007).
- `test/wear_alert_timing_log_state_test.dart` — the two notes the wrist
  writes into its diagnostics log, over the engine with a moved clock: what a
  `rest_ping` note and a `countdown_alert` note write (the session id and the
  exact details `boundary=60s elapsed=65s late=5s` and `timer=round
  late=3000ms`), no throw without a log or with a log whose storage throws on
  append, and the never-negative lateness (S-32101..S-32103).
- `test/wear_alert_timing_log_screen_test.dart` — the lines as the screens and
  the shell write them: one rest line per boundary and none between, a tick
  after a gap reading its real lateness, the line already written when the
  ping plays, interval Off writing nothing, one
  countdown line per ended countdown and not one per tick, and the shell
  handing its log to the rest surface (S-32104, S-32105).
- `test/wear_set_caption_screen_test.dart` — the logging header at 800x600,
  227 and 192 dp: `Set 2 of 3  ·  130 bpm` joined into one status line, the
  caption alone with no reading, a hold showing the reading alone, a round
  showing the countdown and the reading with no caption, no empty status
  line when neither is there, and the line inside the view.
- `test/watch_bests_store_test.dart` — the stored bests frame, the prune that
  keeps the newest, and a reopen, under the in-memory store and Hive.
- `test/watch_personal_bests_test.dart` — the judge: strict greater-than on both
  axes, the first-ever record, the own best, the 12-rep cap, an older frame, a tie,
  an unreadable frame, a relaunch, two frames at once, and the schema validator.
- `test/wear_personal_bests_wiring_test.dart` — the orchestrator's route, the
  shell's restore, and the entry point's wiring.
- `test/wear_personal_record_state_test.dart` — the verdict on a log: the window,
  its restart, the flag, an absent owner or frame, a timed effort, a failed
  write, a set the engine takes without a log, and the two axes through a real log.
- `test/wear_personal_record_banner_test.dart` — the banner and tap as widgets:
  shown once and gone after 4 seconds, nothing on a non-record, the fit at 192
  and 227 dp, no touch taken, the rest screen's banner in the accent and
  announced, and the platform vibration.
- `test/watch_water_prune_test.dart` — the launch prune of old confirmed taps: the
  receipt and age gate on both stores, nothing written when nothing is old, the
  engine's memory, the retention, and that only restore prunes.
- `test/wear_store_prune_test.dart` — the launch prune of finished workouts and
  raw readings: the newest-20 retire and its gates (an unacknowledged session,
  an active one, the wrist-created end, the newest row deciding recency) over
  the in-memory store and Hive, a second prune writing nothing, the readings
  dropped once the phone acknowledges every entry (and the wrist-created end),
  the 14-day retention of readings the phone never takes, the launch over 25
  settled sessions under the shell and a relaunch over the same store, the Hive
  parity with the in-memory store, and the source guard on the launch order
  (the sessions prune, then restore, then the readings prune) and on the
  receipt's readings release.
- `test/watch_water_store_test.dart` — the stored water frame, the prune that keeps
  the newest, and a reopen, under the in-memory store and Hive.
- `test/watch_water_engine_test.dart` — the tap: the nutrition session id, never a
  workout, an unknown change refused, confirmed taps kept, a relaunch, the schema.
- `test/watch_water_state_test.dart` — the count: the phone's base, the wrist's
  unlisted taps, the time order and the floor, another day, midnight, the 500
  cap, malformed taps, the frame rules, a restart, and two at once.
- `test/wear_water_wiring_test.dart` — the orchestrator's route, the two request
  flags on the Wear transport, the shell's restore and the entry point.
- `test/wear_water_bar_test.dart` — the bar: its place under the list, a press
  at once with one click, the inert buttons at 0 and at the cap, the names a
  screen reader says, a frame and midnight while open, the fit at 192 and
  227 dp, the listener's clean-up, the shell's wiring and a failed write.
- `test/wear_workout_summary_state_test.dart` — the summary's rule: the duration
  text, the rows and labels, the efforts it counts, the heart-rate window and
  rounding, every gate, the phone's end, a new workout and Done.
- `test/wear_workout_summary_screen_test.dart` — the screen and the shell: title,
  rows and Done, Finish then summary then start screen, the effort question
  first, the fit at 192 and 227 dp, an empty or phone-ended workout, and a new
  workout over a summary.
- `test/wear_sensor_notices_summary_test.dart` — the summary screen's note under
  the rows and above Done at 800x600, 227 and 192 dp and none without one
  (S-31912), and the shell's closures through the real surfaces: the refused
  heart rate's note, `Avg HR` with a stored beat, the failed workout's note, and
  the header line of a running workout with a failing store (S-31913).
- `test/wear_diagnostics_summary_test.dart` — the screen's sentences and lines:
  the first run, what was last seen, the phrases, a restart, the newest 40 and
  the line format.
- `test/wear_diagnostics_transport_test.dart` — what the transport records: a
  live, a queued and a refused send, the name rule, an arrival before its
  handler, a failing handler, no payload value, and a transport with no log.
- `test/wear_diagnostics_send_test.dart` — the send to the phone (plan 304): the
  link call and its codes, the log's raw text, the transport's outcome words
  and its one log line, the screen's button (once, off while sending, fits 192
  and 227 dp), the shell's wiring, and source guards on the plugin's send and
  receive (no Kotlin harness exists).
- `test/wear_diagnostics_shell_test.dart` — the shell: the lifecycle lines, the
  reachability lines once per change, the Start screen's button, the screen, its
  fit at 192 and 227 dp and the entry point's wiring.
- `test/wear_os_config_test.dart` — the flavors, the watch feature, the two
  capabilities, the plugin's Android registration and its five calls, the
  production entry point, and the two release invocations.
- `flutter build apk --flavor wear -t lib/watch/wear_main.dart` — the build
  target itself.
- `test/watch_transport_test.dart` — the phone's side, including the platform
  choice that now includes Android.
- `test/wear_phone_reachability_test.dart` — the transport's three
  reachability states, the failed read leaving it unknown, an event and a
  state event both carrying the answer, repeats silent, the first false
  answer still news (S-32201), and the two status sentences (S-32202).
- `test/wear_start_connection_shell_test.dart` — the shell's Start surface:
  the status line follows the platform, the Syncing row and the no-answer
  line over a moving clock, a reply clearing the line, a catch-up never
  saying no answer, the entries-waiting line at once / after 90 s / cleared
  by a receipt, the grace timers re-armed from boot, on a frame and on a
  reachability change, and no idle ticker (S-32202, S-32206, S-32208,
  S-32209).
- `test/wear_sync_progress_test.dart` — the sync window's arithmetic ported
  from the Apple suite with an injected clock, and the orchestrator feeding
  it, including a throwing handler still noting the arrival (S-32203,
  S-32204).
- `test/wear_sync_notice_test.dart` — the entries-waiting rule: nothing
  pending, the unreachable phone at once, the 89 s / 90 s grace edge, rest
  windows neither counted nor aged, the one-shot deadline (the oldest
  `recordedAt` plus the grace), and the engine's `unconfirmedObservations`
  getter (S-32207).
- `test/wear_start_connection_screen_test.dart` — the Start screen's three
  lines and the Syncing row at 300 and 192 dp: no overflow, the
  lines reachable by scrolling, the order status → problem → waiting, and
  the row replacing the Sync button (S-32202, S-32205, S-32208 screen).
- `test/wear_screen_reader_labels_test.dart` — the screen-reader sentences:
  the Start button, the logging rows (at 390x844 and 192x192 and in pounds),
  the page count, the rest clock and its separate calories node, the rating
  numbers and Confirm's hint, the question headings, the food rows, and the
  source guard that the rest screen carries no live region.
- `test/wear_spoken_text_test.dart` — the three spoken-text helpers: the rest
  duration in words, `Rating n of 5`, and the page count.
- `test/android_link_status_source_test.dart` — the Android plugin's status
  mapping, read as source text: `appInstalled` follows the capability flag,
  `reachable` and the send gate are unchanged; the Kotlin itself is not
  compiled by any test.
- `test/watch_link_state_test.dart` (S-32503) — a paired, reachable watch
  without the app reads `Watch app not installed`.
- `test/wear_work_clock_test.dart` — the work clock of the wrist's timed,
  held and round efforts (plan 330a), a Dart twin of Apple's
  `WatchTimedWorkTests` over the engine with an injected clock: the effort's
  time is the window from Start to Log, Log before Start stores nothing, a
  hold logs its extra load, a period counts down from its length and a late
  log ends where the countdown did, Start ends a running rest and every
  logged effort starts a count-up rest with no length, the clock is the
  stored engine timers and Start is a no-op for a set or a running clock, a
  phone clock belongs to its slot and a clear offers Start again, the rows
  per kind (a timed effort has none without GPS, its distance only while its
  window covers movement), the period's length from the dial, the slot's
  `roundDurationSecs` or the 3:00 preset never below a second, Start naming
  its slot on the wire, the old dialled-window paths removed, and an expired
  period announced once (S-33001..S-33013).
- `test/wear_work_clock_screen_test.dart` — the work clock's screen (plan 330b):
  the button reads Start then Log on a run, a hold and a period and always Log
  on a set, Start starts the stored clock with no haptic and Log saves the
  window, the readout counts per second and reads `h:mm:ss` past an hour, the
  value rows per kind, the period line and the hidden `left` line, readout,
  button and header inside the view at 227 and 192 dp (before Start and
  running), the roomy 800 dp layout, and the menu's Finish logging a running
  effort first (S-33021..S-33028; the shell arm of S-33027 is in
  `test/wear_menu_screen_test.dart`).
- `test/wear_haptics_parity_test.dart` — the Wear wrist's taps (plan 337), the
  Dart twin of Apple's cue set: a normal log plays the logged cue and a set
  that beats the best plays the record cue instead, never both (`S-33701 the
  log cue rule`), the rest screen's Next plays the Next cue and the menu's
  confirmed Finish the Finish cue while a Discard plays nothing (`S-33702
  which taps play`), a round, a hold and an elapsed countdown each end with
  their own pattern and an unknown kind one medium impact (`S-33703, S-33705
  and S-33707 the platform patterns`), the countdown key is the session, the
  kind and the start, so a pause or stop does not announce twice and the next
  round still does (`S-33704 the countdown key`), the rest ping is seven
  light taps 100 ms apart, the exact patterns are fixed through the platform
  channel mock, a logged food plays the logged cue (`S-33706 the nutrition
  log cue`), Start on a timed effort plays nothing (`S-33708 Start is
  silent`), and the four cue-bearing screens default to `SystemWatchHaptics`
  with the nutrition cue after the log lands (`S-33709 the shell defaults`)
  (S-33701..S-33709).
- `test/wear_distance_tracker_test.dart` — the wrist's distance tracker (plan
  334), a port of Apple's `WatchDistanceTrackerTests`: the first fix is only an
  origin and steps add up, a fix worse than 30 m, with a negative or a
  non-finite value, never adds, a fix not after the last one is ignored, a step
  above 20 m/s adds nothing and leaves the reference where it was, a still
  wrist's drift is under the floor and a slow creep over it, and the floor is
  the larger of 2 m and half the fix's accuracy (S-33401..S-33403). The recorder
  half is in `test/wear_route_recording_test.dart` (S-33404..S-33407).
- `test/wear_connection_parity_test.dart` — the wrist stays connected like the
  Apple wrist (plan 335): the phone becoming reachable catches the wrist up
  (the Syncing row only for a wrist with no catalog), out of reach asks for
  nothing, the Sync button carries no `since` while the automatic catch-ups do,
  a platform status with `supported: false` shows the link sentence and
  outranks the no-answer line, the orchestrator opens the sync window only for
  a sync that asks for everything, and a source guard on the shell
  (S-33501..S-33506); the transport arm is in `test/wear_watch_transport_test.dart`.
- `test/wear_health_distance_test.dart` — a Wear run's measured distance in the
  Health Connect workout (plan 332): the `gps` distances of a wrist-run
  session's efforts add up in whole metres, an entered, estimated or sourceless
  distance, a lift, a zero distance and a session no wrist ran carry none, a
  moved end and energy arriving later keep the distance, the gateway sends
  `totalDistance` in metres with the calories and retries once without both,
  asks `DISTANCE_DELTA` with the workout on Android only, and the manifest
  declares the write (S-33201..S-33206).
- `test/wear_start_order_test.dart` — the Start screen as one scrolling list
  in Apple's order on a roomy and a compact screen, nothing pinned under it,
  the list without the divider and Sync when the watch offers no Sync, and
  the missing-routine sentence clearing on an arrival in either direction
  (S-34001, S-34013).
- `test/wear_start_restore_shell_test.dart` — the shell while it restores: a
  frame from the phone clearing the missing-routine sentence through the
  shell (S-34013), and a held restore painting the Start screen with no
  spinner, ignoring a tap until the restore ends and the same tap then
  opening the picker (S-34014).
- `test/wear_picker_session_rows_test.dart` — the Start picker over a
  workout that already holds exercises (plan 340 group B): the workout's own
  rows lead and the list loses what the ladder holds, no running workout
  lends no rows and offers the whole list, a superset keeps a row per slot,
  a tap on the workout's own row moves to it and adds nothing while a tap on
  an available row still appends, a ladder holding the whole list shows its
  own rows and not the empty-list sentence, two taps on its own row inside
  one frame move once, and the Add list offers the whole list and appends at
  the end (S-34003, S-34017, S-34018).
- `test/wear_dial_fine_step_test.dart` — the dial's fine step, the detent
  tick and the portion words (plan 340 group C): the fine step is one unit
  of the digit — 1 kg or 1 lb of weight and 1 s of a duration — while the
  quick step is unchanged and the minus and plus buttons keep 2.5 kg, 5 lb
  or 5 s, a turn on a weight row moves one kilogram and on the period-length
  row one second while the buttons move 2.5 and five
  (`S-34004 the fine step is one unit of the digit`,
  `S-34004 the quick step is unchanged`,
  `S-34004 adjust takes the fine step only when asked`,
  `S-34004 a turn on the weight row moves one kilogram, the buttons move
  2.5`, `S-34004 a turn on a duration row moves one second, the buttons
  five`), a turn that completes a detent ticks once and half a detent does
  not on the logging rows and the food portion, the buttons do not tick and
  `SystemWatchHaptics.playDetent` is one selection click
  (`S-34005 a turn that completes a detent ticks once, half a detent does
  not`, `S-34005 the buttons do not tick`,
  `S-34005 the food portion ticks per detent too`,
  `S-34005 SystemWatchHaptics.playDetent is one selection click`), and the
  food portion step buttons are named `Less` and `More`
  (`S-34006 the portion buttons are named Less and More`) (S-34004,
  S-34005, S-34006).
- `test/wear_steps_test.dart` — the steps chain and the timed entry's step
  total (plan 340 group D): the sum of a window from the platform's
  cumulative counter — the chain from the last count before the window, a
  smaller count a restart, a measured zero sent, no count inside the window
  none, non-finite and negative counts ignored — a timed effort carrying the
  step total of its own window through the logging state, a window with no
  step sample sending none, a set, a hold and a round carrying none, the
  recorder storing each count and cancelling the subscription at `stop`,
  nothing asked of a refused or absent source, and `WearSensorSource`
  asking for steps through `activeEnergyPermission`, remembering one refusal
  and streaming the numbers of its steps channel (S-34009, S-34019).
- `test/wear_steps_native_test.dart` — the Kotlin steps half as source
  guards (plan 340 group D; no Kotlin test harness): the steps stream's
  channel and emission, the workout asking for the step total only under the
  permission and the exercise type's support and forwarding the cumulative
  count from one `metricsCallback`, and the registrar building the stream
  (S-34010). Four older text guards were updated to the new Kotlin
  statements (`metricsCallback`, `start(type, calories, steps, result)`):
  `test/wear_calories_native_test.dart` group `S-30604 the workout carries
  calories (source guards)` and `test/wear_workout_native_test.dart` test
  `S-30009 the exercise client: permission, types, config, service`.
- `test/wear_heart_rate_series_test.dart` — the heart-rate series a completed
  `session_end` carries (plan 348): the summaries building the points from
  the stored readings — the window with its ends kept, the non-qualifying
  readings dropped, two readings at one instant both kept in order, more
  than 360 readings thinned into 360 equal buckets at their mean time and
  mean bpm (S-34801a..S-34801j) — the engine putting the series on a
  completed end only, an abandoned or discarded session and one reading or
  none sending none, a followed session carrying its series
  (S-34802a..S-34802e), and the emitted frame of a completed end with a
  series passing the schemas. The wire's bounds are
  `test/sync_protocol_heart_rate_test.dart` (the `S-34803` tests) and an end
  with a series aboard still importing its energy and its finish is
  `test/watch_energy_import_test.dart` (`S-34805 a session_end that carries a
  heart-rate series still imports its energy and its finish`).
- `test/session_heart_rate_repository_test.dart`,
  `test/watch_heart_rate_import_test.dart` and the
  `app_session_heart_rate contract (plan 349 S-34903)` group of
  `test/db_seed_test.dart` — the phone keeping the series a completed
  `session_end` carried (plan 349, series 333): the `SessionHeartRate`
  model's refusals and round trip (group
  `S-34901 SessionHeartRate refuses what the contract refuses`), one row per
  session in the Hive `session_heart_rates` box and Mock's map, an identical
  put writing nothing, the session delete, the series delete and the full
  wipe removing the row, a backup carrying the box and a restore returning
  the series (group `Session heart rate — ${harness.name}`, the `S-34902`
  and `S-34906` tests), the SQL table's CHECKs and cascade (the `S-34903`
  tests of the contract group), and the importer storing a `completed` end's
  series while a malformed series, an abandoned end and a re-delivered end
  store nothing new and a series alone triggers no energy hook (group
  `the wrist's heart-rate series through the watch importer
  (${harness.name})`, the `S-34904` and `S-34905` tests).
- `test/wear_heart_rate_health_gateway_test.dart`,
  `test/wear_heart_rate_health_sync_test.dart` and
  `test/wear_heart_rate_health_inbox_test.dart` — the phone writing a Wear
  run's stored heart-rate series into Health Connect (plan 350, series 333c):
  the gateway writing one Health Connect record per reading in order — the
  value rounded to a whole bpm, each record one second from its reading, the
  deterministic id and version 1 so a repeated write updates in place, the
  first failed call stopping the rest, fewer than two points and iOS writing
  nothing (group `S-35001 writeHeartRate over the channel mock`) — the
  delete of this app's heart-rate records of a span (group `S-35002
  deleteHeartRate over the channel mock`) and the third Android-only
  permission ask after the route one that never decides the toggle, with the
  manifest line as source text (group `S-35003 requestWritePermission asks
  the heart rate third`); the service writing a completed session's stored
  series right after the workout and deleting the copy once written — points
  outside the window dropped, fewer than two inside writing nothing, a
  refused or failed write keeping the copy (group `S-35004
  onSessionCompleted writes the stored series`) — and a series that arrives
  later written once for the ledgered session, two calls at once writing
  once (group `S-35005 onHeartRateAttached`); the inbox asking for the
  series without holding the pass (`test/wear_heart_rate_health_inbox_test.dart`,
  group `S-35006 the inbox hands the series on`) and the session delete
  removing the records while a rewrite writes the series no second time
  (group `S-35007 the delete paths`).

What none of those can prove is that the two devices pair and carry a frame.
That is the paired-device level of
[Wearable App — Setup and QA](watch-app-setup-and-qa.md), and it needs a watch.
