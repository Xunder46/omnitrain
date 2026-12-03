# The Watch Sensors and the Platform Workout

**Scope.** The watch's sensor layer and the platform workout it records inside:
`lib/watch/sensors/`, `watch/watchos/Sources/WatchSessionEngine/`, and the
summaries computed from the sensors' readings.

> Part of [State Management & Services](../state_management.md). The mirroring
> surface these sensors run alongside is [The Watch Surface](watch_surface.md);
> return to that index for the full class list and dependency graph.

---

## Watch Sensors and the Platform Workout

Both watch clients run the same layer: `lib/watch/sensors/`
and `watch/watchos/Sources/WatchSessionEngine/WatchPlatformWorkout.swift` +
`WatchSensorRecording.swift`. The Apple steps sensor and its summaries live
in the watchOS package; the Wear wrist records steps too and a timed entry
carries `steps` on the wire (plan 340 group D: `test/wear_steps_test.dart`,
with the Kotlin half guarded by `test/wear_steps_native_test.dart`), and the
summaries were never Apple-only: the energy chain and the per-effort heart
rate are computed in `lib/watch/` (`test/wear_calories_test.dart`,
`test/wear_heart_rate_per_effort_test.dart`).

### Structure

| Concern | Owner |
|---------|-------|
| The OS-level workout registration | `WatchPlatformWorkout`, over the watch app target's `HealthKitWorkoutStore` |
| What keeps the workout in step with the session | `WatchWorkoutCoordinator`, asking `WatchWorkoutLifecycle`'s rule over `WatchPlatformWorkout` |
| What the device's sensors read | `WatchSensorRecorder`, over a `WatchSensorSource` the app target implements |
| Raw location fixes turned into the cumulative metres the sensor seam expects | `WatchDistanceTracker` (`accept(_:)`, `totalMeters`), pure, in the watchOS package |
| Any raw fix source, seen as the sensor seam's location stream | `WatchTrackedLocation`, over a `WatchRawFixSource` |
| The wrist's raw position readings, behind that seam | `CoreLocationRawSource` (`ios/OmniTrain Watch App/CoreLocationRawSource.swift`), a `CLLocationManager` over `WatchRawFixSource` |
| Whether the registered workout is outdoor | `WatchPlatformWorkout.start`, asking the store's `begin(_:outdoors:)` over `WatchGpsPolicy` |
| Writing the readings one at a time | `WatchSensorWrites`, inside `WatchSensorRecorder` |
| Starting and stopping both together | `WatchSessionSensors` |
| Starting and stopping the sensors with the session | `WatchSensorCoordinator` |
| The real sensor source on the wrist | `HealthKitSensorFeed` (`HealthKitWorkoutStore.sensorSource`) |
| Whether a session records GPS | `WatchGpsPolicy`, reading the current exercise's capabilities |
| Following the exercise the user is on | `WatchSensorRecorder.sessionChanged`, called by `WatchSensorCoordinator.apply` |
| Modality → platform workout type; a session with no modality takes the majority of its exercises' capabilities | `WatchActivityTypes` (`forModality`, `forSession`) |
| What is computed from the readings before they may go | `WatchSensorSummaries`, pure functions over stored rows, called by `WatchLoggingState.log` for an entry and by `WatchSessionEngine` for a `session_end` |
| What the wrist says when access is off | `WatchLoggingState.sensorNotices` (forwarded by `WatchLoggingModel.sensorNotices`), from `WatchSensorRecorder.heartRateAccess` / `locationAccess` — `WatchSensorPermission?`, nil until asked this session, cleared by `stop()` |
| Whether Health access is allowed, off or unavailable | `WatchHealthAccess` (`WatchHealthAccess.swift`), asked by the host's `askHealthAccess()` over `HealthKitWorkoutStore.requestAccess()` |
| Where a finished workout's raw readings are stored | `FileWatchSessionStore`'s side files — `watch-samples-<sessionId>.jsonl` beside `watch-session.jsonl` — written when the workout ends and read by `readAll()`, never by a launch (`readLaunch()`) |

`WatchSensorSource` and `WatchPlatformWorkoutStore` are the seam the OS bindings
sit behind: `HKWorkoutSession`, `HKLiveWorkoutBuilder` and `CLLocationManager`
exist only in an app target, beyond `swift test` and any Dart suite. The workout seam's real binding is the watch app target's
`HealthKitWorkoutStore`; the sensor seam's is `HealthKitSensorFeed`
(`ios/OmniTrain Watch App/HealthKitSensorFeed.swift`), exposed as
`HealthKitWorkoutStore.sensorSource` and wired by the host into a
`WatchSensorRecorder` inside a `WatchSensorCoordinator` that the host refreshes after the workout (`ContentView.swift`;
`WatchSensorSourceSourceTests.testS3110TheHostWiresTheSensorsAndRefreshesTheWorkoutFirst`).
The coordinator starts the sensors with the session and stops them when it ends
or is replaced, and the exercise screen's heart-rate readout is the newest beat;
a beat older than 15 s shows as -- (plan 355, `WatchHeartRateStaleTests`,
`test/watch_heart_rate_stale_test.dart`)
(`WatchSensorCoordinatorTests.testS3100StartSubscribesAndTheFirstBeatIsStored`,
`…testS3101EndStopsAndClearsTheRecordingSessionId`,
`…testS3102AReplacedSessionStopsOneAndStartsTheOther`,
`…testS3108TheLiveLabelShowsTheNewestBeat`); the feed reduces the builder's
statistics to beats per minute, cumulative steps and cumulative active energy, and delegates its two
location members to the `WatchTrackedLocation` it is given — it never prompts
for location itself
(`WatchSensorSourceSourceTests.testS3109TheFeedIsTheRealSourceAndTheStoreReadsBothTypes`,
`…testS3114TheFeedNeverPromptsAndAnswersUnavailableWithoutHealthData`); the
summaries reach the phone through the existing capture path: the session-end
carries the sensors' heart rate
(`…testS3107TheSessionEndCarriesTheHeartRateTheSensorsFedIt`), a timed entry the
step total (`…testS3115ATimedEntryCarriesTheStepTotalTheRecorderFedIt`).

### Rationale

**Sensor readings are stored rows, not fields.** A heart rate or a distance is
appended to the watch's own store like everything else, and the live readout is
derived from the newest stored row. A value held in memory would be the one thing
on the wrist that a kill loses.

**The wrist computes its own distance, and an effort's distance is its own
window.** `WatchDistanceTracker` turns raw location fixes into a monotonic
total of metres: a fix is accepted or ignored, never corrected — the accuracy
gate, the speed gate, the time-order gate and the jitter floor are each a
reason to add nothing, and the first accepted fix is only the origin.
Verified by watchOS `WatchDistanceTrackerTests`
(`testS3200AcceptedFixesAccumulateTheGreatCircleTotal`,
`testS3201AnInaccurateFixIsNeverAnOriginAndNeverAdds`,
`testS3202AJumpIsIgnoredAndLeavesTheReferenceWhereItWas`,
`testS3203AStillWristsDriftNeverAccumulates`,
`testS3204ASlowCreepClearsTheFloorAndMovesTheReference`,
`testS3205AFixNotAfterTheLastAcceptedOneIsIgnored`,
`testS3220TheFloorScalesWithTheFixesOwnAccuracy`).
`WatchTrackedLocation` adapts any raw fix source to the sensor seam's location
stream — a fresh total per subscription, finishing and cancelling with the raw
stream, the permission answer passed through. Verified by watchOS
`WatchDistanceTrackerTests`
(`testS3206TheAdapterMapsTheSourcesFixesIntoOneMonotonicTotal`,
`testS3206TheMappedStreamFinishesWhenTheRawOneDoes`,
`testS3206CancellingTheMappedStreamStopsConsumingTheRawOne`,
`testS3207TheRecorderCarriesTheTrackedTotalAndSettlesIt`,
`testS3207DeniedRawPermissionSkipsLocationAndLoggingCarriesOn`).
The wrist now feeds fixes: the host builds the store over a
`WatchTrackedLocation` whose source is `CoreLocationRawSource`, a
`CLLocationManager` behind the package's `WatchRawFixSource` seam
(`WatchSensorSourceSourceTests.testS3313TheHostBuildsTheSourceAndTheAdapterOnce`,
`…testS3310TheRawSourceAsksWhenInUseAndNeverAlways`), and the feed hands its
two location members straight to that adapter
(`…testS3311TheFeedDelegatesItsLocationToTheAdapter`). The first time the user
is on an exercise that carries the `distance` capability — whatever the
session's modality — the wrist asks for Location while in use — after the
Health question, which the Start screen asks the first time it shows (a
relaunch straight into a live session shows no Start screen, so Health still
asks at the first workout open there;
`WatchHealthAccessWiringSourceTests.testS8908HostAsksWhenTheStartScreenShows`),
with the sentence the watch target's
`INFOPLIST_KEY_NSLocationWhenInUseUsageDescription` carries
(`…testS3314TheWatchTargetAsksForLocationInOneSentenceAndNeverAlways`) — and
the HealthKit workout of such a session is registered as outdoor
(`WatchGpsExerciseOnlyTests.testS20502AWalkUnderCardioIsOutdoor`,
`WatchSensorSourceSourceTests.testS3312TheStoreTakesTheAdapterAndRegistersOutdoors`).
The workout is registered once (D-4803 of plan 40): a session with a modality
registers at its start, and a session with no modality — every Free workout and
every Focus-less routine start (`testS12572RoutinesDownWithoutTheFieldKeepsTodaySBehaviour`
in `WatchRoutineFocusTests.swift`; Dart `S-12572 the default path is untouched`
in `test/watch_routine_focus_start_test.dart`) — waits until its type is known and registers the moment the first exercise is
picked; nothing re-registers it mid-session, and a later exercise never
changes the type Health fixed at open
(`WatchWorkoutTypeFromExercisesTests.testS8807AFreeWorkoutWaitsForItsFirstExercise`,
`…testS8808ALaterExerciseNeverChangesTheOpenWorkout`,
`…testS8809AModalityWinsOverTheExercises`), so a walk added later to a free
workout that began on a lift still records distance
(`WatchGpsByExerciseTests.testS4803TheFeedStaysOnWhenTheUserMovesBackToALift`),
and Apple Health keeps the type the workout opened with
(`WatchGpsByExerciseTests.testS4807TheWorkoutIsRegisteredOutdoorsByTheExerciseTheUserIsOn`).

A phone-started session reaches that table through the snapshot, too:
a session the phone started registers by the Focus its snapshot carries — the
wrist stamps the phone's modality on the snapshot that first creates its row for
the session and never overrides or nulls one it already holds
(`WatchSnapshotFocusTests` S-12592–S-12596 in
`watch/watchos/Tests/WatchSessionEngineTests/WatchSnapshotFocusTests.swift`;
`test/watch_snapshot_focus_wrist_test.dart`, group `S-12595 first hearing only:
never override, never null`), while a session with no modality still takes the
exercises' majority (`WatchWorkoutTypeFromExercisesTests.testS8804TheMajorityDecides`).

The type itself comes from `WatchActivityTypes.forSession`, resolved once when
the workout opens: the exercises' agreed Health kind first — when at
least one slot names a kind the table carries (all 32 kinds a seeded discipline
can name, from `yoga` and `boxing` to `soccer` and `climbing`), the majority of
the named kinds decides and a tie goes to the earliest named one — then a session
with a modality keeps the modality table's type, then a session with none takes
the majority of its exercises: the kind the phone named for the exercise
(`healthActivity`) before anything else, else `hold` → flexibility, else
`distance` → running, else any of `reps`/`sets`/`load` →
traditionalStrengthTraining, else other — with a tie going to the earliest
exercise that reaches the top count and an empty list meaning "not yet known"
(`WatchWorkoutTypeFromExercisesTests.testS8801ALiftSessionRegistersAsStrengthTraining`,
`…testS8802ARunSessionRegistersAsRunningAndOutdoors`,
`…testS8803AHoldRegistersAsFlexibilityAndAPlankStaysOne`,
`…testS8804TheMajorityDecides`, `…testS8805ATieGoesToTheEarliestExercise`,
`…testS8806ATimedSlotIsGenericAndAMajorityIsNot`,
`…testS8810TheLifecycleWaitsForAKnownType`,
`…testS8811EmptyIsUnknownAndACapabilityLessSlotIsGeneric`). A named kind beats the
modality, so a "Brisk Walk" inside a Cardio routine records as Outdoor Walk, while
a routine whose exercises name nothing keeps that modality's type (plan 168
D-16803, which supersedes the precedence half of plan 75 D-2):
`WatchWorkoutTypeFromExercisesTests.testS16804AWalkNamedByTheExerciseBeatsTheCardioModality`,
`…testS16805TheNamedKindsMajorityAndItsTie`, `…testS16806UnnamedExercisesKeepTheModality`,
`…testS16807AFreeWorkoutKeepsItsExerciseAnswer`, and the Dart mirror
`test/watch_sensor_recording_test.dart`, group `S-16810 the mirror types a session like the wrist`.
A kind name the table does not carry is inert: it falls through to the capability
answer instead of being guessed at, so a kind a newer phone sends never mislabels
a lift (plan 170 D-17003 —
`WatchHealthActivityTests.testS17004AnUnknownKindFallsThroughAndNeverMislabelsAStrengthExercise`,
`testS17004EveryContractKindResolvesToItsRow`,
`testS17005TheDisciplineBeatsHoldInference`,
`testS17005ASwimBeatsTheCardioModality`,
`testS17005AYogaSessionRecordsAsYogaNotTheMobilityModality`,
`testS17006TheMajorityOfTheWidenedKindsDecides`,
`testS17007ASportsSessionRecordsAsItsSport`,
`testS17007AnUnmappedDisciplineInASportsSessionStaysOther`).
The store asks to share the workout type, active energy and walking/running
distance and to read heart rate, steps, active energy and that distance — one
request — and collects active energy and `.distanceWalkingRunning` on
the live data source, so the saved workout carries calories and the distance of
a walk or run
(`WatchSensorSourceSourceTests.testS8812TheStoreSharesAndReadsActiveEnergySoTheWorkoutSavesCalories`,
`WatchWorkoutStoreSourceTests.testS16809TheStoreCollectsAndSharesDistance`).
The ask is made through `HealthKitWorkoutStore.requestAccess()`, which answers
as `WatchHealthAccess` (`allowed` / `off` / `unavailable`) and joins the one
memoised request, so no second sheet rises later
(`WatchHealthAccessWiringSourceTests.testS8908StoreHasRequestAccessAnsweringWhatTheWristCanRead`,
`WatchSensorAccessNoticeTests.testS8907TheAnswerFollowsAvailabilityAndGrant`);
when the answer is `off`, the Start screen shows "Health access is off. Turn it
on in Health on your iPhone." (`WatchHealthAccessCopy.offLine`;
`WatchHealthAccessWiringSourceTests.testS8908StartViewSaysHealthAccessIsOff`,
`WatchSensorAccessNoticeTests.testS8907TheStartScreenLineTextIsExact`). Apple
does not report a refused *read* permission, so "access off" is read from the
workout-share permission: a user who allows the workout but refuses only heart
rate gets no line (platform limit, stated in plan 59).
The ask is never latched — every parked waiter dispatches its own
`requestWhenInUseAuthorization()`, so an expired "Allow Once" is asked again,
and an answered status ends the pending ask without a prompt
(`WatchSensorSourceSourceTests.testS3317TheAskIsNeverLatched`) — and a
permission revoked mid-session ends the feed
(`…testS3318ARevokedPermissionEndsTheFeed`). Known limitation (D-2316): a
session that ends while the Location question is still on screen keeps its
sensors until the user answers — the stop waits behind the parked start on the
sensors' serial tail.
A cached fix older than the adapter's `maxFixAgeSeconds` (10 s,
`WatchTrackedLocation.init`) at a subscription's start is dropped before the
tracker sees it
(`WatchDistanceTrackerTests.testS3303ACachedFixNeverBecomesTheOrigin`,
`…testS3304TheGateBoundaryIsInclusive`, `…testS3306TheClockIsReadOncePerCall`).
Refused or unavailable location leaves logging, rest, the menu and sync working
and sends no distance
(`WatchDistanceTrackerTests.testS3207DeniedRawPermissionSkipsLocationAndLoggingCarriesOn`,
`WatchSensorSourceSourceTests.testS3315LocationOffAnswersUnavailableBeforeAnyStatusIsRead`,
`WatchSensorRecordingTests.testS006HardwareThatIsNotThereIsNotAFailure`);
lifts never ask and never use location
(`WatchGpsByExerciseTests.testS4801ALiftNeverStartsGpsAndNeverAsks`), and
neither does an exercise whose capabilities carry no `distance` — a Boxing
round, a match — which opens no location feed
(`WatchGpsExerciseOnlyTests.testS20501BoxingUnderSportsIsIndoor`,
`…testS20505ASportsExerciseWithoutDistanceIsIndoor`); free
training and Focus-less routine starts ask and use location only once the user
is on an exercise that carries the `distance` capability
(`WatchGpsByExerciseTests.testS4800AWalkInAFreeWorkoutStartsGps`,
`…testS4802GpsStartsWhenTheUserReachesTheWalk`); no modality turns GPS on by
itself: the exercise the user is on decides, so a routine whose Focus is
Cardio or Sports asks only once one of its exercises carries `distance`
(`WatchGpsExerciseOnlyTests.testS20501BoxingUnderSportsIsIndoor`,
`WatchGpsByExerciseTests.testS4806ADistanceModalityAloneStartsNoGps`); the
Focus still names the Health type and the round word
(`testS12560RoutineFocusCarriesTheTableToTheSession` in
`watch/watchos/Tests/WatchSessionEngineTests/WatchRoutineFocusTests.swift`).
No route or map is stored on the wrist's own log; the only route is the one
handed to Health (see "Route in Apple Fitness"). All of this is verified in code
and builds only:
nothing here is proven on a wrist.

**When access is off, the wrist says so.** `WatchLoggingState.sensorNotices`
returns "No distance, Location access is off" while the current exercise's
capabilities carry `distance` and `locationAccess` is `.denied`, and `[]` with
no sensors or an `.unavailable` permission. A refused heart rate adds no line
to an exercise page (plan 70: it repeated on every page and pushed Start off a
40 mm screen); the Start screen says it, and the workout summary shows "No
heart rate, Health access is off" in place of the Avg HR row when Health access
is off and none was recorded (`WatchWorkoutSummary.heartRateNote`;
`WatchExercisePageFitTests`). Earlier tests of the notice list (`WatchSensorAccessNoticeTests.testS8904ADeniedHeartRateBecomesTheNoticeLine`,
`…testS8905TheDistanceNoticeShowsOnTheRunAndNotOnTheLift`,
`…testS8905BothRefusalsReadHeartRateFirstThenDistance`,
`…testS8906NoSensorsMeansNoNotices`,
`…testS8906AnUnavailablePermissionSaysNothing`). `WatchLoggingModel.sensorNotices`
forwards the list and `WatchLoggingView` renders each as a grey `caption2` line
under the status line
(`WatchHealthAccessWiringSourceTests.testS8908LoggingViewShowsSensorNotices`).
The recorder's answers are per session: nil until asked, and `stop()` clears
them (`WatchSensorAccessNoticeTests.testS8901HeartRateAccessIsNilBeforeStartAndTheAnswerAfter`,
`…testS8902StopReturnsBothAccessesToNil`,
`…testS8903ADeniedLocationOnADistanceSessionIsRemembered`,
`…testS8903ALiftSessionNeverAsksSoTheAnswerStaysNil`). And a logged
timed effort's `distanceMeters` is the metres covered between its Start and its
Log — a chain over the session's stored `gps` samples inside that window,
starting from the baseline total at Start, never the session total, never the
metres before Start, and never the settled `distance` sample. A total below the
previous one means the location subscription restarted, and the metres since
the restart count — the same rule the steps summary uses. Verified by watchOS
`WatchEffortDistanceTests`
(`testS3208AnEffortCarriesItsOwnWindowsMetres`,
`testS3209MetresBeforeStartAreNotTheEfforts`,
`testS3216ASettledDistanceSampleIsNotTheEffortsDistance`,
`testS3212ARelaunchedStateLogsTheSameWindow`,
`testS3221ARestartedTotalInsideTheWindowIsTheMetresSinceTheRestart`) and by
`WatchSensorSummaryTests.testAStepCounterThatRestartedAddsItsNewCount` for the
steps rule the restart case mirrors.

**Sensor rows are dropped with the session, not with a receipt.** Observations
are gated on the phone's receipt because the phone is their destination. A
reading's destination is the session that produced it: once a session is over and
every entry it produced — and, for a session the wrist created, its `session_end`
— has been acknowledged, its raw log has done its job. The distance that reached
the phone is already the logged effort's `distanceMeters` — the protocol's own
field — so no message type was added and the phone holds one source of truth for
how far the user went. A session still running, or one with an entry still
awaiting a receipt, keeps its log, which is what keeps the live readout and the
settled distance across a kill.

**Summaries are computed on the wrist, once, before the readings may go.** The
phone never receives a raw reading, and the wrist prunes its readings once the
phone holds the session, so anything derived from them has to be derived first and
carried by an event the phone already imports. An entry's heart rate, and a timed
entry's steps, are computed when it is logged, over the window the event itself
states; the session's heart rate and each set block's are computed into the
`session_end`, because a set has no window of its own — it carries only the moment
it was logged. Nothing is recomputed afterwards: the stored event is what is re-sent,
so the phone never sees one entry with two sets of values.

**Active energy is a stored cumulative reading.** The platform workout's
cumulative active energy — kilocalories, sample kind `energy` in
`watch/contract/watch_sensor_contract.json` — is recorded like every reading:
`WatchSensorRecorder.startActiveEnergy()` subscribes when the energy permission
is granted and appends each count the feed yields from the builder's
`activeEnergyBurned` statistics (`HealthKitSensorFeed.activeEnergy()`), and a
repeated read is never a second row's value — each sample supersedes the one
before it. `WatchSensorSummaries.activeEnergy(samples, from:through:)` sums the
cumulative chain the way the steps summary does: the chain starts at the last
count before the window, a smaller value than its predecessor is a restart whose
new value is itself the energy since the restart, and the total is rounded to one
decimal — nil when no sample lies inside the window, and nil when the total rounds
to zero, because a zero total is never sent. The session's total rides the
`session_end` as `activeEnergyKcal`, for a wrist-created end and a followed end
alike, and on nothing else — never on an entry or a set block. The live readout
reads the newest stored sample as `WatchSensorReadings.activeEnergyKcal`. Verified
by watchOS `WatchActiveEnergyTests.swift`
(`testS13470TheTotalIsTheLastCumulativeValueRoundedToOneDecimal`,
`testS13471AChainThatStartedBeforeTheWindowCountsOnlyWhatCameAfterIt`,
`testS13471ASmallerValueIsARestartAndIsItselfTheEnergySinceIt`,
`testS13471InvalidValuesAreIgnored`,
`testS13472NoSampleInsideTheWindowIsNoTotal`,
`testS13472AMeasuredZeroIsNotSent`,
`testS13472ATotalThatRoundsToZeroIsNotSent`,
`testS13473AWristEndedSessionCarriesItsEnergyTotalAndValidates`,
`testS13474ASessionWithNoEnergySampleSendsNoEnergyKey`,
`testS13475AFollowedSessionCarriesBothItsMarkAndItsEnergyTotal`,
`testS13476TheRecorderStoresTheEnergyCountsItIsYielded`) and by
`WatchRestEnergyTests.swift`
(`testS13480TheNewestStoredEnergyCountIsTheReading`).

Plan 135 gives this a live twin, never durable: `WatchSensorRecorder.recordEnergy`
(`watch/watchos/Sources/WatchSessionEngine/WatchSensorRecording.swift`) hands every
count it records to `WatchSessionEngine.announceEnergy(kilocalories:at:)`
(`watch/watchos/Sources/WatchSessionEngine/WatchSessionEngine.swift`), which sends
`energy_live` on the cadence the first reading of a session, a fall at once, and a
rise of at least 0.5 kcal when at least 5 seconds passed since the last frame;
the frame carries the restart-aware session total (the chain the session end
sums), so a counter that restarts never pulls the phone's chip down
(`WatchEnergyLiveTests.swift`
`testS13511TheCadenceIsFirstThenHalfAKilocalorieInFiveSecondsThenAFall`,
`testS13514TheRecorderStoresAndAnnouncesEachCount`). The reads a missed callback
leaves behind are taken on the 3-second heart-rate pull and the wrist's raise:
`HealthKitSensorFeed.refreshActiveEnergy` and `yieldEnergyIfChanged`
(`ios/OmniTrain Watch App/HealthKitSensorFeed.swift`), called from the pull loop
and from `HealthKitWorkoutStore.refreshHeartRate`'s wake
(`WatchSensorSourceSourceTests.swift`
`testS13515ThePullAndTheWakeReadTheEnergyTheBuilderHolds`).

**One writer.** Every sensor streams on a task of its own — with steps recorded
in every session the user allows it for, at least two run at once — and the
engine and its store are built for one writer, so the recorder chains its writes
(`WatchSensorWrites`). Readers are not on that task: the logging screen reads
the stored readings on the main thread while they are being appended, so the
engine's own sample list is held behind a lock (`WatchSensorSampleLog`) that is
never taken across an `await` (`WatchSensorSampleRaceTests.swift`
`testS15001ConcurrentAppendsAndReadsAreSafe`). The engine's stored observation
rows and timer rows have the same split — a phone frame's delivery task, a
sensor stream and a logging tap write them while a screen reads them — so each
list is behind its own lock too (`WatchObservationLog`, `WatchTimerLog` in
`WatchEngineRowLogs.swift`), the observation one holding the in-flight claims in
the same box (`WatchEngineListRaceTests.testS15021ObservationListSurvivesConcurrentWritersAndReaders`,
`…testS15022TimerListSurvivesConcurrentWritersAndReaders`). The lens `entries`
folds over the stored rows — the phone's corrections, deletions and replacements
— and the ids it has acknowledged are written by that same delivery task while
`entries` and the effort-rating prompt read them, so each has a lock of its own
(`WatchEntryLensLog`, `WatchAcknowledgementLog` in `WatchEntryLensLog.swift`),
and a projection reads the whole lens under one acquisition rather than three
(`WatchEngineSessionStateRaceTests.testS15032CorrectionLensSurvivesConcurrentFramesAndProjections`,
`…testS15034AcknowledgementSetSurvivesConcurrentReceiptsAndReads`). The session
the wrist is on, the row list retention scans, the structure changes already
applied and the `sentAt` of the newest snapshot applied sit in one box of their
own (`WatchEngineSessionState`): every read and every write is a single
synchronous acquisition never held across an `await`, `restore()`'s four writes
land as one, so no reader sees the session without the row list that belongs to
it, and the lock order is `mutex → state lock`, never the reverse
(`WatchEngineStateBoxRaceTests.testS16203MirrorSurvivesRestoreAndTaps`,
`…testS16204FullWriterMixSurvivesAllAccessors`). `restore()` still restates what
it read from storage, so its fill replaces a row a writer appended meanwhile
exactly as the plain assignment it replaced did (the shrink
`WatchEngineStateBoxRaceTests.testS16203MirrorSurvivesRestoreAndTaps` sees in its
own window). A fifth value added to the
engine as a plain `var` is what the drift guard refuses
(`WatchEngineStateBoxSourceTests.testS16205EngineDeclaresNoUnboxedMutableState`,
whose allowed set is the countdown keys and the three energy marks). Two
announcing callers meet too: a recalculated frame's announcement checks the
energy marks (the last announced total, its session and the instant it was sent),
writes them and validates the frame under one synchronous lock, so of two
simultaneous announcements only the one that takes the guard sends a frame and a
refused one writes no mark (`WatchEngineStateBoxRaceTests`
`testS16201EnergyMarksSurviveTwoAnnouncingCallers`,
`testS16202TwoSimultaneousAnnouncementsEmitOneFrame`).

**The workout is continued when it can be, recovered when it cannot.** A kill
cannot be caught, so the next launch, and the system's workout-recovery relaunch
after a force-quit (`WatchAppDelegate.handleActiveWorkoutRecovery`, plan 89 D-3),
look at what the health store still reports as running. When the session the
killed process persisted is still active and the workout is live, the store
takes it over (`HealthKitWorkoutStore.adoptInProgress`, plan 140): the builder
keeps its collected totals, the feed is pointed at it again, and nothing is
saved or restarted, so one session stays one Fitness workout. A workout that is
not live, or a store that cannot adopt, falls back to ending it: saved when the
persisted session is still active (the reopened app then opens a new workout for
the rest of it, OQ-1) and discarded otherwise. Recovery is **once per open
workout**: the launch and the system's relaunch both run it, and the second call
returns immediately while a workout is held, because there is nothing of the
previous process left to recover and the first call's adoption must stand — a
store that reports nothing stranded never unregisters a workout this process
holds, so a second begin cannot discard the adopted builder (plan 168 D-16801,
D-16802; `WatchRelaunchRecoveryTests.testS16801TheSecondRecoveryKeepsTheAdoptedWorkout`,
`…testS16802RecoveryWithNothingStrandedLeavesAHeldWorkoutOpen`,
`…testS16803ASecondRecoveryAfterAFallThroughAddsNoEnd`). An adopted workout is held until
the launch's own `restore()` has read the session: the screen's refresh runs
before that and sees no session yet, so it must not close what the launch just
adopted (`WatchWorkoutAdoptBeforeRestoreTests.swift`
`testS15002ARefreshBeforeRestoreKeepsTheAdoptedWorkout`,
`testS15004RestoreFinishingWithNoSessionDiscardsTheAdoptedWorkout`). The logged
entries are in storage either way. Verified by `WatchContinueRecoveredWorkoutTests`
(`S-14001` to `S-14005`) and, for the ending path,
`test/watch_sensor_recording_test.dart` (`S-005`), by watchOS
`WatchSensorRecordingTests.testS005TheNextLaunchEndsTheWorkoutTheKillLeftBehind`,
`WatchFitnessFollowsSessionTests` (S-89-2) and the source guards
`WatchFitnessFollowsSessionSourceTests` (S-89-3).

### Route in Apple Fitness

An outdoor run the user finishes on the watch records its GPS route into Apple
Health, so iPhone Fitness shows the map on the workout. The rules live in the
package type `WatchRouteKeeper`
(`watch/watchos/Sources/WatchSessionEngine/WatchRouteKeeper.swift`, pure
Foundation, covered by `swift test`); the watch app target's
`HealthKitRouteRecorder.swift` turns accepted points into `CLLocation`s for
HealthKit, and `HealthKitWorkoutStore.swift` opens the route after the workout's
collection begins and finishes it after the workout is saved.

**What is recorded.** Every workout the store opens records a route while route
sharing is authorized, whatever type Health saves it as and wherever it opened
(plan 76; plan 68 limited this to an outdoor `running` workout): GPS only runs
while the current exercise covers distance, so a run in the middle of a routine
that began on a lift is recorded, and a lifting-only workout holds no points and
saves nothing. A point enters when it
is a valid coordinate, its accuracy is within 0...50 m, it is not before the
workout began, it is strictly later than the last accepted point, and it is at
most 20 m/s from it (the first point is exempt from the speed rule). The route
is saved when there are at least 2 accepted points and one is at least 50 m
(exactly 50.0 counts) from the first; otherwise it is dropped — a treadmill
run, no fix, or a single fix leaves no map. A route that is not kept is let go
and never `discard()`ed through HealthKit: that call, made after the workout is
finished, raises an uncaught exception on watchOS 27 and ended the app seconds
after End (plan 356; guarded by `WatchRouteSourceTests` S-35601). Points go to Health in batches of
exactly 10, with the remainder sent at close; no full route is kept in memory.
The route reads the same raw GPS fixes the distance already uses
(`WatchTrackedLocation.observeFixes`) and never starts the radio.

**What is not recorded.** Route points leave the watch only into HealthKit —
nothing is sent to the phone. No distance is saved to Health in this change, so
Fitness shows the map without distance or pace. There is no start/end trimming:
the route spans the workout as recorded. Rests and paused timers are one
continuous line.

**Permissions.** The one Health permission request now also asks to share and
read workout routes (and read workouts). The Health permission sentence says:
"OmniTrain saves the workouts you finish on the watch, with the route of an
outdoor run, to Health so they count toward your activity rings."

**Recovery.** A workout recovered after the app was killed gets a best-effort
route finish; whether Apple kept the points is not documented. A workout that is
discarded rather than saved (plan 89) drops its route too.

Pins: package tests `WatchRouteKeeperTests` (S-9801, S-9803..S-9814),
`WatchRouteTeeTests` (S-9810 tee arm, S-9815, S-9816); app-target source guards
`WatchRouteSourceTests` (S-9817..S-9822).

Owner device checks (not yet run):

1. ODC-1: an outdoor run of 10 minutes or more shows a map in iPhone Fitness and
   in Health > Workouts > the run > Workout Route.
2. ODC-2: the same run with the wrist down most of the time: the map follows the
   streets (if not, distance is affected too: report it).
3. ODC-3: a treadmill run shows no map.
4. ODC-4: location refused: workout saved, no map, the existing "No distance,
   Location access is off" line.
5. ODC-5: decline only Workout Routes in the Health sheet: workout saved, no map.
6. ODC-6: force-quit the watch app mid-run, relaunch, finish: note whether the
   first part's workout has a map.
7. ODC-7: a run of 2 hours or more: full map, the app stays responsive.
8. ODC-8: first launch after the update: the Health sheet lists Workout Routes
   once.
9. ODC-9: an outdoor sports session with a distance exercise: a map when you
   moved 50 m or more (plan 76).
10. ODC-10 (plan 76): a routine that starts with a lift and has an outdoor run in
    the middle: Health > Workouts > the workout > Route exists after you finish;
    note whether Fitness draws the map for that workout type. Lifting only: no
    route and no error.

### Invariants

- **The workout follows the session.** One workout at a time: exactly one begin and one
end per session however often the surface refreshes, and a launch ends what a previous
process left open before a session can open another. Only a completed session
saves its workout to Health; an abandoned, gone or replaced one discards it
(`WatchPlatformWorkoutStore.end(saving:)`, plan 89 D-1, D-2). Verified by watchOS
`WatchWorkoutCoordinatorTests` (S-1500...S-1505, S-1507, S-1508, S-1510) and
`WatchFitnessFollowsSessionTests` (S-89-1).
- **GPS activation derives from the current exercise's capabilities, never from
the modality and never from a name.** No modality turns GPS on by itself: the
exercise the user is on decides, one that merely sounds like distance work does
not wake the radio, and an exercise decides by its `capabilities` list, not by
what it is called. Verified by
`test/watch_sensor_recording_test.dart` (group `S-008 the GPS decision reads
the exercise's capabilities, not names or the modality`, test `S-20509 a
cardio session on an exercise without distance requests no location
permission; on a run it does`) and by watchOS
`WatchGpsExerciseOnlyTests.testS20501BoxingUnderSportsIsIndoor`.
- **GPS is a latch for the session.** Once the feed starts it runs until the
session stops: moving back to an exercise without distance neither stops it nor
resets the cumulative total, and however often the sensors refresh, a granted
session subscribes once. Verified by watchOS
`WatchGpsByExerciseTests.testS4803TheFeedStaysOnWhenTheUserMovesBackToALift`
and `…testS4805AGrantedWalkSubscribesOnceHoweverOftenTheSensorsRefresh`.
- **A refusal is asked once per session.** A permission read that comes back
denied or unavailable ends the asking for that session — logging carries on
with no `gps` samples — and only `stop()` restores the question for the next
one. Verified by watchOS
`WatchGpsByExerciseTests.testS4804ARefusedSessionIsAskedAboutOnceAndANewOneAgain`,
`…testS4815UnavailableIsAnsweredOnceLikeDenied` and
`…testS4814ASecondSessionMeasuresAgain`.
- **A denied permission or absent hardware never blocks logging.** The
subscription is skipped and nothing else changes; sensor fields are simply
absent. Verified by `S-006` in both sensor suites.
- **An effort's distance is its own window.** A timed effort carries the metres
covered between its Start and its Log — a chain over the session's stored `gps`
samples inside that window, starting from the baseline total at Start; a total
below the previous one is a restarted subscription and counts as the metres
since the restart — never the session's newest total, never metres from before
Start, and never the settled `distance` sample. Verified by watchOS
`WatchEffortDistanceTests`
(`testS3208AnEffortCarriesItsOwnWindowsMetres`,
`testS3209MetresBeforeStartAreNotTheEfforts`,
`testS3216ASettledDistanceSampleIsNotTheEffortsDistance`,
`testS3212ARelaunchedStateLogsTheSameWindow`,
`testS3221ARestartedTotalInsideTheWindowIsTheMetresSinceTheRestart`).
- **A measured distance never travels without its source.** When a timed
effort's window covered metres, its payload carries `distanceMeters` and
`distanceSource: "gps"` together; a window that moved nothing, and a hold
logged while the sensors measure, carry neither. Verified by watchOS
`WatchEffortDistanceTests`
(`testS3210TheSourceTravelsAndOnlyBesideADistance`,
`testS3211AWindowThatMovedNothingCarriesNoDistance`,
`testS3219AHoldLoggedWhileMeasuringCarriesNoDistance`).
- **Both clients read one vocabulary.** The sample kinds, the modality → workout
type table, the 32-row Health kind → workout type table and the capability
profile the GPS decision depends on live in
`watch/contract/watch_sensor_contract.json`, and both suites assert against it, so
a change on one platform fails the other's tests. The contract pins both tables
(`WatchSensorRecordingTests.testS007EveryMappedModalityNamesBothPlatforms` for the
modality rows, `WatchHealthActivityContractTests.testS10507EveryRowNamesBothPlatforms`
and `testS10507TheWearNamesArePinnedPerKind` for the Health kind rows); the
precedence that types a session — named Health kinds, then the modality, then the
capability majority — lives in both clients,
`WatchActivityTypes.forSession` in Swift and its Dart mirror in
`lib/watch/sensors/watch_platform_workout.dart`, pinned on each side by
`WatchWorkoutTypeFromExercisesTests` (S-16804–S-16807),
`WatchHealthActivityTests` (S-17004–S-17007) and by
`test/watch_sensor_recording_test.dart` (groups `S-16810 the mirror types a session like the wrist`
and `S-17009 the mirror maps every Health kind like the wrist`).
- **A reading is stored, never sent.** Sensor rows are written through the same
append entry point as every other row and emit nothing; the measured distance
reaches the phone inside the logged effort. Verified by
`test/watch_sensor_recording_test.dart` (`a reading is stored without being sent
anywhere`) and by watchOS
`WatchSensorRecordingTests.testAReadingIsStoredWithoutBeingSentAnywhere` and
`WatchSensorRecordingTests.testS239AppendingAStepCountEmitsNothing`.
- **The summary fields are the only values derived from readings on the wire,
and none is ever recomputed.** They are the heart-rate, steps, pause and set-block
fields `watch/sync_protocol/PROTOCOL.md` lists under "Session capture"; a re-send
carries the stored event, whatever readings arrived later. Verified by watchOS
`WatchSensorSummaryTests.testS238ALateReadingNeverRewritesWhatWasSent` and
`WatchCaptureContractTests`, which replays
`watch/contract/watch_capture_contract.json` and compares every event.
- **Nothing measured is absent, never zero.** A window with no qualifying reading
gets no pair and no step total, and a reading a summary could not send — below the
protocol's heart-rate minimum, negative, or not a number — is not a reading. A
summary therefore never makes its event unsendable. Verified by watchOS
`WatchSensorSummaryTests.testS235WithTheSensorsDeniedNoEventCarriesASummary` and
`WatchSensorSummaryTests.testAReadingBelowOneBeatPerMinuteIsNotAHeartRate`.
- **Steps change nothing else.** With steps permission refused, every other sensor
behaves exactly as with it granted. Verified by watchOS
`WatchSensorRecordingStepsDeniedTests`, which runs the whole sensor suite again with
steps denied, and `WatchSensorRecordingTests.testS239StepsPermissionChangesNothingButTheStepsRecorded`.
- **Every prune is gated on having nothing to lose.** The store's only
operations besides `append` and `readAll` are its prunes — the allowed set in
`WatchSessionEngineTests.testS004NoMutatingOperationExistsAnywhereInTheModule`
is the list;
confirmed observations go first, and a session's sensor log goes only after the
session is over, all of its entries are acknowledged and — for a session the
wrist created — its `session_end` is acknowledged, pruned or not; a batch prune
with no rows of another version to drop writes nothing
(`WatchFileStoreTests.testS3835APruneWithNoBatchesWritesNothing`); the bests
prune keeps only the frame the caller names as newest and drops nothing when
that id is not stored
(`WatchPersonalBestsStoreTests.testS87b11ThreeFramesLeaveTheNewestOneAfterThePrune`,
`WatchPersonalBestsStoreTests.testS87b19APruneNamingAnAbsentRowDropsNothing`), and
the water prune likewise
(`WatchWaterStoreTests.testS94b4APruneNamingAnAbsentRowDropsNothingAndWritesNothing`);
the water-tap prune drops only taps a receipt names that are older than
`WatchWaterLimits.confirmedTapRetention`
(`WatchWaterPruneTests.testS94c10TheLaunchDropsOnlyOldConfirmedTapsInMemory`).
Verified by
`test/watch_session_engine_test.dart` (`S-004 append-only enforcement at the
storage API`) and by watchOS
`WatchSessionEngineTests.testS004NoMutatingOperationExistsAnywhereInTheModule` and
the `S-237` cases in `WatchSensorRecordingTests`.
- **The readings the wrist stores are bounded, and an append does not grow with
them.** A reading leaves when the wrist launches
(`WatchSessionEngineTests.testS15601TheLaunchPruneReleasesFinishedReadingsOnly`,
`…testS15601TheLaunchRestoreAsksForThePrunes` for the launch call itself), when
the receipt for its workout arrives
(`…testS15602TheLastReceiptReleasesTheReadingsInPlace`), and — for a workout the
phone never confirms — once it is older than
`WatchSessionEngine.unacknowledgedReadingsRetention`
(`…testS15603AnUnacknowledgedWorkoutKeepsItsReadingsForFourteenDays`); a prune
with nothing to drop does not rewrite the file
(`…testS15604APruneThatDropsNothingDoesNotRewriteTheFile`), and 20,000 appends
stay inside a fixed budget because no append scans what is already stored
(`…testS15605TwentyThousandAppendsStayInsideTheBound`); and a screen's
one-second reads ask only for the current workout's rows and reuse the pace
window's filter and sort until a new `gps` row arrives, so a tick costs the
same whatever other workouts stored
(`…testS15606AThousandTicksVisitTheCurrentSessionsRowsOnly`,
`…testS15606ThePaceWindowIsCachedUntilANewGpsRowArrives`,
`…testS15606ThePerSessionViewsMatchABruteForceFilter`).
- **Old, fully-synced workouts leave the store at launch.** At each launch,
the watch retires every settled workout beyond the newest 20 at launch
(`WatchSessionEngine.settledSessionsKept`): a workout is settled when its
newest session row is completed or abandoned and the phone has receipted
every entry of it — and, for a workout the wrist
created, its end is acknowledged; an unsynced workout is kept for as long as
it is unsynced, whatever its age, and the 14-day rule of the readings prune is
not used here
(`WatchSettledSessionPruneTests.testS20702AnUnsyncedWorkoutIsKeptWhateverItsAge`,
`…testS20703AWristWorkoutWhoseEndIsUnacknowledgedIsKept`,
`…testS20703BAWristWorkoutWithNoEndRowAtAllIsKept`,
`…testS20714AnyUnconfirmedOwedKindHoldsAWorkout`). An unfinished workout and
the session the watch is on are never retired, whatever their age
(`…testS20704AnUnfinishedOldSessionIsNeverRetired`,
`…testS20704BAnOldActiveSessionWithNothingUnsyncedIsStillKept`); the newest
`WatchSessionEngine.settledSessionsKept` (20) settled workouts stay whole and
the order is by sequence, not the clock
(`…testS20701TheOldestSettledWorkoutsLeaveAndTheNewestTwentyStayWhole`,
`…testS20711AnEngineOverFortySettledWorkoutsKeepsTwentyAfterRelaunch`). A
retired workout leaves its session rows, entries, timers, confirmation rows
that name only its dropped entries, rating prompts (a rating question still
owed for it lapses with it), and its readings, inline and side file, while
water and food taps (they have their own cutoff) and every non-workout record
stay (`…testS20716InlineReadingsOfARetiredWorkoutLeaveAndItsSideFileToo`,
`…testS20712AConfirmationThatNamesNothingIsNotRetired`,
`…testS20713AConfirmationThatAlsoNamesAKeptTapStaysWhole`). A launch with
nothing to retire writes nothing, and a retire that cannot be written drops
nothing (`…testS20706ANothingToRetirePruneWritesNothing`,
`…testS20706BANothingToRetirePruneKeepsATornTailAndTheMarker`,
`…testS20708APruneThatCannotBeWrittenDropsNothing`); the call precedes
`engine.restore()` at launch and the readings prune follows it
(`WatchStoreGrowthTests.testS15601TheLaunchRestoreAsksForThePrunes`), the
in-memory twin retires the same way
(`…testS20701BTheInMemoryStoreRetiresTheSameWay`), and the allowed store
operations name it on purpose
(`WatchSessionEngineTests.testS004NoMutatingOperationExistsAnywhereInTheModule`).
- **A launch parses the small rows only.** `readLaunch()` answers everything
except the raw readings of a terminal session, and those readings live in that
session's own side file: the store moves them there when the workout ends and at
the first load that still finds them inline, so the main file a launch parses
holds no finished workout's reading
(`WatchSessionEngineTests.testS17301TheLaunchDecodesTheSmallRowsOnly` — the
launch decodes 22 rows whatever the side files hold,
`…testS17302TheOctoberFileIsMigratedAtTheFirstLaunch` — the migration moves
them verbatim and the second launch writes nothing,
`…testS17304ARecoveredWorkoutKeepsItsChainAndGivesItsReadingsUpAtTheEnd` — the
end-time move, from the writer the wrist itself ends through,
`…testS17303AKillBetweenTheTwoWritesIsHealedByTheNextLoad` — the both-copies
state a kill between the two writes leaves behind,
`…testS17307ALaunchOverFiftySevenThousandOldRowsCostsAtMostThreeTimesALaunchOverNone`
— the cost tripwire). `readAll()` still returns every reading, a released
session's side file is deleted exactly as its rows were
(`…testS17305TheReleaseGatesDeleteSideFiles`), and the in-memory twin answers
both new members value for value
(`…testS17306TheTwinAnswersTheNewMembersValueForValue`).
- **A prune that cannot be written replaces nothing, and a pruned row takes its
lens with it.** The file keeps its rows and the cache keeps reading them, with no
staging file left in the store's directory (`WatchFileStoreTests`
`testF2APruneThatCannotBeWrittenPrunesNothing`,
`testG1APruneOfSensorSamplesThatCannotBeWrittenPrunesNothing`,
`testG2AFailedReplaceLeavesNoTemporaryFile`). A pruned row also takes the
correction the phone sent for that id and any deletion marker against it (D-52),
so a re-carried id reads as what was delivered instead of through a lens left
over from a row that is gone
(`WatchSessionEngineTests.testS48APrunedRowTakesItsCorrectionWithIt` and
`…testS48APrunedRowTakesItsDeletionMarkerWithIt`; `test/watch_session_engine_test.dart`
group `S-48 a pruned row takes its lens with it (G3)`).
- **Timers travel as wall-clock timestamps.** A countdown is never sent;
either end derives it, which is what keeps a timer correct through a
suspension or a reconnect. Verified by `test/live_mirroring_test.dart`
(`S-005 the timer's end moment is the same on both devices`).
- **A message a receiver cannot read is refused whole.** Nothing is applied, and
the refuser answers with its own snapshot so the peer converges from real state
instead of from a stream it could not interpret. Verified by
`test/live_mirroring_test.dart` (the two `a message the receiver cannot read`
cases) and by watchOS
`WatchLiveMirroringTests.testAVersionMismatchIsRefusedAndAnsweredWithASnapshot`.

### Vocabulary

- **Snapshot exchange** — the connect/reconnect handshake defined in
`PROTOCOL.md` under "Idempotency and reconciliation".
- **Correction vs. observation** — an observation is an append by whoever logged
it and is never edited; a correction is the phone's edit to an existing entry,
which the watch reflects without rewriting its own history.
- **Reflection** — a watch's copy of session structure or timer state, which it
holds but does not originate, and which the phone's reset ends when the phone
holds a different session of its own (D-170; `PROTOCOL.md`'s 2026-10-08 row).
`PROTOCOL.md` authority rules 1 and 2 are what
make the distinction consequential.
- **Session end, set block** — defined in
[Watch Session Capture](../watch_session_capture.md), which owns what the wrist
sends for the import.

---

> **Doc freshness** — Last reconciled against source: 2026-10-23. This page is one part of [State Management & Services](../state_management.md); see that index for the full class list. This doc is derived from source, not hand-maintained. Source of truth: the `lib/` tree. If you find a claim here that disagrees with `lib/`, `lib/` wins.
