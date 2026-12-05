/// Hive-backed [WatchSessionStore]: the watch's on-device persistence.
///
/// One box per record family, each row a JSON string keyed by its record id —
/// the same encoding on every platform, no adapters and no code generation.
/// The store adds rows and drops confirmed observations; it never rewrites one
/// (see `watch_session_store.dart` for the contract).
library;

import 'dart:convert';

import 'package:hive/hive.dart';

import 'watch_records.dart';
import 'watch_session_store.dart';

class HiveWatchSessionStore implements WatchSessionStore {
  HiveWatchSessionStore({String name = 'watch_session'}) : _name = name;

  /// Box-name prefix. Distinct engines on one device stay separable.
  final String _name;

  /// The highest sequence this process has assigned, or −1 before the first
  /// append of the process, when it is rebuilt from the stored rows.
  int _lastSequence = -1;

  Future<Box<String>> _boxFor(String recordType) =>
      Hive.openBox<String>('${_name}_${recordType}s');

  @override
  Future<T> append<T extends WatchRecord>(T record) async {
    final box = await _boxFor(record.recordType);

    final existing = box.get(record.recordId);
    if (existing != null) {
      return WatchRecord.fromJson(asJsonObject(jsonDecode(existing))) as T;
    }

    final stored = record.withSequence(await _nextSequence());
    await box.put(stored.recordId, jsonEncode(stored.toJson()));
    return stored as T;
  }

  @override
  Future<WatchStoreContents> readAll() async {
    final rows = await _allRows();
    final sessions = <WatchSessionRecord>[];
    final observations = <WatchObservationRecord>[];
    final timers = <WatchTimerRecord>[];
    final sensorSamples = <WatchSensorSampleRecord>[];
    final confirmations = <WatchConfirmationRecord>[];
    final routineCatalogs = <WatchRoutineCatalogRecord>[];
    final foodCatalogs = <WatchFoodCatalogRecord>[];
    final preferences = <WatchPreferencesRecord>[];
    final ratingPrompts = <WatchRatingPromptRecord>[];
    final bests = <WatchBestsRecord>[];
    final water = <WatchWaterRecord>[];
    final exerciseBatches = <WatchExerciseBatchRecord>[];
    final plannedCatalogs = <WatchPlannedCatalogRecord>[];

    for (final row in rows) {
      switch (row) {
        case final WatchSessionRecord session:
          sessions.add(session);
        case final WatchObservationRecord observation:
          observations.add(observation);
        case final WatchTimerRecord timer:
          timers.add(timer);
        case final WatchSensorSampleRecord sample:
          sensorSamples.add(sample);
        case final WatchConfirmationRecord confirmation:
          confirmations.add(confirmation);
        case final WatchRoutineCatalogRecord catalog:
          routineCatalogs.add(catalog);
        case final WatchFoodCatalogRecord catalog:
          foodCatalogs.add(catalog);
        case final WatchPreferencesRecord copy:
          preferences.add(copy);
        case final WatchRatingPromptRecord prompt:
          ratingPrompts.add(prompt);
        case final WatchBestsRecord frame:
          bests.add(frame);
        case final WatchWaterRecord frame:
          water.add(frame);
        case final WatchExerciseBatchRecord batch:
          exerciseBatches.add(batch);
        case final WatchPlannedCatalogRecord catalog:
          plannedCatalogs.add(catalog);
      }
    }

    return WatchStoreContents(
      sessions: sessions,
      observations: applyConfirmations(observations, confirmations),
      timers: timers,
      sensorSamples: sensorSamples,
      confirmations: confirmations,
      routineCatalogs: routineCatalogs,
      foodCatalogs: foodCatalogs,
      preferences: preferences,
      ratingPrompts: ratingPrompts,
      bests: bests,
      water: water,
      exerciseBatches: exerciseBatches,
      plannedCatalogs: plannedCatalogs,
    );
  }

  @override
  Future<List<String>> pruneConfirmed() async {
    final contents = await readAll();
    final confirmed = [
      for (final observation in contents.observations)
        if (observation.confirmedAt != null) observation.recordId,
    ];

    if (confirmed.isNotEmpty) {
      final box = await _boxFor(WatchObservationRecord.type);
      await box.deleteAll(confirmed);
    }
    return confirmed;
  }

  @override
  Future<List<String>> pruneWaterTaps({required DateTime loggedBefore}) async {
    final contents = await readAll();
    final dropped = confirmedWaterTapIds(
      contents.observations,
      loggedBefore: loggedBefore,
    );
    if (dropped.isEmpty) return const [];
    final box = await _boxFor(WatchObservationRecord.type);
    await box.deleteAll(dropped);
    return dropped;
  }

  @override
  Future<List<String>> pruneSensorSamples(Iterable<String> sessionIds) async {
    final sessions = sessionIds.toSet();
    if (sessions.isEmpty) return const [];

    final contents = await readAll();
    final dropped = [
      for (final sample in contents.sensorSamples)
        if (sessions.contains(sample.sessionId)) sample.recordId,
    ];

    if (dropped.isNotEmpty) {
      final box = await _boxFor(WatchSensorSampleRecord.type);
      await box.deleteAll(dropped);
    }
    return dropped;
  }

  @override
  Future<List<String>> pruneSettledSessions({required int keepingNewest}) async {
    // The gate reads sessions, observations and confirmations only; the heavy
    // sensor-sample box is decoded only when something is retiring.
    final gate = [
      ...await _rowsOfType(WatchSessionRecord.type),
      ...await _rowsOfType(WatchObservationRecord.type),
      ...await _rowsOfType(WatchConfirmationRecord.type),
    ];
    final retiring = retiredSessionIds(gate, keepingNewest: keepingNewest);
    if (retiring.isEmpty) return const [];

    final rows = [
      ...gate,
      ...await _rowsOfType(WatchTimerRecord.type),
      ...await _rowsOfType(WatchRatingPromptRecord.type),
      ...await _rowsOfType(WatchSensorSampleRecord.type),
    ];
    final dropped = retiredRows(rows, retiring: retiring);
    if (dropped.isEmpty) return const [];

    final byType = <String, List<String>>{};
    for (final row in dropped) {
      byType.putIfAbsent(row.recordType, () => []).add(row.recordId);
    }
    // The session boxes go LAST (review of plan 338): the retire rule reads
    // session rows, so a crash between two boxes leaves a session the next
    // launch still sees as settled and finishes retiring. Confirmations follow
    // the observations they name, never precede them: a receipt deleted first
    // would make a surviving observation read as unsynced.
    for (final type in const [
      WatchTimerRecord.type,
      WatchRatingPromptRecord.type,
      WatchSensorSampleRecord.type,
      WatchObservationRecord.type,
      WatchConfirmationRecord.type,
      WatchSessionRecord.type,
    ]) {
      final ids = byType[type];
      if (ids == null) continue;
      final box = await _boxFor(type);
      await box.deleteAll(ids);
    }
    return [for (final row in dropped) row.recordId];
  }

  @override
  Future<List<String>> pruneBests({required String keepingRecordId}) async {
    final box = await _boxFor(WatchBestsRecord.type);
    if (!box.containsKey(keepingRecordId)) return const [];
    final dropped = [
      for (final key in box.keys)
        if (key != keepingRecordId) key as String,
    ];
    if (dropped.isNotEmpty) await box.deleteAll(dropped);
    return dropped;
  }

  @override
  Future<List<String>> pruneWater({required String keepingRecordId}) async {
    final box = await _boxFor(WatchWaterRecord.type);
    if (!box.containsKey(keepingRecordId)) return const [];
    final dropped = [
      for (final key in box.keys)
        if (key != keepingRecordId) key as String,
    ];
    if (dropped.isNotEmpty) await box.deleteAll(dropped);
    return dropped;
  }

  @override
  Future<List<String>> pruneExerciseBatches({
    required String keepingVersion,
  }) async {
    final box = await _boxFor(WatchExerciseBatchRecord.type);
    final rows = [
      for (final encoded in box.values)
        WatchRecord.fromJson(asJsonObject(jsonDecode(encoded)))
            as WatchExerciseBatchRecord,
    ];
    final held = rows.any((row) => row.catalogVersion == keepingVersion);
    if (!held) return const [];
    final dropped = [
      for (final row in rows)
        if (row.catalogVersion != keepingVersion) row.recordId,
    ];
    if (dropped.isNotEmpty) await box.deleteAll(dropped);
    return dropped;
  }

  /// Every stored row of one record type, decoded.
  Future<List<WatchRecord>> _rowsOfType(String recordType) async {
    final box = await _boxFor(recordType);
    return [
      for (final encoded in box.values)
        WatchRecord.fromJson(asJsonObject(jsonDecode(encoded))),
    ];
  }

  /// Every row the store holds, in append order. Rows written in the same
  /// millisecond are ordered by the sequence the store assigned them.
  Future<List<WatchRecord>> _allRows() async {
    final rows = <WatchRecord>[];
    for (final type in const [
      WatchSessionRecord.type,
      WatchObservationRecord.type,
      WatchTimerRecord.type,
      WatchSensorSampleRecord.type,
      WatchConfirmationRecord.type,
      WatchRoutineCatalogRecord.type,
      WatchExerciseBatchRecord.type,
      WatchFoodCatalogRecord.type,
      WatchPreferencesRecord.type,
      WatchRatingPromptRecord.type,
      WatchBestsRecord.type,
      WatchWaterRecord.type,
      WatchPlannedCatalogRecord.type,
    ]) {
      final box = await _boxFor(type);
      for (final encoded in box.values) {
        rows.add(WatchRecord.fromJson(asJsonObject(jsonDecode(encoded))));
      }
    }
    rows.sort((a, b) => a.sequence.compareTo(b.sequence));
    return rows;
  }

  /// The append counter lives in memory and is rebuilt from stored rows the
  /// first time this process appends, so a relaunch never reuses a sequence.
  Future<int> _nextSequence() async {
    if (_lastSequence < 0) {
      _lastSequence = (await _allRows()).fold<int>(
        0,
        (sequence, row) => row.sequence > sequence ? row.sequence : sequence,
      );
    }
    return ++_lastSequence;
  }
}
