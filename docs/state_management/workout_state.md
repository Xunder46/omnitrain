# Workout Session State

> Part of [State Management & Services](../state_management.md). Return to the index for the full class list and dependency graph.

---

### `WorkoutState` (Facade)

**File**: `lib/state/workout/workout_state.dart`
**Depends on**: `WorkoutRepository`

Thin `ChangeNotifier` facade. Constructs and holds `TimerManager`, `ExerciseLibrary`, and `SessionCore`, then delegates every public getter and method to the appropriate sub-holder. No business logic lives here.

**Construction order** (cross-references require this sequence):
```dart
_timerManager    = TimerManager(_repository, notify: notifyListeners);
_exerciseLibrary = ExerciseLibrary(_repository, notify: notifyListeners);
_sessionCore     = SessionCore(
  _repository,
  notify: notifyListeners,
  timerManager: _timerManager,
  exerciseLibrary: _exerciseLibrary,
  lateEntryRecovery: watchLateEntryRecovery,
);
```

The constructor also takes an optional `watchLateEntryRecovery`, the watch
graph's `WatchLateEntryRecovery` handle, which the session core's restore calls
on Discard so a wrist entry that arrived while the screen was open is not lost.
It is null when the platform has no watch, and a null handle leaves the restore
behaving exactly as it did before. Because the handle comes from the watch
graph, `lib/main.dart` builds `WorkoutState` after `createWatchSync` and builds
`ExerciseLibraryState` after both. Verified by
`test/watch_session_edit_restore_late_entry_test.dart` (`S-1401` to `S-1410`,
`S-1414`).

It also takes an optional `wristRunsSession` predicate, `main.dart` passing the
watch graph's `LiveSessionMirrorState.wristRunsSession`: `endSession` reads it to
leave the Health write to the watch (plan 89c1 D-2). Null without a watch.

It also takes an optional `clock`, the seam plan 169 added (D-16904): the one
value feeds `TimerManager` **and** `SessionCore`, so every session, effort,
observation and rest stamp the session core persists comes from a single source,
while an end the caller names (`endSession(atMs:)`, `catchUpEndedSession(atMs)`,
`addEntry(atMs:)`) still stores exactly that instant. `lib/main.dart` passes
none, so production keeps reading the real clock; tests pin it —
`test/workout_state_clock_seam_test.dart` (`S-16901 with a fixed injected clock
every persisted session stamp carries it`) and the watch harness's grid clock
(`S-16904`, `S-16905`, `S-16906` in `test/watch_convergence_harness_test.dart`).

It also takes an optional `screenAwake` (`ScreenAwakePort`), the keep-awake port
plan 120 wires from `createScreenAwakePort()`; null falls back to
`ScreenAwakePort.noop()`. The facade builds the `SessionScreenAwake` on it and
exposes it as the `screenAwake` getter.

Each sub-holder receives `notify: () => notifyListeners()` so all `notifyListeners()` calls still fire once from the single `ChangeNotifier` that consumers subscribe to. No consumer screen or test changes are required.

**`notify` callback pattern**: Sub-holders are plain Dart objects (not ChangeNotifiers). They call the injected `notify` callback in place of `notifyListeners()`. This preserves the single-listener model and avoids the double-dispatch overhead of chaining multiple ChangeNotifiers.

#### Active Session Persistence Helpers

`WorkoutState` includes cold-start lifecycle helpers that are intentionally facade-level (not in `SessionCore`):

| Method | Purpose |
|--------|---------|
| `checkForInProgressSession()` | Reads repository `getInProgressSessions()`, returns most recent dangling session, and best-effort deletes older duplicates |
| `deleteSessionById(String id)` | Deletes a session by id without mutating current in-memory session |
| `countSetsForSession(String sessionId)` | Read-only aggregate count of `EffortObservation` rows across all session segments/efforts for resume dialog display |

These methods keep feature screens on the state boundary and avoid direct repository access from `features/`.

---

---

### `SessionScreenAwake`

**File**: `lib/state/workout/session_screen_awake.dart`
**Depends on**: `ScreenAwakePort`, the owning `WorkoutState` listenable,
`WidgetsBindingObserver`

A plain `WidgetsBindingObserver` (not a `ChangeNotifier` — it never notifies
listeners) that holds the keep-awake port while a work timer runs. `WorkoutState`
constructs it with the injected port, its own listenable as the change source and
`inProgressWorkTimers().isNotEmpty` as the work-timer predicate. Presence is
counted: `attach`/`detach` maintain `attachedCount`, the first `attach`
registers the lifecycle observer and the last `detach` removes it.

Rationale — the phone must not auto-lock while a work timer (timed, hold, round)
is running or paused on the live session screen. The hold is on exactly when at
least one live (non-edit) session screen is attached, the app is foreground
(resumed, inactive, or no lifecycle event yet; paused, hidden and detached are off) and a work timer is
in progress. Rest, set efforts and the session elapsed clock never count.
`WorkoutSessionScreen` attaches in `initState` when `!editMode` and detaches
first in `dispose`, so routes pushed above the screen keep it attached. The port
is called only when the computed value changes, plus one `false` at construction
to clear a stale hold; port errors are logged and swallowed.

Verified by `test/session_screen_awake_test.dart` (group `SessionScreenAwake
(Mock)`: `S-19501 a running timed interval keeps awake`, `S-19507 screen
disposed while running`, `S-19510 backgrounded and back`, `S-19513 rest and sets
never count`, `S-19516 dedupe on a hot path, startup reset once`, `S-19517 a
port that throws does not break state`) and
`test/session_screen_awake_widget_test.dart` (`S-19520: a live session screen
attaches on push and releases on pop, and the running timer survives the pop`).

---

---

### `SessionCore`

**Files** (split for maintainability):
- `session_core.dart` — core fields, getters, query methods (~211 lines)
- `session_core_io.dart` — I/O operations (load, save, update) (~281 lines)
- `session_core_entry.dart` — entry/exercise CRUD (~394 lines)
- `session_core_lifecycle.dart` — session lifecycle management (~292 lines)

**Depends on**: `WorkoutRepository`, `TimerManager`, `ExerciseLibrary`

Handles all session lifecycle and CRUD concerns (Cluster A of the original `WorkoutState`). Calls `timerManager.addRound` / `addTimedEntry` when creating timer-based entries; calls `exerciseLibrary.clearNoteCache()` from `clearSession()`.

#### Key State Fields

| Field | Type | Purpose |
|-------|------|---------|
| `_currentSession` | `TrainingSession?` | Active session |
| `_segments` | `List<SessionSegment>` | Session segments (usually one) |
| `_efforts` | `Map<String, List<SegmentEffort>>` | Efforts keyed by segment ID |
| `_observations` | `Map<String, List<EffortObservation>>` | Observations keyed by effort ID |
| `_sessionBlocks` | `Map<String, List<SessionBlock>>` | Blocks keyed by session ID |
| `_exerciseCache` | `Map<String, Exercise>` | Cache of exercise definitions for active session |
| `_currentModalityConfig` | `ModalityConfig?` | Active modality config |
| `_isLoading` | `bool` | Loading state |
| `_error` | `String?` | Last error message |
| `_watchRefreshRevision` | `int` | Counter bumped by the watch-driven writes the open session screen reads (`refreshEfforts`, `appendSessionSlots`) and by nothing the phone itself writes, so a screen that reacts to it cannot loop on its own reload (D-3505) |

#### Session Lifecycle Methods

| Method | Purpose |
|--------|---------|
| `createNewSession({modality, title, intent, routineTemplateId, isRolling})` | Creates session + segment; `isRolling` (bool, default `false`) sets `TrainingSession.isRolling` |
| `loadSessionData()` | Loads exercises, efforts, observations for current session |
| `refreshEfforts(effortIds)` | Re-reads only the named efforts' observations, instances and entry rests from the repository — a refresh, not a reload, so a running timer survives. Used by the watch merge (`docs/watch_session_sync.md`, D-17); verified by `test/watch_session_merge_test.dart`'s S-16 |
| `loadHistoricalSession(session)` | Loads a previously completed session for review/edit mode; sets `_currentModalityConfig` correctly from `session.modality` |
| `viewHistoricalSession(sessionId)` / `resumeSuspendedLiveSession()` | The calendar's way to show a finished session without losing a running workout (plan 229): the view remembers the running session's id, the resume reloads it through `loadHistoricalSession` once the summary closes, and does nothing when the stored session ended or was removed, or another open session became current meanwhile. |
| `endSession({writeToHealth = true, int? atMs})` | Marks session as ended, after dropping every `set` entry no rest marks logged (plan 157a) and every interval, hold or round entry that was never started (plan 257, `test/finish_drops_never_started_timers_test.dart`): `endedAtMs` is `max(startedAtMs, now)` and `updatedAtMs` follows the same instant, so a stored end never precedes its start (D-153; `S-155 writer table — every phone-owned writer leaves an ordered window`, `endSession clamps a start that lies ahead of the phone clock` in `test/session_window_never_inverted_test.dart`); `atMs` is the caller's end instant (the wrist's own end carries the wrist's clock) and defaults to now. Idempotent — no-op if session already has `endedAtMs`. The drop (`_dropUnloggedSets` in `lib/state/workout/session_core_lifecycle.dart`) runs first. For the phone's own Finish of a session the watch had no part in it also removes a `set` exercise left with no entry. For the wrist's own end (`writeToHealth` false), a session the injected `wristRunsSession` reports, or one with a staged wrist row, it runs with `keepEfforts` (no exercise is removed, because a wrist set for a removed exercise is lost) and behind the injected `afterPendingWristImports` (the watch inbox's import chain, so a wrist set's row is never read before its rest; null runs it directly) (plan 218). It re-reads each `set` effort's rows and rests from the repository, keeps a set with a rest at position + 1 or a skip marker, deletes the others highest position first (rests re-keyed as `deleteEntry` does), removes a `set` exercise left with no entry (not with `keepEfforts`), (that set drop never touches `timed`/`drill`/`round`: plan 257's `_dropNeverStartedTimers` drops their never-started entries right after it, the same way, and neither ever blocks the end when it throws). Verified by `test/finish_drops_unlogged_sets_test.dart` (`S-15701`..`S-15717`, `S-15712b`) and `test/finish_drops_unlogged_sets_screen_test.dart` (`S-15709`). After a successful save, delegates to the injected `HealthSyncService` (no-op when not injected or when the health write toggle is off), except when `writeToHealth` is false (the wrist's own end, from the adoption bridge) or the injected `wristRunsSession` says the wrist is running the session: the watch saves that workout (plan 89c1, `S-89c1-*` in `test/health_platform_test.dart`) |
| `catchUpEndedSession(int atMs)` | Moves an ended session's end forward when the wrist reports a later one: no-op unless the held session is ended and `atMs` is later than `endedAtMs`; otherwise rebuilds the row with `endedAtMs = atMs`, re-settles the active-energy estimate, notifies, and asks `HealthSyncService.rewriteWorkout` to move the session's own Health workout to the new span (a workout the wrist saved is left alone). Called by the adoption bridge for an arriving `completed` (D-14604; plan 146c D-14634/D-14636; `S-14609`/`S-14610` in `test/watch_session_finish_test.dart`, `S-14670 the phone's own catch-up rewrites the workout it wrote` in `test/health_platform_test.dart`). The facade itself never clamps: the bridge bounds the arriving end to the phone's clock plus 5 minutes (`kFutureEndClampMs`, plan 164 D-16401/D-16402) before calling it, and that bound only ever lowers a future claim, never a past end (`S-16402 an hour ahead ends an open held workout at now + 5 min` in `test/watch_session_adoption_bridge_test.dart`) |
| `clearSession()` | Removes session reference from state (doesn't delete data) |
| `discardUnfinishedSession()` | What a confirmed "Start New Session?" calls (plan 230): a workout still open is really discarded through `discardCurrentSession()`; a finished session in the slot is only released with `clearSession()`, never deleted. |
| `discardCurrentSession()` | Deletes session and all related data, and closes the phone's own open rests first, so no timer of the discarded session keeps running in memory; then, without awaiting, hands a finished session to `HealthSyncService.onSessionDeleted` (plan 89 `S-89-4` in `test/health_platform_test.dart`; `S-14604a a discard stops the phone's own rest` in `test/watch_session_finish_test.dart`) |
| `updateSessionNote(note)` | Updates session note |
| `updateSessionEndTime(durationSecs)` | Edit-mode only — sets `endedAtMs = max(startedAtMs, startedAtMs + durationSecs × 1000)` (D-153); no-op if `durationSecs ≤ 0` (`S-155 writer table — every phone-owned writer leaves an ordered window`, `updateSessionEndTime with a zero or negative duration writes nothing` in `test/session_window_never_inverted_test.dart`) |
| `updateSessionFeeling(sessionId, rating, {onlyIfUnrated})` | Persists the 1-5 session effort rating (1 Very easy … 5 Max effort) to `TrainingSession.sessionFeeling` for any session id; updates `_currentSession` in-place when it is that session. With `onlyIfUnrated: true` it writes nothing when the stored row already holds a rating — the automatic post-workout prompt saves this way, so a rating the watch's import wrote first is never overwritten by it. Verified by `test/rating_first_answer_state_test.dart` (`S-4304 onlyIfUnrated leaves the stored rating alone, the default still writes`) |
| `adoptSessionFeeling(sessionId, feeling)` | Adopts a rating the wrist's import already wrote: updates `_currentSession` in-place when it is that session and notifies; writes nothing (the import wrote the row). Wired from `WatchSessionInbox`'s `onSessionRated` (see `docs/watch_session_sync.md`). Verified by `test/rating_first_answer_state_test.dart` (`S-4301 the wrist answer settles once and the live session adopts it`) |
| `isRollingSession` | Getter — returns `true` when the active session has `isRolling == true`; returns `false` when no session is loaded |
| `watchRefreshRevision` | Getter — the count of watch-driven writes (D-3505); re-exported by `WorkoutState.watchRefreshRevision`. `WorkoutSessionScreen` remembers the revision it last read and, when the mounted session is still running and the revision has moved, re-reads the list through `_resyncExercisesFromState()` without leaving the screen — it neither reloads the session nor resets the open entry, timers or loading state. Verified by `test/watch_live_refresh_screen_test.dart` (`S-3510` to `S-3514`) |

#### Exercise Management

| Method | Purpose |
|--------|---------|
| `addExerciseToSession(exercise, {chosenMetric})` | Hydrates the cached exercise via `_repository.getExerciseById(exercise.id)` so the session cache carries the canonical capabilities (matching how the exercise browser presents them), then creates the effort with the correct `effortKind`. The caller's `Exercise` is used as a fallback only if the repository doesn't know the id. After the write the cached effort is the stored one (re-read through `WorkoutRepository.getSegmentEfforts`), so it carries the indexes the store assigned; the same holds for `assignEffortToBlock`. Verified by `test/session_live_order_matches_saved_test.dart` (groups `live order matches saved (Mock)` and `live order matches saved (Hive)` · `S-34401 a loose exercise added after a block stays behind it`, `S-34402 an exercise assigned to a block keeps its block place`) |
| `removeExerciseFromSession(effortId)` | Deletes effort + observations + rounds |
| `moveExerciseTo(effortId, toIndex)` | Moves the exercise to a position of the list it sits in — its block group, or the top-level items where a block counts as one item — with one renumber per call; returns false and writes nothing for an unknown id, an out-of-range index, or `toIndex == from`. The single ordering implementation behind both the menu's Move up / Move down and the session list's drag (both end in `_applyMove` in the list view). Verified by `test/move_exercise_to_test.dart` (`S-34301 a loose exercise lands at the position given`, `S-34302 inside a block the exercise lands at the position given`, `S-34303 a loose exercise passes a block and lands behind it`, `S-34304 rejected moves return false and change nothing`, `S-34304 inside a block a successful move is one renumber`) |
| `moveExercise(effortId, delta)` | Moves the exercise `delta` positions by delegating to `moveExerciseTo`; the ends are rejected. Verified by `test/move_exercise_test.dart` (`S-27001 a loose exercise moves up and down among the others`, `S-27002 the first cannot move up and the last cannot move down`, `S-27003 inside a block the exercises swap places`, `S-27004 a loose exercise can pass a block`) |
| `getExercisesRankedForModality(modality, {...})` | Returns exercises sorted by relevance |
| `createCustomExercise(name, {modality, ...})` | Creates new exercise in repository with persisted modality key; the muscle choices reach it as `List<ExerciseMuscleLink>` (muscle-group id + role) and are stored through `setExerciseMuscleLinks`. Verified by `test/muscle_editor_state_test.dart` (group `S-2 state API` · `createCustomExercise stores the links normalised`) |
| `updateCustomExercise(exercise, {...})` | Updates existing exercise metadata + capability/muscle-link associations via repository interface; the muscle links replace the stored set. Verified by `test/muscle_editor_state_test.dart` (group `S-2 state API` · `updateCustomExercise replaces the links`) |
| `lastSetsFor(exerciseId)` | Returns the sets of the newest finished workout that holds the exercise as a reps-and-sets effort (`LastSets`: its start time and the non-skipped sets with reps above 0, block by block), or null. The current session is excluded, so a finished workout opened for editing is never its own last time. Reads through `LastPerformanceService` on every call (no cache). Verified by `test/last_performance_service_test.dart` (`S-24907`, `S-24907b`) |
| `getExerciseMuscleLinks(exerciseId)` | Returns the exercise's stored muscle links (id + role); a repository failure surfaces through the error channel and returns an empty list. Verified by `test/muscle_editor_state_test.dart` (group `S-2 state API` · `createCustomExercise stores the links normalised`) |

#### Observation Management

| Method | Purpose |
|--------|---------|
| `addEntry(effortId, {previousValues})` | Creates a new set/interval/round/drill. The optional `previousValues` map carries forward metrics from the prior entry into the new observation rows / round instance — see the per-effort-kind table below. A distance is never carried forward: a new timed entry starts at 0 m with no source (D-702). Keys not present fall back to the app-wide defaults in `lib/core/constants/effort_defaults.dart` and `workout_constants.dart`. The carry-forward is read-only on the prior entry — `previousValues` only seeds the new entry's defaults, it does not mutate prior observations. The `_addSet` caller in `workout_session_screen.dart` populates `previousValues` from the prior entry in `getExercisesWithEntries()` so each new set/interval/round/drill pre-fills with the prior values (June 2026, exercise-set-last-value-plan); a new set effort's first entries (an exercise added, a routine's sets) start from the same-numbered set of the last finished workout of that exercise, a set beyond what that workout held repeats its final set, a routine's own target wins per metric, and the wrist's seeded entry is not prefilled (plan 250; verified by `test/last_time_prefill_test.dart`, `S-25001` to `S-25012`). Verified by `test/row_invariants_guard_test.dart` (`S-1304`) |
| `seedFirstEntry(effortId, {atMs})` | Gives an effort that holds no entry its first one, by calling `addEntry`. A slot the wrist added arrives with no sets or intervals; without this the session screen reads "Set 1 of 0" and the exercise cannot be removed. The seeded set is unlogged (no rest marks it logged), and the wrist's first logged set fills it instead of adding a second row (the live merge's planned-row rule). Called for every slot of a fresh watch adoption and for each slot `appendSessionSlots` adds; a no-op when the effort already holds an entry. Verified by `test/watch_live_refresh_screen_test.dart` (`S-3516`, `S-3517`) |

| `updateEntryValue(effortId, entryIndex, metricKey, value)` | Persists metric value immediately; preserves all existing fields — `rpeRating`, `restDurationMs`, and, for every metric but distance, `valueSource`. A distance row's source is instead derived from the value written: `entered` for a positive value that has none, none for a zero (clearing it), and an existing source kept otherwise. The row it writes is the one entry *k* owns ([Entry Identity](../data_models.md#entry-identity), D-324), so an edit lands on the entry the user chose; a set's missing extra weight is created with that set's own number, and a hold's or a timed entry's missing predecessors are filled first. Verified by `test/entry_identity_test.dart` (`S-853`, `S-857`, `S-863`, `S-864`); the distance-source derivation by `test/distance_source_test.dart` (`S-804` (a)) and `test/row_invariants_guard_test.dart` (`S-883` steps 2a, 2b) |
| `deleteLastEntry(effortId)` | Removes last set |
| `deleteEntry(effortId, entryIndex)` | Removes exactly the rows entry *k* owns and nothing else — for a set, the *k*-th group; for a timed or hold entry, delegated to `deleteTimedEntry`; for a round, to `deleteRound`. No row is renamed (D-326). The entry's rest goes with it: after the delete, `TimerManager.rekeyEntryRestsAfterDelete` (`lib/state/workout/timer_manager.dart`) removes the rest at index *k* + 1 (the mark that set *k* was logged) and re-keys every rest above it down one, keeping the id shape `rest-<effortId>-<index>` and each rest's times and open/paused state, so a set added afterwards is a new unlogged set. Verified by `test/entry_identity_test.dart` (`S-851`, `S-852`, `S-860`) and `test/entry_delete_rests_test.dart` (group `${harness.name} — deleteEntry takes the rest with the entry` · `S-4301 deleting the last set takes its rest, so a new set reads unlogged`, `S-4302 deleting the first set moves every rest down with the sets it keeps`, `S-4303 deleting a middle set drops its own rest and moves the rest above it down`, `S-4304 timed: the rest of the deleted interval closes over it`, `S-4304 round: the rest of the deleted round closes over it`, `S-4318 an edit-mode delete that is cancelled puts the rests back`) |
| `markSetSkipped(effortId, entryIndex)` | Marks set as explicitly skipped with `valueInt: 0, valueBool: true`; survives reload via `_isSetLogged` check. Addresses entry *k* by the same rule as `updateEntryValue`. Verified by `test/entry_identity_test.dart` (`S-854`) |
| `setEntryDistance(effortId, entryIndex, metres)` | Records a distance with source `entered` (zero removes it); an existing row keeps its id and `createdAtMs`, and earlier unpaired entries are filled first, numbered upward. A new row is numbered above every row the effort holds, so it never overwrites a stored one. Verified by `test/distance_source_test.dart` (`S-805`–`S-807`), `test/entry_identity_test.dart` (`S-845`, `S-856`, `S-864`) and `test/row_invariants_guard_test.dart` (`S-883`) |
| `confirmEntryDistance(effortId, entryIndex)` | Re-records the metres an entry already holds, keeping them exactly, and flips the source to `entered`. Verified by `test/distance_source_test.dart` (`S-806`) |

| `getEffortDistanceEntries(effortId)` | The effort's distance entries, each with its own row or none (D-328). Only a `timed` effort has any: a distance belongs to a timed entry, so any other effort kind returns an empty list (D-703). The Summary builds its DISTANCE rows from this and the distance writes address the same list, so a row on screen and the row an edit lands on are the same entry. Verified by `test/entry_identity_summary_test.dart` (`S-858`) and `test/session_summary_distance_test.dart` (`S-1303`) |

Both distance writes report failures through the same error channel as the
other observation methods, and the entry-pairing rule they share with the
Summary and Stats lives in [Distance Source & Pairing](../distance_source.md).
`updateEntryValue` writes a distance too, addressing the same entries.

#### Routine Session Support

| Method | Purpose |
|--------|--------|
| `populateSessionFromManifest(manifest)` | Loads exercises from `RoutineSessionManifest` |
| `computeSessionSummary()` | Returns `SessionSummary`; counts `RoundState.finished` rounds (both natural completion and early-end logged rounds; not-started/active/paused are excluded) |
| `buildTemplateDraftBlocks()` | The session's blocks as `List<SessionTemplateBlock>`, in displayed top-level order, for the Save as Routine editor: named session blocks keep their names and exercise order, each run of exercises outside any block drafts a block named `Main Block` (`Main Block 2` for the next run), an empty session block is left out, and an effort whose `blockId` names no session block counts as loose and joins the surrounding run. Verified by `test/save_as_routine_blocks_test.dart` (groups `Mock — save-as-routine draft blocks` and `Hive — save-as-routine draft blocks`: `S-27901 named session blocks become routine blocks in the session's order` to `S-27906`, `S-27915`–`S-27917`) |
| `buildTemplateDraftExercises()` | Stays as the flat view: `List<SessionTemplateExercise>` with no block grouping. Each target reads the entry's own row through `EntryRows`; a `timed`/`drill` template carries no distance target (`S-1311`–`S-1315` in `test/state_test.dart`, group `routine draft reads the entry its row belongs to`) |

---

---

### `SessionBlockManager`

**File**: `lib/state/workout/session_block_manager.dart`
**Depends on**: `WorkoutRepository`, `TimerManager`

Encapsulates all session block CRUD and block-effort assignment logic. Extracted from `SessionCore` to keep each sub-holder within its size target.

| Method | Purpose |
|--------|--------|
| `getSessionBlocks()` | Returns blocks for the current session sorted by `orderIndex` |
| `addSessionBlock({String? name})` | Creates a new `SessionBlock`; if `name` is omitted, names the block with current wall-clock time (`"3:45 PM"`) — the mechanism behind time-stamped blocks in rolling sessions |
| `updateSessionBlock(block)` | Persists changes to an existing block |
| `deleteSessionBlock(blockId)` | Deletes a block and mirrors the cascade to in-memory effort/observation maps |
| `reorderSessionBlocks(orderedIds)` | Reorders blocks for the current session |
| `cloneSessionBlock(blockId)` | Deep-clones a block and all linked records via the repository |
| `assignEffortToBlock(effortId, blockId)` | Assigns or unassigns an effort to a block |

---

---

### `SessionSummaryBuilder`

**File**: `lib/state/workout/session_summary_builder.dart`
**Depends on**: `WorkoutRepository`, `TimerManager`

Extracted from `SessionCore` to isolate session summary computation. Called by `SessionCore.computeSessionSummary()`.

| Method | Purpose |
|--------|--------|
| `computeSessionSummary(session, segments, efforts, observations, exerciseCache)` | Aggregates all session metrics into a `SessionSummary` model; counts finished rounds; sums durations |

---

---

### `TimerManager`

**File**: `lib/state/workout/timer_manager.dart`
**Depends on**: `WorkoutRepository`

Handles all round, timed-entry, and rest state machines (Cluster B of the original `WorkoutState`). Notifies listeners via the injected `notify` callback.

#### Key State Fields

| Field | Type | Purpose |
|-------|------|---------|
| `_roundInstances` | `Map<String, List<RoundInstance>>` | Round instances keyed by effort ID |
| `_timedInstances` | `Map<String, List<TimedInstance>>` | Timed instances keyed by effort ID |
| `_entryRests` | `Map<String, List<EntryRest>>` | Rest records keyed by effort ID |

#### Round Management (round effortKind only)

| Method | Transition | Purpose |
|--------|-----------|---------|
| `addRound(effortId, {plannedDurationSecs})` | — | Creates new `RoundInstance` |
| `startRound(effortId, roundIndex)` | notStarted → active | Starts timer; the start closes every open rest of the session in memory and persists each rest it closed (plan 98 D-1). Verified by `test/timer_start_closes_session_rests_test.dart` (groups `Mock` and `Hive`, `S-9922 startRound on B closes the open rest on A`) |
| `pauseRound(effortId, roundIndex)` | active → paused | Stamps `pausedAtMs` |
| `resumeRound(effortId, roundIndex)` | paused → active | Folds pause into `totalPausedDurationMs` |
| `endRoundEarly(effortId, roundIndex)` | active/paused → finished | Derives elapsed from timestamps |
| `completeRound(effortId, roundIndex)` | active → finished | Natural countdown completion |
| `updateRoundPlannedDuration(effortId, roundIndex, secs)` | — | Adjusts target duration |
| `deleteRound(effortId, roundIndex)` | — | Removes round instance |
| `getRoundsForEffort(effortId)` | — | Returns all rounds for an effort |

#### Timed Management (timed / drill effortKind)

| Method | Transition | Purpose |
|--------|-----------|---------|
| `addTimedEntry(effortId, {targetDurationSecs})` | — | Creates new `TimedInstance`; `targetDurationSecs` used as elapsed offset on first start. Its id never repeats one an existing instance already holds — an add that lands on the same millisecond as a held id takes the next free one instead (D-338). Verified by `test/distance_source_import_test.dart` (`S-880`) |
| `startTimedEntry(effortId, entryIndex)` | notStarted → active | Back-dates `startedAtMs` by any pre-set `targetDurationSecs` offset; clears target after first start so entry is open-ended; the start closes every open rest of the session in memory and persists each rest it closed (plan 98 D-1). Verified by `test/timer_start_closes_session_rests_test.dart` (groups `Mock` and `Hive`, `S-9921 startTimedEntry on B closes the open rest on A`) |
| `pauseTimedEntry(effortId, entryIndex)` | active → paused | Stamps `pausedAtMs` |
| `resumeTimedEntry(effortId, entryIndex)` | paused → active | Folds pause duration into `totalPausedDurationMs`; clears `pausedAtMs` |
| `finishTimedEntry(effortId, entryIndex, {expiredAfterSecs})` | active/paused → finished | Derives `actualDurationSecs` from timestamps; folds final pause if paused. An entry that ran out by itself passes `expiredAfterSecs` (its target): it is then finished at its real end (start + pauses + target, never later than now), not at the instant the app noticed (plan 241, `test/expired_interval_records_its_real_end_test.dart`) |
| `deleteTimedEntry(effortId, entryIndex)` | — | Removes the instance and its own rows — the *k*-th row of each companion metric, found before the instance goes (D-326) — and re-indexes subsequent entries. Verified by `test/entry_identity_test.dart` (`S-855`, `S-860`) |
| `getTimedInstancesForEffort(effortId)` | — | Returns unmodifiable list of timed instances for an effort |

The facade read `WorkoutState.inProgressWorkTimers()` (over
`TimerManager.inProgressWorkTimers(efforts)`) lists the held session's active or
paused work intervals, one per wire kind (`elapsed` for a `timed` effort, `hold`
for a `drill`, `round` for a round), keeping the newest `startedAtMs` when
several are in progress for one kind; not-started and finished instances, rests
and `set` efforts contribute nothing, and a session that is not active lists
nothing. Verified by `test/in_progress_work_timers_test.dart` (group
`WorkoutState.inProgressWorkTimers (Mock)`, `S-6201 an active timed interval
lists one elapsed timer` and its eight sibling tests).

The facade write `WorkoutState.adoptRemoteWorkTimer(effortId, remote)`
(`SessionCore.adoptRemoteWorkTimer` in `session_core_io.dart`, over
`TimerManager.adoptRemoteTimer`) applies a work timer the wrist sent
(`RemoteWorkTimer` in `lib/state/workout/timer_manager.dart`, built by
`WatchTimerAdoption` from the mirror):

| Method | Rule |
|--------|------|
| `adoptRemoteWorkTimer(effortId, remote)` | The target is the effort's in-progress (active or paused) interval, else its first not-finished interval in stored order (the order plan 43a's fill uses); the wire kind must pair with the effort kind (`elapsed`→`timed`, `hold`→`drill`, `round`→`round`), and an unknown effort id or a wrong pairing writes nothing and returns false, and so does a start the phone already logged: a remote whose start is within `TimerManager._sameStartToleranceMs` (inclusive) of an interval of the same effort that is already finished is that logged interval, whatever the other intervals' states, running or paused, and nothing is written, no rest is closed and no revision is bumped (plan 121b D-1). An effort with no unfinished interval left grows by one interval for a remote the phone has not logged (`needsIntervalFor` decides through the same check). A not-started target becomes active — or paused when the remote carries a pause stamp — with the remote's `startedAtMs`, `pausedAtMs` and `accumulatedPauseMs` (a timed target is open-ended, `targetDurationSecs: 0`, as `startTimedEntry` writes it; a round takes the remote's planned length when the frame carries one and keeps its own otherwise); an in-progress target is replaced when the remote started strictly earlier, and takes a newer pause or resume of the same start (a start within the same tolerance): a larger accumulated pause, or an equal one with the phone running and the remote paused, writes the state, `pausedAtMs` and `totalPausedDurationMs` only (the phone keeps its own start and length, no rest is closed); a paused copy against a paused phone, an older, identical or pre-pause copy, and any other later start change nothing (plan 126 D-1..D-4; `test/wrist_pause_resume_adoption_test.dart`, `S-12601`–`S-12615`). The session's open rests are closed in memory and persisted, as a phone start does (plan 98 D-1); a stopped timer is not applied (the wrist's logged entry fills and finishes the interval, plan 43a). The write bumps `_watchRefreshRevision` once and notifies once. Verified by `test/remote_work_timer_state_test.dart` (groups `Mock` and `Hive`, `S-6101`–`S-6106`), by `test/stale_watch_timer_adoption_test.dart` (groups `Mock` and `Hive`, `S-12151`–`S-12164`) and by `test/timer_start_closes_session_rests_test.dart` (groups `Mock` and `Hive`, `S-9923 a wrist timer adopted into B closes the open rest on A`, `S-9923b a wrist timer adopted into a round B closes the open rest on A`) |
| `releaseRemoteWorkTimer(effortId, startedAtMs)` | Gives back what `adoptRemoteWorkTimer` took (plan 244): every active or paused interval of the effort (timed, drill or round) whose start is within 1 s of `startedAtMs` returns to not started, with no start and no pause; a finished interval, another start, another effort and an unknown effort id are untouched and return false; it bumps `watchRefreshRevision` and notifies once when something changed (`test/workout_release_remote_timer_test.dart` `S-24401`, `S-24403`, `S-24404a`, `S-24404b`, `S-24406`, `S-24407`, `S-24408`). |

#### Rest Tracking Methods

| Method | Signature | Purpose |
|--------|-----------|--------|
| `recordRestStart` | `(effortId, entryIndex, {atMs}) → Future<void>` | Creates an `EntryRest` record with `restStartMs = now`, or `atMs` (the instant the rest really began when an interval or round was noticed late; never in the future); called after a set/round is logged |
| `recordRestEnd` | `(effortId, entryIndex) → Future<void>` | Sets `restEndMs = now` on the open rest record; called when the athlete starts the next entry |
| `persistOpenRests` | `(closeAtMs) → Future<void>` | Closes every open `EntryRest` across all efforts at `closeAtMs`; called by `endSession()` |
| `getRestElapsedSeconds` | `(effortId, entryIndex) → int` | Returns live elapsed seconds for the rest overlay display |
| `hasRestRecord` | `(effortId, entryIndex) → bool` | Returns `true` if a rest record exists for this entry; drives overlay visibility |
| `getEntryRests` | `(effortId) → List<EntryRest>` | Returns unmodifiable list of rest records for an effort |

See [Rest Tracking](../rest_tracking.md) for full architecture details.

---

---

### `ExerciseLibrary`

**File**: `lib/state/workout/exercise_library.dart`
**Depends on**: `WorkoutRepository`

Handles the exercise catalog, exercise notes, and coach-mark hint flags (Cluster C of the original `WorkoutState`). Exposes `clearNoteCache()` called by `SessionCore.clearSession()`.

#### Key State Fields

| Field | Type | Purpose |
|-------|------|---------|
| `_allExercises` | `List<Exercise>` | Full exercise catalog |
| `_muscleGroups` | `List<String>` | Available muscle groups |
| `_disciplines` | `List<String>` | Available disciplines |
| `_exerciseNotes` | `Map<String, ExerciseNote>` | Notes keyed by exercise ID |
| `_exerciseNoteLoadInFlight` | `Set<String>` | Guards concurrent note loads |
| `_exerciseNoteSaveInFlight` | `List<Future<void>>` | Queued save operations |
| `_exerciseNotesHintSeen` | `bool` | Coach-mark hint flag |
| `_exerciseInfoHintSeen` | `bool` | Coach-mark hint flag |

#### Key Methods

| Method | Purpose |
|--------|---------|
| `loadAllExercises()` | Loads full exercise catalog |
| `loadMuscleGroups()` / `loadDisciplines()` | Loads filter options |
| `searchExercises(query)` | Filters exercises by name |
| `getExercisesRankedForModality(modality, {...})` | Returns exercises sorted by relevance score |
| `createCustomExercise(name, {...})` | Creates exercise in repository and caches it; takes `List<ExerciseMuscleLink> muscleLinks` (id + role) |
| `updateCustomExercise(exercise, {...})` | Updates exercise and refreshes cache; takes `List<ExerciseMuscleLink> muscleLinks` (id + role) and replaces the stored set |
| `getExerciseMuscleLinks(exerciseId)` | Returns the exercise's stored muscle links (id + role). Verified by `test/muscle_editor_state_test.dart` (group `S-2 state API` · `createCustomExercise stores the links normalised`) |
| `loadExerciseNote(exerciseId)` | Loads note with in-flight guard |
| `saveExerciseNote(exerciseId, note, {sessionId})` | Saves note with debounce queue |
| `getExerciseNote(exerciseId)` | Returns cached note or null |
| `hasExerciseNote(exerciseId)` | Checks if a note exists |
| `clearNoteCache()` | Clears note state; called by `SessionCore.clearSession()` |
| `initExerciseHints()` | Loads hint flags from repository |
| `markExerciseNotesHintSeen()` / `markExerciseInfoHintSeen()` | Persists hint flags |

---

> **Doc freshness** — Last reconciled against source: 2026-07-26. This page is one part of [State Management & Services](../state_management.md); see that index for the full class list. This doc is derived from source, not hand-maintained. Source of truth: the `lib/` tree. If you find a claim here that disagrees with `lib/`, `lib/` wins.
