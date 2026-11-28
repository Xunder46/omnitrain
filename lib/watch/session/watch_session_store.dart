/// The storage contract the watch session engine depends on.
///
/// Append-only by construction (PROTOCOL.md, authority rule 1): a store offers
/// no update, no delete and no remove. [WatchSessionStore.append] is the only
/// way anything enters the store, and there are exactly four ways anything
/// leaves it — all of them prunes, each of them gated on having nothing left
/// to lose: [WatchSessionStore.pruneConfirmed] drops observations the phone has
/// acknowledged, and [WatchSessionStore.pruneSensorSamples] drops the raw
/// sensor log of a session the phone has recorded in full.
/// [WatchSessionStore.pruneBests] drops every bests frame but the newest the
/// wrist applied. [WatchSessionStore.pruneWater] does the same for the day's
/// water frames. [WatchSessionStore.pruneExerciseBatches] drops the
/// exercise-list batches of every catalog version but the one the wrist
/// activated (plan 312). [WatchSessionStore.pruneSettledSessions] retires every
/// settled workout beyond the newest N whose entries the phone has recorded in
/// full (plan 338).
///
/// `test/watch_session_engine_test.dart` (S-004) fails the build if a mutating
/// method is added to this contract or if the engine reaches for a store method
/// outside this set.
library;

import 'watch_records.dart';

/// Everything the store holds, in append order.
class WatchStoreContents {
  const WatchStoreContents({
    this.sessions = const [],
    this.observations = const [],
    this.timers = const [],
    this.sensorSamples = const [],
    this.confirmations = const [],
    this.routineCatalogs = const [],
    this.foodCatalogs = const [],
    this.preferences = const [],
    this.ratingPrompts = const [],
    this.bests = const [],
    this.water = const [],
    this.exerciseBatches = const [],
    this.plannedCatalogs = const [],
  });

  final List<WatchSessionRecord> sessions;

  /// Observations with any recorded confirmation already folded in as
  /// [WatchObservationRecord.confirmedAt].
  final List<WatchObservationRecord> observations;

  final List<WatchTimerRecord> timers;

  /// The readings the platform sensors produced, oldest first. Sensor rows are
  /// never pruned: they are small, they are the session's measurement, and the
  /// phone has no receipt for them to be gated on.
  final List<WatchSensorSampleRecord> sensorSamples;

  final List<WatchConfirmationRecord> confirmations;

  /// The reference data the phone sent down, oldest first. The newest row is
  /// the catalog that applies.
  final List<WatchRoutineCatalogRecord> routineCatalogs;

  /// The food lists the phone sent down, oldest first. The newest row is the
  /// list that applies.
  final List<WatchFoodCatalogRecord> foodCatalogs;

  /// The phone's settings, oldest first: every copy the wrist accepted. The
  /// copy with the latest [WatchPreferencesRecord.generatedAt] applies.
  final List<WatchPreferencesRecord> preferences;

  /// The wrist's own owed-rating notes, oldest first (plan 284).
  final List<WatchRatingPromptRecord> ratingPrompts;

  /// The phone's standing-bests frames, oldest first. Only the newest is ever
  /// kept after a frame applies (`pruneBests`); the frame with the latest
  /// [WatchBestsRecord.generatedAt] applies (plan 288).
  final List<WatchBestsRecord> bests;

  /// The phone's day-of-water frames, oldest first. Only the newest is ever
  /// kept after a frame applies (`pruneWater`); the frame with the latest
  /// [WatchWaterRecord.generatedAt] applies (plan 290).
  final List<WatchWaterRecord> water;

  /// The phone's exercise-list batches, oldest first (plan 312). The batches
  /// of the catalog version the wrist activated apply.
  final List<WatchExerciseBatchRecord> exerciseBatches;

  /// The phone's plans, oldest first (plan 313). The newest row is the list
  /// that applies.
  final List<WatchPlannedCatalogRecord> plannedCatalogs;

  bool get isEmpty =>
      sessions.isEmpty &&
      observations.isEmpty &&
      timers.isEmpty &&
      sensorSamples.isEmpty &&
      confirmations.isEmpty &&
      routineCatalogs.isEmpty &&
      foodCatalogs.isEmpty &&
      preferences.isEmpty &&
      ratingPrompts.isEmpty &&
      bests.isEmpty &&
      water.isEmpty &&
      exerciseBatches.isEmpty &&
      plannedCatalogs.isEmpty;
}

abstract class WatchSessionStore {
  /// Writes [record], assigning its append-order sequence.
  ///
  /// Appending a record whose id is already stored is a no-op that returns the
  /// stored row: the watch's writes are replayable without duplicating data.
  Future<T> append<T extends WatchRecord>(T record);

  /// Every row, in append order, with confirmations folded into observations.
  Future<WatchStoreContents> readAll();

  /// Drops confirmed observations, returning the record ids that were dropped.
  /// Unconfirmed observations are retained indefinitely.
  Future<List<String>> pruneConfirmed();

  /// Drops the sensor samples of [sessionIds], returning the record ids that
  /// were dropped.
  ///
  /// The gate is not a receipt — the phone never receives a raw reading — but
  /// the session: the caller only names sessions that are over and whose entries
  /// the phone has recorded in full. A session that is still running keeps every
  /// reading it has taken, which is what makes the live readout kill-safe.
  Future<List<String>> pruneSensorSamples(Iterable<String> sessionIds);

  /// Retires every settled workout beyond the newest [keepingNewest], returning
  /// the record ids that were dropped (plan 338, Apple plan 207).
  ///
  /// The gate is the rows, never the clock: a session retires when its newest
  /// row is terminal, every entry the phone must receipt is acknowledged, and a
  /// wrist-created session's end is acknowledged too (see [retiredSessionIds]).
  /// An unsynced workout is kept for as long as it is unsynced. A prune that
  /// finds nothing writes nothing.
  Future<List<String>> pruneSettledSessions({required int keepingNewest});

  /// Drops every bests frame except [keepingRecordId], returning the record ids
  /// that were dropped (plan 288, D-28802). The gate is the newest frame: a
  /// frame the wrist has applied makes every older one dead weight. When
  /// [keepingRecordId] is not stored nothing is dropped, so a stale call can
  /// never empty the frame the wrist decides by.
  Future<List<String>> pruneBests({required String keepingRecordId});

  /// Drops every water frame except [keepingRecordId], returning the record ids
  /// that were dropped (plan 290, D-29001): `pruneBests`' rule for the day's
  /// water. When [keepingRecordId] is not stored nothing is dropped.
  Future<List<String>> pruneWater({required String keepingRecordId});

  /// Drops every `exercise_batch` row whose `catalogVersion` is not
  /// [keepingVersion], returning the dropped record ids. When no row of
  /// [keepingVersion] is stored nothing is dropped, so a stale call never
  /// empties the list the wrist decides by.
  Future<List<String>> pruneExerciseBatches({required String keepingVersion});

  /// Drops every `water_glass` observation a receipt names whose `loggedAt` is
  /// strictly earlier than [loggedBefore], returning the record ids that were
  /// dropped, in store order (plan 302 D-30201; the Apple store's
  /// `pruneWaterTaps(loggedBefore:)`).
  ///
  /// The gate is the receipt plus the age: the phone holds the tap, and the
  /// caller's cutoff lies before the start of any local today, so no count can
  /// still read it. An unconfirmed tap, a tap whose `loggedAt` cannot be read,
  /// every other kind of row and the confirmation rows themselves stay. A prune
  /// that drops nothing writes nothing.
  Future<List<String>> pruneWaterTaps({required DateTime loggedBefore});
}

/// Folds [confirmations] into [observations] as their `confirmedAt` receipt.
///
/// Read-time derivation rather than a write: the observation row is never
/// rewritten, and a confirmation is itself just another append.
List<WatchObservationRecord> applyConfirmations(
  List<WatchObservationRecord> observations,
  List<WatchConfirmationRecord> confirmations,
) {
  if (confirmations.isEmpty) return observations;

  final receipts = <String, DateTime>{};
  for (final confirmation in confirmations) {
    for (final observationId in confirmation.observationIds) {
      final existing = receipts[observationId];
      if (existing == null || confirmation.confirmedAt.isAfter(existing)) {
        receipts[observationId] = confirmation.confirmedAt;
      }
    }
  }

  return [
    for (final observation in observations)
      switch (receipts[observation.recordId]) {
        null => observation,
        final confirmedAt => observation.withConfirmation(confirmedAt),
      },
  ];
}

/// The record ids [WatchSessionStore.pruneWaterTaps] drops from [observations]
/// (confirmations already folded in), in order: water taps with a receipt and a
/// readable `loggedAt` strictly earlier than [loggedBefore]. One rule for both
/// stores, so they cannot drift apart.
List<String> confirmedWaterTapIds(
  Iterable<WatchObservationRecord> observations, {
  required DateTime loggedBefore,
}) {
  final dropped = <String>[];
  for (final observation in observations) {
    if (observation.kind != WatchObservationKind.waterGlass) continue;
    if (observation.confirmedAt == null) continue;
    final raw = observation.payload['loggedAt'];
    final loggedAt = raw is String ? DateTime.tryParse(raw) : null;
    if (loggedAt == null || !loggedAt.isBefore(loggedBefore)) continue;
    dropped.add(observation.recordId);
  }
  return dropped;
}

/// The observation kinds the phone must receipt before a session may retire;
/// water taps and food quick-logs have their own cutoff and are not owed here
/// (plan 96 D-43).
const Set<String> _owedKinds = {
  WatchObservationKind.set,
  WatchObservationKind.timed,
  WatchObservationKind.round,
  WatchObservationKind.hold,
  WatchObservationKind.rest,
  WatchObservationKind.sessionEnd,
  WatchObservationKind.effortRating,
};

/// The session ids a retire drops (plan 338, as Swift's `retiredSessionIds`):
/// settled sessions whose every owed observation is synced, beyond the newest
/// [keepingNewest]. One rule for both stores, so they cannot drift apart.
///
/// A session is settled when its newest session row is `completed` or
/// `abandoned`. Every observation of it whose kind is owed must be synced (it
/// carries a receipt, or a confirmation row names it). A session the wrist
/// created (its lowest-sequence session row has `source == 'watch'`) is held
/// one step longer: its `end-<sessionId>` observation must exist and be synced
/// too. Survivors are ordered newest first by the newest session row's
/// `sequence`.
Set<String> retiredSessionIds(
  Iterable<WatchRecord> rows, {
  required int keepingNewest,
}) {
  final newest = <String, WatchSessionRecord>{};
  final creation = <String, WatchSessionRecord>{};
  final observations = <WatchObservationRecord>[];
  final confirmations = <WatchConfirmationRecord>[];
  for (final row in rows) {
    switch (row) {
      case final WatchSessionRecord session:
        final latest = newest[session.sessionId];
        if (latest == null || session.sequence > latest.sequence) {
          newest[session.sessionId] = session;
        }
        final first = creation[session.sessionId];
        if (first == null || session.sequence < first.sequence) {
          creation[session.sessionId] = session;
        }
      case final WatchObservationRecord observation:
        observations.add(observation);
      case final WatchConfirmationRecord confirmation:
        confirmations.add(confirmation);
      default:
        break;
    }
  }

  final synced = {
    for (final observation in applyConfirmations(observations, confirmations))
      if (observation.confirmedAt != null) observation.recordId,
  };
  final owed = <String, List<WatchObservationRecord>>{};
  for (final observation in observations) {
    if (_owedKinds.contains(observation.kind)) {
      owed.putIfAbsent(observation.sessionId, () => []).add(observation);
    }
  }

  final candidates = <({String id, int sequence})>[];
  for (final entry in newest.entries) {
    final session = entry.value;
    if (session.status != WatchSessionStatus.completed &&
        session.status != WatchSessionStatus.abandoned) {
      continue;
    }
    final unsynced = (owed[entry.key] ?? const []).any(
      (observation) => !synced.contains(observation.recordId),
    );
    if (unsynced) continue;
    if (creation[entry.key]?.source == 'watch') {
      final endId = WatchSessionCapture.sessionEndId(entry.key);
      final ended = observations.any((row) => row.recordId == endId);
      if (!ended || !synced.contains(endId)) continue;
    }
    candidates.add((id: entry.key, sequence: session.sequence));
  }

  candidates.sort((a, b) => b.sequence.compareTo(a.sequence));
  return {
    for (final candidate in candidates.skip(keepingNewest)) candidate.id,
  };
}

/// The rows a retire drops for the [retiring] sessions (plan 338, as Swift's
/// `retiredRecordIds`): every session, timer, rating-prompt and sensor-sample
/// row of them, every observation row of them except water taps and nutrition
/// quick-logs (they have their own cutoff and the water and food counts read
/// them), and every confirmation whose ids are all among the dropped
/// observations. A confirmation that also names a kept observation stays whole.
/// Nothing else is touched.
List<WatchRecord> retiredRows(
  Iterable<WatchRecord> rows, {
  required Set<String> retiring,
}) {
  if (retiring.isEmpty) return const [];
  final dropped = <WatchRecord>[];
  final droppedObservations = <String>{};
  for (final row in rows) {
    switch (row) {
      case final WatchObservationRecord observation:
        if (!retiring.contains(observation.sessionId) ||
            observation.kind == WatchObservationKind.waterGlass ||
            observation.kind == WatchObservationKind.nutritionQuickLog) {
          continue;
        }
        dropped.add(observation);
        droppedObservations.add(observation.recordId);
      case WatchSessionRecord() ||
          WatchTimerRecord() ||
          WatchRatingPromptRecord() ||
          WatchSensorSampleRecord():
        if (retiring.contains(row.sessionId)) dropped.add(row);
      default:
        break;
    }
  }
  for (final row in rows) {
    if (row is! WatchConfirmationRecord) continue;
    if (row.observationIds.isNotEmpty &&
        row.observationIds.every(droppedObservations.contains)) {
      dropped.add(row);
    }
  }
  return dropped;
}
