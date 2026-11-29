import 'package:flutter/foundation.dart';

import '../../core/constants/modality_config.dart';
import '../../core/models/routine_session_manifest.dart';
import '../../core/models/session_edit_snapshot.dart';
import '../../core/models/session_summary.dart';
import '../../core/services/active_energy_service.dart';
import '../../core/services/health_sync_service.dart';
import '../../core/services/last_performance_service.dart';
import '../../core/services/screen_awake_port.dart';
import '../../core/utils/entry_rows.dart';
import '../../data/models/models.dart';
import '../../data/repositories/workout_repository.dart';
import 'exercise_library.dart';
import 'session_core.dart';
import 'session_screen_awake.dart';
import 'timer_manager.dart';
import '../watch/watch_session_inbox.dart';

/// Thin facade over SessionCore, TimerManager, and ExerciseLibrary.
/// Preserves the full public surface of WorkoutState — no consumer changes needed.
class WorkoutState extends ChangeNotifier {
  final WorkoutRepository _repository;
  late final SessionCore _sessionCore;
  late final TimerManager _timerManager;
  late final ExerciseLibrary _exerciseLibrary;
  late final SessionScreenAwake _screenAwake;

  /// plan 134d: kept for the open session screen's live estimate.
  final ActiveEnergyService? _activeEnergy;

  /// plan 135 (D-13522): the wrist's running active-energy total, as the last
  /// `energy_live` frame said. Null without a watch.
  final ValueListenable<({String sessionId, double kcal, DateTime at})?>?
  _wristEnergy;

  String? _error;

  /// [healthSync] is optional so existing construction sites (tests stand
  /// in for most of them) keep working; `main.dart` always injects one.
  ///
  /// [watchLateEntryRecovery] is optional for the same reason: a build with
  /// no watch, and every test that does not exercise the recovery, passes
  /// nothing and the restore behaves exactly as it did before (D-803).
  ///
  /// [clock] is the workout state's clock seam — the timer's stamps AND the
  /// session core's persisted stamps; the default is the real clock.
  ///
  /// [wristRunsSession] answers whether the wrist is running a session, and so
  /// saves its own Fitness workout for it (plan 89c1 D-2). Null without a
  /// watch: the phone's end then writes as it always has.
  ///
  /// [screenAwake] is plan 120: null means no-op.
  ///
  /// [activeEnergy] is plan 134: the estimate of a finished session is stored
  /// when it ends or its duration is edited. Null means no energy is stored.
  ///
  /// [wristEnergy] is plan 135: the wrist's running active-energy total while
  /// it runs a session. Null means the chip stays the phone's own estimate.
  WorkoutState(
    this._repository, {
    HealthSyncService? healthSync,
    WatchLateEntryRecovery? watchLateEntryRecovery,
    DateTime Function()? clock,
    bool Function(String sessionId)? wristRunsSession,
    bool wristSavesOwnWorkout = true,

    /// Plan 218: runs the finish's drop of a watch-linked workout behind the
    /// inbox's queued import passes. Null in tests and builds without a
    /// watch: the drop then runs directly.
    Future<void> Function(Future<void> Function() action)?
    afterPendingWristImports,

    /// Plan 251: told once when Finish stores the end of a session (the
    /// calendar completes the plan a routine workout fulfils).
    Future<void> Function(TrainingSession session)? onSessionEnded,
    ScreenAwakePort? screenAwake,
    ActiveEnergyService? activeEnergy,
    ValueListenable<({String sessionId, double kcal, DateTime at})?>?
    wristEnergy,
  }) : _activeEnergy = activeEnergy,
       _wristEnergy = wristEnergy {
    _timerManager = TimerManager(
      _repository,
      notify: notifyListeners,
      setError: _setError,
      clearError: _clearError,
      clock: clock,
    );
    _exerciseLibrary = ExerciseLibrary(
      _repository,
      notify: notifyListeners,
      setError: _setError,
      clearError: _clearError,
      getCurrentSessionModality: () => _sessionCore.currentSessionModality,
    );
    _sessionCore = SessionCore(
      _repository,
      notify: notifyListeners,
      setError: _setError,
      clearError: _clearError,
      timerManager: _timerManager,
      exerciseLibrary: _exerciseLibrary,
      healthSync: healthSync,
      lateEntryRecovery: watchLateEntryRecovery,
      wristRunsSession: wristRunsSession,
      wristSavesOwnWorkout: wristSavesOwnWorkout,
      afterPendingWristImports: afterPendingWristImports,
      onSessionEnded: onSessionEnded,
      activeEnergy: activeEnergy,
      clock: clock,
    );
    _timerManager.bindObservations(_sessionCore.observationsMap);
    _screenAwake = SessionScreenAwake(
      port: screenAwake ?? const ScreenAwakePort.noop(),
      source: this,
      hasWorkTimer: () => inProgressWorkTimers().isNotEmpty,
    );
  }

  WorkoutRepository get repository => _repository;

  /// plan 134d: the open session screen reads the weight through here.
  Future<double?> latestBodyWeightKg() async => _activeEnergy?.latestWeightKg();

  /// plan 135 (D-13522): the wrist's running active-energy total for the
  /// session it runs, or null once nothing is held.
  ValueListenable<({String sessionId, double kcal, DateTime at})?>?
  get wristEnergy => _wristEnergy;

  SessionScreenAwake get screenAwake => _screenAwake;
  String? get error => _error;
  TrainingSession? get currentSession => _sessionCore.currentSession;

  /// The sets of the newest finished workout that holds [exerciseId] as a
  /// reps-and-sets exercise, or null (plan 249). The running workout is never
  /// its own "last time".
  Future<LastSets?> lastSetsFor(String exerciseId) => LastPerformanceService(
    _repository,
  ).lastSetsFor(exerciseId, excludeSessionId: currentSession?.id);

  ModalityConfig? get modalityConfig => _sessionCore.modalityConfig;
  List<SessionSegment> get segments => _sessionCore.segments;
  bool get isLoading => _sessionCore.isLoading;
  bool get hasSession => _sessionCore.hasSession;
  bool get hasActiveSession => _sessionCore.hasActiveSession;
  bool get isRollingSession => _sessionCore.isRollingSession;
  int get watchRefreshRevision => _sessionCore.watchRefreshRevision;
  List<Exercise> get allExercises => _exerciseLibrary.allExercises;
  List<MuscleGroup> get muscleGroups => _exerciseLibrary.muscleGroups;
  List<Discipline> get disciplines => _exerciseLibrary.disciplines;
  bool get shouldShowExerciseNotesHint =>
      _exerciseLibrary.shouldShowExerciseNotesHint;
  bool get shouldShowExerciseInfoHint =>
      _exerciseLibrary.shouldShowExerciseInfoHint;

  List<SegmentEffort> getEffortsForSegment(String segmentId) =>
      _sessionCore.getEffortsForSegment(segmentId);
  List<EffortObservation> getObservationsForEffort(String effortId) =>
      _sessionCore.getObservationsForEffort(effortId);
  List<DistanceEntry> getEffortDistanceEntries(String effortId) =>
      _sessionCore.getEffortDistanceEntries(effortId);
  List<RoundInstance> getRoundsForEffort(String effortId) =>
      _timerManager.getRoundsForEffort(effortId);
  List<TimedInstance> getTimedInstancesForEffort(String effortId) =>
      _timerManager.getTimedInstancesForEffort(effortId);
  List<EntryRest> getEntryRests(String effortId) =>
      _timerManager.getEntryRests(effortId);

  /// The held session's in-progress work timers, one per wire kind (43b3
  /// D-1). Empty when no session is active.
  List<InProgressWorkTimer> inProgressWorkTimers() {
    if (!hasActiveSession) return const <InProgressWorkTimer>[];
    return _timerManager.inProgressWorkTimers([
      for (final segment in segments) ...getEffortsForSegment(segment.id),
    ]);
  }

  /// The held session's open rest, if it has one (plan 50a D-1). Null when no
  /// session is active or nothing is resting.
  InProgressRest? inProgressRest() {
    if (!hasActiveSession) return null;
    return _timerManager.inProgressRest([
      for (final segment in segments) ...getEffortsForSegment(segment.id),
    ]);
  }

  Exercise? getExercise(String? exerciseId) =>
      _sessionCore.getExercise(exerciseId);
  List<SessionBlock> getSessionBlocks() => _sessionCore.getSessionBlocks();
  List<Map<String, dynamic>> getExercisesWithEntries() =>
      _sessionCore.getExercisesWithEntries();

  /// Plan 217: exercises the user did, for the Finish confirmation.
  int completedExerciseCount() => _sessionCore.completedExerciseCount();

  /// Plan 220: Finish would store a workout with nothing done in it.
  Future<bool> finishWouldSaveNothing() =>
      _sessionCore.finishWouldSaveNothing();
  SessionSummary computeSessionSummary() =>
      _sessionCore.computeSessionSummary();
  List<SessionTemplateExercise> buildTemplateDraftExercises() =>
      _sessionCore.buildTemplateDraftExercises();
  List<SessionTemplateBlock> buildTemplateDraftBlocks() =>
      _sessionCore.buildTemplateDraftBlocks();
  Future<List<TrainingSession>> getAllSessions() =>
      _sessionCore.getAllSessions();
  Future<List<TrainingSession>> getSessionsByDateRange(int fromMs, int toMs) =>
      _sessionCore.getSessionsByDateRange(fromMs, toMs);
  SessionEditSnapshot? snapshotSessionState({
    Set<String>? watchEntryIdsAppliedAtSnapshot,
  }) => _sessionCore.snapshotSessionState(
    watchEntryIdsAppliedAtSnapshot: watchEntryIdsAppliedAtSnapshot,
  );

  /// The `entryId` of every applied inbox row of the current session — the
  /// watermark an edit snapshot taken now carries (D-801). Read before the
  /// session's rows are loaded.
  Future<Set<String>> appliedWatchEntryIds() =>
      _sessionCore.appliedWatchEntryIds();

  Future<void> resetSessionTimerStart() =>
      _sessionCore.resetSessionTimerStart();

  Future<void> createNewSession({
    String? modality,
    String? title,
    String? intent,
    String? routineTemplateId,
    bool isRolling = false,
    bool includeDefaultSegment = true,
  }) => _sessionCore.createNewSession(
    modality: modality,
    title: title,
    intent: intent,
    routineTemplateId: routineTemplateId,
    isRolling: isRolling,
    includeDefaultSegment: includeDefaultSegment,
  );
  Future<void> loadHistoricalSession(String sessionId) =>
      _sessionCore.loadHistoricalSession(sessionId);

  /// Plan 229: loads a finished session without losing the running workout;
  /// [resumeSuspendedLiveSession] puts it back.
  Future<void> viewHistoricalSession(String sessionId) =>
      _sessionCore.viewHistoricalSession(sessionId);

  /// Plan 229: puts the running workout a history view replaced back in the
  /// session slot.
  Future<void> resumeSuspendedLiveSession() =>
      _sessionCore.resumeSuspendedLiveSession();
  Future<void> loadSessionData() => _sessionCore.loadSessionData();

  /// Re-reads the named efforts' rows into the live session, notifying once.
  /// A merge of wrist rows uses this so the session screen shows them without
  /// reloading the session or stopping a running timer (`loadSessionData`
  /// clears both timer managers; this does not).
  Future<void> refreshEfforts(Iterable<String> effortIds) =>
      _sessionCore.refreshEfforts(effortIds);

  /// Adopts a running timer the watch sent into the target interval of
  /// [effortId], bumping the watch refresh revision and notifying once when
  /// something was written (43b2 D-1, D-2). Returns whether anything was
  /// written.
  Future<bool> adoptRemoteWorkTimer(String effortId, RemoteWorkTimer remote) =>
      _sessionCore.adoptRemoteWorkTimer(effortId, remote);

  /// Gives back the interval of [effortId] that a watch timer started at
  /// [startedAtMs] had taken, when the wrist no longer runs it and it is
  /// still running here (plan 244 D-24401). Bumps the watch refresh revision
  /// and notifies once when something changed; returns whether it did.
  Future<bool> releaseRemoteWorkTimer(String effortId, int startedAtMs) =>
      _sessionCore.releaseRemoteWorkTimer(effortId, startedAtMs);

  Future<void> populateSessionFromManifest(RoutineSessionManifest manifest) =>
      _sessionCore.populateSessionFromManifest(manifest);

  /// Ends the session. [writeToHealth] false skips the Health write-back: the
  /// wrist's own end, whose workout the watch already saved (plan 89c1 D-1).
  Future<void> endSession({bool writeToHealth = true, int? atMs}) =>
      _sessionCore.endSession(writeToHealth: writeToHealth, atMs: atMs);

  /// D-14604: a session this phone already ended takes the wrist's later end as
  /// its own, and the estimate is settled again; its status does not change.
  Future<void> catchUpEndedSession(int atMs) =>
      _sessionCore.catchUpEndedSession(atMs);
  Future<void> discardCurrentSession() => _sessionCore.discardCurrentSession();

  /// Plan 230: a confirmed "Start New Session?" really discards a running
  /// workout; a finished session in the slot is only released.
  Future<void> discardUnfinishedSession() =>
      _sessionCore.discardUnfinishedSession();
  Future<void> updateSessionNote(String note) =>
      _sessionCore.updateSessionNote(note);

  /// Moves the current session's start (and a finished session's end with it)
  /// to [startedAtMs]; false when refused or the write failed (plan 267).
  Future<bool> updateSessionStart(int startedAtMs) =>
      _sessionCore.updateSessionStart(startedAtMs);
  Future<void> updateSessionEndTime(int durationSecs) =>
      _sessionCore.updateSessionEndTime(durationSecs);
  Future<void> updateSessionFeeling(
    String sessionId,
    int feeling, {
    bool onlyIfUnrated = false,
  }) => _sessionCore.updateSessionFeeling(
    sessionId,
    feeling,
    onlyIfUnrated: onlyIfUnrated,
  );
  Future<void> adoptSessionFeeling(String sessionId, int feeling) =>
      _sessionCore.adoptSessionFeeling(sessionId, feeling);

  /// The wrist's heart-rate summary for a session just landed (plan 72): the
  /// session it is for and a running count, so a second arrival for the same
  /// session is a new value. A screen showing that session listens to this
  /// alone; it does not notify the whole state.
  final ValueNotifier<({String sessionId, int count})?> wristSummary =
      ValueNotifier(null);

  void noteWristSummary(String sessionId) {
    wristSummary.value = (
      sessionId: sessionId,
      count: (wristSummary.value?.count ?? 0) + 1,
    );
  }

  Future<void> updateSessionRpe(String sessionId, double rpe) =>
      _sessionCore.updateSessionRpe(sessionId, rpe);
  Future<void> restoreSessionSnapshot(SessionEditSnapshot snapshot) =>
      _sessionCore.restoreSessionSnapshot(snapshot);
  void clearSession() => _sessionCore.clearSession();

  Future<String> addExerciseToSession(
    Exercise exercise, {
    String? chosenMetric,
    String? effortKindOverride,
    String? segmentId,
  }) => _sessionCore.addExerciseToSession(
    exercise,
    chosenMetric: chosenMetric,
    effortKindOverride: effortKindOverride,
    segmentId: segmentId,
  );

  /// Appends the wrist's added slots to the held session [sessionId], notifying
  /// once. Touches no timer and moves no position (D-94).
  Future<void> appendSessionSlots(
    List<SegmentEffort> efforts, {
    required String sessionId,
  }) => _sessionCore.appendSessionSlots(efforts, sessionId: sessionId);

  /// Gives an effort its first entry (set or interval) when it has none.
  Future<void> seedFirstEntry(String effortId, {int? atMs}) =>
      _sessionCore.seedFirstEntry(effortId, atMs: atMs);
  Future<void> addEntry(
    String effortId, {
    Map<String, dynamic>? previousValues,
  }) => _sessionCore.addEntry(effortId, previousValues: previousValues);
  Future<void> updateEntryValue(
    String effortId,
    int entryIndex,
    String metricKey,
    dynamic value,
  ) => _sessionCore.updateEntryValue(effortId, entryIndex, metricKey, value);
  Future<void> setEntryDistance(
    String effortId,
    int entryIndex,
    double metres,
  ) => _sessionCore.setEntryDistance(effortId, entryIndex, metres);
  Future<void> confirmEntryDistance(String effortId, int entryIndex) =>
      _sessionCore.confirmEntryDistance(effortId, entryIndex);
  Future<void> markSetSkipped(String effortId, int entryIndex) =>
      _sessionCore.markSetSkipped(effortId, entryIndex);
  Future<void> deleteEntry(String effortId, int entryIndex) =>
      _sessionCore.deleteEntry(effortId, entryIndex);
  Future<void> removeExerciseFromSession(String effortId) =>
      _sessionCore.removeExerciseFromSession(effortId);

  /// Moves an exercise one place earlier (-1) or later (+1) in the list
  /// (plan 270); false when there is nothing to move or the write failed.
  Future<bool> moveExercise(String effortId, int delta) =>
      _sessionCore.moveExercise(effortId, delta);

  /// Moves an exercise to position [toIndex] of its block's list, or (a loose
  /// exercise) of the top-level list where a block counts as one item (plan
  /// 343); false when nothing moved.
  Future<bool> moveExerciseTo(String effortId, int toIndex) =>
      _sessionCore.moveExerciseTo(effortId, toIndex);

  Future<String> addSessionBlock({String? name}) =>
      _sessionCore.addSessionBlock(name: name);
  Future<void> updateSessionBlock(SessionBlock block) =>
      _sessionCore.updateSessionBlock(block);
  Future<void> deleteSessionBlock(String blockId) =>
      _sessionCore.deleteSessionBlock(blockId);
  Future<void> reorderSessionBlocks(List<String> orderedIds) =>
      _sessionCore.reorderSessionBlocks(orderedIds);
  Future<String> cloneSessionBlock(String blockId) =>
      _sessionCore.cloneSessionBlock(blockId);
  Future<void> assignEffortToBlock(String effortId, String? blockId) =>
      _sessionCore.assignEffortToBlock(effortId, blockId);

  Future<void> addRound(String effortId, {int plannedDurationSecs = 180}) =>
      _timerManager.addRound(
        effortId,
        plannedDurationSecs: plannedDurationSecs,
      );
  Future<void> startRound(String effortId, int roundIndex) =>
      _timerManager.startRound(effortId, roundIndex);
  Future<void> pauseRound(String effortId, int roundIndex) =>
      _timerManager.pauseRound(effortId, roundIndex);
  Future<void> resumeRound(String effortId, int roundIndex) =>
      _timerManager.resumeRound(effortId, roundIndex);
  Future<void> completeRound(String effortId, int roundIndex) =>
      _timerManager.completeRound(effortId, roundIndex);
  Future<void> endRoundEarly(String effortId, int roundIndex) =>
      _timerManager.endRoundEarly(effortId, roundIndex);
  Future<void> deleteRound(String effortId, int roundIndex) =>
      _timerManager.deleteRound(effortId, roundIndex);
  Future<void> updateRoundPlannedDuration(
    String effortId,
    int roundIndex,
    int newDurationSecs,
  ) => _timerManager.updateRoundPlannedDuration(
    effortId,
    roundIndex,
    newDurationSecs,
  );

  /// Applies [newDurationSecs] to the round at [fromIndex] and to every later
  /// round that has not started yet. Returns the written indexes, ascending.
  Future<List<int>> updatePlannedDurationFrom(
    String effortId,
    int fromIndex,
    int newDurationSecs,
  ) => _timerManager.updatePlannedDurationFrom(
    effortId,
    fromIndex,
    newDurationSecs,
  );

  Future<void> addTimedEntry(String effortId, {int targetDurationSecs = 0}) =>
      _timerManager.addTimedEntry(
        effortId,
        targetDurationSecs: targetDurationSecs,
      );
  Future<void> startTimedEntry(String effortId, int entryIndex) =>
      _timerManager.startTimedEntry(effortId, entryIndex);
  Future<void> pauseTimedEntry(String effortId, int entryIndex) =>
      _timerManager.pauseTimedEntry(effortId, entryIndex);
  Future<void> resumeTimedEntry(String effortId, int entryIndex) =>
      _timerManager.resumeTimedEntry(effortId, entryIndex);
  Future<void> finishTimedEntry(
    String effortId,
    int entryIndex, {
    int? expiredAfterSecs,
  }) => _timerManager.finishTimedEntry(
    effortId,
    entryIndex,
    expiredAfterSecs: expiredAfterSecs,
  );
  Future<void> deleteTimedEntry(String effortId, int entryIndex) =>
      _timerManager.deleteTimedEntry(effortId, entryIndex);
  Future<void> updateTimedTargetDuration(
    String effortId,
    int entryIndex,
    int newTargetSecs,
  ) => _timerManager.updateTimedTargetDuration(
    effortId,
    entryIndex,
    newTargetSecs,
  );

  // ── Retrospective edit methods (edit mode only) ──────────────────────────

  /// Sets a timed/drill entry to finished with the given duration.
  /// Intended only for retrospective edits; bypasses live-timer state guards.
  Future<void> setTimedEntryDuration(
    String effortId,
    int entryIndex,
    int durationSecs,
  ) => _timerManager.setTimedInstanceFinished(
    effortId,
    entryIndex,
    durationSecs,
  );

  /// Sets a round instance to finished with the given actual duration.
  /// Intended only for retrospective edits; bypasses live-timer state guards.
  Future<void> setRoundDuration(
    String effortId,
    int roundIndex,
    int durationSecs,
  ) => _timerManager.setRoundFinished(effortId, roundIndex, durationSecs);

  /// Normalises every started (running or paused) round in the current session
  /// to `finished`; a round that was never started is left alone (plan 232).
  /// Called at the end of edit-mode save to ensure no stale round states remain.
  Future<void> normalizeRoundsToFinished() =>
      _timerManager.normalizeAllRoundsToFinished();

  Future<void> recordRestStart(String effortId, int entryIndex, {int? atMs}) =>
      _timerManager.recordRestStart(effortId, entryIndex, atMs: atMs);
  Future<void> recordRestEnd(String effortId, int entryIndex) =>
      _timerManager.recordRestEnd(effortId, entryIndex);

  /// Pauses an open rest record. The wall-clock pause time is captured
  /// on the record so the elapsed display freezes at the pause instant
  /// and reloads correctly across backgrounding. The rest is not
  /// closed — only the counted time stops. See
  /// `TimerManager.pauseRest` for the no-op guards.
  Future<void> pauseRest(String effortId, int entryIndex) =>
      _timerManager.pauseRest(effortId, entryIndex);

  /// Resumes a previously-paused rest. The duration spent paused is
  /// added to the record's accumulated pause time so the recorded
  /// rest duration excludes any stopped interval. See
  /// `TimerManager.resumeRest` for the no-op guards.
  Future<void> resumeRest(String effortId, int entryIndex) =>
      _timerManager.resumeRest(effortId, entryIndex);
  Future<void> closeAllOpenRests(String effortId) =>
      _timerManager.closeAllOpenRests(effortId);

  /// Synchronously closes all open rests for [effortId] in the in-memory cache.
  /// Returns the list of rests that were actually closed.
  /// Used by the timer mixin to close rests before the timer UI starts rendering,
  /// ensuring hasRestRecord() and getRestElapsedSeconds() return the closed state
  /// immediately, even if the async repository persist is still in-flight.
  /// Callers may ignore the return value if they don't need to persist selectively.
  List<EntryRest> closeAllOpenRestsInMemory(String effortId) =>
      _timerManager.closeAllOpenRestsInMemory(effortId);

  int getRestElapsedSeconds(String effortId, int entryIndex) =>
      _timerManager.getRestElapsedSeconds(effortId, entryIndex);

  /// Whether the rest record is currently in the paused state. Drives
  /// the rest-tile visual differentiation and the icon swap between
  /// play (tap to resume) and pause (tap to resume is the same).
  bool isRestPaused(String effortId, int entryIndex) =>
      _timerManager.isRestPaused(effortId, entryIndex);
  bool hasRestRecord(String effortId, int entryIndex) =>
      _timerManager.hasRestRecord(effortId, entryIndex);

  Future<void> loadAllExercises() => _exerciseLibrary.loadAllExercises();
  Future<void> loadMuscleGroups() => _exerciseLibrary.loadMuscleGroups();
  Future<void> loadDisciplines() => _exerciseLibrary.loadDisciplines();
  Future<List<Exercise>> searchExercises({
    String? searchText,
    String? disciplineId,
    List<String>? muscleGroupIds,
  }) => _exerciseLibrary.searchExercises(
    searchText: searchText,
    disciplineId: disciplineId,
    muscleGroupIds: muscleGroupIds,
  );
  Future<List<Exercise>> getExercisesRankedForModality({
    String? modality,
    String? searchText,
    String? disciplineId,
    List<String>? muscleGroupIds,
  }) => _exerciseLibrary.getExercisesRankedForModality(
    modality: modality,
    searchText: searchText,
    disciplineId: disciplineId,
    muscleGroupIds: muscleGroupIds,
  );
  Future<List<ExerciseMuscleLink>?> getExerciseMuscleLinks(String exerciseId) =>
      _exerciseLibrary.getExerciseMuscleLinks(exerciseId);

  Future<Exercise?> createCustomExercise({
    required String name,
    String? modality,
    String? description,
    String? disciplineId,
    List<String> capabilities = const [],
    List<ExerciseMuscleLink> muscleLinks = const [],
  }) async {
    final exercise = await _exerciseLibrary.createCustomExercise(
      name: name,
      modality: modality,
      description: description,
      disciplineId: disciplineId,
      capabilities: capabilities,
      muscleLinks: muscleLinks,
    );
    if (exercise != null) _sessionCore.cacheExercise(exercise);
    return exercise;
  }

  Future<Exercise?> updateCustomExercise({
    required Exercise exercise,
    List<String> capabilities = const [],
    List<ExerciseMuscleLink> muscleLinks = const [],
  }) async {
    final updated = await _exerciseLibrary.updateCustomExercise(
      exercise: exercise,
      capabilities: capabilities,
      muscleLinks: muscleLinks,
    );
    if (updated != null) _sessionCore.cacheExercise(updated);
    return updated;
  }

  Future<void> loadExerciseNote(String exerciseId) =>
      _exerciseLibrary.loadExerciseNote(exerciseId);
  Future<void> saveExerciseNote(
    String exerciseId,
    String text, {
    String? sessionId,
  }) =>
      _exerciseLibrary.saveExerciseNote(exerciseId, text, sessionId: sessionId);
  ExerciseNote? getExerciseNote(String exerciseId) =>
      _exerciseLibrary.getExerciseNote(exerciseId);
  bool hasExerciseNote(String exerciseId) =>
      _exerciseLibrary.hasExerciseNote(exerciseId);
  Future<void> initExerciseHints() => _exerciseLibrary.initExerciseHints();
  Future<void> markExerciseNotesHintSeen() =>
      _exerciseLibrary.markExerciseNotesHintSeen();
  Future<void> markExerciseInfoHintSeen() =>
      _exerciseLibrary.markExerciseInfoHintSeen();
  Future<void> resetExerciseHintsForTesting() =>
      _exerciseLibrary.resetExerciseHintsForTesting();

  Future<TrainingSession?> checkForInProgressSession() async {
    try {
      final sessions = await _repository.getInProgressSessions();
      if (sessions.isEmpty) return null;

      // Delete older dangling sessions
      for (var i = 1; i < sessions.length; i++) {
        await _repository.deleteSession(sessions[i].id);
      }

      return sessions.first;
    } catch (e) {
      debugPrint('Error checking for in-progress sessions: $e');
      return null;
    }
  }

  void _setError(String message) {
    _error = message;
    notifyListeners();
  }

  void _clearError() => _error = null;
}
