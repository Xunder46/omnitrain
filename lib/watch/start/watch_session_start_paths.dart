/// The two ways a session starts on the wrist, and everything that happens to
/// the exercise ladder afterwards.
///
/// Plan: `docs/plans/2026-07-13-08-b-watch-session-start-paths-plan.md`,
/// scenarios S-001 to S-005.
///
/// The phone's whole exercise list reaches the wrist as `exercises_down`
/// batches and is held once every batch of one version has arrived (plan 312).
/// What the wrist holds is reference data the phone sent down: the user's
/// routines, and a fallback exercise list that covers every one of them — which
/// is why both paths work with the phone switched off, and why starting a
/// session is a read of local storage rather than a request to the phone.
///
/// The phone is still the owner of session structure (PROTOCOL.md, authority
/// rule 2). A pushed exercise lands through [WatchSessionEngine.applyExercisePush];
/// nothing here originates a routine or edits one.
library;

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../core/sync_protocol/message_validator.dart';
import '../logging/watch_logging_state.dart' show WatchEffortKind;
import '../session/watch_records.dart';
import '../session/watch_session_engine.dart';
import '../session/watch_session_store.dart';
import 'watch_fallback_list.dart';
import 'watch_planned_catalog.dart';
import 'watch_routine_catalog.dart';

/// What happened to a `routines_down` message.
class WatchCatalogSyncResult {
  const WatchCatalogSyncResult({required this.decision, required this.applied});

  /// The receiver's verdict on the message, in the shape the protocol defines.
  final SyncMessageDecision decision;

  /// True when this message became the catalog the watch reads. A conformant
  /// message older than the cached one is understood and dropped, so it is
  /// false without being a rejection.
  final bool applied;
}

/// What happened to one `exercises_down` batch (plan 312).
class WatchExerciseBatchResult {
  const WatchExerciseBatchResult({
    required this.decision,
    required this.stored,
    required this.activated,
  });

  /// The receiver's verdict on the message.
  final SyncMessageDecision decision;

  /// True when the batch is now a row in the store. A batch that is dropped
  /// (older than the list the wrist holds, or disagreeing with rows already
  /// stored for its version) or refused is false without being an error.
  final bool stored;

  /// True when this batch completed a version and that version became the list
  /// the wrist reads.
  final bool activated;
}

class WatchSessionStartPaths {
  WatchSessionStartPaths({
    required WatchSessionEngine engine,
    required WatchSessionStore store,
    SyncProtocolValidator? validator,
    DateTime Function()? clock,
    String Function()? idFactory,
  }) : _engine = engine,
       _store = store,
       _validator = validator,
       _clock = clock ?? _utcNow,
       _newId = idFactory ?? _uuid;

  static const Uuid _uuidV4 = Uuid();

  static DateTime _utcNow() => DateTime.now().toUtc();

  static String _uuid() => _uuidV4.v4();

  final WatchSessionEngine _engine;
  final WatchSessionStore _store;
  final SyncProtocolValidator? _validator;
  final DateTime Function() _clock;
  final String Function() _newId;

  WatchRoutineCatalogRecord? _catalog;
  List<WatchRoutine> _routines = const [];
  List<WatchCatalogExercise> _syncedFallback = const [];
  List<WatchCatalogExercise> _recents = const [];

  /// The phone's planned sessions, as last synced (plan 313). Empty until the
  /// phone has sent them.
  WatchPlannedCatalogRecord? _plannedCatalog;
  List<WatchPlannedSession> _plans = const [];

  /// The phone's whole exercise list, once every batch of one version has
  /// arrived (plan 312). Parsed once per activation or restore.
  List<WatchCatalogExercise> _catalogList = const [];
  String? _catalogVersion;
  DateTime? _catalogGeneratedAt;

  /// The version of the exercise list the wrist holds, or null when it holds
  /// none. The routines request echoes it so the phone does not resend it.
  String? get exercisesVersion => _catalogVersion;

  /// Whether the phone can be reached right now — what the wrist's
  /// search-on-phone affordance is shown on. The sync orchestrator is what
  /// knows, and it writes the flag here so the surfaces have one place to read.
  bool phoneReachable = false;

  /// The user's routines, as last synced. Empty until the phone has sent them.
  List<WatchRoutine> get routines => List.unmodifiable(_routines);

  /// When the phone generated the catalog the watch is holding, or null when no
  /// phone has sent one yet.
  DateTime? get syncedAt => _catalog?.generatedAt;

  /// Everything the wrist may offer offline, recents first (S-003). The phone's
  /// whole exercise list follows them when the wrist holds one (plan 312).
  /// Each exercise carries the recommendation the phone's own lists give it, so
  /// the picker can group by modality.
  List<WatchCatalogExercise> get fallbackExercises {
    // The phone's recommendation for an id comes from the FIRST mention in
    // the phone's own lists (the active list, then the routine catalog's
    // fallback): a recent or a routine effort carries none, and the first
    // mention of an id decides the row (plan 315 D-31502, Apple plan 199
    // D-19907). A list that names the id with no recommendation says none.
    final syncedKeys = <String, List<String>>{};
    for (final exercise in [..._catalogList, ..._syncedFallback]) {
      syncedKeys.putIfAbsent(
        exercise.exerciseId,
        () => exercise.recommendedFor,
      );
    }
    return List.unmodifiable([
      for (final exercise in deriveFallbackExercises(
        recents: _recents,
        catalog: _catalogList,
        syncedFallback: _syncedFallback,
        routines: _routines,
      ))
        exercise.carrying(
          recommendedFor:
              syncedKeys[exercise.exerciseId] ?? exercise.recommendedFor,
        ),
    ]);
  }

  /// Everything the wrist could add, A to Z by name (plan 312b; the Apple
  /// `addableExercises`): [fallbackExercises] sorted by lowercase name, the
  /// exercise id breaking a tie between names that differ only in case. The
  /// picker reads this, so the phone's order and the recents never decide where
  /// an exercise sits.
  List<WatchCatalogExercise> get addableExercises {
    final sorted = [...fallbackExercises]
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.exerciseId.compareTo(b.exerciseId);
      });
    return List.unmodifiable(sorted);
  }

  /// The live, active session's own ladder as picker rows, in the ladder's
  /// order: one row per SLOT, so a superset's second slot of the same exercise
  /// keeps a row of its own (plan 340 D-34008; the Apple `pickerRows`'
  /// in-session rows). Empty when no workout is running.
  List<({String slotId, WatchCatalogExercise exercise})> get inSessionRows {
    final held = _engine.session;
    if (held == null || held.status != WatchSessionStatus.active) {
      return const [];
    }
    return [
      for (final slot in held.exercises)
        if (WatchCatalogExercise.fromSlot(slot) case final exercise?)
          (
            slotId: (slot['sessionExerciseId'] as String?) ?? exercise.slotId,
            exercise: exercise,
          ),
    ];
  }

  /// What the Start picker offers besides the ladder's own rows:
  /// [addableExercises] minus every exercise the live session's ladder already
  /// holds, so an exercise on the ladder is offered once, as its own row, and
  /// never again as one that would add a second copy (Apple
  /// `availablePickerExercises`).
  List<WatchCatalogExercise> get availablePickerExercises {
    final onLadder = {for (final row in inSessionRows) row.exercise.exerciseId};
    return List.unmodifiable([
      for (final exercise in addableExercises)
        if (!onLadder.contains(exercise.exerciseId)) exercise,
    ]);
  }

  /// Picking a row the session already holds: moves the user to that slot and
  /// adds nothing. Null, and nothing changes, when no workout is running or the
  /// slot is gone by the time the tap lands (Apple `selectExercise`).
  Future<WatchSessionRecord?> selectExercise(String slotId) async {
    final held = _engine.session;
    if (held == null || held.status != WatchSessionStatus.active) return null;
    return _engine.selectExercise(slotId);
  }

  // ---------------------------------------------------------------------------
  // Storage
  // ---------------------------------------------------------------------------

  /// Reads the catalog and the watch's own usage back out of storage. Call on
  /// launch, and after any suspension: what comes back is what the watch knew
  /// at kill time.
  Future<void> restore() async {
    final contents = await _store.readAll();

    _catalog = contents.routineCatalogs.isEmpty
        ? null
        : contents.routineCatalogs.reduce(
            (newest, row) => row.sequence > newest.sequence ? row : newest,
          );

    final catalog = _catalog;
    if (catalog == null) {
      _routines = const [];
      _syncedFallback = const [];
    } else {
      final synced = WatchRoutinesDown.fromCatalog(catalog);
      _routines = synced.routines;
      _syncedFallback = synced.fallbackExercises;
    }

    _recents = _recentlyUsed(contents.sessions);
    _restoreExerciseList(contents.exerciseBatches);

    _plannedCatalog = contents.plannedCatalogs.isEmpty
        ? null
        : contents.plannedCatalogs.reduce(
            (newest, row) => row.sequence > newest.sequence ? row : newest,
          );
    final plannedCatalog = _plannedCatalog;
    _plans = plannedCatalog == null
        ? const []
        : WatchPlannedDown.fromCatalog(plannedCatalog).plans;
  }

  /// Applies a `routines_down` message: the routines, and the fallback list
  /// that covers them.
  ///
  /// The message is stored whole and the newest one wins, so the list the user
  /// sees updates on the next background sync with no action from them (S-004).
  Future<WatchCatalogSyncResult> applyRoutinesDown(
    Map<String, Object?> envelope,
  ) async {
    final decision = SyncProtocolValidator.evaluateOrAccept(
      _validator,
      envelope,
    );
    if (!decision.accepted) {
      return WatchCatalogSyncResult(decision: decision, applied: false);
    }

    final sent = WatchRoutinesDown.fromEnvelope(envelope);
    final cached = _catalog;
    if (cached != null && sent.generatedAt.isBefore(cached.generatedAt)) {
      return WatchCatalogSyncResult(
        decision: SyncMessageDecision(
          decision: SyncProtocolValidator.acceptDecision,
          reason:
              'an older view of the routines is not a newer truth; '
              'the catalog generated at ${utcIso(cached.generatedAt)} stands',
          respondWithSnapshot: false,
          rejections: const [],
        ),
        applied: false,
      );
    }

    _catalog = await _store.append(
      sent.toRecord(recordId: _newId(), recordedAt: _clock()),
    );
    _routines = sent.routines;
    _syncedFallback = sent.fallbackExercises;

    return WatchCatalogSyncResult(decision: decision, applied: true);
  }

  /// Applies a `planned_down` message: the plans the phone still counts as
  /// planned, newest row wins like every other catalog (plan 313).
  ///
  /// The rules run in order: validate; drop a message older than the stored
  /// plans row (an equal stamp is accepted — an older view of the plans is not
  /// a newer truth, but the same view is not older either); then store. The
  /// plans' `generatedAt` is judged only against the stored plans row — never
  /// against the routine catalog's.
  ///
  /// One deviation from the Apple rule, a technical call (plan 313 D-31303):
  /// when the incoming plan list is identical to the held one, no row is
  /// appended and the message still counts as applied. Plans ride every
  /// routines answer, and the store is append-only — one row per sync would
  /// grow without bound. A changed list, including an empty one, appends a new
  /// newest row.
  Future<WatchCatalogSyncResult> applyPlannedDown(
    Map<String, Object?> envelope,
  ) async {
    final decision = SyncProtocolValidator.evaluateOrAccept(
      _validator,
      envelope,
    );
    if (!decision.accepted) {
      return WatchCatalogSyncResult(decision: decision, applied: false);
    }

    final sent = WatchPlannedDown.fromEnvelope(envelope);
    final cached = _plannedCatalog;
    if (cached != null && sent.generatedAt.isBefore(cached.generatedAt)) {
      return WatchCatalogSyncResult(
        decision: SyncMessageDecision(
          decision: SyncProtocolValidator.acceptDecision,
          reason:
              'an older view of the plans is not a newer truth; '
              'the list generated at ${utcIso(cached.generatedAt)} stands',
          respondWithSnapshot: false,
          rejections: const [],
        ),
        applied: false,
      );
    }

    final held = jsonEncode([for (final plan in _plans) plan.toJson()]);
    final incoming = jsonEncode([for (final plan in sent.plans) plan.toJson()]);
    if (held == incoming) {
      return WatchCatalogSyncResult(decision: decision, applied: true);
    }

    _plannedCatalog = await _store.append(
      sent.toRecord(recordId: _newId(), recordedAt: _clock()),
    );
    _plans = sent.plans;

    return WatchCatalogSyncResult(decision: decision, applied: true);
  }

  /// Applies one `exercises_down` batch: stored as it arrives, and used only
  /// once every batch of its version is present (plan 312; the Apple
  /// `applyExercisesDown`).
  ///
  /// The rules run in order: validate; drop a batch older than the list the
  /// wrist holds; refuse a batch whose counts disagree with a row already stored
  /// for its version; append (idempotent: the row id is the version and the
  /// batch index); read the rows again AFTER the append, because two batches of
  /// one version can interleave at the awaits; then activate only when the
  /// version is not the active one, is not older than the active one, and is
  /// complete. A batch that completes nothing is still stored, which is what
  /// lets the next sync finish the list.
  Future<WatchExerciseBatchResult> applyExercisesDown(
    Map<String, Object?> envelope,
  ) async {
    final decision = SyncProtocolValidator.evaluateOrAccept(
      _validator,
      envelope,
    );
    if (!decision.accepted) {
      return WatchExerciseBatchResult(
        decision: decision,
        stored: false,
        activated: false,
      );
    }

    final payload = asJsonObject(envelope['payload']);
    final version = payload['catalogVersion']! as String;
    final index = payload['batchIndex']! as int;
    final sent = WatchExerciseBatchRecord(
      recordId: WatchExerciseBatchRecord.idFor(version, index),
      recordedAt: _clock(),
      catalogVersion: version,
      generatedAt: parseUtcIso(payload['generatedAt']),
      batchIndex: index,
      batchCount: payload['batchCount']! as int,
      totalCount: payload['totalCount']! as int,
      exercises: [
        for (final exercise in (payload['exercises'] as List?) ?? const [])
          asJsonObject(exercise),
      ],
    );

    WatchExerciseBatchResult outcome({
      required bool stored,
      required bool activated,
    }) => WatchExerciseBatchResult(
      decision: decision,
      stored: stored,
      activated: activated,
    );

    // Understood and dropped: an older view of the list is not a newer truth.
    final heldAt = _catalogGeneratedAt;
    if (heldAt != null && sent.generatedAt.isBefore(heldAt)) {
      return outcome(stored: false, activated: false);
    }

    final before = [
      for (final row in (await _store.readAll()).exerciseBatches)
        if (row.catalogVersion == version) row,
    ];
    if (before.any(
      (row) =>
          row.batchCount != sent.batchCount ||
          row.totalCount != sent.totalCount,
    )) {
      // The wrist already holds rows of this version that disagree with this
      // batch: refused whole.
      return outcome(stored: false, activated: false);
    }

    await _store.append(sent);

    // Read again after the append: whichever of two interleaved batches appends
    // last sees every row of the version.
    final merged = [
      for (final row in (await _store.readAll()).exerciseBatches)
        if (row.catalogVersion == version) row,
    ];

    // No await from here to the assignments: the version that activates must not
    // change under the check, and a version older than the list that is active
    // by now (a newer one may have activated across the awaits above) is not
    // activated.
    var activatingAt = sent.generatedAt;
    for (final row in merged) {
      if (row.generatedAt.isAfter(activatingAt)) activatingAt = row.generatedAt;
    }
    final activeAt = _catalogGeneratedAt;
    if (_catalogVersion == version ||
        (activeAt != null && activeAt.isAfter(activatingAt)) ||
        !_isComplete(
          merged,
          batchCount: sent.batchCount,
          totalCount: sent.totalCount,
        )) {
      return outcome(stored: true, activated: false);
    }

    _catalogList = _assemble(merged);
    _catalogVersion = version;
    _catalogGeneratedAt = activatingAt;

    await _store.pruneExerciseBatches(keepingVersion: version);
    return outcome(stored: true, activated: true);
  }

  // ---------------------------------------------------------------------------
  // Path 1 — from a routine
  // ---------------------------------------------------------------------------

  /// Starts the routine [routineId] names, exactly as its template dictates.
  ///
  /// The routine's efforts become the session's slots — one per effort, so a
  /// routine that names the same exercise twice gets two of them. Each slot
  /// carries the capabilities the phone resolved the exercise from, which is
  /// what makes the logging surface the right one without asking the phone.
  ///
  /// A routine whose Focus is a modality the wrist knows
  /// ([WatchRoutine.startModality]) starts its session with it, so the Health
  /// type, GPS and round word follow it. A routine with no or an unknown Focus
  /// starts a session with no modality, as before. A routine that fills an
  /// empty session already held keeps that session's modality: the held branch
  /// below is untouched (D-12561's EDGE was cut).
  Future<WatchSessionRecord> startFromRoutine(String routineId) async {
    final routine = _routine(routineId);
    // A routine picked while an empty session is live is what that session was
    // waiting for: the routine's slots fill it in place, in template order, and
    // the user stays where they were (D-177, S-178). Once the session has
    // exercises the user is training, and the pick is refused like any other
    // second start (S-170).
    final held = _engine.session;
    if (held != null &&
        held.status == WatchSessionStatus.active &&
        held.exercises.isEmpty) {
      var filled = held;
      for (final slot in routine.slotsFor(sessionToken(held.sessionId))) {
        filled = await _engine.insertExercise(slot, moveTo: false);
      }
      return filled;
    }
    // The session id is minted inside `createSession`, so the slots built here
    // carry the token of the id the start paths mint for the start (plan 81
    // D-9).
    return _engine.createSession(
      modality: routine.startModality,
      exercises: routine.slotsFor(sessionToken(_newId())),
    );
  }

  // ---------------------------------------------------------------------------
  // Path 2 — free workout
  // ---------------------------------------------------------------------------

  /// Starts an empty session. Exercises are added one at a time, from the
  /// fallback list or by a push from the phone.
  Future<WatchSessionRecord> startFreeWorkout() =>
      _engine.createSession(modality: null);

  /// Adds [exercise] to the live session and moves the user to it.
  ///
  /// Choosing an exercise *is* a request to do it, so the session follows the
  /// pick — unlike a push from the phone, which must not move the user
  /// mid-set.
  ///
  /// The slot's effort kind defaults to the live session's modality's kind
  /// ([WatchEffortKind.forModality]), so an exercise added to a Cardio workout
  /// logs as timed (D-31406); [effortKind] wins where it is given, and a
  /// session with no modality names none.
  Future<WatchSessionRecord> addExerciseToSession(
    WatchCatalogExercise exercise, {
    int? atIndex,
    String? effortKind,
  }) => _engine.insertExercise(
    exercise.toSlot(
      sessionExerciseId: _availableSlotId(exercise),
      effortKind:
          effortKind ?? WatchEffortKind.forModality(_engine.session?.modality),
    ),
    atIndex: atIndex,
    moveTo: true,
  );

  /// Adds [exercise] at the END of the live session and leaves the user on the
  /// exercise they were on (plan 281 D-28104: the Wear menu's Add Exercise, the
  /// Apple `addExerciseToEnd`). An empty session lands on the new slot, which
  /// is the engine's rule. Unlike [addExerciseToSession] the pick does not move
  /// the session.
  ///
  /// The slot's effort kind defaults to the live session's modality's kind, as
  /// in [addExerciseToSession] (D-31406).
  Future<WatchSessionRecord> addExerciseToEnd(WatchCatalogExercise exercise) =>
      _engine.insertExercise(
        exercise.toSlot(
          sessionExerciseId: _availableSlotId(exercise),
          effortKind: WatchEffortKind.forModality(_engine.session?.modality),
        ),
        moveTo: false,
      );

  // ---------------------------------------------------------------------------
  // Path 4 — a modality start
  // ---------------------------------------------------------------------------

  /// The modality the Start screen's grid was tapped for, waiting for the
  /// exercise that will make it a session, or null.
  String? _pendingModalityStart;
  String? get pendingModalityStart => _pendingModalityStart;

  /// The grid's tap: remembers [modality] for the pick that follows. Creates
  /// nothing, appends nothing, emits nothing — the pick is the start
  /// (D-31403).
  void beginModalityStart(String modality) {
    _pendingModalityStart = modality;
  }

  /// The picker was closed without a pick: the start mode is dropped and
  /// nothing is left behind (D-31403).
  void cancelModalityStart() {
    _pendingModalityStart = null;
  }

  /// The modality the exercise lists rank by (plan 315 D-31503, the Apple
  /// `listModality`): the pending modality start's while the live session
  /// holds no exercise, otherwise the live session's own modality, and null
  /// when there is none (then the list is one plain A-to-Z run). An ended
  /// session is no live session. A session that already holds an exercise
  /// always ranks by its own modality, so a pending start that never got
  /// cancelled cannot outlive the start it was for.
  String? get listModality {
    final held = _engine.session;
    final live = held != null && held.status == WatchSessionStatus.active
        ? held
        : null;
    final holdsExercises = live != null && live.exercises.isNotEmpty;
    final pending = _pendingModalityStart;
    if (!holdsExercises && pending != null) return pending;
    final own = live?.modality;
    return own == null || own.isEmpty ? null : own;
  }

  /// Starts a session carrying [modality] whose first and only slot is
  /// [exercise] — the grid's tap and the user's choice in one (D-31404): a tap
  /// creates nothing, the pick is the start.
  ///
  /// A live active session takes the pick as one more exercise and keeps its
  /// own modality (D-31404). A fresh start is one creation that already holds
  /// its slot, on the routine path's token rule (plan 81 D-9). No
  /// `session_started` frame is emitted: only a plan reports one.
  Future<WatchSessionRecord> startModalityWorkout(
    String modality,
    WatchCatalogExercise exercise,
  ) async {
    _pendingModalityStart = null;
    final held = _engine.session;
    if (held != null && held.status == WatchSessionStatus.active) {
      return addExerciseToSession(
        exercise,
        effortKind: WatchEffortKind.forModality(modality),
      );
    }
    final kind = WatchEffortKind.forModality(modality);
    return _engine.createSession(
      modality: modality,
      exercises: [
        exercise.toSlot(
          sessionExerciseId: exercise.slotIdFor(sessionToken(_newId())),
          effortKind: kind,
        ),
      ],
    );
  }

  /// Gives up the empty free workout when the picker was closed without a
  /// pick (D-31405): a session that holds an exercise, an ended one, or none
  /// is never touched and false is returned — no frame.
  Future<bool> cancelEmptyFreeWorkout() async {
    final held = _engine.session;
    if (held == null ||
        held.status != WatchSessionStatus.active ||
        held.exercises.isNotEmpty) {
      return false;
    }
    await _engine.abandonSession();
    return true;
  }

  // ---------------------------------------------------------------------------
  // Path 3 — from a planned session
  // ---------------------------------------------------------------------------

  /// The plans the wrist may offer for today (plan 313, D-31304): scheduled in
  /// the wrist's own day — never a fixed 24-hour span, so a clock-change day is
  /// compared by the calendar, not by elapsed milliseconds — and either a free
  /// plan or one whose routine the wrist actually holds. Ordered by scheduled
  /// time, then name, then id. Derived on every read from the wrist's own
  /// clock: no cache, no timer, so the next sync is the only thing that can
  /// change the answer mid-day.
  List<WatchPlannedSession> get startablePlannedSessions {
    final now = _clock().toLocal();
    final dayStart = DateTime(now.year, now.month, now.day);
    final dayEnd = DateTime(now.year, now.month, now.day + 1);
    final heldRoutineIds = {for (final routine in _routines) routine.routineId};
    final startable = <WatchPlannedSession>[];
    for (final plan in _plans) {
      final scheduled = DateTime.fromMillisecondsSinceEpoch(
        plan.scheduledDateMs,
      );
      final scheduledToday =
          !scheduled.isBefore(dayStart) && scheduled.isBefore(dayEnd);
      final routineKnown =
          plan.routineTemplateId == null ||
          heldRoutineIds.contains(plan.routineTemplateId);
      if (scheduledToday && routineKnown) startable.add(plan);
    }
    startable.sort((a, b) {
      final byDate = a.scheduledDateMs.compareTo(b.scheduledDateMs);
      if (byDate != 0) return byDate;
      final byName = a.name.compareTo(b.name);
      if (byName != 0) return byName;
      return a.plannedSessionId.compareTo(b.plannedSessionId);
    });
    return List.unmodifiable(startable);
  }

  /// Starts the plan [plannedSessionId] names: a routine plan through the
  /// routine's own path, a free plan through the wrist's plain free workout
  /// (plan 313, D-31305; the plan's modality is not used, as on Apple). A plan
  /// the wrist does not hold throws [StateError] — nothing started, nothing
  /// emitted.
  ///
  /// A start that changed anything reports itself with one `session_started`
  /// naming the plan and the routine it came from — including a start that
  /// filled in the empty session the wrist was already holding. A start the
  /// engine refused (a session with exercises is live) changes nothing, so it
  /// reports nothing. A report the validator refuses is swallowed: a start
  /// that could not report is still a start.
  Future<WatchSessionRecord> startPlanned(String plannedSessionId) async {
    WatchPlannedSession? plan;
    for (final row in _plans) {
      if (row.plannedSessionId == plannedSessionId) {
        plan = row;
        break;
      }
    }
    if (plan == null) {
      throw StateError(
        'no planned session "$plannedSessionId": the phone has not synced one '
        'by that id',
      );
    }

    final before = _engine.session;

    final session = plan.routineTemplateId != null
        ? await startFromRoutine(plan.routineTemplateId!)
        : await startFreeWorkout();

    final refused =
        before != null &&
        before.status == WatchSessionStatus.active &&
        before.exercises.isNotEmpty &&
        session.recordId == before.recordId;
    // A start that filled the waiting empty session in place is not refused, so
    // it reports; only a start that changed nothing stays silent.
    if (!refused) {
      try {
        _engine.emitSessionStarted(
          sessionId: session.sessionId,
          routineTemplateId: plan.routineTemplateId,
          plannedSessionId: plan.plannedSessionId,
          at: _clock(),
        );
      } on WatchEmissionRejected {
        // A start that could not report is still a start.
      }
    }

    return session;
  }

  // ---------------------------------------------------------------------------
  // Derived state
  // ---------------------------------------------------------------------------

  /// Rebuilds the exercise list from the stored batch rows: among the versions
  /// that are complete, the one with the greatest `generatedAt` (a tie goes to
  /// the greatest row sequence). No complete version means no list, which is
  /// not an error and never needs the prune to have run, so a kill between an
  /// append and its prune still restores the list the wrist had.
  void _restoreExerciseList(List<WatchExerciseBatchRecord> rows) {
    final byVersion = <String, List<WatchExerciseBatchRecord>>{};
    for (final row in rows) {
      (byVersion[row.catalogVersion] ??= []).add(row);
    }

    String? bestVersion;
    DateTime? bestAt;
    var bestSequence = 0;
    var bestRows = const <WatchExerciseBatchRecord>[];
    for (final entry in byVersion.entries) {
      final versionRows = entry.value;
      final first = versionRows.first;
      if (!_isComplete(
        versionRows,
        batchCount: first.batchCount,
        totalCount: first.totalCount,
      )) {
        continue;
      }
      var generatedAt = first.generatedAt;
      var sequence = first.sequence;
      for (final row in versionRows) {
        if (row.generatedAt.isAfter(generatedAt)) generatedAt = row.generatedAt;
        if (row.sequence > sequence) sequence = row.sequence;
      }
      final current = bestAt;
      final wins =
          current == null ||
          generatedAt.isAfter(current) ||
          (generatedAt.isAtSameMomentAs(current) && sequence > bestSequence);
      if (wins) {
        bestVersion = entry.key;
        bestAt = generatedAt;
        bestSequence = sequence;
        bestRows = versionRows;
      }
    }

    _catalogVersion = bestVersion;
    _catalogGeneratedAt = bestAt;
    _catalogList = bestVersion == null ? const [] : _assemble(bestRows);
  }

  /// Whether the rows are all of one version: every index from 0 to
  /// `batchCount - 1` present, and the exercise counts summing to `totalCount`.
  static bool _isComplete(
    List<WatchExerciseBatchRecord> rows, {
    required int batchCount,
    required int totalCount,
  }) {
    final indexes = {for (final row in rows) row.batchIndex};
    var count = 0;
    for (final row in rows) {
      count += row.exercises.length;
    }
    return indexes.length == batchCount &&
        indexes.every((index) => index >= 0 && index < batchCount) &&
        count == totalCount;
  }

  /// The exercises a complete set of rows holds, in `batchIndex` order, in the
  /// phone's order inside a batch. An entry the wrist cannot read is skipped.
  static List<WatchCatalogExercise> _assemble(
    List<WatchExerciseBatchRecord> rows,
  ) {
    final ordered = [...rows]
      ..sort((a, b) => a.batchIndex.compareTo(b.batchIndex));
    return List.unmodifiable([
      for (final row in ordered)
        for (final json in row.exercises)
          if (json['exerciseId'] is String && json['name'] is String)
            WatchCatalogExercise.fromJson(json),
    ]);
  }

  WatchRoutine _routine(String routineId) {
    for (final routine in _routines) {
      if (routine.routineId == routineId) return routine;
    }
    throw StateError(
      'no routine "$routineId": the phone has not synced one by that id',
    );
  }

  /// A slot id the session is not using yet. The same exercise may legitimately
  /// fill two slots — that is what a superset is — so a second pick gets its
  /// own id rather than being swallowed as a duplicate.
  ///
  /// The de-duplication runs on the plain bases — the session's own ids with
  /// their token removed — and the token goes back on last, so a second pick
  /// of one exercise is `sx-<id>-2~<token>` (plan 81 D-1, S-15002).
  String _availableSlotId(WatchCatalogExercise exercise) {
    final taken = {
      for (final slot
          in _engine.session?.exercises ?? const <Map<String, Object?>>[])
        _plainSlotId(slot['sessionExerciseId']),
    };

    final base = exercise.slotId;
    var free = base;
    if (taken.contains(base)) {
      for (var suffix = 2; ; suffix++) {
        final candidate = '$base-$suffix';
        if (!taken.contains(candidate)) {
          free = candidate;
          break;
        }
      }
    }
    final token = sessionToken(_engine.session?.sessionId ?? _newId());
    return '$free~$token';
  }

  /// A slot id with its session token removed — the text before the last `~`
  /// (plan 81 D-1). An id with no `~` is already plain.
  static String _plainSlotId(Object? id) {
    final text = id is String ? id : '';
    final at = text.lastIndexOf('~');
    return at < 0 ? text : text.substring(0, at);
  }

  /// The exercises the wrist used most recently, newest session first.
  ///
  /// Read out of the sessions the watch already keeps rather than written to a
  /// list of its own: a relaunch cannot lose what storage already held.
  static List<WatchCatalogExercise> _recentlyUsed(
    List<WatchSessionRecord> rows,
  ) {
    final newestPerSession = <String, WatchSessionRecord>{};
    for (final row in rows) {
      final known = newestPerSession[row.sessionId];
      if (known == null || row.sequence > known.sequence) {
        newestPerSession[row.sessionId] = row;
      }
    }

    final ordered = newestPerSession.values.toList()
      ..sort((a, b) => b.sequence.compareTo(a.sequence));

    final seen = <String>{};
    final recents = <WatchCatalogExercise>[];
    for (final session in ordered) {
      for (final slot in session.exercises) {
        final exercise = WatchCatalogExercise.fromSlot(slot);
        if (exercise != null && seen.add(exercise.exerciseId)) {
          recents.add(exercise);
        }
      }
    }
    return List.unmodifiable(recents);
  }
}
