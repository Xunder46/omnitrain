/// The reference data a `routines_down` message carries, in the shapes the
/// wrist reasons about.
///
/// The store keeps the phone's JSON as it arrived ([WatchRoutineCatalogRecord]);
/// these types are the view the start paths read it through — a synced routine
/// can be listed, turned into session slots, and checked for the exercises it
/// needs to stay loggable with the phone unreachable.
///
/// Nothing here is the watch's own data: routines are the phone's to own and
/// the wrist's to read (PROTOCOL.md, authority rule 2).
library;

import '../../core/constants/capability.dart' show ExerciseCapability;
import '../../core/constants/modality_config.dart' show ModalityConfig;

import '../sensors/watch_platform_workout.dart';
import '../session/watch_records.dart';

/// The per-session suffix the wrist appends to every slot id it mints (plan 81
/// D-1): the first 8 characters of the source id, or the whole id when it is
/// shorter. Production session ids are UUIDs, so the token never contains `~`
/// and a slot id's last `~` segment is always the token.
String sessionToken(String id) => id.length <= 8 ? id : id.substring(0, 8);

/// The effort kinds a slot may declare, and the order a slot with none is
/// resolved in. A local copy of `WatchEffortKind.declared` and
/// `WatchEffortKind.kindPrecedence` (`../logging/watch_logging_state.dart`):
/// importing it here would close a cycle, because the logging state reads this
/// catalog's `roundSeconds` for its period length (plan 330).
const _declaredEffortKinds = ['set', 'timed', 'round', 'drill'];
const _effortKindPrecedence = [
  ExerciseCapability.hold,
  ExerciseCapability.rounds,
  ExerciseCapability.reps,
  ExerciseCapability.sets,
  ExerciseCapability.load,
  ExerciseCapability.time,
  ExerciseCapability.distance,
];

/// The kind a slot resolves to: its declared kind when that is one the wrist
/// knows, else the kind its capabilities resolve to, else a set — the same
/// resolution the logging surface renders the slot with.
String _governingEffortKind(String? declared, List<String> capabilities) {
  if (declared != null && _declaredEffortKinds.contains(declared)) {
    return declared;
  }
  for (final capability in _effortKindPrecedence) {
    if (capabilities.contains(capability)) {
      return ModalityConfig.effortKindFromMetric(capability);
    }
  }
  return 'set';
}

/// A catalog exercise: what it is, not where it sits in a session.
class WatchCatalogExercise {
  const WatchCatalogExercise({
    required this.exerciseId,
    required this.name,
    required this.capabilities,
    this.roundDurationSecs,
    this.recommendedFor = const [],
  });

  factory WatchCatalogExercise.fromJson(Map<String, Object?> json) =>
      WatchCatalogExercise(
        exerciseId: json['exerciseId']! as String,
        name: json['name']! as String,
        capabilities: _capabilities(json['capabilities']),
        roundDurationSecs: roundSeconds(json['roundDurationSecs']),
        recommendedFor: _capabilities(json['recommendedFor']),
      );

  /// The exercise a session slot holds, or null when the slot is malformed.
  static WatchCatalogExercise? fromSlot(Map<String, Object?> slot) {
    final exerciseId = slot['exerciseId'];
    final name = slot['name'];
    if (exerciseId is! String || name is! String) return null;
    return WatchCatalogExercise(
      exerciseId: exerciseId,
      name: name,
      capabilities: _capabilities(slot['capabilities']),
      roundDurationSecs: roundSeconds(slot['roundDurationSecs']),
    );
  }

  /// A wire number as a length in whole seconds, or null when it is missing or
  /// below the one second the schema accepts: a length the phone did not write
  /// is not one the wrist reads.
  static int? roundSeconds(Object? value) =>
      value is num && value >= 1 ? value.toInt() : null;

  /// A `targets.durationMs` value as whole seconds, or null when it is missing,
  /// not numeric or not positive: rounded to the nearest second, never below one.
  static int? roundSecondsFromMillis(Object? value) {
    if (value is! num || value <= 0) return null;
    final seconds = (value / 1000).round();
    return seconds < 1 ? 1 : seconds;
  }

  static List<String> _capabilities(Object? value) =>
      ((value as List?) ?? const []).whereType<String>().toList(
        growable: false,
      );

  final String exerciseId;
  final String name;

  /// The capability flags the effort kind and the metric rows are derived from.
  final List<String> capabilities;

  /// The length, in whole seconds, a period of this exercise counts down from,
  /// when the phone sent one (plan 330; never below 1).
  final int? roundDurationSecs;

  /// The modalities the phone recommends the exercise for, as the phone sent
  /// them; empty when the phone did not send one (plan 312).
  final List<String> recommendedFor;

  /// The slot id this exercise takes when the user picks it for a session.
  /// Distinct from the ids the phone chooses, which is what lets a pushed
  /// exercise and a picked one of the same kind sit side by side.
  String get slotId => 'sx-$exerciseId';

  /// The id the wrist mints for a live session: the base id with the session's
  /// token appended, so two sessions never share a slot id (plan 81 D-1). The
  /// menu and the picker keep reading the plain base.
  String slotIdFor(String token) => '$slotId~$token';

  /// This exercise with [recommendedFor] in place of its own: the phone's list
  /// is where a recommendation comes from, and an exercise that reached the
  /// wrist some other way (a recent, a routine's effort) carries none (plan
  /// 315, the Apple `carrying`).
  WatchCatalogExercise carrying({
    required List<String> recommendedFor,
  }) => WatchCatalogExercise(
    exerciseId: exerciseId,
    name: name,
    capabilities: capabilities,
    roundDurationSecs: roundDurationSecs,
    recommendedFor: recommendedFor,
  );

  /// This exercise as a protocol `sessionExercise` slot.
  ///
  /// [effortKind] is the routine's declared kind, and only a routine has one:
  /// a slot without it carries no `effortKind` at all, and the receiver
  /// resolves the kind from the capabilities (PROTOCOL.md, `sessionExercise`).
  ///
  /// [roundDurationSecs] is the length the slot's period counts down from, and
  /// it rides with the kind that owns it: [effortKind] when it is one the wrist
  /// knows, the capabilities otherwise — the same resolution the logging
  /// surface renders the slot with — and only a round carries a length at all
  /// (plan 330). A timed effort holding a `durationMs` target is a count-up, so
  /// it gets none.
  Map<String, Object?> toSlot({
    String? sessionExerciseId,
    String? effortKind,
    int? roundDurationSecs,
  }) {
    final slot = {
      'sessionExerciseId': sessionExerciseId ?? slotId,
      'exerciseId': exerciseId,
      'name': name,
      'capabilities': capabilities,
      'effortKind': ?effortKind,
    };
    final governing = _governingEffortKind(effortKind, capabilities);
    final seconds = roundDurationSecs ?? this.roundDurationSecs;
    if (governing == 'round' && seconds != null && seconds >= 1) {
      slot['roundDurationSecs'] = seconds;
    }
    return slot;
  }

  Map<String, Object?> toJson() => {
    'exerciseId': exerciseId,
    'name': name,
    'capabilities': capabilities,
    if (roundDurationSecs != null) 'roundDurationSecs': roundDurationSecs,
    if (recommendedFor.isNotEmpty) 'recommendedFor': recommendedFor,
  };
}

/// One planned effort inside a routine segment: what to do and how much of it.
class WatchRoutineEffort {
  const WatchRoutineEffort({
    required this.effortId,
    required this.exerciseId,
    required this.exerciseName,
    required this.effortKind,
    required this.capabilities,
    this.targets = const {},
  });

  factory WatchRoutineEffort.fromJson(Map<String, Object?> json) =>
      WatchRoutineEffort(
        effortId: json['effortId']! as String,
        exerciseId: json['exerciseId']! as String,
        exerciseName: json['exerciseName']! as String,
        effortKind: json['effortKind']! as String,
        capabilities: WatchCatalogExercise._capabilities(json['capabilities']),
        targets: asJsonObject(json['targets'] ?? const {}),
      );

  final String effortId;
  final String exerciseId;
  final String exerciseName;

  /// The phone's effort kind for this effort — `set`, `timed`, `round`, or
  /// `drill`.
  final String effortKind;

  final List<String> capabilities;

  /// Per-metric targets, keyed the way the protocol keys them.
  final Map<String, Object?> targets;

  /// The slot this effort becomes when the routine is started, carrying
  /// [token] — the session's — in its id (plan 81 D-1). Keyed by effort, so a
  /// routine that benches in two segments yields two slots — and carrying the
  /// routine's declared effort kind, which is the one the wrist renders (a
  /// Plank in an isometric routine is timed because the routine says so, not
  /// because a capability suggests otherwise).
  /// A round effort's period length is the routine's own prescription —
  /// `targets.durationMs`, which is how the phone sends a round's length
  /// (plan 330) — and an effort with no such target carries none: the wrist's
  /// preset stays the only other source.
  Map<String, Object?> slotFor(String token) => catalogExercise.toSlot(
    sessionExerciseId: 'sx-$effortId~$token',
    effortKind: effortKind,
    roundDurationSecs: effortKind == 'round'
        ? WatchCatalogExercise.roundSecondsFromMillis(targets['durationMs'])
        : null,
  );

  /// This effort as a catalog exercise, for the fallback list.
  WatchCatalogExercise get catalogExercise => WatchCatalogExercise(
    exerciseId: exerciseId,
    name: exerciseName,
    capabilities: capabilities,
  );

  Map<String, Object?> toJson() => {
    'effortId': effortId,
    'exerciseId': exerciseId,
    'exerciseName': exerciseName,
    'effortKind': effortKind,
    'capabilities': capabilities,
    'targets': targets,
  };
}

/// One segment of a routine: a named run of efforts.
class WatchRoutineSegment {
  const WatchRoutineSegment({
    required this.segmentId,
    required this.name,
    required this.efforts,
  });

  factory WatchRoutineSegment.fromJson(Map<String, Object?> json) =>
      WatchRoutineSegment(
        segmentId: json['segmentId']! as String,
        name: json['name']! as String,
        efforts: ((json['efforts'] as List?) ?? const [])
            .map(asJsonObject)
            .map(WatchRoutineEffort.fromJson)
            .toList(growable: false),
      );

  final String segmentId;
  final String name;
  final List<WatchRoutineEffort> efforts;

  Map<String, Object?> toJson() => {
    'segmentId': segmentId,
    'name': name,
    'efforts': [for (final effort in efforts) effort.toJson()],
  };
}

/// A reusable workout template, as the phone sent it.
class WatchRoutine {
  const WatchRoutine({
    required this.routineId,
    required this.name,
    required this.updatedAt,
    required this.segments,
    this.focusModality,
  });

  factory WatchRoutine.fromJson(Map<String, Object?> json) => WatchRoutine(
    routineId: json['routineId']! as String,
    name: json['name']! as String,
    updatedAt: parseUtcIso(json['updatedAt']),
    segments: ((json['segments'] as List?) ?? const [])
        .map(asJsonObject)
        .map(WatchRoutineSegment.fromJson)
        .toList(growable: false),
    focusModality:
        json['focusModality'] is String &&
            (json['focusModality'] as String).isNotEmpty
        ? json['focusModality'] as String
        : null,
  );

  final String routineId;
  final String name;

  /// The routine's Focus Modality key, as the phone sent it, or null when the
  /// phone did not send one (an older phone, or a routine with no Focus).
  final String? focusModality;

  /// The Focus the wrist can start a session with: [focusModality] when the
  /// wrist knows it as a modality (a key of [WatchActivityTypes.byModality]),
  /// else null.
  String? get startModality {
    final focus = focusModality;
    return focus != null && WatchActivityTypes.byModality.containsKey(focus)
        ? focus
        : null;
  }

  /// When the phone last edited it. The cache is replaced wholesale, so this is
  /// what tells the user which version they are looking at.
  final DateTime updatedAt;

  final List<WatchRoutineSegment> segments;

  /// Every effort in the routine, in the order the session will run them.
  Iterable<WatchRoutineEffort> get efforts =>
      segments.expand((segment) => segment.efforts);

  /// The session slots starting this routine creates, in order, each carrying
  /// [token] — the session's — in its id (plan 81 D-1).
  List<Map<String, Object?>> slotsFor(String token) => [
    for (final effort in efforts) effort.slotFor(token),
  ];

  /// The catalog exercises this routine cannot run without, in routine order,
  /// deduplicated. Every one of them must be in the fallback list, or the watch
  /// would hold a routine it cannot log offline.
  List<WatchCatalogExercise> get referencedExercises {
    final seen = <String>{};
    return [
      for (final effort in efforts)
        if (seen.add(effort.exerciseId)) effort.catalogExercise,
    ];
  }

  Map<String, Object?> toJson() => {
    'routineId': routineId,
    'name': name,
    'updatedAt': utcIso(updatedAt),
    if (focusModality != null) 'focusModality': focusModality,
    'segments': [for (final segment in segments) segment.toJson()],
  };
}

/// A parsed `routines_down` payload: the routines, the fallback list, and when
/// the phone generated them.
class WatchRoutinesDown {
  const WatchRoutinesDown({
    required this.generatedAt,
    required this.routines,
    required this.fallbackExercises,
  });

  /// Reads the payload out of an envelope the validator has already approved.
  factory WatchRoutinesDown.fromEnvelope(Map<String, Object?> envelope) {
    final payload = asJsonObject(envelope['payload']);
    return WatchRoutinesDown(
      generatedAt: parseUtcIso(payload['generatedAt']),
      routines: ((payload['routines'] as List?) ?? const [])
          .map(asJsonObject)
          .map(WatchRoutine.fromJson)
          .toList(growable: false),
      fallbackExercises: ((payload['fallbackExercises'] as List?) ?? const [])
          .map(asJsonObject)
          .map(WatchCatalogExercise.fromJson)
          .toList(growable: false),
    );
  }

  /// The same view, read back out of the row the watch stored.
  factory WatchRoutinesDown.fromCatalog(WatchRoutineCatalogRecord record) =>
      WatchRoutinesDown(
        generatedAt: record.generatedAt,
        routines: record.routines
            .map(WatchRoutine.fromJson)
            .toList(growable: false),
        fallbackExercises: record.fallbackExercises
            .map(WatchCatalogExercise.fromJson)
            .toList(growable: false),
      );

  final DateTime generatedAt;
  final List<WatchRoutine> routines;
  final List<WatchCatalogExercise> fallbackExercises;

  /// The row that stores this message, so a relaunch holds the same routines
  /// without the phone.
  WatchRoutineCatalogRecord toRecord({
    required String recordId,
    required DateTime recordedAt,
  }) => WatchRoutineCatalogRecord(
    recordId: recordId,
    recordedAt: recordedAt,
    generatedAt: generatedAt,
    routines: [for (final routine in routines) routine.toJson()],
    fallbackExercises: [
      for (final exercise in fallbackExercises) exercise.toJson(),
    ],
  );
}
