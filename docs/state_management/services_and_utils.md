# Service & Utility Classes

**Scope.** The service and utility classes that are neither session, nutrition,
nor app state: `lib/core/services/`, `lib/core/utils/`, and the cross-cutting
pieces those classes own, including the shared Stats formatters
(`lib/features/stats/widgets/native_value_format.dart`). The watch↔phone live
mirroring surface, the platform transport it rides on and the watch's own runtime
layer are in [The Watch Surface](watch_surface.md); the watch's sensor layer and
platform workout are in
[The Watch Sensors and the Platform Workout](watch_sensors.md).

> Part of [State Management & Services](../state_management.md). Return to the
> index for the full class list and dependency graph.

---

## Service Classes

Services contain business logic that doesn't belong in state classes. They depend only on `WorkoutRepository` — no state classes, no UI.

### `CrashReportingService`

**File**: `lib/core/services/crash_reporting_service.dart`
**Depends on**: Sentry SDK only (no `WorkoutRepository` — crash reports are diagnostic, not domain data).

| Member | Purpose |
|--------|---------|
| `bootstrap(reporter, enabled, buildMetadata)` | Installs Flutter-side error sinks when `enabled: true`. Idempotent — re-entry is a no-op. |
| `buildMetadata(...)` | Returns the public allow-list `{appVersion, osVersion, deviceModel}`. The default-device helper reads platform info via `Platform.operatingSystem*`. |
| `recordError(error, stackTrace, metadata)` | Forwards to the underlying reporter if reporting is active. Always rebuilds metadata via the allow-list — call-site tags cannot widen the payload. |
| `SentryCrashReporter` | `CrashReporter` implementation backed by `sentry_flutter`. Disables `sendDefaultPii`, auto-breadcrumbs, auto-session-tracking; `beforeSend` re-applies the allow-list on every event. |
| `defaultDeviceMetadata(appVersion)` | Pure-Dart helper for the startup metadata snapshot. |

**Lifecycle**: `_runStartup` does not touch this service. Bootstrap runs in `main()` immediately after `WidgetsFlutterBinding.ensureInitialized()` and before `runApp`, with `enabled: kReleaseMode`. Debug and profile builds never install the sinks and never call the SDK.

**Privacy contract** (enforced in `crash_reporting_service.dart` header):
- Allow-list is the single source of truth — `buildMetadata` builds the return map from named args; any `extra` keys are silently dropped.
- `sendDefaultPii: false` strips IP / device-id / request cookies at the SDK boundary.
- `enableAutoSessionTracking = false`, `enableAutoNativeBreadcrumbs = false` block auto-breadcrumbs and session telemetry.
- The pre-release gate (`scripts/pre_release_check.sh`) re-asserts the Sentry wiring at archive time so a broken configuration cannot ship to the App Store / Play Store. The wiring the gate enforces and the tests that verify it: the `sentry_flutter` runtime dependency and `sentry_dart_plugin` symbol-upload dev-dependency are declared in `pubspec.yaml`; `bootstrap` is actually awaited from `lib/main.dart`; the debug-build guard (`kReleaseMode`) prevents debug builds from shipping telemetry; no `SENTRY_AUTH_TOKEN` (or any credential-shaped `--dart-define`) is compiled into the shipped Android binary; `SENTRY_PROJECT` exported in both the iOS and Android workflow jobs names the single `omnitrain` Sentry project; the iOS release artifact actually contains the DSN string (artifact inspection, not a workflow-text check); Android release minified with the `:app:uploadSentryMapping` hook; iOS Release config keeping dSYMs. The Android notification protections (`proguard-rules.pro` `-keep` for `com.dexterous.flutterlocalnotifications.**`, `keep.xml` raw-resource declarations) take effect in the produced `seeds.txt` / AAB / APK. Verified by `test/pre_release_gate_upload_destination_test.dart`, `test/pre_release_gate_ios_artifact_test.dart`, and `test/pre_release_gate_notification_and_build_test.dart`.

### `RoutineSessionService`

**File**: `lib/core/services/routine_session_service.dart`
**Depends on**: `WorkoutRepository`

Orchestrates template-to-session conversion.

| Method | Returns | Purpose |
|--------|---------|---------|
| `buildSessionFromTemplate(templateId)` | `RoutineSessionManifest` | Loads template hierarchy and builds a pure-data manifest for session population |

**Flow**:
1. Loads `WorkoutTemplate` → `TemplateSegment` → `TemplateEffort` → `TemplateTarget`
2. Loads all referenced `Exercise` entities
3. Returns `RoutineSessionManifest` (contains template + list of `SessionExerciseEntry`)

**Throws**: `Exception` if template not found or has no exercises

### `SessionSummaryService`
**File**: `lib/core/services/session_summary_service.dart`
**Depends on**: `WorkoutRepository`

Post-workout analytics.

| Method | Returns | Purpose |
|--------|---------|---------|
| `compareGroupsToPreviousSession(session, summary)` | `GroupComparison` | Finds the last finished session of the same routine, or with no routine of the same type; computes per-group stats (strength volume, cardio/isometric duration, round counts); returns `GroupComparison`: `deltas` keyed by `'strength'`, `'cardio'`, `'rounds'`, `'isometric'` plus a `basis` naming the like session |
| `computePRs(exerciseSummaries)` | `List<PRAchievement>` | Compares the session's per-exercise bests against the all-time best via `StatsProgressService.getAllTimeBestE1RM` (weight axis) and `StatsProgressService.getAllTimeBestReps` (reps axis). Collapses duplicate per-block entries to at most one record per exercise per session. Emits a weight-axis (`metricLabel: 'e1RM'`) PR for loaded exercises and a reps-axis (`metricLabel: 'reps'`) PR for bodyweight exercises — never both for the same exercise (`docs/plans/stats-summary-fix-pack-plan.md` PR 1 + Item 2). |
| `getSessionEnergy(sessionId)` | `({int kcal, bool measured})?` | Reads the session's stored active energy: `kcal` is the active kilocalories rounded to whole numbers — the one rounding on the figure — and `measured` is true only for a row the watch measured (`estimated` rows answer `false`). Null when nothing is stored. Verified by `test/active_energy_service_test.dart` (groups `Mock — ActiveEnergyService.settle` and `Hive — ActiveEnergyService.settle`: `read-out: estimated 31.8355 reads (32, not measured)`, `read-out: a measured 250.4 row reads (250, measured)`, `read-out: no row reads null`). |

---

---

### `LastPerformanceService`
**File**: `lib/core/services/last_performance_service.dart`
**Depends on**: `WorkoutRepository`

`lastSetsFor(exerciseId, {excludeSessionId})` answers "what did I do last time" for a reps-and-sets exercise: the sets of the newest finished workout (by start time, not by store order) that holds at least one non-skipped set with reps above 0 for that exercise, block by block, or null. Only `set` efforts count, so a timed or hold effort of the same exercise is never read. It reads the four bulk repository reads on every call; a live workout builds it with `cacheHistory` (one instance per session id in `SessionCore`) so a routine reads them once per workout, which is what starts a new set effort from last time (`S-25010`). Verified by `test/last_performance_service_test.dart` (`S-24901` to `S-24906`, each on the Mock and the Hive repository).

---

### `ActiveEnergyService`

**File**: `lib/core/services/active_energy_service.dart`
**Depends on**: `WorkoutRepository` and a `StatsProgressService` factory (the factory, not an instance, so a settle after a write sees fresh history).

Stores the active-energy estimate of a finished session (D-13407) and computes the running estimate the open session screen shows (D-13440). Constructed in `main.dart` and injected into `WorkoutState`/`SessionCore` through the optional `activeEnergy` constructor argument of `WorkoutState`; without it the state works exactly as before, only no energy is stored. `SessionCore` calls the service — awaited inside its own try/catch (bounded by one repository read and at most one history index), so the session end never flips into an error — when a session ends (`endSession`) and again when its duration is edited (`updateSessionEndTime`). It is also called after an inbox pass that changed a session's history (`WatchSessionInbox`'s optional `onSessionHistoryChanged`, given `ActiveEnergyService.settle` by `main.dart` through `watch_sync_wiring.dart`), so a session the watch created is priced when it is imported and a Free Training session whose wrist-timed entries land after the end is priced again from them. Verified by `test/active_energy_import_test.dart` (groups `active energy through the watch inbox (Mock)` and `(Hive)`: `S-13418 a session the phone does not hold: the wrist end prices it through the settle callback`, `S-13419 a Free Training session the wrist ran: the timed entry and the remainder are priced separately`, `S-13420 a pass that changes nothing does not call the callback`, `S-13421 a throwing callback never fails the pass`) and `test/active_energy_lifecycle_test.dart` (`D-13420 the watch graph gives its inbox the settle callback`).

| Member | Purpose |
|--------|---------|
| `settle(sessionId)` | Writes at most one `estimated` `SessionEnergy` row for the session. Nothing usable writes nothing: no usable body weight, an unfinished session, or a session with nothing measured produces no row and the read-out answers null. A `measured` row already on file is returned to untouched — an estimate never overwrites one. Every failure is caught, so ending a session never fails on energy. |
| `latestWeightKg()` | The latest `bodyweight` measurement on file in the canonical `unit-kg` above zero — the same guarded read `settle` uses for a first estimate. Null with no entry on file, a non-kg newest entry, or a non-finite / non-positive value. |
| `liveKcal({modality, elapsedSecs, weightKg})` | The running estimate the open session screen shows: the same one formula as the stored estimate (`_kcal`, the shared static, so the two cannot drift), over the elapsed seconds so far at the modality section's MET — the resistance MET for Free Training, an unknown id or a null modality. Null without a usable weight or at a negative elapsed; an elapsed of 0 answers 0.0, never null. |

`WorkoutState.latestBodyWeightKg()` is the screen's passthrough to `latestWeightKg()`: it answers the injected service's read and null without the service, so the open session screen never builds a service or reads the repository itself.

The live side is verified by `test/active_energy_live_test.dart` (groups `S-13440 — liveKcal figures`, `S-13441 — liveKcal guards`, `Mock — S-13442 final equals live` and its Hive twin — the stored estimate equals `liveKcal`, `Mock — S-13443 latestWeightKg` and its Hive twin, `S-13444 — WorkoutState passthrough`) and by `test/session_live_calories_test.dart` (the chip on the screen: `S-13445: resistance session, 80 kg, 1800 s reads ~100 kcal` and its 60th-tick re-read twin, `S-13446: no body weight on file reads —`, group `S-13447: geometry at 390x844`, `S-13448: Free Training session (null modality) reads ~100 kcal`, group `S-13449: no exercise yet and the edit-mode screen`).

The estimate is active energy = (MET − 1) × body weight in kg × hours, with the MET per section in `kActiveEnergyMets` (`lib/core/constants/active_energy.dart`): resistance 3.5, cardio 6.0, isometric 3.0, sports 6.0. A session with one of the four modality ids uses its whole duration at that section's MET; Free Training, an unknown modality id or a rolling session takes the per-section time split of measured seconds the Mix view already computes (`StatsProgressService.sessionTimeBySectionFor`), so a rolling session with no measured section time writes no row whatever its modality value.

An estimate stores the weight it used, and a later settle reuses that stored weight rather than reading a newer one, so logging a new bodyweight never rewrites an old session; a duration edit recomputes, still at the stored weight. The weight is the latest `bodyweight` measurement on file in the canonical `unit-kg` above zero; a measurement in any other unit, or of zero or less, writes no row.

Verified by `test/active_energy_service_test.dart` (group `Mock — ActiveEnergyService.settle` and its `Hive — ActiveEnergyService.settle` twin) and by `test/active_energy_lifecycle_test.dart`: the end stores the estimate (`S-13401: endSession on a resistance session stores the estimated row`), a duration edit recomputes it (`S-13406: a duration edit recomputes an estimated row at its stored weight`), a measured row survives both and a discard (`S-13407: a measured row survives an end and a duration edit`, `S-13408: discardCurrentSession takes the session energy row with it`), a throwing store never fails the end (`S-13417: a throwing putSessionEnergy never fails the end`), the wiring is optional (`S-13401 without activeEnergy: the end writes no row and works as before`) and `main.dart` provides it (`D-13408 lib/main.dart gives WorkoutState the ActiveEnergyService`).

---

---

### `HealthSyncService`

**File**: `lib/core/services/health_sync_service.dart` (a Wear wrist's workout and its calories: [wear_os_app_calories.md](../wear_os_app_calories.md))

Owns the two opt-in platform-health pipelines (Apple Health / Health Connect):
writing a completed session out, and reading body weight back in. Constructed
in `main.dart` and injected into `WorkoutState` (via `SessionCore`, which calls
`onSessionCompleted` after a successful session save — except for a session the
watch runs, whose workout the watch saves (plan 89c1) — and `rewriteWorkout`
after a `catchUpEndedSession` moved the held session's end (plan 146c), and `onSessionDeleted`,
un-awaited, after a successful discard, and `onSessionRated`, un-awaited, after
a saved rating of a finished session; `WatchSessionInbox` also calls it for an
import that applied a rating, plan 90, and for an import that moved a finished
session's end out, plan 146c) and into the app-lifetime
`AppLifecycleListener` (which calls `syncOnForeground`).

Layering rationale — the plugin boundary is deliberately narrow:

- `health_platform_service.dart` declares the plugin-free `HealthPlatformService`
  contract, the `HealthWorkoutDraft` / `HealthWeightSample` value types, and an
  `UnavailableHealthPlatformService` no-op.
- `health_platform_gateway_io.dart` also implements the plugin-free
  `HealthActiveEnergySource` — `requestActiveEnergyReadPermission()` and
  `readDailyActiveEnergy(List<DateTime>) -> Map<int, double>` keyed by day-start
  epoch ms — used by the Fuel burned-per-day line, not part of
  `HealthPlatformService`. It issues one query per local day behind a `dayQuery`
  seam (iOS HealthKit statistics sum, Android Health Connect aggregate), with
  the pure helpers `activeEnergyDayBounds` / `activeEnergyTotalsByDay`;
  `UnavailableHealthPlatformService` returns `{}` and `false`. Verified by
  `test/health_active_energy_read_test.dart` (`S-20827 the per-day read calls
  the day query once per local day, on iOS and Android, and never throws`,
  `S-20828 web and desktop are inert: the unavailable gateway reads nothing and
  asks nothing`).
- `health_platform_gateway.dart` conditionally exports the io gateway
  (`health_platform_gateway_io.dart`, backed by the `health` package) or a stub,
  mirroring `image_storage_service.dart`. The `health` package imports `dart:io`,
  so it must never enter the web compilation path.
- `health_modality_mapper.dart` maps session modality to the app-owned
  `HealthActivityKind`; the io gateway translates a kind to a platform activity
  type **per platform**, because several types (e.g. strength, flexibility)
  exist on exactly one platform and crossing them throws.
- `health_effort_mapper.dart` maps the 1 to 5 session rating to Apple's 1 to 10
  Workout Effort (doubled; null off the scale).

Invariants:

- Neither pipeline ever throws, prompts, or blocks: a missing permission or
  platform error surfaces as `false` / an empty list. Sessions and UI stay
  functional without the integration. Enforced by the try/catch blocks in
  `HealthSyncService` and `HealthPluginPlatformService`; verified by
  `test/health_platform_test.dart`.
- The write pipeline touches the platform at most once per session id, across
  restarts, via a JSON ledger preference key (`HealthPrefs.writtenSessionIdsKey`).
  Enforced in `onSessionCompleted`; verified by `test/health_platform_test.dart`.
- Discarding a finished session (same Write workouts gate) drops its ledger
  entry and asks the store to delete this app's workouts that *start* inside the
  session's own `[startedAtMs, endedAtMs)` window — the `health` plugin's iOS
  rule (`.strictStartDate`, own source only), so a back-to-back neighbour is
  never hit. The discard never waits on it. Verified by the `S-89-4` / `S-89-5`
  tests in `test/health_platform_test.dart` (plan 89).
- A finished session's rating goes to its workout as Workout Effort through
  `setWorkoutEffort` over the same span (same gate). Only a `noWorkout` answer is
  retried, 20 s, 90 s and 5 min after the first try, in process only; a newer
  rating or the delete drops pending retries, and the delete clears the effort
  before the workout. On iOS the io gateway calls the native channel
  `omnitrain/health_effort` (`ios/Runner/HealthEffortChannel.swift`, iOS 18+); every other platform answers `unavailable`. Verified by `test/health_effort_test.dart` (`S-90-2` to `S-90-6`).
- Imported body-weight rows use deterministic ids derived from the platform
  sample, so a repeated foreground read upserts instead of duplicating.
- A finished session whose end moved later — a catch-up (D-14604) or an import
  carrying a wrist set past the end — has its workout rewritten to the new span:
  one delete and one effort clear over `[startedAtMs, startedAtMs + 1 s)` — the
  session's own start and nothing that starts later (plan 155 D-15501; the
  platform contract exposes no workout id, so the delete stays a window), the
  draft written again, then the rating re-applied over the new span. The
  activity kind is read before the delete, and a new write that returns false
  or throws writes the previous span back (`startedAtMs` to
  `previousEndedAtMs`, same draft, rating re-applied), so a failed move never
  leaves the session with no workout. The ledger is never touched, so the
  session stays written and a repeated catch-up with the
  same end sends nothing. Only a session the ledger names is rewritten: a
  workout the wrist saved carries heart rate, energy and a route a bare phone
  draft would lose, so it is left entirely alone — no delete, no write (plan
  146c D-14634, D-14636). Known limit, unchanged: a session whose start was
  edited after the write is not found by this narrow window, so its re-write
  adds a second workout (plan 155 D-15504). Verified by
  `test/health_platform_test.dart` (group
  `plan 146c: a moved end rewrites the Health workout` › `S-14670 a moved end
  rewrites the one workout, and a second move again`, `S-14671 a session the
  phone never wrote is left alone, whatever its end does`, `S-15409 a rewrite
  whose new write fails puts the previous span back`, `S-15410 a refused delete
  writes nothing back either`, `S-15501 a late end deletes only the moved
  session's own workout, never the next session's`, `S-15502 the delete and the
  effort clear ask for exactly [start, start + 1 s)`) and by
  `test/watch_session_import_test.dart` (group `plan 146c: a moved end reaches
  the Health rewrite` › `S-14670 the inbox asks for a rewrite only when the end
  moved, and names the end it moved from`).
- Toggle state lives in the normal preference store (`HealthPrefs` keys), so a
  reinstall resets both toggles to off.

**The route of a Wear run (plan 329).** A session with a stored route gets the
route attached to its Health Connect workout. `HealthSyncService` converts the
stored `SessionRoute` to absolute times (the wrist's start plus each point's
offset), keeps only the points inside the session's own
`[startedAtMs, endedAtMs]` (both ends inclusive; Health Connect refuses points
outside), and attaches nothing when fewer than 2 points remain. The attach runs
in three places: after the workout write at completion, in `onRouteAttached` —
called by the watch inbox when an import reports `routeAttached`, only for a
session the ledger names as written by this phone, and not twice in a run — and
after every rewrite (`_replaceWorkout`), because the delete takes the old
record, route included. A failed rewrite restores the previous span without a
route; a later `onRouteAttached` can still attach it (a recorded limit). The
attach is best-effort: nothing throws. The sink is the separate
`HealthWorkoutRouteSink` interface in
`lib/core/services/health_platform_service.dart` (`attachRoute`), implemented
only by the plugin gateway: on Android
`HealthPluginPlatformService.attachRoute` reads the workouts of the route's
window plus or minus one minute, picks the one whose start and end are each
within 1 second of the route's (the nearest start if several), then runs the
plugin's route builder (`startWorkoutRoute`, one `insertWorkoutRouteData`,
`finishWorkoutRoute` with the workout's uuid); no matching workout answers
false without starting a builder, a failure after the builder started discards
it, iOS answers false and calls nothing, and it never throws. Switching Write
workouts on, on Android, asks Health Connect once more for exercise routes; the
answer never decides the toggle. The inbox calls `onRouteAttached` right after
its energy hook, for a pass that reports `routeAttached`. From plan 341 the
phone keeps no copy once Health Connect has the route: when an attach answers
true, `_attachRoute` deletes the stored route with
`WorkoutRepository.deleteSessionRoute`, best-effort — a delete that throws
keeps the copy and is logged (`test/wear_route_copy_dropped_test.dart`:
`S-34101 a stored route attached at completion leaves no copy`,
`S-34103 a delete that throws keeps the copy and nothing throws`); an attach
answered false keeps the copy for a later `onRouteAttached`
(`S-34102 an attach answered false keeps the copy and a later
onRouteAttached deletes it`, `S-34106 write disabled or a non-sink platform
keeps the route`). Accepted limit: a Wear session whose end later moves after
the copy was dropped is rewritten without a map — the rewrite runs with no
stored route and writes with no second attach
(`test/wear_route_health_sync_test.dart`, group `S-32905 the rewrite paths
after the route copy is dropped (plan 341)`:
`a moved end deletes and writes, with no second attach`,
`a rewrite for a session with no route writes without an attach`).

Verified by `test/wear_route_health_sync_test.dart` (group `S-32903
onSessionCompleted attaches the stored route`: `the whole route goes out as one
draft on the session's window`, `points outside the session's own window are
filtered, ends inclusive`, `fewer than 2 points inside the window attaches
nothing`, `a failed write attaches nothing`; group `S-32904 onRouteAttached`:
`the session the ledger names written attaches once`, `a session the ledger
does not name attaches nothing`, `a non-sink platform does not throw`; group
`S-32905 the rewrite paths attach again`: `a moved end deletes, writes and
attaches with the new end, once`, `new measured energy deletes, writes and
attaches again`, `a failed rewrite attach nothing and leaves the session
free`), `test/wear_route_health_gateway_test.dart` (group `S-32901 attachRoute
over the channel mock`: `the matching workout wins and the builder runs to its
finish`, `no workout in the window: false, no builder started`, `iOS answers
false and calls nothing`; groups `S-32902 requestWritePermission asks the route
second` and `S-32902 the manifest (source guard)`) and
`test/wear_route_health_inbox_test.dart` (group `S-32906 the inbox hands the
route on`: `a pass with summary and route calls the energy hook first`, `a pass
with the route alone calls only the route hook`, `the unmodified capture calls
no route hook`).

### `ScreenAwakePort`

**Files**: `lib/core/services/screen_awake_port.dart`,
`lib/core/platform/screen_awake_channel.dart`

The narrow port that keeps the phone screen from auto-locking (plan 120):
`setKeepAwake(bool)` turns the hold on or off, and `ScreenAwakePort.noop()` is
the do-nothing implementation. `createScreenAwakePort()` returns the
`MethodChannelScreenAwakePort` on iOS and Android — method channel
`omnitrain/screen_awake`, native side inline in `ios/Runner/AppDelegate.swift`
(`isIdleTimerDisabled`) and in `android/.../MainActivity.kt`
(`FLAG_KEEP_SCREEN_ON`) — and the no-op everywhere else, including web. Only
`lib/main.dart` imports the channel file. Channel failures are logged and
swallowed, never thrown to callers.

Verified by `test/screen_awake_channel_test.dart` (group
`MethodChannelScreenAwakePort (Mock)`: `S-19515a no handler:
MissingPluginException is swallowed`; group `source scans`: `S-19518 the channel
file is imported by lib/main.dart alone`, `S-19519 the iOS piece is inline in
AppDelegate after the registrant`, `S-19519 the Android piece is in
MainActivity.kt`).

### `BackupService`

**File**: `lib/core/services/backup_service.dart`
**Depends on**: the `WorkoutRepository` interface and `AppVersionInfo` — never a concrete repository.

Turns the repository's snapshot API into the backup file the share sheet carries: `exportToText`
encodes `exportSnapshot`, `BackupService.fileName` builds the local-date file name, `describe`
reads a text into the confirmation's date and counts without writing anything, and
`restoreFromText` runs the format and data-version checks, refuses while a workout is running, and
puts a rollback snapshot back when a write fails. A refusal is a plain-words reason on a
`BackupRestoreResult`, never a throw, and a refused restore leaves the store untouched. The share
sheet and file picker ride on `BackupFileGateway`
([Theme & Settings](../theme_and_settings.md#data-export-and-import)).

Verified by `test/backup_service_test.dart` (groups `Mock — BackupService` and
`Hive — BackupService`: `S-27804 the exported text carries no excluded boxes or device keys`,
`S-27805 malformed texts are refused and change nothing`,
`S-27806 a newer dataVersion is refused; 1 and the current one restore`,
`S-27807 a running workout blocks the restore`,
`S-27808 a failed restore puts back the phone's OWN data, not the file's`,
`S-27809 an older backup runs the pending data steps at the next start`,
`S-27810 describe reads the file without writing anything`,
`S-27810b describe counts what the file holds, whatever the numbers`,
`S-27811 fileName is the local date, zero-padded`,
`S-27817 the service takes the repository interface`,
`S-27819 a store with 500 observations exports and restores in time`,
`S-27820 after a refusal the repository still works`).

### `ShareImageGateway`

**File**: `lib/core/services/share_image_gateway.dart`
**Depends on**: the `share_plus` plugin behind an injectable function, as `BackupFileGateway` does.

Opens the system share sheet with a rendered PNG: `sharePng({fileName, bytes,
origin})` returns true when the sheet was shown — whatever the user then did —
and false on any failure, never throwing.
`PlatformShareImageGateway({ShareImageFn? share})` takes the share function
injectable. On a native platform the bytes are written into the temporary
directory (`share_image_file_io.dart`) so the share sheet receives a real
file; on web they are shared from memory (`share_image_file_stub.dart`,
chosen by the conditional import). `origin` is the on-screen rect of the
calling button (iPad needs it).

Verified by `test/share_image_gateway_test.dart` (`S-35107: shares the file,
bytes and origin through the injected fn`, `S-35108: a throwing share fn turns
into a false result`, `S-35109: share_plus, dart:io and path_provider stay in
their allowed files across lib/`).

---

## Utility Classes

### `ObservationGrouper`

**File**: `lib/core/utils/observation_grouper.dart`

Groups flat observation lists by effort kind into structured per-set maps. Used by both session display and summary computation.

### `WorkoutSessionTimerMixin` (UI timer state)

**File**: `lib/features/session/workout_session_timer_mixin.dart`

`part of workout_session_screen.dart`. Mixed into `_WorkoutSessionScreenState`. Owns per-effort timer UI state and lifecycle — translating `TimerManager` state into local widget fields (`_effortRunning`, `_timedState`, `_roundState`, etc.).

**Key fields added (toolbar rework)**:
- `_inProgressKeys` (`Set<String>`) — tracks `effortId-entryIndex` keys whose timer has been started at least once and not yet finished. Enforces the global in-progress lock: only one timer can be active at a time.

**Key behaviors**:
- `_restoreTimerStateFromPersisted`: populates `_inProgressKeys` for any persisted `active`/`paused` state on session restore. On a freshly opened screen `_adoptRunningTimerState` then starts the ticker of every interval stored as running, so a reopened workout keeps counting instead of standing still (plan 233, `test/open_screen_mid_run_keeps_timer_test.dart`).
- `_toggleEffortTimer` (for `notStarted → active` transition): checks `_getAnotherInProgressKey`; if blocked, shows a message through the shared `OmniMessage` (info look, no error icon), copy verbatim: `"Another set is still in progress. Pause or finish it before starting a new timer."` — and returns early. Verified by `test/session_message_test.dart` ("S-2702: the in-progress lock message keeps its copy on the shared look"); the same copy is asserted on the lock-clearing paths in `test/round_auto_expiry_test.dart`, group `Round Auto-Expiry Active-Round Lock Fix` · "S-BUG-001: auto-expired round clears active-round lock so next round can start" and "S-BUG-001b: round lock cleared by drain when user navigates before tick fires".
- `_resetTimerState`: removes key from `_inProgressKeys` (called after manual set log/finish flows).
- `_rekeyTimerStateAfterDelete`: after an entry delete, drops the deleted entry's timer UI state (and its ticker, and the effort-expiry notification if it was running) and moves every later entry's state and live ticker down one place, matching the re-indexing the state layer already applied to the persisted timed/round instances and rests. Verified by `test/delete_focused_timer_test.dart` (group `Delete the focused set — timers (plan 41)` · `S-4904: deleting a running interval asks first; cancel keeps it running; delete drops it and its timer; the next set is idle`; the stale started-marker guard is the end of S-4904; `S-4905: a running later interval keeps running and keeps its own time after a middle delete` checks the moved interval's own time only).
- `_handleEffortTimerExpired` (round flow): removes the current round key from `_inProgressKeys` before calling `completeRound`, so the next round is immediately startable after auto-expiry.

**Navigation and running timers** (in `workout_session_screen.dart`):
- `_previousSet()`, `_jumpToSet()`, and `_switchExercise()` do **not** pause a running timer. The periodic tick and the scheduled expiry notification stay live, and `_handleEffortTimerExpired` finishes the entry (and opens the next rest) regardless of which set the user is looking at.
- These three sites used to call a `_pauseEffortTimer` helper. That helper is gone: pausing left the entry in a state with no Resume control while its key still held the in-progress lock, so the user could neither resume it nor start any other timer.

### `TimerAlertService`

**File**: `lib/core/utils/timer_alert_service.dart`

Audio-backed service for effort timer completion, rest-ping reminders, and settings previews.

Key behavior:

- `initialize()` configures `audio_session` on native platforms and preloads the bundled MP3 assets through `just_audio`
- `fireEffortTimerAlert(soundId)` plays the selected effort-timer sound and adds heavy haptic feedback on native platforms
- `fireRestPingAlert(soundId)` plays the selected rest-ping sound and adds light haptic feedback on native platforms
- `playPreview(soundId)` is used by the Settings sound picker to audition a sound immediately
- web does not attempt playback; it exits safely with debug logging instead

### `RestNotificationService`

**File**: `lib/core/utils/rest_notification_service.dart`

Platform notification scheduler for both rest pings and one-shot effort-timer expiry alerts.

Key behavior:

- `initialize()` configures local notifications plugin initialization and Android sound channels
- `scheduleRestPings(restStartMs, intervalSecs, soundId)` schedules future interval notifications (IDs `100-149`) via timezone-aware `zonedSchedule`
- `scheduleEffortTimerExpiry(fireAtMs, soundId)` schedules a single effort-expiry notification (ID `200`) used by round/timed/drill timer expiry
- scheduling uses `tz.local`, with local timezone set during app bootstrap in `main.dart` before app start
- `cancelRestNotifications()` cancels the reserved ID range and is used on rest-end / finish / dispose paths
- `cancelEffortTimerNotification()` cancels the reserved effort-expiry ID and is used on pause/manual-advance/finish/dispose paths
- foreground session scheduling uses silent notifications (`playSound: false`) and lifecycle backgrounding re-schedules audible notifications to avoid duplicate in-app + OS audio while still alerting when backgrounded/locked
- `requestPermission()` and `hasPermission()` support the Settings permission row flow
- Settings reads permission status only after `notificationPermissionAsked == true`, so the first-time row remains `Not yet asked` until contextual request
- `exactAlarmStatus()` answers `ExactAlarmStatus.granted` / `notGranted` from Android's "Alarms & reminders" switch (`canScheduleExactNotifications`) and `notApplicable` on iOS, web and when the probe fails; `openExactAlarmSettings()` opens that system screen (`requestExactAlarmsPermission`). Android 14+ leaves the switch off by default, and scheduling falls back to inexact until the user turns it on; the next scheduled ping then uses exact timing
- Settings (Android only): after the user turns rest pings on with notifications allowed, a one-time "Exact Rest Pings?" dialog offers to open that screen (`exactAlarmPromptAsked`); an "Exact Rest Pings" row under Notification Permission shows `On` or `Approximate - tap to allow` and re-reads the switch when the app resumes. Manifest declares `SCHEDULE_EXACT_ALARM`
- `noop()` provides a safe no-op fallback for tests and non-wired construction paths
- web is fully no-op (all methods return early)

---

## Previously Undocumented Services & Utilities

Added on 2026-07-26. These exist in `lib/core/` and are wired into the app,
but had no entry in this doc.

### `CatalogSource` / `BundledCatalogSource`

**Files**: `lib/core/services/catalog_source.dart`,
`lib/core/services/bundled_catalog_source.dart`

`CatalogSource` is the interface `CatalogRefreshService` reads from, so the
data backing a catalog refresh can be swapped (e.g. for a server-provided
catalog) without touching the version-check logic. `BundledCatalogSource` is
the default implementation: pure reads of the compile-time `SeedData` /
`FoodCatalogSeed` constants plus the seeded demo routines. Its getters have
no side effects and are safe to call repeatedly. The reference getters
`sportCategories`, `disciplines`, `tags`, `units`, `metricDefinitions` and
`metricEffortKinds` back the version-16 reference delivery;
`test/catalog_delivery_contract_test.dart` pins every public `SeedData`
member as delivered or excluded with a written reason.

See [DB Integration](../db_integration.md) for the refresh/version flow.

### `DemoRoutinesValidator`

**File**: `lib/core/services/demo_routines_validator.dart`

Validates the bundled demo routine templates against a rule set and returns a
`DemoRoutinesValidationResult` (`isValid` + a human-readable `failures` list).
Surfaced at startup when the bundled catalog fails validation, and dumped in
full by `scripts/pre_release_check.sh` in production mode. Also driven
standalone by `tools/validate_demo_routines.dart`.

### `StartupFailureDiagnosticWriter`

**File**: `lib/core/services/startup_failure_diagnostic_writer.dart`
(conditional export → `_io.dart` on native, `_stub.dart` on web)

Persists the most recent startup failure to a fixed file in app-private
storage on native targets so a failed launch can be diagnosed after the fact.
Web selects a no-op stub. Consumed by the startup path that renders
`StartupFailureScreen`.

### `OmniDateUtils`

**File**: `lib/core/utils/date_utils.dart`

Static date helpers for calendar and session grouping, plus the shared clock
format for durations (`startOfDayMs`, day/month bucketing, and related
conversions). All operations are **local-time
safe** — they build `DateTime` values from local components rather than UTC,
which is what keeps day-rollover and calendar bucketing correct.

### `FuzzySearch`

**File**: `lib/core/utils/fuzzy_search.dart`

`FuzzySearch.filterAndRank(query, exercises)` filters and ranks the exercise
list for the picker's search field, returning the original list unchanged for
an empty query. This is the search layer that sits in front of the relevance
scoring described in [Exercise Ranking](../exercise_ranking.md).

### `StatsProgressService`

Moved to [`StatsProgressService`](stats_progress_service.md) on 2026-11-27 to keep this page under the size band; nothing was dropped.

### `SignalsService`

**File**: `lib/core/services/signals_service.dart` — see [Signals](../signals.md).
Verified by `test/signals_service_test.dart`.

---

## The Watch Surface

The watch↔phone live mirroring surface, the platform transport it rides on and
the watch's own runtime layer are documented in
[The Watch Surface](watch_surface.md); the watch's sensor layer and platform
workout are documented in
[The Watch Sensors and the Platform Workout](watch_sensors.md).

---

> **Doc freshness** — Last reconciled against source: 2026-11-27. This page is one part of [State Management & Services](../state_management.md); see that index for the full class list. This doc is derived from source, not hand-maintained. Source of truth: the `lib/` tree. If you find a claim here that disagrees with `lib/`, `lib/` wins.
