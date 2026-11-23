/// Records the watch appends to its own storage.
///
/// The watch store is append-only (PROTOCOL.md, authority rule 1): a record is
/// written once and never rewritten, and the newest record for a key wins when
/// state is reduced from the log. A session's position therefore advances by
/// appending a new session row and a timer is paused by appending a new timer
/// row — there is no update path, which is what makes the storage contract
/// testable as append-only (`test/watch_session_engine_test.dart`, S-004).
///
/// Field names and value sets mirror the sync protocol schemas, so a record can
/// be turned into a protocol message without translation tables.
library;

import '../../core/sync_protocol/wire_timestamps.dart';

// The protocol's wire shape for a timestamp belongs to the protocol, not to the
// watch: `lib/core/sync_protocol/wire_timestamps.dart` owns it, and the watch
// tree keeps reading it through here, where its records are built.
export '../../core/sync_protocol/wire_timestamps.dart'
    show utcIso, parseUtcIso, parseOptionalUtcIso;

/// Session status values, matching `session_snapshot.payload.status`.
abstract final class WatchSessionStatus {
  static const String active = 'active';
  static const String completed = 'completed';
  static const String abandoned = 'abandoned';
}

/// Timer kinds, matching `timer_state.payload.timers` keys.
abstract final class WatchTimerKind {
  static const String rest = 'rest';
  static const String round = 'round';
  static const String hold = 'hold';
  static const String elapsed = 'elapsed';

  static const List<String> all = [rest, round, hold, elapsed];
}

/// Derived timer states, matching the protocol's `timer.state` enum. A timer's
/// state is not stored: it follows from which timestamps a record carries.
abstract final class WatchTimerState {
  static const String running = 'running';
  static const String paused = 'paused';
  static const String stopped = 'stopped';
}

/// Session lifecycle states, matching `session_lifecycle.payload.state`. The
/// watch emits these as the session moves; the phone's mirror follows them.
abstract final class WatchLifecycleState {
  static const String started = 'started';
  static const String exerciseAdvanced = 'exercise_advanced';
  static const String completed = 'completed';
  static const String abandoned = 'abandoned';
}

/// The `kind` an observation carries, matching `observations_up`'s event enum
/// (PROTOCOL.md, "Message families").
abstract final class WatchObservationKind {
  static const String set = 'set';
  static const String timed = 'timed';
  static const String round = 'round';
  static const String hold = 'hold';

  /// A food the user quick-logged. The one kind that is not tied to a session
  /// slot: it names a food and a portion, and nothing else.
  static const String nutritionQuickLog = 'nutrition_quick_log';

  /// The window between two efforts, hung on the entry it followed. It records
  /// no work in a slot, so it is not an effort: it never joins [efforts], and
  /// the set block's span and the effort debt do not see it.
  static const String rest = 'rest';

  /// How a session ended (D-16003). Stored at the instant the session ends, so
  /// a wrist that finishes its own workout still has the end to tell the phone
  /// — the phone cannot see a session it never started.
  static const String sessionEnd = 'session_end';

  /// One glass added to or removed from the day's water (plan 94 D-2). The
  /// Wear wrist emits taps (plan 290), so it is in [all]; it is never an
  /// effort, and it names the day's nutrition log as its session.
  static const String waterGlass = 'water_glass';

  /// The session's effort rating: one per session, `rating-<sessionId>`, never
  /// a slot's work (it is not in [efforts]) and never edited (D-28401).
  static const String effortRating = 'effort_rating';

  static const List<String> all = [
    set,
    timed,
    round,
    hold,
    nutritionQuickLog,
    sessionEnd,
    rest,
    effortRating,
    waterGlass,
  ];

  /// The kinds that record work done in a slot — what "an effort entry" means
  /// to a set block's span and to whether an effort rating is owed. The set a
  /// rest may hang on is one of these, and nothing else.
  static const List<String> efforts = [set, timed, round, hold];
}

/// What one tap of the water bar does: the `glassChange` of a `water_glass`
/// event (plan 94 D-2), the wire's two values.
abstract final class WatchGlassChange {
  static const String add = 'add';
  static const String remove = 'remove';

  static const List<String> all = [add, remove];
}

/// The ids the engine's own records carry.
///
/// The wrist captures facts about a session only it can observe, and names them
/// after the session they are about, so the same fact captured twice is one
/// record (D-16004) and the phone can recognise it without an index.
abstract final class WatchSessionCapture {
  static const String endPrefix = 'end-';

  /// The entryId and eventId the end of [sessionId] carries, as on Swift
  /// (`WatchRecords.swift`).
  static String sessionEndId(String sessionId) => '$endPrefix$sessionId';

  /// The entryId and eventId the effort rating of [sessionId] carries, as on
  /// Swift (`WatchRecords.swift`).
  static String effortRatingId(String sessionId) => 'rating-$sessionId';
}

/// The session id a nutrition quick-log carries when the wrist has no session
/// to put it in.
///
/// `observations_up` requires a non-empty `sessionId`, and the quick-log
/// surface is reachable with no workout running — eating is not a training
/// event. A log taken outside a session therefore names the day's nutrition
/// log rather than inventing a training session; a log taken while a session is
/// running rides that session instead, so it is part of the workout's story.
abstract final class WatchNutritionSession {
  static const String prefix = 'nutrition-';

  /// The id standalone quick-logs logged at [loggedAt] carry, in UTC.
  static String idFor(DateTime loggedAt) {
    final utc = loggedAt.toUtc();
    final month = utc.month.toString().padLeft(2, '0');
    final day = utc.day.toString().padLeft(2, '0');
    return '$prefix${utc.year}-$month-$day';
  }
}

/// What a sensor sample measures, and in which unit.
///
/// The watch stores raw readings; nothing here is derived analytics, and the
/// kinds are the vocabulary both watch clients agreed on
/// (`watch/contract/watch_sensor_contract.json`).
abstract final class WatchSensorKind {
  /// Beats per minute, at the instant the sample was taken.
  static const String heartRate = 'hr';

  /// Cumulative metres covered since the session started, as the GPS fix saw
  /// it. Each fix supersedes the one before: latest wins.
  static const String gps = 'gps';

  /// The session's distance total in metres, written when recording stops and
  /// the measurement is final.
  static const String distance = 'distance';

  /// The platform's step count since the platform workout began. Vocabulary
  /// only on this client: it keeps the kind list equal to the shared contract,
  /// and nothing here records it.
  static const String steps = 'steps';

  /// The platform workout's active energy since it began, in kilocalories,
  /// cumulative. The Wear wrist records it (plan 305); the shared contract
  /// names it for both clients.
  static const String activeEnergy = 'energy';

  static const List<String> all = [
    heartRate,
    gps,
    distance,
    steps,
    activeEnergy,
  ];
}

/// Base of every stored record — the single shape the store accepts.
///
/// Sealed on purpose: the store has exactly one mutation entry point, and it
/// takes a [WatchRecord], so no caller can smuggle in a record type the
/// append-only guard has never seen.
sealed class WatchRecord {
  const WatchRecord({
    required this.recordId,
    required this.sessionId,
    required this.recordedAt,
    this.sequence = 0,
  });

  /// Identity of this row. Appending the same id twice is a no-op, never a
  /// second row — that is what makes appends idempotent.
  final String recordId;

  final String sessionId;

  /// When the watch wrote this row, in UTC.
  final DateTime recordedAt;

  /// Append order, assigned by the store. Orders rows written in the same
  /// millisecond; it carries no other meaning.
  final int sequence;

  /// Discriminator used by the store's JSON encoding.
  String get recordType;

  /// Copy carrying the store-assigned [sequence].
  WatchRecord withSequence(int sequence);

  Map<String, Object?> toJson();

  static WatchRecord fromJson(Map<String, Object?> json) {
    final type = json['recordType'];
    return switch (type) {
      WatchSessionRecord.type => WatchSessionRecord.fromJson(json),
      WatchObservationRecord.type => WatchObservationRecord.fromJson(json),
      WatchTimerRecord.type => WatchTimerRecord.fromJson(json),
      WatchSensorSampleRecord.type => WatchSensorSampleRecord.fromJson(json),
      WatchConfirmationRecord.type => WatchConfirmationRecord.fromJson(json),
      WatchRoutineCatalogRecord.type => WatchRoutineCatalogRecord.fromJson(
        json,
      ),
      WatchPlannedCatalogRecord.type => WatchPlannedCatalogRecord.fromJson(
        json,
      ),
      WatchExerciseBatchRecord.type => WatchExerciseBatchRecord.fromJson(json),
      WatchFoodCatalogRecord.type => WatchFoodCatalogRecord.fromJson(json),
      WatchPreferencesRecord.type => WatchPreferencesRecord.fromJson(json),
      WatchBestsRecord.type => WatchBestsRecord.fromJson(json),
      WatchWaterRecord.type => WatchWaterRecord.fromJson(json),
      WatchRatingPromptRecord.type => WatchRatingPromptRecord.fromJson(json),
      _ => throw FormatException('unknown watch record type: $type'),
    };
  }
}

/// One version of a session's state. Position and status change by appending a
/// newer row; the newest row for a session id is the session.
final class WatchSessionRecord extends WatchRecord {
  const WatchSessionRecord({
    required super.recordId,
    required super.sessionId,
    required super.recordedAt,
    required this.startedAt,
    required this.modality,
    required this.source,
    required this.status,
    required this.currentExerciseIndex,
    this.exercises = const [],
    this.revision = 0,
    this.deletedEntryIds = const [],
    super.sequence,
  });

  static const String type = 'session';

  /// When the session was started — set once, on the row that created it.
  final DateTime startedAt;

  /// Modality key, or null for free training.
  final String? modality;

  /// Which device started the session: `watch` or `phone`.
  final String source;

  /// One of [WatchSessionStatus].
  final String status;

  /// Position in [exercises].
  final int currentExerciseIndex;

  /// The session's exercise slots, as the protocol's `sessionExercise` objects.
  final List<Map<String, Object?>> exercises;

  /// The phone's structure counter — bumped by one per applied structure
  /// change, so the two devices can tell at a glance whether they are looking
  /// at the same session shape. Zero until a snapshot says otherwise.
  final int revision;

  /// The entry ids the phone deleted, as the newest row knows them: the durable
  /// half of the deletion lens (plan D-113), so a relaunch rebuilds it from
  /// storage instead of forgetting it. Ids the newest snapshot carries are not
  /// in it — an entry the phone still sends exists.
  final List<String> deletedEntryIds;

  Map<String, Object?>? get currentExercise => exercises.isEmpty
      ? null
      : exercises[currentExerciseIndex.clamp(0, exercises.length - 1)];

  @override
  String get recordType => type;

  @override
  WatchSessionRecord withSequence(int sequence) => WatchSessionRecord(
    recordId: recordId,
    sessionId: sessionId,
    recordedAt: recordedAt,
    startedAt: startedAt,
    modality: modality,
    source: source,
    status: status,
    currentExerciseIndex: currentExerciseIndex,
    exercises: exercises,
    revision: revision,
    deletedEntryIds: deletedEntryIds,
    sequence: sequence,
  );

  /// The same row carrying [deletedEntryIds] as its deletion lens.
  WatchSessionRecord withDeletedEntryIds(List<String> deletedEntryIds) =>
      WatchSessionRecord(
        recordId: recordId,
        sessionId: sessionId,
        recordedAt: recordedAt,
        startedAt: startedAt,
        modality: modality,
        source: source,
        status: status,
        currentExerciseIndex: currentExerciseIndex,
        exercises: exercises,
        revision: revision,
        deletedEntryIds: deletedEntryIds,
        sequence: sequence,
      );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'startedAt': utcIso(startedAt),
    'modality': modality,
    'source': source,
    'status': status,
    'currentExerciseIndex': currentExerciseIndex,
    'exercises': exercises,
    'revision': revision,
    'deletedEntryIds': deletedEntryIds,
  };

  static WatchSessionRecord fromJson(Map<String, Object?> json) =>
      WatchSessionRecord(
        recordId: json['recordId']! as String,
        sessionId: json['sessionId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        startedAt: parseUtcIso(json['startedAt']),
        modality: json['modality'] as String?,
        source: json['source']! as String,
        status: json['status']! as String,
        currentExerciseIndex: json['currentExerciseIndex']! as int,
        exercises: ((json['exercises'] as List?) ?? const [])
            .map(asJsonObject)
            .toList(growable: false),
        revision: (json['revision'] as int?) ?? 0,
        deletedEntryIds: [
          for (final id in (json['deletedEntryIds'] as List?) ?? const [])
            id! as String,
        ],
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// One observation the watch logged. The payload is the protocol's
/// `observations_up` event verbatim, so emission needs no reconstruction.
final class WatchObservationRecord extends WatchRecord {
  const WatchObservationRecord({
    required super.recordId,
    required super.sessionId,
    required super.recordedAt,
    required this.kind,
    required this.payload,
    this.confirmedAt,
    super.sequence,
  });

  static const String type = 'observation';

  /// Effort kind: one of [WatchObservationKind] — `set`, `timed`, `round`,
  /// `hold`, or `nutrition_quick_log`.
  final String kind;

  /// The protocol event, exactly as it will be sent.
  final Map<String, Object?> payload;

  /// When the phone confirmed receipt. Set only by a
  /// [WatchConfirmationRecord]; an unconfirmed observation is retained
  /// indefinitely.
  final DateTime? confirmedAt;

  String get entryId => payload['entryId']! as String;

  String get eventId => payload['eventId']! as String;

  @override
  String get recordType => type;

  @override
  WatchObservationRecord withSequence(int sequence) =>
      _copy(sequence: sequence);

  /// The same observation, carrying the phone's [confirmedAt] receipt.
  WatchObservationRecord withConfirmation(DateTime confirmedAt) =>
      _copy(confirmedAt: confirmedAt, sequence: sequence);

  /// The same observation carrying [payload] — how a correction the phone sent
  /// reaches the surface without rewriting the stored row.
  WatchObservationRecord withPayload(Map<String, Object?> payload) =>
      WatchObservationRecord(
        recordId: recordId,
        sessionId: sessionId,
        recordedAt: recordedAt,
        kind: kind,
        payload: payload,
        confirmedAt: confirmedAt,
        sequence: sequence,
      );

  WatchObservationRecord _copy({DateTime? confirmedAt, int? sequence}) =>
      WatchObservationRecord(
        recordId: recordId,
        sessionId: sessionId,
        recordedAt: recordedAt,
        kind: kind,
        payload: payload,
        confirmedAt: confirmedAt ?? this.confirmedAt,
        sequence: sequence ?? this.sequence,
      );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'kind': kind,
    'payload': payload,
  };

  static WatchObservationRecord fromJson(Map<String, Object?> json) =>
      WatchObservationRecord(
        recordId: json['recordId']! as String,
        sessionId: json['sessionId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        kind: json['kind']! as String,
        payload: asJsonObject(json['payload']),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// One version of a timer's state. Timestamps only: remaining time is never
/// stored, because a stored countdown is wrong the moment the watch sleeps.
final class WatchTimerRecord extends WatchRecord {
  const WatchTimerRecord({
    required super.recordId,
    required super.sessionId,
    required super.recordedAt,
    required this.kind,
    required this.startedAt,
    this.pausedAt,
    this.stoppedAt,
    this.accumulatedPauseMs = 0,
    this.plannedDurationMs,
    this.sessionExerciseId,
    super.sequence,
  });

  static const String type = 'timer';

  /// One of [WatchTimerKind].
  final String kind;

  final DateTime startedAt;

  /// When the current pause began, or null while the timer runs.
  final DateTime? pausedAt;

  final DateTime? stoppedAt;

  /// Total length of every pause that has already ended.
  final int accumulatedPauseMs;

  /// Planned length, when the timer counts down. Null for elapsed timers.
  final int? plannedDurationMs;

  /// The exercise slot the timer is for, or null for a rest and for a row
  /// written before the field existed (D-2/D-5).
  final String? sessionExerciseId;

  /// One of [WatchTimerState], derived from which timestamps are present.
  String get state {
    if (stoppedAt != null) return WatchTimerState.stopped;
    if (pausedAt != null) return WatchTimerState.paused;
    return WatchTimerState.running;
  }

  @override
  String get recordType => type;

  @override
  WatchTimerRecord withSequence(int sequence) => WatchTimerRecord(
    recordId: recordId,
    sessionId: sessionId,
    recordedAt: recordedAt,
    kind: kind,
    startedAt: startedAt,
    pausedAt: pausedAt,
    stoppedAt: stoppedAt,
    accumulatedPauseMs: accumulatedPauseMs,
    plannedDurationMs: plannedDurationMs,
    sessionExerciseId: sessionExerciseId,
    sequence: sequence,
  );

  /// The protocol's `timer` object for this record.
  Map<String, Object?> toTimerJson() => {
    'kind': kind,
    'state': state,
    'startedAt': utcIso(startedAt),
    if (pausedAt != null) 'pausedAt': utcIso(pausedAt!),
    if (stoppedAt != null) 'stoppedAt': utcIso(stoppedAt!),
    'accumulatedPauseMs': accumulatedPauseMs,
    // A rest is a count-up (docs/global_conventions.md, rest rule): a row
    // written before that had a length still stores one, and the wire refuses
    // it, so the frame never carries it.
    if (plannedDurationMs != null && kind != 'rest')
      'plannedDurationMs': plannedDurationMs,
    // A rest belongs to no slot, and the wire's timer allows the field on
    // every kind but carries it only where it means something.
    if (sessionExerciseId != null && kind != 'rest')
      'sessionExerciseId': sessionExerciseId,
  };

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'kind': kind,
    'startedAt': utcIso(startedAt),
    'pausedAt': pausedAt == null ? null : utcIso(pausedAt!),
    'stoppedAt': stoppedAt == null ? null : utcIso(stoppedAt!),
    'accumulatedPauseMs': accumulatedPauseMs,
    'plannedDurationMs': plannedDurationMs,
    'sessionExerciseId': sessionExerciseId,
  };

  static WatchTimerRecord fromJson(Map<String, Object?> json) =>
      WatchTimerRecord(
        recordId: json['recordId']! as String,
        sessionId: json['sessionId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        kind: json['kind']! as String,
        startedAt: parseUtcIso(json['startedAt']),
        pausedAt: parseOptionalUtcIso(json['pausedAt']),
        stoppedAt: parseOptionalUtcIso(json['stoppedAt']),
        accumulatedPauseMs: (json['accumulatedPauseMs'] as int?) ?? 0,
        plannedDurationMs: json['plannedDurationMs'] as int?,
        sessionExerciseId: json['sessionExerciseId'] as String?,
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// One reading a platform sensor produced during a session.
///
/// Samples are records like any other: appended once, never rewritten, and read
/// back by [WatchSessionEngine.sensorSamples] after a relaunch. A reading is
/// therefore a fact with a timestamp, not a value held in memory — the watch can
/// be killed mid-run and the distance it had measured is still there.
///
/// Nothing here is emitted to the phone as a message of its own. The distance a
/// session covers travels as the `distanceMeters` of the effort that was logged,
/// which is the protocol's own field, so the phone needs no new message type and
/// no second source of truth for how far the user went.
final class WatchSensorSampleRecord extends WatchRecord {
  const WatchSensorSampleRecord({
    required super.recordId,
    required super.sessionId,
    required super.recordedAt,
    required this.kind,
    required this.value,
    super.sequence,
  });

  static const String type = 'sensor_sample';

  /// One of [WatchSensorKind]. [value]'s unit follows from it.
  final String kind;

  /// Beats per minute, cumulative metres, or the settled total — see
  /// [WatchSensorKind].
  final double value;

  /// The record id for a reading of [kind] taken at [at].
  ///
  /// Derived rather than random so that a reading delivered twice — a replay, a
  /// duplicate callback from the sensor — is the same row and not a second one.
  static String sampleId({
    required String sessionId,
    required String kind,
    required DateTime at,
  }) => 'sen-$sessionId-$kind-${at.toUtc().millisecondsSinceEpoch}';

  @override
  String get recordType => type;

  @override
  WatchSensorSampleRecord withSequence(int sequence) => WatchSensorSampleRecord(
    recordId: recordId,
    sessionId: sessionId,
    recordedAt: recordedAt,
    kind: kind,
    value: value,
    sequence: sequence,
  );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'kind': kind,
    'value': value,
  };

  static WatchSensorSampleRecord fromJson(Map<String, Object?> json) =>
      WatchSensorSampleRecord(
        recordId: json['recordId']! as String,
        sessionId: json['sessionId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        kind: json['kind']! as String,
        value: (json['value']! as num).toDouble(),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// The phone's receipt for observations it has already recorded.
///
/// Confirmation is appended rather than written onto the observation row: the
/// watch must remember what it may drop across a relaunch, and it must do so
/// without rewriting a synced record.
final class WatchConfirmationRecord extends WatchRecord {
  const WatchConfirmationRecord({
    required super.recordId,
    required super.sessionId,
    required super.recordedAt,
    required this.observationIds,
    super.sequence,
  });

  static const String type = 'confirmation';

  /// Record ids of the observations the phone acknowledged.
  final List<String> observationIds;

  /// The receipt's instant — the store hands it to each named observation as
  /// its `confirmedAt`.
  DateTime get confirmedAt => recordedAt;

  @override
  String get recordType => type;

  @override
  WatchConfirmationRecord withSequence(int sequence) => WatchConfirmationRecord(
    recordId: recordId,
    sessionId: sessionId,
    recordedAt: recordedAt,
    observationIds: observationIds,
    sequence: sequence,
  );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'observationIds': observationIds,
  };

  static WatchConfirmationRecord fromJson(Map<String, Object?> json) =>
      WatchConfirmationRecord(
        recordId: json['recordId']! as String,
        sessionId: json['sessionId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        observationIds: ((json['observationIds'] as List?) ?? const [])
            .cast<String>(),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// The reference data the phone sends down: the user's routines and the
/// fallback exercise list the wrist may log without reaching the phone.
///
/// A catalog row carries no session, which is why its `sessionId` is empty — it
/// belongs to the watch, not to any one workout. Like every other row it is
/// append-only: a sync writes a new catalog and the newest one wins, so the
/// version the user had before a sync is still readable afterwards.
///
/// What the wrist itself used recently is *not* stored here: it is derived from
/// the sessions the watch already kept, which is one less thing that can drift.
final class WatchRoutineCatalogRecord extends WatchRecord {
  const WatchRoutineCatalogRecord({
    required super.recordId,
    required super.recordedAt,
    required this.generatedAt,
    this.routines = const [],
    this.fallbackExercises = const [],
    super.sequence,
  }) : super(sessionId: '');

  static const String type = 'routine_catalog';

  /// When the phone generated this view of the routines. A message older than
  /// the cached one is not a newer truth, so it is ignored.
  final DateTime generatedAt;

  /// The routines as `routines_down` carried them: routine → segments →
  /// efforts → per-metric targets.
  final List<Map<String, Object?>> routines;

  /// The phone's fallback exercise list, in the phone's order.
  final List<Map<String, Object?>> fallbackExercises;

  @override
  String get recordType => type;

  @override
  WatchRoutineCatalogRecord withSequence(int sequence) =>
      WatchRoutineCatalogRecord(
        recordId: recordId,
        recordedAt: recordedAt,
        generatedAt: generatedAt,
        routines: routines,
        fallbackExercises: fallbackExercises,
        sequence: sequence,
      );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'generatedAt': utcIso(generatedAt),
    'routines': routines,
    'fallbackExercises': fallbackExercises,
  };

  static WatchRoutineCatalogRecord fromJson(Map<String, Object?> json) =>
      WatchRoutineCatalogRecord(
        recordId: json['recordId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        generatedAt: parseUtcIso(json['generatedAt']),
        routines: ((json['routines'] as List?) ?? const [])
            .map(asJsonObject)
            .toList(growable: false),
        fallbackExercises: ((json['fallbackExercises'] as List?) ?? const [])
            .map(asJsonObject)
            .toList(growable: false),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// The planned sessions the phone sends down (plan 313): the plans the wrist
/// may still start, as `planned_down` carried them.
///
/// The same shape of row as [WatchRoutineCatalogRecord]: it is the phone's
/// data, the watch only reads it, and it belongs to no session — so its
/// `sessionId` is empty. Like every other row it is append-only: a sync writes
/// a new row and the newest one wins, so the list the user had before a sync is
/// still readable afterwards.
final class WatchPlannedCatalogRecord extends WatchRecord {
  const WatchPlannedCatalogRecord({
    required super.recordId,
    required super.recordedAt,
    required this.generatedAt,
    this.plans = const [],
    super.sequence,
  }) : super(sessionId: '');

  static const String type = 'planned_catalog';

  /// When the phone generated this view of the plans. A message older than
  /// the cached one is not a newer truth, so it is ignored.
  final DateTime generatedAt;

  /// The plans as `planned_down` carried them, in the phone's order.
  final List<Map<String, Object?>> plans;

  @override
  String get recordType => type;

  @override
  WatchPlannedCatalogRecord withSequence(int sequence) =>
      WatchPlannedCatalogRecord(
        recordId: recordId,
        recordedAt: recordedAt,
        generatedAt: generatedAt,
        plans: plans,
        sequence: sequence,
      );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'generatedAt': utcIso(generatedAt),
    'plans': plans,
  };

  static WatchPlannedCatalogRecord fromJson(Map<String, Object?> json) =>
      WatchPlannedCatalogRecord(
        recordId: json['recordId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        generatedAt: parseUtcIso(json['generatedAt']),
        plans: ((json['plans'] as List?) ?? const [])
            .map(asJsonObject)
            .toList(growable: false),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// One batch of the phone's exercise list the wrist may log without reaching
/// the phone (plan 312): a slice of the fallback list, keyed by the catalog
/// version the wrist has activated.
///
/// The same shape of row as [WatchRoutineCatalogRecord]: it is the phone's
/// data, the watch only reads it, and it belongs to no session — so its
/// `sessionId` is empty. The batches carry the `catalogExercise` json the
/// phone sent, untouched, so fields the wrist does not use yet survive the
/// round trip.
final class WatchExerciseBatchRecord extends WatchRecord {
  const WatchExerciseBatchRecord({
    required super.recordId,
    required super.recordedAt,
    required this.catalogVersion,
    required this.generatedAt,
    required this.batchIndex,
    required this.batchCount,
    required this.totalCount,
    this.exercises = const [],
    super.sequence,
  }) : super(sessionId: '');

  static const String type = 'exercise_batch';

  /// The catalog version these batches belong to: every batch of one version
  /// carries the same [generatedAt], and a batch of another version is stale.
  final String catalogVersion;

  /// When the phone generated this view of the exercise list.
  final DateTime generatedAt;

  /// This batch's zero-based position in the version's batches.
  final int batchIndex;

  /// How many batches the version holds in total.
  final int batchCount;

  /// How many exercises the version holds across all its batches.
  final int totalCount;

  /// This batch's exercises, the phone's `catalogExercise` json untouched.
  final List<Map<String, Object?>> exercises;

  /// The id of the [batchIndex]th batch of [catalogVersion]: re-sending a
  /// batch re-appends the same row.
  static String idFor(String catalogVersion, int batchIndex) =>
      'exb-$catalogVersion-$batchIndex';

  @override
  String get recordType => type;

  @override
  WatchExerciseBatchRecord withSequence(int sequence) =>
      WatchExerciseBatchRecord(
        recordId: recordId,
        recordedAt: recordedAt,
        catalogVersion: catalogVersion,
        generatedAt: generatedAt,
        batchIndex: batchIndex,
        batchCount: batchCount,
        totalCount: totalCount,
        exercises: exercises,
        sequence: sequence,
      );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'generatedAt': utcIso(generatedAt),
    'catalogVersion': catalogVersion,
    'batchIndex': batchIndex,
    'batchCount': batchCount,
    'totalCount': totalCount,
    'exercises': exercises,
  };

  static WatchExerciseBatchRecord fromJson(Map<String, Object?> json) =>
      WatchExerciseBatchRecord(
        recordId: json['recordId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        generatedAt: parseUtcIso(json['generatedAt']),
        catalogVersion: json['catalogVersion']! as String,
        batchIndex: json['batchIndex']! as int,
        batchCount: json['batchCount']! as int,
        totalCount: json['totalCount']! as int,
        exercises: ((json['exercises'] as List?) ?? const [])
            .map(asJsonObject)
            .toList(growable: false),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// The reference data a `foods_down` message carries: the foods the wrist may
/// quick-log, and the categories that order them.
///
/// The same shape of row as [WatchRoutineCatalogRecord] and for the same
/// reason: it is the phone's data, the watch only reads it, and it belongs to
/// no session — so its `sessionId` is empty and a sync appends a new row rather
/// than editing the one before it. What the wrist itself logged recently is
/// *not* stored here either: it is derived from the observations the store
/// already holds.
final class WatchFoodCatalogRecord extends WatchRecord {
  const WatchFoodCatalogRecord({
    required super.recordId,
    required super.recordedAt,
    required this.generatedAt,
    this.foods = const [],
    this.categories = const [],
    super.sequence,
  }) : super(sessionId: '');

  static const String type = 'food_catalog';

  /// When the phone generated this view of the food list. A message older than
  /// the cached one is not a newer truth, so it is ignored.
  final DateTime generatedAt;

  /// The foods as `foods_down` carried them, in the phone's own array order —
  /// which is not the order the wrist shows: the derivation reorders them.
  final List<Map<String, Object?>> foods;

  /// The phone's active food categories, in the phone's own array order.
  final List<Map<String, Object?>> categories;

  @override
  String get recordType => type;

  @override
  WatchFoodCatalogRecord withSequence(int sequence) => WatchFoodCatalogRecord(
    recordId: recordId,
    recordedAt: recordedAt,
    generatedAt: generatedAt,
    foods: foods,
    categories: categories,
    sequence: sequence,
  );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'generatedAt': utcIso(generatedAt),
    'foods': foods,
    'categories': categories,
  };

  static WatchFoodCatalogRecord fromJson(Map<String, Object?> json) =>
      WatchFoodCatalogRecord(
        recordId: json['recordId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        generatedAt: parseUtcIso(json['generatedAt']),
        foods: ((json['foods'] as List?) ?? const [])
            .map(asJsonObject)
            .toList(growable: false),
        categories: ((json['categories'] as List?) ?? const [])
            .map(asJsonObject)
            .toList(growable: false),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// One copy of the phone's settings, as a `preferences_down` carried it (plan
/// 283a, D-28301).
///
/// Reference data like the catalogs: it belongs to no session (`sessionId` is
/// empty), a newer copy is a newer row, and the copy with the latest
/// [generatedAt] applies. Mirrors the Apple client's `WatchPreferencesRecord`.
final class WatchPreferencesRecord extends WatchRecord {
  const WatchPreferencesRecord({
    required super.recordId,
    required super.recordedAt,
    required this.generatedAt,
    required this.effortRatingPrompt,
    required this.restPingSeconds,
    this.accentColorHex,
    this.weightUnit,
    this.distanceUnit,
    super.sequence,
  }) : super(sessionId: '');

  static const String type = 'preferences';

  /// When the phone generated this copy. An older copy that arrives late is
  /// not a newer truth.
  final DateTime generatedAt;

  /// Whether a session the wrist ends asks for the session effort rating.
  final bool effortRatingPrompt;

  /// How often a rest pings, in whole seconds; 0 is Off.
  final int restPingSeconds;

  /// The phone's theme accent as `#RRGGBB`, or null when the copy carried none.
  final String? accentColorHex;

  /// `kg` or `lbs`, or null when the copy carried none.
  final String? weightUnit;

  /// `km` or `miles`, or null when the copy carried none.
  final String? distanceUnit;

  @override
  String get recordType => type;

  @override
  WatchPreferencesRecord withSequence(int sequence) => WatchPreferencesRecord(
    recordId: recordId,
    recordedAt: recordedAt,
    generatedAt: generatedAt,
    effortRatingPrompt: effortRatingPrompt,
    restPingSeconds: restPingSeconds,
    accentColorHex: accentColorHex,
    weightUnit: weightUnit,
    distanceUnit: distanceUnit,
    sequence: sequence,
  );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'generatedAt': utcIso(generatedAt),
    'effortRatingPrompt': effortRatingPrompt,
    'restPingSeconds': restPingSeconds,
    // An absent key stays absent, so a later read keeps the default look and
    // units rather than an earlier copy's.
    'accentColorHex': ?accentColorHex,
    'weightUnit': ?weightUnit,
    'distanceUnit': ?distanceUnit,
  };

  static WatchPreferencesRecord fromJson(Map<String, Object?> json) =>
  WatchPreferencesRecord(
    recordId: json['recordId']! as String,
    recordedAt: parseUtcIso(json['recordedAt']),
    generatedAt: parseUtcIso(json['generatedAt']),
    effortRatingPrompt: (json['effortRatingPrompt'] as bool?) ?? false,
    restPingSeconds: (json['restPingSeconds'] as int?) ?? 0,
    accentColorHex: json['accentColorHex'] as String?,
    weightUnit: json['weightUnit'] as String?,
    distanceUnit: json['distanceUnit'] as String?,
    sequence: (json['sequence'] as int?) ?? 0,
  );
}

/// One frame of the phone's standing bests, as a `bests_down` carried it (plan
/// 288, D-28801).
///
/// Reference data like the catalogs: it belongs to no session (`sessionId` is
/// empty), the frame with the latest [generatedAt] applies, and the store keeps
/// only that one (`WatchSessionStore.pruneBests`). [entries] is the frame's
/// `bests` array verbatim: the wrist parses it once when it arrives and never
/// edits a number. Mirrors the Apple client's `WatchBestsRecord`.
final class WatchBestsRecord extends WatchRecord {
  const WatchBestsRecord({
    required super.recordId,
    required super.recordedAt,
    required this.generatedAt,
    this.entries = const [],
    super.sequence,
  }) : super(sessionId: '');

  static const String type = 'bests';

  /// When the phone generated this frame. An older frame that arrives late is
  /// not a newer truth.
  final DateTime generatedAt;

  /// The frame's `bests` entries: an `exerciseId` and at least one of
  /// `e1rmKg` and `repsBest`.
  final List<Map<String, Object?>> entries;

  @override
  String get recordType => type;

  @override
  WatchBestsRecord withSequence(int sequence) => WatchBestsRecord(
    recordId: recordId,
    recordedAt: recordedAt,
    generatedAt: generatedAt,
    entries: entries,
    sequence: sequence,
  );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'generatedAt': utcIso(generatedAt),
    'entries': entries,
  };

  static WatchBestsRecord fromJson(Map<String, Object?> json) =>
      WatchBestsRecord(
        recordId: json['recordId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        generatedAt: parseUtcIso(json['generatedAt']),
        entries: ((json['entries'] as List?) ?? const [])
            .map(asJsonObject)
            .toList(growable: false),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// One frame of the phone's day of water, as a `water_down` carried it (plan
/// 290, D-29001).
///
/// Reference data like the bests: it belongs to no session (`sessionId` is
/// empty), the frame with the latest [generatedAt] applies, and the store keeps
/// only that one (`WatchSessionStore.pruneWater`). The wrist never stores a
/// count of its own: the number it shows is computed from this frame and its
/// own taps on every read. Mirrors the Apple client's `WatchWaterRecord`.
final class WatchWaterRecord extends WatchRecord {
  const WatchWaterRecord({
    required super.recordId,
    required super.recordedAt,
    required this.generatedAt,
    required this.day,
    required this.glasses,
    this.appliedTapIds = const [],
    super.sequence,
  }) : super(sessionId: '');

  static const String type = 'water';

  /// When the phone generated this frame. An older frame that arrives late is
  /// not a newer truth.
  final DateTime generatedAt;

  /// The phone's local calendar day the count is for, `YYYY-MM-DD`.
  final String day;

  /// The phone's whole-glass count for [day].
  final int glasses;

  /// The ids of the wrist's glass taps that [glasses] already includes, in the
  /// order the phone listed them.
  final List<String> appliedTapIds;

  @override
  String get recordType => type;

  @override
  WatchWaterRecord withSequence(int sequence) => WatchWaterRecord(
    recordId: recordId,
    recordedAt: recordedAt,
    generatedAt: generatedAt,
    day: day,
    glasses: glasses,
    appliedTapIds: appliedTapIds,
    sequence: sequence,
  );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
    'generatedAt': utcIso(generatedAt),
    'day': day,
    'glasses': glasses,
    'appliedTapIds': appliedTapIds,
  };

  static WatchWaterRecord fromJson(Map<String, Object?> json) =>
      WatchWaterRecord(
        recordId: json['recordId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        generatedAt: parseUtcIso(json['generatedAt']),
        day: json['day']! as String,
        glasses: json['glasses']! as int,
        appliedTapIds: [
          for (final id in (json['appliedTapIds'] as List?) ?? const [])
            id as String,
        ],
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// The wrist's own note that its End owed a session an effort rating (plan 284,
/// D-28402). Written when the End happens, so a kill before the answer still
/// asks at the next launch. It is answered by the session's `effort_rating`
/// observation, never by a second row.
final class WatchRatingPromptRecord extends WatchRecord {
  const WatchRatingPromptRecord({
    required super.recordId,
    required super.sessionId,
    required super.recordedAt,
    super.sequence,
  });

  static const String type = 'rating_prompt';

  /// The one id a session's prompt is stored under, so noting it twice is a
  /// store no-op.
  static String recordIdFor(String sessionId) => 'prompt-$sessionId';

  @override
  String get recordType => type;

  @override
  WatchRatingPromptRecord withSequence(int sequence) => WatchRatingPromptRecord(
    recordId: recordId,
    sessionId: sessionId,
    recordedAt: recordedAt,
    sequence: sequence,
  );

  @override
  Map<String, Object?> toJson() => {
    'recordType': type,
    'recordId': recordId,
    'sessionId': sessionId,
    'recordedAt': utcIso(recordedAt),
    'sequence': sequence,
  };

  static WatchRatingPromptRecord fromJson(Map<String, Object?> json) =>
      WatchRatingPromptRecord(
        recordId: json['recordId']! as String,
        sessionId: json['sessionId']! as String,
        recordedAt: parseUtcIso(json['recordedAt']),
        sequence: (json['sequence'] as int?) ?? 0,
      );
}

/// Narrows a decoded JSON value to a string-keyed map.
Map<String, Object?> asJsonObject(Object? value) =>
    (value as Map).cast<String, Object?>();
