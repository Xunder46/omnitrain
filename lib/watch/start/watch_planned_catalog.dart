/// The plans the phone sends down, in the shapes the wrist reasons about
/// (plan 313).
///
/// The store keeps the phone's JSON as it arrived ([WatchPlannedCatalogRecord]);
/// these types are the view the start paths read it through — a plan can be
/// listed for the wrist's own day, and started through the routine path or the
/// free path depending on what it names.
///
/// Nothing here is the watch's own data: plans are the phone's to own and the
/// wrist's to read (PROTOCOL.md, authority rule 2).
library;

import '../session/watch_records.dart';

/// One planned session as `planned_down` carried it (plan 313): what to call
/// it, when it is scheduled, and where it came from. The phone derived the name
/// (the plan's own title, else its routine template's name, else the modality
/// label, else "Free Training") — the wrist only reads it.
class WatchPlannedSession {
  const WatchPlannedSession({
    required this.plannedSessionId,
    required this.name,
    required this.scheduledDateMs,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.routineTemplateId,
    this.modality,
  });

  factory WatchPlannedSession.fromJson(Map<String, Object?> json) =>
      WatchPlannedSession(
        plannedSessionId: json['plannedSessionId']! as String,
        name: json['name']! as String,
        scheduledDateMs: json['scheduledDateMs']! as int,
        routineTemplateId: json['routineTemplateId'] as String?,
        modality: json['modality'] as String?,
        createdAtMs: json['createdAtMs']! as int,
        updatedAtMs: json['updatedAtMs']! as int,
      );

  Map<String, Object?> toJson() => {
    'plannedSessionId': plannedSessionId,
    'name': name,
    'scheduledDateMs': scheduledDateMs,
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
    // The optional ids travel only when the phone knows them; their absence is
    // the free plan's shape, not an error.
    if (routineTemplateId != null) 'routineTemplateId': routineTemplateId,
    if (modality != null) 'modality': modality,
  };

  final String plannedSessionId;
  final String name;
  final int scheduledDateMs;

  /// The routine the plan was made from, or null when the plan is a free
  /// workout.
  final String? routineTemplateId;

  /// The modality the phone resolved for the plan. Not read by the start paths
  /// (the Apple start does not use it either).
  final String? modality;
  final int createdAtMs;
  final int updatedAtMs;
}

/// A parsed `planned_down` payload: the plans the phone still counts as
/// planned, and when it generated the view.
class WatchPlannedDown {
  const WatchPlannedDown({required this.generatedAt, required this.plans});

  /// Reads the payload out of an envelope the validator has already approved.
  factory WatchPlannedDown.fromEnvelope(Map<String, Object?> envelope) {
    final payload = asJsonObject(envelope['payload']);
    return WatchPlannedDown(
      generatedAt: parseUtcIso(payload['generatedAt']),
      plans: ((payload['plans'] as List?) ?? const [])
          .map(asJsonObject)
          .map(WatchPlannedSession.fromJson)
          .toList(growable: false),
    );
  }

  /// The same view, read back out of the row the watch stored.
  factory WatchPlannedDown.fromCatalog(WatchPlannedCatalogRecord record) =>
      WatchPlannedDown(
        generatedAt: record.generatedAt,
        plans: record.plans
            .map(WatchPlannedSession.fromJson)
            .toList(growable: false),
      );

  final DateTime generatedAt;
  final List<WatchPlannedSession> plans;

  /// The row that stores this message, so a relaunch holds the same plans
  /// without the phone.
  WatchPlannedCatalogRecord toRecord({
    required String recordId,
    required DateTime recordedAt,
  }) => WatchPlannedCatalogRecord(
    recordId: recordId,
    recordedAt: recordedAt,
    generatedAt: generatedAt,
    plans: [for (final plan in plans) plan.toJson()],
  );
}
