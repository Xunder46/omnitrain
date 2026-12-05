import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/backup_snapshot.dart';
import '../models/models.dart';
import '../models/muscle_taxonomy.dart';
import '../../mock/seed_data.dart';
import '../../mock/food_catalog_seed.dart';
import '../../core/constants/bundled_food_ids.dart';
import '../../core/constants/data_version.dart';
import '../../core/constants/modality_config.dart';
import '../../core/constants/water_constants.dart';
import '../../core/services/data_migration_service.dart';
import '../../core/services/retired_template_rows_cleanup.dart';
import '../../core/services/routine_session_modality_backfill.dart';
import '../../core/services/duplicate_food_groups_merge.dart';
import '../../core/services/orphan_food_copies_promotion.dart';
import '../../core/services/shipped_food_groups_repair.dart';
import '../../core/services/watch_routine_blocks_repair.dart';
import '../../core/utils/fuzzy_search.dart';
import '../../core/utils/exercise_helpers.dart';
import '../../core/utils/entry_rows.dart';
import '../../core/utils/date_utils.dart';
import 'workout_repository.dart';

const _mockUuid = Uuid();

/// One [DataMigrationStep] of [MockWorkoutRepository]'s consolidated
/// sequence. The Mock's bulk-load in `initialize()` does the equivalent
/// of the early real migration steps in one shot, so those run as
/// no-ops and exist only so the [DataMigrationService] can advance the
/// device's `data_version` through the sequence in the same order as
/// the Hive-backed runtime. A step that rewrites already-stored rows
/// (steps 15, 16, 17, 18 and 19) carries the same bodies the runtime runs, so
/// the two stores converge to the same value.
class _MockMigrationStep extends DataMigrationStep {
  _MockMigrationStep(this.targetVersion, this.name, [this._body]);

  @override
  final int targetVersion;

  @override
  final String name;

  /// The work the step performs; absent for the steps the Mock's bulk
  /// load already covered.
  final Future<void> Function()? _body;

  @override
  Future<void> run() async {
    await _body?.call();
  }
}

/// One map box of [MockWorkoutRepository]'s backup table: the box name the
/// file engine writes, the read that produces its rows and the write that
/// replaces them (D-27805). A row is `{key: the shape Hive stores}`, and the
/// key is the id the Hive writer puts the row under.
class _MockBackupStore {
  _MockBackupStore(this.name, {required this.read, required this.write});

  final String name;
  final Map<String, Object?> Function() read;
  final void Function(Map<String, Object?> rows) write;
}

/// A list box of the same table: one list per parent id.
class _MockBackupListStore {
  _MockBackupListStore(this.name, {required this.read, required this.write});

  final String name;
  final Map<String, List<Object?>> Function() read;
  final void Function(Map<String, List<Object?>> rows) write;
}

/// In-memory mock implementation of WorkoutRepository for development/testing.
/// Uses in-memory data and loads from mock/seed_data.dart.
/// Web-compatible (no SQLite / platform APIs).
class MockWorkoutRepository implements WorkoutRepository {
  final Map<String, Exercise> _exercises = {};
  final Map<String, TrainingSession> _sessions = {};
  final Map<String, UserProfile> _userProfiles = {};
  final Map<String, BodyMeasurementEntry> _bodyMeasurements = {};
  final Map<String, SessionSegment> _segments = {};
  final Map<String, SegmentEffort> _efforts = {};
  final Map<String, EffortObservation> _observations = {};
  final Map<String, UnitModel> _units = {};
  final Map<String, MetricDefinition> _metrics = {};
  final Map<String, MuscleGroup> _muscleGroups = {};
  final Map<String, Discipline> _disciplines = {};
  final Map<String, SportCategory> _sportCategories = {};
  final Map<String, Equipment> _equipment = {};
  final Map<String, Tag> _tags = {};
  final Map<String, WorkoutTemplate> _templates = {};
  final Map<String, TemplateSegment> _templateSegments = {};
  final Map<String, TemplateEffort> _templateEfforts = {};
  final Map<String, TemplateTarget> _templateTargets = {};

  // Relationship maps
  final Map<String, List<ExerciseMuscleLink>> _exerciseMuscleLinks =
      {}; // exerciseId -> List<ExerciseMuscleLink> in stored order
  final Map<String, List<String>> _exerciseEquipment =
      {}; // exerciseId -> List<equipmentId>
  final Map<String, List<String>> _exerciseTags =
      {}; // exerciseId -> List<tagId>
  final Map<String, List<String>> _metricEffortKinds =
      {}; // metricId -> List<effortKind>
  final Map<String, List<String>> _exerciseCapabilities =
      {}; // exerciseId -> List<capability>

  // Round instances: effortId -> List<RoundInstance> (ordered by roundIndex)
  // Stores the full lifecycle of each timed round for effortKind == 'round' efforts.
  final Map<String, List<RoundInstance>> _roundInstances = {};

  // Timed instances: effortId -> List<TimedInstance> (ordered by entryIndex)
  // Stores the full lifecycle of each timed/drill entry duration.
  final Map<String, List<TimedInstance>> _timedInstances = {};

  // Entry rests: effortId -> List<EntryRest> (ordered by entryIndex)
  // Wall-clock rest periods between consecutive sets/rounds for all effort kinds.
  final Map<String, List<EntryRest>> _entryRests = {};

  // Calendar: planned sessions and training periods
  final Map<String, PlannedSession> _plannedSessions = {};
  final Map<String, TrainingPeriod> _periods = {};
  final Map<String, ExerciseNote> _exerciseNotes = {};
  final Map<String, SessionBlock> _sessionBlocks = {};
  final Map<String, bool> _boolPrefs = {};
  final Map<String, String> _stringPrefs = {};

  // Catalog version + per-entry tombstones used by CatalogRefreshService.
  // Mirrors the Hive-backed meta-box layout (`catalog_version` and
  // `seed_entry_touched_<entityType>_<id>`). Null until a refresh writes it,
  // so a backup carries the key only when the Hive meta box holds it; the
  // getter's default stands in for the absent key (0, so legacy installs
  // trigger a one-time refresh on first launch).
  int? _catalogVersion;
  final Map<String, bool> _seedEntryTouched = {};

  // Data-migration version sequence: mirrors the Hive-backed meta-box
  // layout (`data_version` int + `data_version_last_from`/`_last_to` ints).
  // Null until a migration writes it, so the backup carries the key exactly
  // when the Hive meta box does; the getter's default (1) stands in for the
  // absent key, so a legacy install still triggers the back-compat shim.
  int? _dataVersion;
  int? _dataVersionLastFrom;
  int? _dataVersionLastTo;

  // Food library: maps for FoodGroup and Food
  final Map<String, FoodGroup> _foodGroups = {};
  final Map<String, Food> _foods = {};

  // Food catalog: read-only bundled foods (separate from user library)
  final Map<String, Food> _catalogFoods = {};

  // Day nutrition log: consumed foods per day (frozen snapshots)
  final Map<String, ConsumedFood> _consumedFoods = {};

  // Date-keyed nutrition targets: dateMs (as int) -> NutritionTarget
  // Supports day-based targets with backward walkback and forward propagation
  final Map<int, NutritionTarget> _nutritionTargetsByDate = {};

  // Watch session inbox (D-132): entryId -> staged row. Put-if-absent; rows
  // are never deleted (applied rows are tombstones), so no history delete
  // cascades into it. Mirrors the Hive `watch_inbox` box.
  final Map<String, WatchInboxEntry> _watchInbox = {};

  // Wrist-measured sensor summaries (D-131): SensorSummary.id -> summary.
  // Deleted together with their target. Mirrors the Hive
  // `sensor_summaries` box.
  final Map<String, SensorSummary> _sensorSummaries = {};

  // A session's stored active energy (D-13401): sessionId -> SessionEnergy.
  // Deleted together with its session. Mirrors the Hive `session_energy` box.
  final Map<String, SessionEnergy> _sessionEnergy = {};

  // A session's stored GPS route (D-32801): sessionId -> SessionRoute.
  // Deleted together with its session. Mirrors the Hive `session_routes` box.
  final Map<String, SessionRoute> _sessionRoutes = {};

  // A session's stored heart-rate series (D-34901): sessionId ->
  // SessionHeartRate. Deleted together with its session. Mirrors the Hive
  // `session_heart_rates` box.
  final Map<String, SessionHeartRate> _sessionHeartRates = {};

  bool _initialized = false;

  /// Initializes the repository with seed data from mock/seed_data.dart
  @override
  Future<void> initialize() async {
    if (_initialized) return;

    // Load sport categories
    for (final category in SeedData.sampleSportCategories) {
      _sportCategories[category.id] = category;
    }

    // Load disciplines
    for (final discipline in SeedData.sampleDisciplines) {
      _disciplines[discipline.id] = discipline;
    }

    // Load exercises
    for (final exercise in SeedData.sampleExercises) {
      _exercises[exercise.id] = exercise;
    }

    // Load muscle groups
    for (final muscleGroup in SeedData.sampleMuscleGroups) {
      _muscleGroups[muscleGroup.id] = muscleGroup;
    }

    // Load equipment
    for (final equip in SeedData.sampleEquipment) {
      _equipment[equip.id] = equip;
    }

    // Load tags
    for (final tag in SeedData.sampleTags) {
      _tags[tag.id] = tag;
    }

    // Load units
    for (final unit in SeedData.defaultUnits) {
      _units[unit.id] = unit;
    }

    // Load metrics
    for (final metric in SeedData.defaultMetrics) {
      _metrics[metric.id] = metric;
    }

    // Load relationships
    for (final entry in SeedData.exerciseMuscleLinks.entries) {
      _exerciseMuscleLinks[entry.key] = List.from(entry.value);
    }

    for (final entry in SeedData.exerciseEquipmentRelationships.entries) {
      _exerciseEquipment[entry.key] = List.from(entry.value);
    }

    for (final entry in SeedData.exerciseCapabilityRelationships.entries) {
      _exerciseCapabilities[entry.key] = List.from(entry.value);
    }

    // Build metric applicability map
    for (final applicability in SeedData.metricApplicability) {
      _metricEffortKinds
          .putIfAbsent(applicability.metricId, () => [])
          .add(applicability.effortKind);
    }

    // Calendar maps intentionally start empty; users create planned sessions
    // and periods through calendar/period flows.

    // Load the food catalog (read-only bundled foods)
    for (final catalogFood in FoodCatalogSeed.sampleCatalogFoods) {
      _catalogFoods[catalogFood.id] = catalogFood;
    }

    // Load default food group categories (Proteins, Vegetables, …).
    // Mock starts empty so there are no user-created groups to collide with.
    for (final group in SeedData.defaultFoodGroups) {
      _foodGroups[group.id] = group;
    }

    // Seed the now-relative nutrition log so the Stats screen's
    // Nutrition Trend card has data on the web/QA build. These rows
    // are frozen snapshots — once written, editing the source food
    // or targets does not change them.
    for (final consumed in SeedData.sampleConsumedFoods()) {
      _consumedFoods[consumed.id] = consumed;
    }

    // NOTE: SeedData.sampleTrainingSessions/sampleSessionSegments/sampleSessionBlocks/
    // sampleSegmentEfforts are available as reference data but NOT auto-loaded here.
    // Use them to manually populate a demo session when needed.

    // Run the consolidated data-migration sequence. The Mock's bulk load
    // above is equivalent to the Hive runtime's full sequence of
    // thirteen migration steps; the no-op steps below exist only so
    // the [DataMigrationService] can advance the device's
    // `data_version` through the sequence in the same order as the
    // production runtime. Legacy installs are mapped by the back-compat
    // shim (e.g. `_seed_loaded` set under the old code path) on the
    // first launch.
    await _runDataMigrations();

    _initialized = true;
  }

  Future<void> _runDataMigrations() async {
    final service = DataMigrationService(
      repository: this,
      targetVersion: currentDataVersion,
      steps: _dataMigrationSteps(),
    );
    await service.run();
  }

  /// The steps that map the Mock's bulk-loaded state to the
  /// `data_version` sequence used by the Hive runtime. Each step's
  /// `targetVersion` matches the corresponding real migration step; the
  /// early ones are no-ops (the bulk load above already applied them)
  /// and steps 15, 16, 17 and 18 run the same bodies the Hive runtime does.
  List<DataMigrationStep> _dataMigrationSteps() {
    final repo = this;
    return [
      _MockMigrationStep(2, 'seedData'),
      _MockMigrationStep(3, 'seedUnits'),
      _MockMigrationStep(4, 'exerciseRoundDefaults'),
      _MockMigrationStep(5, 'sessionFeelingFields'),
      _MockMigrationStep(6, 'seedCalendarData'),
      _MockMigrationStep(7, 'purgeCalendarSeedData'),
      _MockMigrationStep(8, 'exerciseContentFields'),
      _MockMigrationStep(9, 'timedExtraWeight'),
      _MockMigrationStep(10, 'exerciseLibraryRefresh'),
      _MockMigrationStep(11, 'dailyNutritionTargets'),
      _MockMigrationStep(12, 'seedFoodCatalog'),
      _MockMigrationStep(13, 'seedDefaultFoodGroups'),
      _MockMigrationStep(14, 'foodCategoryToGroupId'),
      _MockMigrationStep(
        15,
        'clampInvertedSessionWindows',
        () => repo._clampInvertedSessionWindows(),
      ),
      _MockMigrationStep(
        16,
        'muscleLinkRoles',
        () => repo._migrateMuscleLinkRoles(),
      ),
      _MockMigrationStep(
        17,
        'retireOrphanTemplateRows',
        () => RetiredTemplateRowsCleanup(repo).run(),
      ),
      // ONE-OFF (plan 122) — retire after launch. See
      // RoutineSessionModalityBackfill and docs/db_integration.md.
      _MockMigrationStep(
        18,
        'backfillRoutineSessionModality',
        () => RoutineSessionModalityBackfill(repo).run(),
      ),
      // ONE-OFF (plan 137) — retire after launch. See
      // ShippedFoodGroupsRepair and docs/db_integration.md.
      _MockMigrationStep(
        19,
        'restoreShippedFoodGroups',
        () => ShippedFoodGroupsRepair(repo).run(),
      ),
      // ONE-OFF (plan 264) — retire after launch. The Mock keeps local-midnight
      // days in memory with no key encoding, so there is nothing to repair; the
      // step exists so both stores walk the same version sequence.
      _MockMigrationStep(20, 'repairDayKeys', () async {}),
      // ONE-OFF (plan 303) — retire after launch. See
      // DuplicateFoodGroupsMerge and docs/db_integration.md.
      _MockMigrationStep(
        21,
        'mergeDuplicateFoodGroups',
        () => DuplicateFoodGroupsMerge(
          repo,
          shippedGroups: SeedData.defaultFoodGroups,
        ).run(),
      ),
      // ONE-OFF (plan 347) — retire after launch. See
      // WatchRoutineBlocksRepair and docs/db_integration.md.
      _MockMigrationStep(
        22,
        'repairWatchRoutineBlocks',
        () => WatchRoutineBlocksRepair(repo).run(),
      ),
      // ONE-OFF (plan 354) — retire after launch. See
      // OrphanFoodCopiesPromotion and docs/db_integration.md.
      _MockMigrationStep(
        23,
        'promoteOrphanFoodCopies',
        () => OrphanFoodCopiesPromotion(repo).run(),
      ),
    ];
  }

  /// The consolidated migration sequence, exposed so tests can assert a
  /// newly appended step's version and name and re-run a step directly.
  @visibleForTesting
  List<DataMigrationStep> dataMigrationStepsForTest() => _dataMigrationSteps();

  /// Repairs session rows already stored with an end before their start —
  /// the same repair the Hive runtime applies in step 15, so a store
  /// holding an inverted row converges to the same value in both. The
  /// start is never moved, a running row (`endedAtMs == null`) is never
  /// touched, and a row that is already valid is left as it is.
  Future<void> _clampInvertedSessionWindows() async {
    for (final entry in _sessions.entries.toList()) {
      final session = entry.value;
      final endedAtMs = session.endedAtMs;
      if (endedAtMs == null || endedAtMs >= session.startedAtMs) continue;

      _sessions[entry.key] = TrainingSession(
        id: session.id,
        ownerUserId: session.ownerUserId,
        routineTemplateId: session.routineTemplateId,
        startedAtMs: session.startedAtMs,
        endedAtMs: session.startedAtMs,
        title: session.title,
        note: session.note,
        locationText: session.locationText,
        modality: session.modality,
        intent: session.intent,
        perceivedSessionRpe: session.perceivedSessionRpe,
        sessionFeeling: session.sessionFeeling,
        qualityRating: session.qualityRating,
        isRolling: session.isRolling,
        createdAtMs: session.createdAtMs,
        updatedAtMs: session.updatedAtMs,
      );
    }
  }

  /// Rewrites every stored link row into the role-aware shape — the same
  /// body the Hive runtime runs in step 16 (D-9). Iterates the link store's
  /// keys, not the exercise list, so an archived exercise's links are cleaned
  /// too. A row whose links fail [MuscleTaxonomy.normalize] is left exactly
  /// as it is: throwing would stop the step, which is retried on every launch.
  Future<void> _migrateMuscleLinkRoles() async {
    for (final exerciseId in _exerciseMuscleLinks.keys.toList()) {
      final links = List<ExerciseMuscleLink>.from(
        _exerciseMuscleLinks[exerciseId]!,
      );
      try {
        MuscleTaxonomy.normalize(links);
      } on ArgumentError {
        continue;
      }
      await setExerciseMuscleLinks(exerciseId, links);
    }
  }

  // ===== EXERCISES =====

  @override
  Future<List<Exercise>> getExercises() async {
    return _exercises.values.where((e) => !e.isArchived).map((e) {
      final caps = _exerciseCapabilities[e.id] ?? [];
      return e.copyWith(capabilities: caps);
    }).toList();
  }

  @override
  Future<Exercise?> getExerciseById(String id) async {
    final exercise = _exercises[id];
    if (exercise == null) return null;
    final caps = _exerciseCapabilities[exercise.id] ?? [];
    return exercise.copyWith(capabilities: caps);
  }

  @override
  Future<String> createExercise(Exercise exercise) async {
    _exercises[exercise.id] = exercise;
    return exercise.id;
  }

  @override
  Future<void> updateExercise(Exercise exercise) async {
    _exercises[exercise.id] = exercise;
  }

  @override
  Future<void> deleteExercise(String id) async {
    _exercises.remove(id);
  }

  @override
  Future<List<Exercise>> searchExercises({
    String? searchText,
    String? disciplineId,
    List<String>? muscleGroupIds,
  }) async {
    var results = _exercises.values.where((e) => !e.isArchived);

    // Filter by discipline
    if (disciplineId != null && disciplineId.isNotEmpty) {
      results = results.where((e) => e.disciplineId == disciplineId);
    }

    // Filter by muscle groups (exercise must have at least one of the specified muscle groups)
    if (muscleGroupIds != null && muscleGroupIds.isNotEmpty) {
      results = results.where((e) {
        final exerciseMuscles = _exerciseMuscleLinks[e.id] ?? const [];
        return muscleGroupIds.any(
          (id) => MuscleTaxonomy.matches(id, exerciseMuscles),
        );
      });
    }

    if (searchText != null && searchText.isNotEmpty) {
      return FuzzySearch.filterAndRank(searchText, results.toList());
    }

    return results.toList();
  }

  // ===== SESSIONS =====

  @override
  Future<TrainingSession?> getSession(String id) async {
    return _sessions[id];
  }

  @override
  Future<List<TrainingSession>> getAllSessions() async {
    final sessions = _sessions.values.toList();
    sessions.sort((a, b) => b.startedAtMs.compareTo(a.startedAtMs));
    return sessions;
  }

  @override
  Future<List<TrainingSession>> getSessionsByDateRange(
    int fromMs,
    int toMs,
  ) async {
    final sessions = _sessions.values
        .where((s) => s.startedAtMs >= fromMs && s.startedAtMs <= toMs)
        .toList();
    sessions.sort((a, b) => a.startedAtMs.compareTo(b.startedAtMs));
    return sessions;
  }

  @override
  Future<List<TrainingSession>> getInProgressSessions() async {
    final inProgressSessions = _sessions.values
        .where((session) => session.endedAtMs == null)
        .toList();
    inProgressSessions.sort((a, b) => b.startedAtMs.compareTo(a.startedAtMs));
    return inProgressSessions;
  }

  @override
  Future<double?> getPersonalRecordCandidates(
    String exerciseId, {
    String? metricId,
  }) async {
    final segmentSessionIds = <String, String>{
      for (final segment in _segments.values) segment.id: segment.sessionId,
    };

    final validEffortIds = <String>{};
    for (final effort in _efforts.values) {
      if (effort.exerciseId != exerciseId) continue;
      final sessionId = segmentSessionIds[effort.segmentId];
      if (sessionId == null) continue;
      final session = _sessions[sessionId];
      if (session == null || session.endedAtMs == null) continue;
      validEffortIds.add(effort.id);
    }

    double? best;
    for (final observation in _observations.values) {
      if (!validEffortIds.contains(observation.effortId)) continue;
      if (metricId != null && observation.metricId != metricId) continue;
      final value = observation.valueReal ?? observation.valueInt?.toDouble();
      if (value == null) continue;
      if (best == null || value > best) {
        best = value;
      }
    }

    return best;
  }

  @override
  Future<String> createSession(TrainingSession session) async {
    _sessions[session.id] = session;
    return session.id;
  }

  @override
  Future<void> updateSession(TrainingSession session) async {
    _sessions[session.id] = session;
  }

  @override
  Future<void> updateSessionFeeling(String sessionId, int feeling) async {
    final existing = _sessions[sessionId];
    if (existing == null) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    _sessions[sessionId] = TrainingSession(
      id: existing.id,
      ownerUserId: existing.ownerUserId,
      routineTemplateId: existing.routineTemplateId,
      startedAtMs: existing.startedAtMs,
      endedAtMs: existing.endedAtMs,
      title: existing.title,
      note: existing.note,
      locationText: existing.locationText,
      modality: existing.modality,
      intent: existing.intent,
      perceivedSessionRpe: existing.perceivedSessionRpe,
      sessionFeeling: feeling,
      qualityRating: existing.qualityRating,
      isRolling: existing.isRolling,
      createdAtMs: existing.createdAtMs,
      updatedAtMs: now,
    );
  }

  @override
  Future<void> deleteSession(String id) async {
    final segmentIds = _segments.values
        .where((s) => s.sessionId == id)
        .map((s) => s.id)
        .toList();

    final effortIds = _efforts.values
        .where((e) => segmentIds.contains(e.segmentId))
        .map((e) => e.id)
        .toList();

    for (final effortId in effortIds) {
      _observations.removeWhere((_, obs) => obs.effortId == effortId);
      _roundInstances.remove(effortId);
      _timedInstances.remove(effortId);
      _entryRests.remove(effortId);
      _efforts.remove(effortId);
    }

    _segments.removeWhere((_, segment) => segment.sessionId == id);
    _sessionBlocks.removeWhere((_, block) => block.sessionId == id);
    // D-131: every summary carries its session, so none outlives it.
    _sensorSummaries.removeWhere((_, summary) => summary.sessionId == id);
    _sessionEnergy.remove(id);
    _sessionRoutes.remove(id);
    _sessionHeartRates.remove(id);
    _sessions.remove(id);
  }

  // ===== PROFILE =====

  @override
  Future<UserProfile?> getProfile() async {
    if (_userProfiles.containsKey('local-user')) {
      return _userProfiles['local-user'];
    }
    if (_userProfiles.isEmpty) return null;
    return _userProfiles.values.first;
  }

  @override
  Future<void> saveProfile(UserProfile profile) async {
    _userProfiles[profile.id] = profile;
  }

  @override
  Future<List<BodyMeasurementEntry>> getMeasurementHistory(
    String measurementType,
  ) async {
    final entries = _bodyMeasurements.values
        .where((entry) => entry.measurementType == measurementType)
        .toList();
    entries.sort((a, b) => b.recordedAtMs.compareTo(a.recordedAtMs));
    return entries;
  }

  @override
  Future<BodyMeasurementEntry?> getLatestMeasurement(
    String measurementType,
  ) async {
    final entries = await getMeasurementHistory(measurementType);
    return entries.isEmpty ? null : entries.first;
  }

  @override
  Future<void> saveMeasurementEntry(BodyMeasurementEntry entry) async {
    _bodyMeasurements[entry.id] = entry;
  }

  @override
  Future<void> deleteMeasurementEntry(String entryId) async {
    _bodyMeasurements.remove(entryId);
  }

  // ===== SEGMENTS =====

  @override
  Future<List<SessionSegment>> getSessionSegments(String sessionId) async {
    return _segments.values.where((s) => s.sessionId == sessionId).toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
  }

  @override
  Future<Map<String, List<SessionSegment>>> getSegmentsBySession() async {
    final grouped = <String, List<SessionSegment>>{};
    for (final segment in _segments.values) {
      (grouped[segment.sessionId] ??= <SessionSegment>[]).add(segment);
    }
    for (final segments in grouped.values) {
      segments.sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    }
    return grouped;
  }

  @override
  Future<String> createSegment(SessionSegment segment) async {
    _segments[segment.id] = segment;
    return segment.id;
  }

  // ===== EFFORTS =====

  @override
  Future<List<SegmentEffort>> getSegmentEfforts(String segmentId) async {
    final efforts = _efforts.values
        .where((e) => e.segmentId == segmentId)
        .toList();
    efforts.sort(_compareEfforts);
    return efforts;
  }

  /// The canonical effort ordering. Extracted so [getSegmentEfforts] and
  /// [getEffortsBySegment] cannot drift apart — the bulk path must sort
  /// exactly the way the per-segment path does.
  int _compareEfforts(SegmentEffort a, SegmentEffort b) {
    final topCompare = _effectiveEffortTopLevelOrder(
      a,
    ).compareTo(_effectiveEffortTopLevelOrder(b));
    if (topCompare != 0) return topCompare;

    if (a.blockId != null && b.blockId != null && a.blockId == b.blockId) {
      final blockCompare = _effectiveEffortBlockOrder(
        a,
      ).compareTo(_effectiveEffortBlockOrder(b));
      if (blockCompare != 0) return blockCompare;
    }

    final legacyCompare = a.orderIndex.compareTo(b.orderIndex);
    if (legacyCompare != 0) return legacyCompare;

    final createdCompare = a.createdAtMs.compareTo(b.createdAtMs);
    if (createdCompare != 0) return createdCompare;

    return a.id.compareTo(b.id);
  }

  @override
  Future<Map<String, List<SegmentEffort>>> getEffortsBySegment() async {
    final grouped = <String, List<SegmentEffort>>{};
    for (final effort in _efforts.values) {
      (grouped[effort.segmentId] ??= <SegmentEffort>[]).add(effort);
    }
    for (final efforts in grouped.values) {
      efforts.sort(_compareEfforts);
    }
    return grouped;
  }

  @override
  Future<String> createEffort(SegmentEffort effort) async {
    final sessionId = _getSessionIdForSegment(effort.segmentId);

    int? topLevelOrderIndex = effort.topLevelOrderIndex;
    int? blockOrderIndex = effort.blockOrderIndex;

    if (effort.blockId == null) {
      if (sessionId != null) {
        topLevelOrderIndex ??= _nextTopLevelOrderForSession(sessionId);
      }
      blockOrderIndex = null;
    } else {
      topLevelOrderIndex ??= _blockTopLevelOrderOrFallback(
        effort.blockId!,
        effort.segmentId,
      );
      blockOrderIndex ??= _nextBlockOrderIndex(effort.blockId!);
    }

    final normalized = SegmentEffort(
      id: effort.id,
      segmentId: effort.segmentId,
      orderIndex: effort.blockId == null
          ? (topLevelOrderIndex ?? effort.orderIndex)
          : (blockOrderIndex ?? effort.orderIndex),
      topLevelOrderIndex: topLevelOrderIndex,
      blockOrderIndex: blockOrderIndex,
      effortKind: effort.effortKind,
      exerciseId: effort.exerciseId,
      note: effort.note,
      blockId: effort.blockId,
      createdAtMs: effort.createdAtMs,
      updatedAtMs: effort.updatedAtMs,
    );

    _efforts[normalized.id] = normalized;
    return normalized.id;
  }

  @override
  Future<void> updateEffort(SegmentEffort effort) async {
    if (!_efforts.containsKey(effort.id)) return;
    _efforts[effort.id] = effort;
  }

  // ===== OBSERVATIONS =====

  @override
  Future<List<EffortObservation>> getEffortObservations(String effortId) async {
    return _observations.values.where((o) => o.effortId == effortId).toList();
  }

  @override
  Future<Map<String, List<EffortObservation>>> getObservationsByEffort() async {
    final grouped = <String, List<EffortObservation>>{};
    for (final observation in _observations.values) {
      (grouped[observation.effortId] ??= <EffortObservation>[]).add(
        observation,
      );
    }
    return grouped;
  }

  @override
  Future<String> createObservation(EffortObservation observation) async {
    _observations[observation.id] = observation;
    return observation.id;
  }

  @override
  Future<void> updateObservation(EffortObservation observation) async {
    _observations[observation.id] = observation;
  }

  @override
  Future<void> deleteObservation(String id) async {
    _observations.remove(id);
  }

  @override
  Future<void> deleteObservationsForEffort(String effortId) async {
    // Remove all observations for the given effort
    _observations.removeWhere((id, obs) => obs.effortId == effortId);
  }

  // ===== EFFORTS (additional) =====

  @override
  Future<void> deleteEffort(String id) async {
    // First delete all observations for this effort
    await deleteObservationsForEffort(id);
    // Delete all round instances for this effort
    await deleteRoundInstancesForEffort(id);
    // Delete all timed instances for this effort
    await deleteTimedInstancesForEffort(id);
    // Delete all entry rest records for this effort
    await deleteEntryRestsForEffort(id);
    // D-131: the effort's own summary goes with it (its instances' summaries
    // went with the instances above)
    _removeSensorSummariesTargeting(SensorSummary.scopeEffort, [id]);
    // Then remove the effort itself
    _efforts.remove(id);
  }

  // ===== ROUND INSTANCES =====

  @override
  Future<List<RoundInstance>> getRoundInstances(String effortId) async {
    final list = _roundInstances[effortId] ?? [];
    // Return a sorted copy so roundIndex ordering is always guaranteed
    return List<RoundInstance>.from(list)
      ..sort((a, b) => a.roundIndex.compareTo(b.roundIndex));
  }

  @override
  Future<Map<String, List<RoundInstance>>> getRoundInstancesByEffort() async {
    final grouped = <String, List<RoundInstance>>{};
    for (final entry in _roundInstances.entries) {
      if (entry.value.isEmpty) continue;
      grouped[entry.key] = List<RoundInstance>.from(entry.value)
        ..sort((a, b) => a.roundIndex.compareTo(b.roundIndex));
    }
    return grouped;
  }

  @override
  Future<String> createRoundInstance(RoundInstance instance) async {
    _roundInstances.putIfAbsent(instance.effortId, () => []).add(instance);
    return instance.id;
  }

  @override
  Future<void> updateRoundInstance(RoundInstance instance) async {
    final list = _roundInstances[instance.effortId];
    if (list == null) return;
    final idx = list.indexWhere((r) => r.id == instance.id);
    if (idx != -1) list[idx] = instance;
  }

  @override
  Future<void> deleteRoundInstance(String id) async {
    _removeSensorSummariesTargeting(SensorSummary.scopeRoundInstance, [id]);
    for (final list in _roundInstances.values) {
      list.removeWhere((r) => r.id == id);
    }
  }

  @override
  Future<void> deleteRoundInstancesForEffort(String effortId) async {
    _removeSensorSummariesTargeting(
      SensorSummary.scopeRoundInstance,
      (_roundInstances[effortId] ?? const <RoundInstance>[]).map((r) => r.id),
    );
    _roundInstances.remove(effortId);
  }

  // ===== TIMED INSTANCES =====

  @override
  Future<List<TimedInstance>> getTimedInstances(String effortId) async {
    final list = _timedInstances[effortId] ?? [];
    // Return a sorted copy so entryIndex ordering is always guaranteed
    return List<TimedInstance>.from(list)
      ..sort((a, b) => a.entryIndex.compareTo(b.entryIndex));
  }

  @override
  Future<Map<String, List<TimedInstance>>> getTimedInstancesByEffort() async {
    final grouped = <String, List<TimedInstance>>{};
    for (final entry in _timedInstances.entries) {
      grouped[entry.key] = List<TimedInstance>.from(entry.value)
        ..sort((a, b) => a.entryIndex.compareTo(b.entryIndex));
    }
    return grouped;
  }

  @override
  Future<String> createTimedInstance(TimedInstance instance) async {
    _timedInstances.putIfAbsent(instance.effortId, () => []).add(instance);
    return instance.id;
  }

  @override
  Future<void> updateTimedInstance(TimedInstance instance) async {
    final list = _timedInstances[instance.effortId];
    if (list == null) return;
    final idx = list.indexWhere((t) => t.id == instance.id);
    if (idx != -1) list[idx] = instance;
  }

  @override
  Future<void> deleteTimedInstance(String id) async {
    _removeSensorSummariesTargeting(SensorSummary.scopeTimedInstance, [id]);
    for (final list in _timedInstances.values) {
      list.removeWhere((t) => t.id == id);
    }
  }

  @override
  Future<void> deleteTimedInstancesForEffort(String effortId) async {
    _removeSensorSummariesTargeting(
      SensorSummary.scopeTimedInstance,
      (_timedInstances[effortId] ?? const <TimedInstance>[]).map((t) => t.id),
    );
    _timedInstances.remove(effortId);
  }

  // ===== ENTRY RESTS =====

  @override
  Future<List<EntryRest>> getEntryRests(String effortId) async {
    final list = _entryRests[effortId] ?? [];
    return List<EntryRest>.from(list)
      ..sort((a, b) => a.entryIndex.compareTo(b.entryIndex));
  }

  @override
  Future<String> createEntryRest(EntryRest rest) async {
    _entryRests.putIfAbsent(rest.effortId, () => []).add(rest);
    return rest.id;
  }

  @override
  Future<void> updateEntryRest(EntryRest rest) async {
    final list = _entryRests[rest.effortId];
    if (list == null) return;
    final idx = list.indexWhere((r) => r.id == rest.id);
    if (idx != -1) list[idx] = rest;
  }

  @override
  Future<void> deleteEntryRestsForEffort(String effortId) async {
    _entryRests.remove(effortId);
  }

  @override
  Future<ExerciseNote?> getExerciseNote(String exerciseId) async {
    return _exerciseNotes[exerciseId];
  }

  @override
  Future<void> saveExerciseNote(ExerciseNote note) async {
    _exerciseNotes[note.exerciseId] = note;
  }

  @override
  Future<void> deleteExerciseNote(String exerciseId) async {
    _exerciseNotes.remove(exerciseId);
  }

  // ===== SPORT CATEGORIES =====

  @override
  Future<List<SportCategory>> getSportCategories() async {
    return _sportCategories.values.toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  }

  @override
  Future<SportCategory?> getSportCategoryById(String id) async {
    return _sportCategories[id];
  }

  @override
  Future<SportCategory?> getSportCategoryByKey(String key) async {
    return _sportCategories.values
            .firstWhere(
              (c) => c.key == key,
              orElse: () => SportCategory(
                id: '',
                key: key,
                name: '',
                createdAtMs: 0,
                updatedAtMs: 0,
              ),
            )
            .id
            .isEmpty
        ? null
        : _sportCategories.values.firstWhere((c) => c.key == key);
  }

  @override
  Future<void> upsertSportCategory(SportCategory category) async {
    _sportCategories[category.id] = category;
  }

  // ===== DISCIPLINES =====

  @override
  Future<List<Discipline>> getDisciplines() async {
    return _disciplines.values.toList();
  }

  @override
  Future<Discipline?> getDisciplineById(String id) async {
    return _disciplines[id];
  }

  @override
  Future<List<Discipline>> getDisciplinesByCategory(String categoryId) async {
    return _disciplines.values
        .where((d) => d.categoryId == categoryId)
        .toList();
  }

  @override
  Future<void> upsertDiscipline(Discipline discipline) async {
    _disciplines[discipline.id] = discipline;
  }

  // ===== MUSCLE GROUPS =====

  @override
  Future<List<MuscleGroup>> getMuscleGroups() async {
    return _muscleGroups.values.toList();
  }

  @override
  Future<void> upsertMuscleGroup(MuscleGroup group) async {
    _muscleGroups[group.id] = group;
  }

  @override
  Future<List<ExerciseMuscleLink>> getExerciseMuscleLinks(
    String exerciseId,
  ) async {
    return List.from(_exerciseMuscleLinks[exerciseId] ?? const []);
  }

  @override
  Future<void> setExerciseMuscleLinks(
    String exerciseId,
    List<ExerciseMuscleLink> links,
  ) async {
    _exerciseMuscleLinks[exerciseId] = MuscleTaxonomy.normalize(links);
  }

  /// Stores [links] for [exerciseId] exactly as given, without normalising.
  ///
  /// [setExerciseMuscleLinks] normalises on write, so a test that needs to
  /// stage a pre-migration row (a legacy all-primary list, or a poisoned
  /// secondary-only row) uses this instead. Tests only.
  @visibleForTesting
  Future<void> putRawExerciseMuscleLinksForTest(
    String exerciseId,
    List<ExerciseMuscleLink> links,
  ) async {
    _exerciseMuscleLinks[exerciseId] = List<ExerciseMuscleLink>.from(links);
  }

  /// Removes one reference row; tests only. [boxName] is the Hive box name.
  @visibleForTesting
  Future<void> deleteReferenceRowForTest(String boxName, String id) async {
    switch (boxName) {
      case 'sport_categories':
        _sportCategories.remove(id);
      case 'disciplines':
        _disciplines.remove(id);
      case 'tags':
        _tags.remove(id);
      case 'units':
        _units.remove(id);
      case 'metrics':
        _metrics.remove(id);
      case 'metric_effort_kinds':
        _metricEffortKinds.remove(id);
      default:
        throw ArgumentError.value(boxName, 'boxName', 'unknown reference box');
    }
  }

  // ===== EQUIPMENT =====

  @override
  Future<List<Equipment>> getEquipment() async {
    return _equipment.values.toList();
  }

  @override
  Future<List<Equipment>> getExerciseEquipment(String exerciseId) async {
    final equipmentIds = _exerciseEquipment[exerciseId] ?? [];
    return equipmentIds
        .map((id) => _equipment[id])
        .whereType<Equipment>()
        .toList();
  }

  // ===== TAGS =====

  @override
  Future<List<Tag>> getTags() async {
    return _tags.values.toList();
  }

  @override
  Future<List<Tag>> getExerciseTags(String exerciseId) async {
    final tagIds = _exerciseTags[exerciseId] ?? [];
    return tagIds.map((id) => _tags[id]).whereType<Tag>().toList();
  }

  @override
  Future<void> upsertTag(Tag tag) async {
    _tags[tag.id] = tag;
  }

  // ===== UNITS =====

  @override
  Future<List<UnitModel>> getUnits() async {
    return _units.values.toList();
  }

  @override
  Future<UnitModel?> getUnitById(String id) async {
    return _units[id];
  }

  @override
  Future<void> upsertUnit(UnitModel unit) async {
    _units[unit.id] = unit;
  }

  // ===== METRICS =====

  @override
  Future<List<MetricDefinition>> getMetricDefinitions() async {
    return _metrics.values.toList();
  }

  @override
  Future<List<MetricDefinition>> getMetricsForEffortKind(
    String effortKind,
  ) async {
    final metricIds = _metricEffortKinds.entries
        .where((entry) => entry.value.contains(effortKind))
        .map((entry) => entry.key)
        .toList();

    return metricIds
        .map((id) => _metrics[id])
        .whereType<MetricDefinition>()
        .toList();
  }

  // ===== EXERCISE CAPABILITIES =====

  @override
  Future<List<String>> getExerciseCapabilities(String exerciseId) async {
    return _exerciseCapabilities[exerciseId] ?? [];
  }

  @override
  Future<void> setExerciseCapabilities(
    String exerciseId,
    List<String> capabilities,
  ) async {
    _exerciseCapabilities[exerciseId] = List.from(capabilities);
  }

  @override
  Future<List<Exercise>> getExercisesRankedForModality(
    String? modality, {
    String? searchText,
    String? disciplineId,
    List<String>? muscleGroupIds,
  }) async {
    // Start with all non-archived exercises
    var results = _exercises.values.where((e) => !e.isArchived);

    // Filter by discipline
    if (disciplineId != null && disciplineId.isNotEmpty) {
      results = results.where((e) => e.disciplineId == disciplineId);
    }

    // Filter by muscle groups (exercise must have at least one of the specified muscle groups)
    if (muscleGroupIds != null && muscleGroupIds.isNotEmpty) {
      results = results.where((e) {
        final exerciseMuscles = _exerciseMuscleLinks[e.id] ?? const [];
        return muscleGroupIds.any(
          (id) => MuscleTaxonomy.matches(id, exerciseMuscles),
        );
      });
    }

    final hasSearchText = searchText != null && searchText.isNotEmpty;
    Map<String, int> fuzzyScores = const {};
    if (hasSearchText) {
      final matched = FuzzySearch.filterAndRank(searchText, results.toList());
      fuzzyScores = {
        for (final exercise in matched)
          exercise.id: FuzzySearch.score(searchText, exercise.name),
      };
      results = matched;
    }

    final allExercises = results.toList();

    // If no modality, return alphabetically sorted (Free Training mode)
    if (modality == null) {
      if (!hasSearchText) {
        allExercises.sort((a, b) => a.name.compareTo(b.name));
      }
      return allExercises.map((e) {
        final caps = _exerciseCapabilities[e.id] ?? [];
        return e.copyWith(capabilities: caps);
      }).toList();
    }

    // Get the modality configuration for ranking
    final modalityConfig = ModalityConfig.forModality(modality);
    if (modalityConfig == null) {
      // Fallback if config not found (shouldn't happen for valid modalities)
      if (!hasSearchText) {
        allExercises.sort((a, b) => a.name.compareTo(b.name));
      }
      return allExercises.map((e) {
        final caps = _exerciseCapabilities[e.id] ?? [];
        return e.copyWith(capabilities: caps);
      }).toList();
    }

    // Score each exercise and attach scores for later partitioning by UI
    final scoredExercises = <(Exercise, double)>[];

    for (final exercise in allExercises) {
      final caps = _exerciseCapabilities[exercise.id] ?? [];
      final exerciseWithCaps = exercise.copyWith(capabilities: caps);

      // Get the exercise's discipline's category for affinity scoring
      String? exerciseCategoryId;
      if (exercise.disciplineId != null) {
        final discipline = _disciplines[exercise.disciplineId];
        exerciseCategoryId = discipline?.categoryId;
      }

      // Calculate relevance score using the modality's scoring algorithm
      final score = modalityConfig.calculateRelevanceScore(
        exerciseCapabilities: caps,
        exerciseCategoryId: exerciseCategoryId,
      );

      scoredExercises.add((exerciseWithCaps, score));
    }

    // Sort by fuzzy score first when searching, then modality relevance.
    scoredExercises.sort((a, b) {
      if (hasSearchText) {
        final fuzzyCompare = (fuzzyScores[a.$1.id] ?? (1 << 30)).compareTo(
          fuzzyScores[b.$1.id] ?? (1 << 30),
        );
        if (fuzzyCompare != 0) return fuzzyCompare;
      }

      final scoreCompare = b.$2.compareTo(a.$2); // Descending score
      if (scoreCompare != 0) return scoreCompare;
      return a.$1.name.compareTo(b.$1.name); // Alphabetical for ties
    });

    // Attach scores to exercises for UI partitioning (Recommended vs Other)
    return scoredExercises
        .map((e) => e.$1.copyWith(relevanceScore: e.$2))
        .toList();
  }

  // ===== METRICS =====

  @override
  Future<MetricDefinition?> getMetricById(String id) async {
    return _metrics[id];
  }

  @override
  Future<void> upsertMetricDefinition(MetricDefinition metric) async {
    _metrics[metric.id] = metric;
  }

  @override
  Future<List<String>> getMetricEffortKinds(String metricId) async {
    return List<String>.from(_metricEffortKinds[metricId] ?? const <String>[]);
  }

  @override
  Future<void> setMetricEffortKinds(
    String metricId,
    List<String> effortKinds,
  ) async {
    _metricEffortKinds[metricId] = List<String>.from(effortKinds);
  }

  // ===== TEMPLATES =====

  @override
  Future<List<WorkoutTemplate>> getTemplates() async {
    return _templates.values.toList();
  }

  @override
  Future<WorkoutTemplate?> getTemplateById(String id) async {
    return _templates[id];
  }

  @override
  Future<String> createTemplate(WorkoutTemplate template) async {
    _templates[template.id] = template;
    return template.id;
  }

  @override
  Future<void> updateTemplate(WorkoutTemplate template) async {
    _templates[template.id] = template;
  }

  @override
  Future<void> deleteTemplate(String id) async {
    final segmentIds = _templateSegments.values
        .where((segment) => segment.templateId == id)
        .map((segment) => segment.id)
        .toList();

    for (final segmentId in segmentIds) {
      await deleteTemplateSegment(segmentId);
    }

    _templates.remove(id);
  }

  @override
  Future<List<TemplateSegment>> getTemplateSegments(String templateId) async {
    return _templateSegments.values
        .where((s) => s.templateId == templateId)
        .toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
  }

  @override
  Future<String> createTemplateSegment(TemplateSegment segment) async {
    _templateSegments[segment.id] = segment;
    return segment.id;
  }

  @override
  Future<void> updateTemplateSegment(TemplateSegment segment) async {
    _templateSegments[segment.id] = segment;
  }

  @override
  Future<void> deleteTemplateSegment(String id) async {
    final effortIds = _templateEfforts.values
        .where((effort) => effort.templateSegmentId == id)
        .map((effort) => effort.id)
        .toList();

    for (final effortId in effortIds) {
      await deleteTemplateEffort(effortId);
    }

    _templateSegments.remove(id);
  }

  @override
  Future<List<TemplateEffort>> getTemplateEfforts(
    String templateSegmentId,
  ) async {
    return _templateEfforts.values
        .where((e) => e.templateSegmentId == templateSegmentId)
        .toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
  }

  @override
  Future<String> createTemplateEffort(TemplateEffort effort) async {
    _templateEfforts[effort.id] = effort;
    return effort.id;
  }

  @override
  Future<void> updateTemplateEffort(TemplateEffort effort) async {
    _templateEfforts[effort.id] = effort;
  }

  @override
  Future<void> deleteTemplateEffort(String id) async {
    await deleteTemplateTargetsForEffort(id);
    _templateEfforts.remove(id);
  }

  @override
  Future<List<TemplateTarget>> getTemplateTargets(
    String templateEffortId,
  ) async {
    return _templateTargets.values
        .where((t) => t.templateEffortId == templateEffortId)
        .toList();
  }

  @override
  Future<String> createTemplateTarget(TemplateTarget target) async {
    _templateTargets[target.id] = target;
    return target.id;
  }

  @override
  Future<void> updateTemplateTarget(TemplateTarget target) async {
    _templateTargets[target.id] = target;
  }

  @override
  Future<void> deleteTemplateTarget(String id) async {
    _templateTargets.remove(id);
  }

  @override
  Future<void> deleteTemplateTargetsForEffort(String templateEffortId) async {
    _templateTargets.removeWhere(
      (id, target) => target.templateEffortId == templateEffortId,
    );
  }

  // ===== UTILITY METHODS =====

  // ===== FOOD GROUPS =====

  @override
  Future<List<FoodGroup>> getFoodGroups({bool includeArchived = false}) async {
    final groups = _foodGroups.values.toList();
    if (!includeArchived) {
      return groups.where((g) => !g.isArchived).toList();
    }
    return groups;
  }

  @override
  Future<FoodGroup?> getFoodGroupById(String id) async {
    return _foodGroups[id];
  }

  @override
  Future<String> createFoodGroup(FoodGroup group) async {
    _foodGroups[group.id] = group;
    return group.id;
  }

  @override
  Future<void> updateFoodGroup(FoodGroup group) async {
    _foodGroups[group.id] = group;
  }

  @override
  Future<void> archiveFoodGroup(String id) async {
    final existing = _foodGroups[id];
    if (existing == null) return;

    _foodGroups[id] = FoodGroup(
      id: existing.id,
      name: existing.name,
      color: existing.color,
      isArchived: true,
      createdAtMs: existing.createdAtMs,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  Future<void> reassignFoodsToGroup(
    List<String> foodIds,
    String? targetGroupId,
  ) async {
    if (foodIds.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in foodIds) {
      final existing = _foods[id];
      if (existing == null) continue;
      _foods[id] = existing.copyWith(groupId: targetGroupId, updatedAtMs: now);
    }
  }

  @override
  Future<void> reassignCatalogFoodsToGroup(
    List<String> catalogFoodIds,
    String? targetGroupId,
  ) async {
    if (catalogFoodIds.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in catalogFoodIds) {
      final existing = _catalogFoods[id];
      if (existing == null) continue;
      _catalogFoods[id] = existing.copyWith(
        groupId: targetGroupId,
        updatedAtMs: now,
      );
    }
  }

  // ===== FOODS =====

  @override
  Future<List<Food>> getFoods({bool includeArchived = false}) async {
    // Returns only library foods (isCatalog == false)
    var foods = _foods.values.where((f) => !f.isCatalog).toList();
    if (!includeArchived) {
      foods = foods.where((f) => !f.isArchived).toList();
    }
    return foods;
  }

  @override
  Future<List<Food>> getFoodsByGroup(
    String groupId, {
    bool includeArchived = false,
  }) async {
    final foods = _foods.values.where((f) => f.groupId == groupId).toList();

    if (!includeArchived) {
      return foods.where((f) => !f.isArchived).toList();
    }
    return foods;
  }

  @override
  Future<Food?> getFoodById(String id) async {
    return _foods[id];
  }

  @override
  Future<List<Food>> searchFoods(
    String query, {
    bool includeArchived = false,
  }) async {
    final lowerQuery = query.toLowerCase();
    final results = _foods.values.where((f) {
      if (!includeArchived && f.isArchived) return false;
      return f.name.toLowerCase().contains(lowerQuery);
    }).toList();

    return results;
  }

  @override
  Future<String> createFood(Food food) async {
    _foods[food.id] = food;
    return food.id;
  }

  @override
  Future<void> updateFood(Food food) async {
    _foods[food.id] = food;
  }

  @override
  Future<void> archiveFood(String id) async {
    final existing = _foods[id];
    if (existing == null) return;

    _foods[id] = existing.copyWith(
      isArchived: true,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  Future<void> removeFood(String id) async {
    // Only remove from the user-owned library (isCatalog = false).
    // Catalog foods are read-only and cannot be removed through this method.
    final existing = _foods[id];
    if (existing == null) return;
    if (existing.isCatalog) return;

    // Hard-delete: remove the row entirely.
    // Past ConsumedFood rows are unaffected because they store a frozen snapshot.
    _foods.remove(id);
  }

  // ===== FOOD CATALOG =====

  @override
  Future<List<Food>> getCatalogFoods({bool includeArchived = false}) async {
    var foods = _catalogFoods.values.toList();
    if (!includeArchived) {
      foods = foods.where((f) => !f.isArchived).toList();
    }
    return foods;
  }

  @override
  Future<Food?> getCatalogFoodById(String id) async {
    return _catalogFoods[id];
  }

  @override
  Future<String> createCatalogFood(Food food) async {
    // The new row is marked isCatalog = true; the caller's id is
    // respected if non-empty, otherwise a fresh id is generated.
    final now = DateTime.now().millisecondsSinceEpoch;
    final newId = food.id.isEmpty
        ? 'food-$now-${DateTime.now().microsecond}'
        : food.id;
    final newFood = food.copyWith(
      id: newId,
      isCatalog: true,
      createdAtMs: now,
      updatedAtMs: now,
    );
    _catalogFoods[newId] = newFood;
    return newId;
  }

  @override
  Future<void> updateCatalogFood(Food food) async {
    if (food.isCatalog != true) {
      throw StateError(
        'updateCatalogFood: food.isCatalog must be true (got '
        '${food.isCatalog} for id ${food.id})',
      );
    }
    if (!_catalogFoods.containsKey(food.id)) {
      throw StateError('Catalog food not found: ${food.id}');
    }
    _catalogFoods[food.id] = food.copyWith(updatedAtMs: food.updatedAtMs);
  }

  @override
  Future<void> deleteCatalogFood(String id) async {
    if (!_catalogFoods.containsKey(id)) {
      throw StateError('Catalog food not found: $id');
    }
    _catalogFoods.remove(id);
  }

  @override
  Future<String> addCatalogFoodToLibrary(String catalogFoodId) async {
    final catalogFood = _catalogFoods[catalogFoodId];
    if (catalogFood == null) {
      throw Exception('Catalog food not found: $catalogFoodId');
    }

    // Generate a new ID for the library copy
    final now = DateTime.now().millisecondsSinceEpoch;
    final newId = 'food-$now-${DateTime.now().microsecond}';

    // Create a library copy with isCatalog = false and catalogId set
    // to create a durable link back to the source catalog food.
    // copyWith() carries groupId across by default, so the catalog's
    // resolved group_id propagates to the library row.
    final libraryFood = catalogFood.copyWith(
      id: newId,
      isCatalog: false,
      catalogId: catalogFoodId,
      createdAtMs: now,
      updatedAtMs: now,
    );

    _foods[newId] = libraryFood;
    return newId;
  }

  /// Helper method for testing: seed a catalog food directly.
  /// This bypasses the normal catalog storage and is only for test setup.
  @visibleForTesting
  Future<String> seedCatalogFood(Food food) async {
    final catalogFood = food.copyWith(isCatalog: true);
    _catalogFoods[catalogFood.id] = catalogFood;
    return catalogFood.id;
  }

  // ===== CONSUMED FOODS (DAY LOG) =====

  @override
  Future<List<ConsumedFood>> getConsumedFoodsForDate(int dateMs) async {
    return _consumedFoods.values.where((c) => c.dateMs == dateMs).toList();
  }

  @override
  Future<String> createConsumedFood(ConsumedFood entry) async {
    _consumedFoods[entry.id] = entry;
    return entry.id;
  }

  @override
  Future<void> deleteConsumedFood(String id) async {
    _consumedFoods.remove(id);
  }

  @override
  Future<List<ConsumedFood>> getConsumedFoodsInRange(
    int fromMs,
    int toMs,
  ) async {
    return _consumedFoods.values
        .where((c) => c.dateMs >= fromMs && c.dateMs <= toMs)
        .toList();
  }

  @override
  Future<void> updateConsumedFood(ConsumedFood entry) async {
    if (!_consumedFoods.containsKey(entry.id)) {
      throw StateError(
        'updateConsumedFood: no ConsumedFood with id "${entry.id}"',
      );
    }
    _consumedFoods[entry.id] = entry;
  }

  @override
  Future<ConsumedFood?> getConsumedFoodById(String id) async {
    return _consumedFoods[id];
  }

  // ===== WATER LOG (DAY LOG) =====

  /// Per-day water volume map keyed by `dateMs` (local midnight). Stores
  /// the volume in milliliters (not a glass count) so the historical
  /// record stays unit-clean. Absence of a key = 0 ml for that day.
  final Map<int, int> _waterVolumesByDate = {};

  @override
  Future<int> getWaterVolumeForDate(int dateMs) async {
    return _waterVolumesByDate[dateMs] ?? 0;
  }

  @override
  Future<void> saveWaterVolumeForDate(int dateMs, int volumeMl) async {
    // Clamp at 0 — the state layer should already have floored the value,
    // but the repository is the last line of defense against bad inputs.
    final clamped = volumeMl < 0 ? 0 : volumeMl;
    final existing = _waterVolumesByDate[dateMs];
    if (existing == null) {
      // First write for this date — use the date as the created timestamp.
      _waterVolumesByDate[dateMs] = clamped;
    } else {
      _waterVolumesByDate[dateMs] = clamped;
    }
  }

  /// Per-day applied watch-tap ledger (plan 94 D-4), in append order. Kept
  /// beside the volumes; [saveWaterVolumeForDate] never touches it, as the
  /// Hive row carries its ledger through a save.
  final Map<int, List<String>> _waterTapIdsByDate = {};

  @override
  Future<bool> applyWaterTap({
    required int dateMs,
    required String tapId,
    required int deltaMl,
  }) async {
    final ledger = _waterTapIdsByDate[dateMs] ?? const <String>[];
    if (ledger.contains(tapId) || ledger.length >= kWatchWaterTapsPerDay) {
      return false;
    }
    final volume = _waterVolumesByDate[dateMs] ?? 0;
    _waterVolumesByDate[dateMs] = volume + deltaMl < 0 ? 0 : volume + deltaMl;
    _waterTapIdsByDate[dateMs] = [...ledger, tapId];
    return true;
  }

  @override
  Future<List<String>> getAppliedWaterTapIds(int dateMs) async {
    return List<String>.of(_waterTapIdsByDate[dateMs] ?? const <String>[]);
  }

  /// Clears all data (useful for testing)
  void clear() {
    _exercises.clear();
    _sessions.clear();
    _userProfiles.clear();
    _bodyMeasurements.clear();
    _segments.clear();
    _efforts.clear();
    _observations.clear();
    _roundInstances.clear();
    _timedInstances.clear();
    _units.clear();
    _metrics.clear();
    _muscleGroups.clear();
    _disciplines.clear();
    _sportCategories.clear();
    _equipment.clear();
    _tags.clear();
    _templates.clear();
    _templateSegments.clear();
    _templateEfforts.clear();
    _templateTargets.clear();
    _exerciseMuscleLinks.clear();
    _exerciseEquipment.clear();
    _exerciseTags.clear();
    _metricEffortKinds.clear();
    _plannedSessions.clear();
    _periods.clear();
    _foodGroups.clear();
    _foods.clear();
    _catalogFoods.clear();
    _consumedFoods.clear();
    _waterVolumesByDate.clear();
    _waterTapIdsByDate.clear();
    _watchInbox.clear();
    _sensorSummaries.clear();
    _sessionEnergy.clear();
    _sessionRoutes.clear();
    _sessionHeartRates.clear();
    _initialized = false;
  }

  /// Resets to seed data only
  Future<void> reset() async {
    clear();
    await initialize();
  }

  /// Test-only hook: clears the seeded consumed-foods map so a test can
  /// start with an empty day-log without losing the rest of the seed
  /// (exercises, foods, etc.). The `sampleConsumedFoods()` seed preloads
  /// three today-dated rows for the Stats Nutrition Trend card; tests
  /// that exercise the per-row scaling or cache-count contract of
  /// `NutritionState.loadConsumedToday` need a clean slate.
  @visibleForTesting
  void clearConsumedFoodsForTest() {
    _consumedFoods.clear();
  }

  // ===== PLANNED SESSIONS =====

  @override
  Future<List<PlannedSession>> getPlannedSessions() async {
    final list = _plannedSessions.values.toList();
    list.sort((a, b) => a.scheduledDateMs.compareTo(b.scheduledDateMs));
    return list;
  }

  @override
  Future<List<PlannedSession>> getPlannedSessionsForDateRange(
    int fromMs,
    int toMs,
  ) async {
    final list = _plannedSessions.values
        .where((s) => s.scheduledDateMs >= fromMs && s.scheduledDateMs <= toMs)
        .toList();
    list.sort((a, b) => a.scheduledDateMs.compareTo(b.scheduledDateMs));
    return list;
  }

  @override
  Future<String> createPlannedSession(PlannedSession session) async {
    _plannedSessions[session.id] = session;
    return session.id;
  }

  @override
  Future<void> updatePlannedSession(PlannedSession session) async {
    _plannedSessions[session.id] = session;
  }

  @override
  Future<void> deletePlannedSession(String id) async {
    _plannedSessions.remove(id);
  }

  @override
  Future<List<PlannedSession>> getPlannedSessionsByTemplateId(
    String templateId,
  ) async {
    return _plannedSessions.values
        .where((s) => s.routineTemplateId == templateId)
        .toList();
  }

  @override
  Future<void> deletePlannedSessionsByTemplateId(String templateId) async {
    _plannedSessions.removeWhere((_, s) => s.routineTemplateId == templateId);
  }

  // ===== TRAINING PERIODS =====

  @override
  Future<List<TrainingPeriod>> getPeriods() async {
    final list = _periods.values.toList();
    list.sort((a, b) => a.startDateMs.compareTo(b.startDateMs));
    return list;
  }

  @override
  Future<TrainingPeriod?> getPeriodById(String id) async {
    return _periods[id];
  }

  @override
  Future<String> createPeriod(TrainingPeriod period) async {
    _periods[period.id] = period;
    return period.id;
  }

  @override
  Future<void> updatePeriod(TrainingPeriod period) async {
    _periods[period.id] = period;
  }

  @override
  Future<void> deletePeriod(String id) async {
    _periods.remove(id);
  }

  @override
  Future<bool> hasPeriodOverlap(
    int startMs,
    int endMs, {
    String? excludeId,
  }) async {
    return _periods.values.any((p) {
      if (p.id == excludeId) return false;
      return startMs <= p.endDateMs && endMs >= p.startDateMs;
    });
  }

  @override
  Future<bool> getPreferenceBool(
    String key, {
    bool defaultValue = false,
  }) async {
    return _boolPrefs[key] ?? defaultValue;
  }

  @override
  Future<void> setPreferenceBool(String key, bool value) async {
    _boolPrefs[key] = value;
  }

  @override
  Future<String?> getPreferenceString(
    String key, {
    String? defaultValue,
  }) async {
    return _stringPrefs[key] ?? defaultValue;
  }

  @override
  Future<void> setPreferenceString(String key, String value) async {
    _stringPrefs[key] = value;
  }

  @override
  Future<int> getCatalogVersion({int defaultValue = 0}) async {
    return _catalogVersion ?? defaultValue;
  }

  @override
  Future<void> setCatalogVersion(int version) async {
    _catalogVersion = version;
  }

  @override
  Future<bool> isSeedEntryTouched(String entityType, String id) async {
    return _seedEntryTouched['${entityType}_$id'] ?? false;
  }

  @override
  Future<void> markSeedEntryTouched(String entityType, String id) async {
    _seedEntryTouched['${entityType}_$id'] = true;
  }

  // ===== DATA-MIGRATION VERSION SEQUENCE =====
  //
  // Mirrors the Hive-backed meta-box layout: a `data_version` int, a
  // recorded (from, to) transition pair, and a back-compat shim that
  // reads legacy one-shot markers (held in `_boolPrefs`) to map legacy
  // installs to the correct starting version.

  @override
  Future<int> getDataVersion({int defaultValue = 1}) async {
    return _dataVersion ?? defaultValue;
  }

  @override
  int? get referenceRevision => null;

  @override
  int? get historyRevision => null;

  @override
  Future<void> setDataVersion(int version) async {
    _dataVersion = version;
  }

  @override
  Future<int> getLegacyAppliedDataVersion() async {
    // Walk legacy markers in REVERSE order; the highest one present wins
    // because the legacy code always ran them in order.
    if (_boolPrefs['food_category_groupid_migrated_v1'] == true) return 14;
    if (_boolPrefs['default_food_groups_seeded_v1'] == true) return 13;
    if (_boolPrefs['food_catalog_seeded_v1'] == true) return 12;
    if (_boolPrefs['nutrition_targets_daily_migrated_v1'] == true) return 11;
    if (_boolPrefs['exercise_library_refreshed_v5'] == true) return 10;
    if (_boolPrefs['timed_extra_weight_migrated_v1'] == true) return 9;
    if (_boolPrefs['exercise_content_fields_migrated_v1'] == true) return 8;
    if (_boolPrefs['calendar_seed_purged_v1'] == true) return 7;
    if (_boolPrefs['calendar_data_seeded_v1'] == true) return 6;
    if (_boolPrefs['session_feeling_fields_migrated_v1'] == true) return 5;
    if (_boolPrefs['exercise_round_defaults_migrated_v1'] == true) {
      return 4;
    }
    if (_boolPrefs['seed_units_migrated_v1'] == true) return 3;
    if (_boolPrefs['seed_loaded'] == true) return 2;
    return 1;
  }

  @override
  Future<({int from, int to})?> getLastDataVersionTransition() async {
    if (_dataVersionLastFrom == null || _dataVersionLastTo == null) {
      return null;
    }
    return (from: _dataVersionLastFrom!, to: _dataVersionLastTo!);
  }

  @override
  Future<void> setLastDataVersionTransition(int from, int to) async {
    _dataVersionLastFrom = from;
    _dataVersionLastTo = to;
  }

  // ===== NUTRITION =====

  @override
  Future<NutritionTarget?> getNutritionTargetForDate(int dateMs) async {
    // Check if target exists for this exact date
    if (_nutritionTargetsByDate.containsKey(dateMs)) {
      return _nutritionTargetsByDate[dateMs];
    }

    // Walk backward to find the most recent ancestor target. Keys are local
    // midnights, so step by calendar day: a fixed 24 h step misses every key
    // after a DST change (it lands at 01:00 or 23:00 local).
    final from = DateTime.fromMillisecondsSinceEpoch(dateMs);
    var day = DateTime(from.year, from.month, from.day - 1);
    while (day.millisecondsSinceEpoch > 0) {
      final ancestorTarget =
          _nutritionTargetsByDate[day.millisecondsSinceEpoch];
      if (ancestorTarget != null) {
        // Return a copy (rolls over to the requested date)
        return ancestorTarget.copyWith(dateMs: dateMs);
      }
      day = DateTime(day.year, day.month, day.day - 1);
    }

    // No ancestor found
    return null;
  }

  @override
  Future<void> saveNutritionTargetForDate(
    int dateMs,
    NutritionTarget target,
  ) async {
    // Fetch the old target (if it exists) to compare for forward propagation
    final oldTarget = _nutritionTargetsByDate[dateMs];

    // Save the new target for this date
    final targetToSave = target.copyWith(dateMs: dateMs);
    _nutritionTargetsByDate[dateMs] = targetToSave;

    // Forward propagation: update future dates that had the old values
    if (oldTarget != null) {
      final sortedFutureKeys =
          _nutritionTargetsByDate.keys.where((k) => k > dateMs).toList()
            ..sort();

      for (final futureKey in sortedFutureKeys) {
        final futureTarget = _nutritionTargetsByDate[futureKey];
        if (futureTarget != null) {
          // Only update if the future target is identical to the old one
          if (futureTarget.calories == oldTarget.calories &&
              futureTarget.protein == oldTarget.protein &&
              futureTarget.carbs == oldTarget.carbs &&
              futureTarget.fat == oldTarget.fat) {
            // Update to the new values, preserving the future date
            final updated = target.copyWith(dateMs: futureKey);
            _nutritionTargetsByDate[futureKey] = updated;
          }
        }
      }
    }
  }

  @override
  Future<NutritionTarget?> getNutritionTarget() async {
    return getNutritionTargetForDate(OmniDateUtils.todayMidnightMs());
  }

  @override
  Future<void> saveNutritionTarget(NutritionTarget target) async {
    return saveNutritionTargetForDate(OmniDateUtils.todayMidnightMs(), target);
  }

  // ===== SESSION BLOCKS =====

  @override
  Future<List<SessionBlock>> getSessionBlocks(String sessionId) async {
    final blocks = _sessionBlocks.values
        .where((b) => b.sessionId == sessionId)
        .toList();
    blocks.sort((a, b) {
      final topCompare = _effectiveBlockTopLevelOrder(
        a,
      ).compareTo(_effectiveBlockTopLevelOrder(b));
      if (topCompare != 0) return topCompare;

      final legacyCompare = a.orderIndex.compareTo(b.orderIndex);
      if (legacyCompare != 0) return legacyCompare;

      final createdCompare = a.createdAtMs.compareTo(b.createdAtMs);
      if (createdCompare != 0) return createdCompare;

      return a.id.compareTo(b.id);
    });
    return blocks;
  }

  @override
  Future<String> createSessionBlock(SessionBlock block) async {
    final normalized = SessionBlock(
      id: block.id,
      sessionId: block.sessionId,
      name: block.name,
      orderIndex: block.orderIndex,
      topLevelOrderIndex:
          block.topLevelOrderIndex ??
          _nextTopLevelOrderForSession(block.sessionId),
      createdAtMs: block.createdAtMs,
      updatedAtMs: block.updatedAtMs,
    );
    _sessionBlocks[normalized.id] = normalized;
    return normalized.id;
  }

  @override
  Future<void> updateSessionBlock(SessionBlock block) async {
    _sessionBlocks[block.id] = block;
  }

  @override
  Future<void> deleteSessionBlock(String blockId) async {
    // 1. Find all efforts linked to this block
    final linkedEffortIds = _efforts.entries
        .where((e) => e.value.blockId == blockId)
        .map((e) => e.key)
        .toList();

    // 2. For each linked effort, cascade-delete sub-records then the effort itself
    for (final effortId in linkedEffortIds) {
      // D-131: summaries of the effort and of its instances go with them.
      _removeSensorSummariesTargeting(SensorSummary.scopeEffort, [effortId]);
      _removeSensorSummariesTargeting(
        SensorSummary.scopeRoundInstance,
        (_roundInstances[effortId] ?? const <RoundInstance>[]).map((r) => r.id),
      );
      _removeSensorSummariesTargeting(
        SensorSummary.scopeTimedInstance,
        (_timedInstances[effortId] ?? const <TimedInstance>[]).map((t) => t.id),
      );
      _observations.removeWhere((_, obs) => obs.effortId == effortId);
      _roundInstances.remove(effortId);
      _timedInstances.remove(effortId);
      _entryRests.remove(effortId);
      _efforts.remove(effortId);
    }

    // 3. Delete the block itself
    _sessionBlocks.remove(blockId);
  }

  @override
  Future<void> reorderSessionBlocks(
    String sessionId,
    List<String> orderedIds,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < orderedIds.length; i++) {
      final id = orderedIds[i];
      final existing = _sessionBlocks[id];
      if (existing == null) continue;
      if (existing.sessionId != sessionId) continue;
      _sessionBlocks[id] = SessionBlock(
        id: existing.id,
        sessionId: existing.sessionId,
        name: existing.name,
        orderIndex: i,
        topLevelOrderIndex: i,
        createdAtMs: existing.createdAtMs,
        updatedAtMs: now,
      );
    }
  }

  @override
  Future<String> cloneSessionBlock(String blockId) async {
    final original = _sessionBlocks[blockId];
    if (original == null) throw StateError('SessionBlock $blockId not found');

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final name = _formatBlockTimeLabel(nowMs);

    final maxOrder = _sessionBlocks.values
        .where((b) => b.sessionId == original.sessionId)
        .fold<int>(-1, (m, b) => b.orderIndex > m ? b.orderIndex : m);

    final newBlock = SessionBlock(
      id: _mockUuid.v4(),
      sessionId: original.sessionId,
      name: name,
      orderIndex: maxOrder + 1,
      topLevelOrderIndex: _nextTopLevelOrderForSession(original.sessionId),
      createdAtMs: nowMs,
      updatedAtMs: nowMs,
    );
    _sessionBlocks[newBlock.id] = newBlock;

    // Deep-clone all efforts linked to the original block
    final linkedEfforts =
        _efforts.values.where((e) => e.blockId == blockId).toList()
          ..sort((a, b) {
            final blockCompare = _effectiveEffortBlockOrder(
              a,
            ).compareTo(_effectiveEffortBlockOrder(b));
            if (blockCompare != 0) return blockCompare;

            final legacyCompare = a.orderIndex.compareTo(b.orderIndex);
            if (legacyCompare != 0) return legacyCompare;

            final createdCompare = a.createdAtMs.compareTo(b.createdAtMs);
            if (createdCompare != 0) return createdCompare;

            return a.id.compareTo(b.id);
          });

    for (var i = 0; i < linkedEfforts.length; i++) {
      final effort = linkedEfforts[i];
      final newEffortId = _mockUuid.v4();

      _efforts[newEffortId] = SegmentEffort(
        id: newEffortId,
        segmentId: effort.segmentId,
        orderIndex: i,
        topLevelOrderIndex: newBlock.topLevelOrderIndex ?? newBlock.orderIndex,
        blockOrderIndex: i,
        effortKind: effort.effortKind,
        exerciseId: effort.exerciseId,
        note: effort.note,
        blockId: newBlock.id,
        createdAtMs: nowMs,
        updatedAtMs: nowMs,
      );

      // Clone observations — preserve all numeric values from the source
      final observations = _observations.values
          .where((o) => o.effortId == effort.id)
          .toList();
      for (final obs in observations) {
        final newObs = EffortObservation(
          id: _clonedRowId(
            obs.id,
            sourceEffortId: effort.id,
            newEffortId: newEffortId,
            freshId: _mockUuid.v4(),
          ),
          effortId: newEffortId,
          metricId: obs.metricId,
          unitId: obs.unitId,
          valueInt: obs.valueInt,
          valueReal: obs.valueReal,
          valueText: obs.valueText,
          valueBool: obs.valueBool,
          valueSource: obs.valueSource,
          rpeRating: obs.rpeRating,
          restDurationMs: obs.restDurationMs,
          createdAtMs: nowMs,
          updatedAtMs: nowMs,
        );
        _observations[newObs.id] = newObs;
      }

      // Clone round instances with state reset to notStarted
      final rounds = (_roundInstances[effort.id] ?? []);
      for (final r in rounds) {
        final newRound = RoundInstance(
          id: _mockUuid.v4(),
          effortId: newEffortId,
          roundIndex: r.roundIndex,
          plannedDurationSecs: r.plannedDurationSecs,
          actualDurationSecs: 0,
          startedAtMs: 0,
          finishedAtMs: null,
          completed: false,
          state: RoundState.notStarted,
          pausedAtMs: null,
          totalPausedDurationMs: 0,
          createdAtMs: nowMs,
          updatedAtMs: nowMs,
        );
        _roundInstances.putIfAbsent(newEffortId, () => []).add(newRound);
      }

      // Clone timed instances with state reset to notStarted
      final timed = (_timedInstances[effort.id] ?? []);
      for (final t in timed) {
        final newTimed = TimedInstance(
          id: _mockUuid.v4(),
          effortId: newEffortId,
          entryIndex: t.entryIndex,
          targetDurationSecs: t.targetDurationSecs,
          actualDurationSecs: 0,
          startedAtMs: 0,
          finishedAtMs: null,
          state: TimedState.notStarted,
          pausedAtMs: null,
          totalPausedDurationMs: 0,
          createdAtMs: nowMs,
          updatedAtMs: nowMs,
        );
        _timedInstances.putIfAbsent(newEffortId, () => []).add(newTimed);
      }
    }

    return newBlock.id;
  }

  /// A copied row's id (D-329): its source id with the effort id replaced, so
  /// the copy's entries stay addressable like any other. A source row that
  /// carries no entry number, or belongs to another effort, keeps a fresh
  /// unique id.
  String _clonedRowId(
    String sourceId, {
    required String sourceEffortId,
    required String newEffortId,
    required String freshId,
  }) {
    final prefix = 'obs-$sourceEffortId-';
    if (!sourceId.startsWith(prefix)) return freshId;
    if (EntryRows.parseId(sourceId) == null) return freshId;
    return 'obs-$newEffortId-${sourceId.substring(prefix.length)}';
  }

  String _formatBlockTimeLabel(int timestampMs) {
    final now = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final hour12 = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final minute = now.minute.toString().padLeft(2, '0');
    final period = now.hour < 12 ? 'AM' : 'PM';
    return '$hour12:$minute $period';
  }

  @override
  Future<void> assignEffortToBlock(String effortId, String? blockId) async {
    final existing = _efforts[effortId];
    if (existing == null) return;

    int topLevelOrderIndex;
    int? blockOrderIndex;
    int orderIndex;

    if (blockId == null) {
      final sessionId = _getSessionIdForSegment(existing.segmentId);
      topLevelOrderIndex =
          existing.topLevelOrderIndex ??
          (sessionId == null
              ? existing.orderIndex
              : _nextTopLevelOrderForSession(sessionId));
      blockOrderIndex = null;
      orderIndex = topLevelOrderIndex;
    } else {
      topLevelOrderIndex = _blockTopLevelOrderOrFallback(
        blockId,
        existing.segmentId,
      );
      blockOrderIndex = _nextBlockOrderIndex(blockId);
      orderIndex = blockOrderIndex;
    }

    _efforts[effortId] = SegmentEffort(
      id: existing.id,
      segmentId: existing.segmentId,
      orderIndex: orderIndex,
      topLevelOrderIndex: topLevelOrderIndex,
      blockOrderIndex: blockOrderIndex,
      effortKind: existing.effortKind,
      exerciseId: existing.exerciseId,
      note: existing.note,
      blockId: blockId,
      createdAtMs: existing.createdAtMs,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  int _effectiveBlockTopLevelOrder(SessionBlock block) =>
      block.topLevelOrderIndex ?? block.orderIndex;

  int _effectiveEffortTopLevelOrder(SegmentEffort effort) =>
      effort.topLevelOrderIndex ?? effort.orderIndex;

  int _effectiveEffortBlockOrder(SegmentEffort effort) =>
      effort.blockOrderIndex ?? effort.orderIndex;

  String? _getSessionIdForSegment(String segmentId) =>
      _segments[segmentId]?.sessionId;

  int _nextTopLevelOrderForSession(String sessionId) {
    var maxOrder = -1;

    for (final block in _sessionBlocks.values) {
      if (block.sessionId != sessionId) continue;
      final order = _effectiveBlockTopLevelOrder(block);
      if (order > maxOrder) maxOrder = order;
    }

    final segmentIds = _segments.values
        .where((segment) => segment.sessionId == sessionId)
        .map((segment) => segment.id)
        .toSet();

    for (final effort in _efforts.values) {
      if (!segmentIds.contains(effort.segmentId)) continue;
      if (effort.blockId != null) continue;
      final order = _effectiveEffortTopLevelOrder(effort);
      if (order > maxOrder) maxOrder = order;
    }

    return maxOrder + 1;
  }

  int _nextBlockOrderIndex(String blockId) {
    var maxOrder = -1;

    for (final effort in _efforts.values) {
      if (effort.blockId != blockId) continue;
      final order = _effectiveEffortBlockOrder(effort);
      if (order > maxOrder) maxOrder = order;
    }

    return maxOrder + 1;
  }

  int _blockTopLevelOrderOrFallback(String blockId, String segmentId) {
    final block = _sessionBlocks[blockId];
    if (block != null) {
      return _effectiveBlockTopLevelOrder(block);
    }

    final sessionId = _getSessionIdForSegment(segmentId);
    if (sessionId == null) return 0;
    return _nextTopLevelOrderForSession(sessionId);
  }

  // ===== WATCH CAPTURE: SESSION INBOX + SENSOR SUMMARIES (D-131 / D-132) =====
  //
  // Mirrors HiveWorkoutRepository value for value, including ordering and
  // cascades; test/watch_capture_repository_parity_test.dart runs one body
  // against both.

  @override
  Future<bool> stageWatchInboxEntry(WatchInboxEntry entry) async {
    if (_watchInbox.containsKey(entry.entryId)) return false;
    _watchInbox[entry.entryId] = entry;
    return true;
  }

  @override
  Future<List<WatchInboxEntry>> getWatchInboxEntriesForSession(
    String watchSessionId,
  ) async {
    final entries = _watchInbox.values
        .where((e) => e.watchSessionId == watchSessionId)
        .toList();
    entries.sort((a, b) {
      final byReceived = a.receivedAtMs.compareTo(b.receivedAtMs);
      if (byReceived != 0) return byReceived;
      return a.entryId.compareTo(b.entryId);
    });
    return entries;
  }

  @override
  Future<WatchInboxEntry?> getWatchInboxEntry(String entryId) async {
    return _watchInbox[entryId];
  }

  @override
  Future<void> markWatchInboxEntriesApplied(
    Iterable<String> entryIds,
    int appliedAtMs,
  ) async {
    for (final entryId in entryIds.toSet()) {
      final staged = _watchInbox[entryId];
      if (staged == null || staged.appliedAtMs != null) continue;
      _watchInbox[entryId] = WatchInboxEntry.fromMap({
        ...staged.toMap(),
        'applied_at_ms': appliedAtMs,
      });
    }
  }

  @override
  Future<void> clearWatchInboxApplied(Iterable<String> entryIds) async {
    for (final entryId in entryIds.toSet()) {
      final staged = _watchInbox[entryId];
      if (staged == null || staged.appliedAtMs == null) continue;
      _watchInbox[entryId] = staged.unapplied();
    }
  }

  @override
  Future<List<String>> getWatchSessionIdsWithUnappliedEnd() async {
    final ends = _watchInbox.values
        .where(
          (e) =>
              e.kind == WatchInboxEntry.kindSessionEnd && e.appliedAtMs == null,
        )
        .toList();
    ends.sort((a, b) {
      final byReceived = a.receivedAtMs.compareTo(b.receivedAtMs);
      if (byReceived != 0) return byReceived;
      return a.watchSessionId.compareTo(b.watchSessionId);
    });
    final ids = <String>[];
    for (final end in ends) {
      if (!ids.contains(end.watchSessionId)) ids.add(end.watchSessionId);
    }
    return ids;
  }

  @override
  Future<bool> createSensorSummary(SensorSummary summary) async {
    if (_sensorSummaries.containsKey(summary.id)) return false;
    _sensorSummaries[summary.id] = summary;
    return true;
  }

  /// The order both sensor-summary reads use: scope (in
  /// `SensorSummary.scopes` order), then `windowStartMs`, then `targetId`.
  ///
  /// One comparator for the single-session read and the bulk read, so the two
  /// orders cannot drift (D-513).
  static int _compareSensorSummaries(SensorSummary a, SensorSummary b) {
    final byScope = SensorSummary.scopes
        .indexOf(a.scope)
        .compareTo(SensorSummary.scopes.indexOf(b.scope));
    if (byScope != 0) return byScope;
    final byStart = a.windowStartMs.compareTo(b.windowStartMs);
    if (byStart != 0) return byStart;
    return a.targetId.compareTo(b.targetId);
  }

  @override
  Future<List<SensorSummary>> getSensorSummariesForSession(
    String sessionId,
  ) async {
    final summaries = _sensorSummaries.values
        .where((s) => s.sessionId == sessionId)
        .toList();
    summaries.sort(_compareSensorSummaries);
    return summaries;
  }

  @override
  Future<Map<String, List<SensorSummary>>> getSensorSummariesBySession() async {
    final grouped = <String, List<SensorSummary>>{};
    for (final summary in _sensorSummaries.values) {
      (grouped[summary.sessionId] ??= <SensorSummary>[]).add(summary);
    }
    for (final summaries in grouped.values) {
      summaries.sort(_compareSensorSummaries);
    }
    return grouped;
  }

  @override
  Future<bool> putSessionEnergy(SessionEnergy energy) async {
    final existing = _sessionEnergy[energy.sessionId];
    if (existing != null &&
        existing.source == SessionEnergy.sourceMeasured &&
        energy.source == SessionEnergy.sourceEstimated) {
      return false;
    }
    _sessionEnergy[energy.sessionId] = energy;
    return true;
  }

  @override
  Future<SessionEnergy?> getSessionEnergy(String sessionId) async =>
      _sessionEnergy[sessionId];

  @override
  Future<bool> putSessionRoute(SessionRoute route) async {
    final existing = _sessionRoutes[route.sessionId];
    if (existing != null && existing.hasSameRoute(route)) return false;
    _sessionRoutes[route.sessionId] = route;
    return true;
  }

  @override
  Future<SessionRoute?> getSessionRoute(String sessionId) async =>
      _sessionRoutes[sessionId];

  @override
  Future<void> deleteSessionRoute(String sessionId) async {
    _sessionRoutes.remove(sessionId);
  }

  @override
  Future<bool> putSessionHeartRate(SessionHeartRate series) async {
    final existing = _sessionHeartRates[series.sessionId];
    if (existing != null && existing.hasSameSeries(series)) return false;
    _sessionHeartRates[series.sessionId] = series;
    return true;
  }

  @override
  Future<SessionHeartRate?> getSessionHeartRate(String sessionId) async =>
      _sessionHeartRates[sessionId];

  @override
  Future<void> deleteSessionHeartRate(String sessionId) async {
    _sessionHeartRates.remove(sessionId);
  }

  // ===== BACKUP =====
  //
  // The Mock holds the same rows HiveWorkoutRepository stores, so a snapshot
  // taken here is the one the file engine writes to disk, and a snapshot
  // imported here leaves the store the same values a Hive import does
  // (D-27801, D-27803, D-27805). The tables below are the Mock's half of the
  // Hive allowlist: one entry per box, with the read and the write of the
  // store behind it.

  /// Every map box a snapshot carries, in the order the Hive runtime declares
  /// them. The legacy by-id `nutrition_targets` box has no Mock store and
  /// exports empty, and an import of it is accepted and ignored; the bundled
  /// `foods_catalog` box is not carried at all and is refused on import, the
  /// way the Hive runtime refuses it (D-27810).
  static const List<String> _backupMapBoxes = [
    'exercises',
    'sessions',
    'user_profile',
    'body_measurements',
    'segments',
    'efforts',
    'observations',
    'units',
    'metrics',
    'muscle_groups',
    'disciplines',
    'sport_categories',
    'equipment',
    'tags',
    'templates',
    'template_segments',
    'template_efforts',
    'template_targets',
    'nutrition_targets',
    'nutrition_targets_by_date',
    'food_groups',
    'foods',
    'consumed_foods',
    'water_log',
    'round_instances',
    'timed_instances',
    'entry_rests',
    'exercise_notes',
    'planned_sessions',
    'training_periods',
    'session_blocks',
    'watch_inbox',
    'sensor_summaries',
    'session_energy',
    'session_routes',
    'session_heart_rates',
  ];

  static const List<String> _backupListBoxes = [
    'exercise_muscle_groups',
    'exercise_equipment',
    'exercise_tags',
    'metric_effort_kinds',
    'exercise_capabilities',
  ];

  /// Meta values that belong to this device, not to the user's data: the
  /// notification prompt and the diagnostic data-version transition.
  static const Set<String> _backupDeviceOnlyMetaKeys = {
    'notification_permission_asked',
    'exact_alarm_prompt_asked',
    'data_version_last_from',
    'data_version_last_to',
  };

  static const String _seedEntryTouchedKeyPrefix = 'seed_entry_touched_';
  static const String _catalogVersionKey = 'catalog_version';
  static const String _dataVersionKey = 'data_version';

  @override
  Future<BackupSnapshot> exportSnapshot() async {
    final mapStores = <String, _MockBackupStore>{
      for (final store in _backupMapStores()) store.name: store,
    };
    final listStores = <String, _MockBackupListStore>{
      for (final store in _backupListStores()) store.name: store,
    };
    final collections = <String, Map<String, Object?>>{
      for (final name in _backupMapBoxes) name: mapStores[name]!.read(),
      // The foods the user created travel as a collection of their own
      // (plan 354, D-35401).
      createdFoodsCollection: _modelRows(<String, Food>{
        for (final entry in _catalogFoods.entries)
          if (!bundledCatalogFoodIds.contains(entry.key)) entry.key: entry.value,
      }, (f) => f.toMap()),
    };
    final lists = <String, Map<String, List<Object?>>>{
      for (final name in _backupListBoxes) name: listStores[name]!.read(),
    };
    return BackupSnapshot(
      collections: collections,
      lists: lists,
      meta: _exportMeta(),
      dataVersion: await getDataVersion(),
      catalogVersion: await getCatalogVersion(),
    );
  }

  @override
  Future<void> importSnapshot(BackupSnapshot snapshot) async {
    final mapStores = <String, _MockBackupStore>{
      for (final store in _backupMapStores()) store.name: store,
    };
    final listStores = <String, _MockBackupListStore>{
      for (final store in _backupListStores()) store.name: store,
    };

    // Validate every name before writing anything, so an unknown collection
    // leaves the store exactly as it was. `foods_catalog` and the legacy
    // `nutrition_targets` box are classified the way the Hive runtime
    // classifies them: refused, and accepted-and-ignored.
    for (final name in snapshot.collections.keys) {
      if (name == createdFoodsCollection) continue;
      if (!_backupMapBoxes.contains(name)) {
        throw ArgumentError('Unknown backup collection: $name');
      }
    }
    for (final name in snapshot.lists.keys) {
      if (!_backupListBoxes.contains(name)) {
        throw ArgumentError('Unknown backup collection: $name');
      }
    }

    // Replace each carried collection; a collection the snapshot omits keeps
    // the Mock's rows, as a Hive box keeps its own.
    for (final entry in snapshot.collections.entries) {
      if (entry.key == createdFoodsCollection) continue;
      mapStores[entry.key]!.write(entry.value);
    }
    for (final entry in snapshot.lists.entries) {
      listStores[entry.key]!.write(entry.value);
    }

    // The created foods replace the device's own; shipped rows are never
    // touched and a snapshot row with a shipped id is skipped (D-35401,
    // D-35402). A snapshot without the collection leaves them as they are.
    final createdFoods = snapshot.collections[createdFoodsCollection];
    if (createdFoods != null) {
      _catalogFoods.removeWhere(
        (id, _) => !bundledCatalogFoodIds.contains(id),
      );
      for (final entry in _parsedRows(createdFoods, Food.fromMap).entries) {
        if (bundledCatalogFoodIds.contains(entry.key)) continue;
        _catalogFoods[entry.key] = entry.value.copyWith(isCatalog: true);
      }
    }

    // A restore replaces the sessions, so a snapshot without routes empties
    // the box: the routes of the sessions it replaced go with them (plan 328,
    // D-32802). The heart-rate series go the same way (plan 349, D-34902).
    if (!snapshot.collections.containsKey('session_routes')) {
      _sessionRoutes.clear();
    }
    if (!snapshot.collections.containsKey('session_heart_rates')) {
      _sessionHeartRates.clear();
    }

    _importMeta(snapshot.meta);
  }

  List<_MockBackupStore> _backupMapStores() => [
    _modelStore('exercises', _exercises, (e) => e.toMap(), Exercise.fromMap),
    _modelStore(
      'sessions',
      _sessions,
      (s) => s.toMap(),
      TrainingSession.fromMap,
    ),
    _modelStore(
      'user_profile',
      _userProfiles,
      (p) => p.toMap(),
      UserProfile.fromMap,
    ),
    _modelStore(
      'body_measurements',
      _bodyMeasurements,
      (m) => m.toMap(),
      BodyMeasurementEntry.fromMap,
    ),
    _modelStore(
      'segments',
      _segments,
      (s) => s.toMap(),
      SessionSegment.fromMap,
    ),
    _modelStore('efforts', _efforts, (e) => e.toMap(), SegmentEffort.fromMap),
    _modelStore(
      'observations',
      _observations,
      (o) => o.toMap(),
      EffortObservation.fromMap,
    ),
    _modelStore('units', _units, (u) => u.toMap(), UnitModel.fromMap),
    _modelStore(
      'metrics',
      _metrics,
      (m) => m.toMap(),
      MetricDefinition.fromMap,
    ),
    _modelStore(
      'muscle_groups',
      _muscleGroups,
      (g) => g.toMap(),
      MuscleGroup.fromMap,
    ),
    _modelStore(
      'disciplines',
      _disciplines,
      (d) => d.toMap(),
      Discipline.fromMap,
    ),
    _modelStore(
      'sport_categories',
      _sportCategories,
      (c) => c.toMap(),
      SportCategory.fromMap,
    ),
    _modelStore('equipment', _equipment, (e) => e.toMap(), Equipment.fromMap),
    _modelStore('tags', _tags, (t) => t.toMap(), Tag.fromMap),
    _modelStore(
      'templates',
      _templates,
      (t) => t.toMap(),
      WorkoutTemplate.fromMap,
    ),
    _modelStore(
      'template_segments',
      _templateSegments,
      (s) => s.toMap(),
      TemplateSegment.fromMap,
    ),
    _modelStore(
      'template_efforts',
      _templateEfforts,
      (e) => e.toMap(),
      TemplateEffort.fromMap,
    ),
    _modelStore(
      'template_targets',
      _templateTargets,
      (t) => t.toMap(),
      TemplateTarget.fromMap,
    ),
    // The legacy by-id nutrition box: the Mock never wrote it, and nothing
    // reads it once the day-key box carries the targets.
    _MockBackupStore(
      'nutrition_targets',
      read: () => <String, Object?>{},
      write: (rows) {},
    ),
    _MockBackupStore(
      'nutrition_targets_by_date',
      read: () => <String, Object?>{
        for (final entry in _nutritionTargetsByDate.entries)
          _dayKey(entry.key).toString(): _jsonSafeMap(entry.value.toMap()),
      },
      write: (rows) {
        _nutritionTargetsByDate.clear();
        for (final row in rows.values) {
          final target = NutritionTarget.fromMap(_asRow(row));
          final dateMs = target.dateMs;
          if (dateMs != null) _nutritionTargetsByDate[dateMs] = target;
        }
      },
    ),
    _modelStore('food_groups', _foodGroups, (g) => g.toMap(), FoodGroup.fromMap),
    // Only the user's library rows travel in `foods`; a bundled-catalog row
    // lives in `foods_catalog`, which no snapshot carries (D-27810).
    _MockBackupStore(
      'foods',
      read: () => _modelRows(<String, Food>{
        for (final entry in _foods.entries)
          if (!entry.value.isCatalog) entry.key: entry.value,
      }, (f) => f.toMap()),
      write: (rows) => _foods
        ..clear()
        ..addAll(_parsedRows(rows, Food.fromMap)),
    ),
    _modelStore(
      'consumed_foods',
      _consumedFoods,
      (c) => c.toMap(),
      ConsumedFood.fromMap,
    ),
    _MockBackupStore(
      'water_log',
      read: _waterRows,
      write: _importWaterRows,
    ),
    _MockBackupStore(
      'round_instances',
      read: () => _effortRows(_roundInstances, (r) => r.toMap(), (r) => r.id),
      write: (rows) => _replaceEffortRows(
        _roundInstances,
        rows,
        RoundInstance.fromMap,
        (r) => r.effortId,
      ),
    ),
    _MockBackupStore(
      'timed_instances',
      read: () => _effortRows(_timedInstances, (t) => t.toMap(), (t) => t.id),
      write: (rows) => _replaceEffortRows(
        _timedInstances,
        rows,
        TimedInstance.fromMap,
        (t) => t.effortId,
      ),
    ),
    _MockBackupStore(
      'entry_rests',
      read: () => _effortRows(_entryRests, (r) => r.toMap(), (r) => r.id),
      write: (rows) => _replaceEffortRows(
        _entryRests,
        rows,
        EntryRest.fromMap,
        (r) => r.effortId,
      ),
    ),
    // The Mock keys a note by its exercise; Hive keys it by the note id, so
    // the row travels under `note.id` and lands back under `note.exerciseId`.
    _MockBackupStore(
      'exercise_notes',
      read: () =>
          _modelRows(_exerciseNotes, (n) => n.toMap(), keyOf: (n) => n.id),
      write: (rows) => _exerciseNotes
        ..clear()
        ..addAll(
          _parsedRows(
            rows,
            ExerciseNote.fromMap,
            keyOf: (n) => n.exerciseId,
          ),
        ),
    ),
    _modelStore(
      'planned_sessions',
      _plannedSessions,
      (p) => p.toMap(),
      PlannedSession.fromMap,
    ),
    _modelStore(
      'training_periods',
      _periods,
      (p) => p.toMap(),
      TrainingPeriod.fromMap,
    ),
    _modelStore(
      'session_blocks',
      _sessionBlocks,
      (b) => b.toMap(),
      SessionBlock.fromMap,
    ),
    _modelStore(
      'watch_inbox',
      _watchInbox,
      (e) => e.toMap(),
      WatchInboxEntry.fromMap,
    ),
    _modelStore(
      'sensor_summaries',
      _sensorSummaries,
      (s) => s.toMap(),
      SensorSummary.fromMap,
    ),
    _modelStore(
      'session_energy',
      _sessionEnergy,
      (e) => e.toMap(),
      SessionEnergy.fromMap,
    ),
    _modelStore(
      'session_routes',
      _sessionRoutes,
      (r) => r.toMap(),
      SessionRoute.fromMap,
    ),
    _modelStore(
      'session_heart_rates',
      _sessionHeartRates,
      (s) => s.toMap(),
      SessionHeartRate.fromMap,
    ),
  ];

  List<_MockBackupListStore> _backupListStores() => [
    _MockBackupListStore(
      'exercise_muscle_groups',
      read: () => <String, List<Object?>>{
        for (final entry in _exerciseMuscleLinks.entries)
          entry.key: _jsonSafeList([
            for (final link in entry.value) link.toMap(),
          ]),
      },
      write: (rows) => _exerciseMuscleLinks
        ..clear()
        ..addAll(<String, List<ExerciseMuscleLink>>{
          for (final entry in rows.entries)
            entry.key: <ExerciseMuscleLink>[
              for (final row in entry.value)
                ExerciseMuscleLink.fromMap(_asRow(row)),
            ],
        }),
    ),
    _stringListStore('exercise_equipment', _exerciseEquipment),
    _stringListStore('exercise_tags', _exerciseTags),
    _stringListStore('metric_effort_kinds', _metricEffortKinds),
    _stringListStore('exercise_capabilities', _exerciseCapabilities),
  ];

  /// One map box backed by a store of models: the key is the store key (the
  /// row's own id) and the value is the model's `toMap()`.
  _MockBackupStore _modelStore<T>(
    String name,
    Map<String, T> store,
    Map<String, dynamic> Function(T) toMap,
    T Function(Map<String, dynamic>) fromMap,
  ) => _MockBackupStore(
    name,
    read: () => _modelRows(store, toMap),
    write: (rows) => store
      ..clear()
      ..addAll(_parsedRows(rows, fromMap)),
  );

  /// One list box backed by a store of string lists, keyed by the parent id.
  _MockBackupListStore _stringListStore(
    String name,
    Map<String, List<String>> store,
  ) => _MockBackupListStore(
    name,
    read: () => <String, List<Object?>>{
      for (final entry in store.entries) entry.key: _jsonSafeList(entry.value),
    },
    write: (rows) => store
      ..clear()
      ..addAll(<String, List<String>>{
        for (final entry in rows.entries)
          entry.key: List<String>.from(entry.value),
      }),
  );

  static Map<String, Object?> _modelRows<T>(
    Map<String, T> store,
    Map<String, dynamic> Function(T) toMap, {
    String Function(T)? keyOf,
  }) => <String, Object?>{
    for (final entry in store.entries)
      (keyOf == null ? entry.key : keyOf(entry.value)): _jsonSafeMap(
        toMap(entry.value),
      ),
  };

  static Map<String, T> _parsedRows<T>(
    Map<String, Object?> rows,
    T Function(Map<String, dynamic>) fromMap, {
    String Function(T)? keyOf,
  }) {
    final parsed = <String, T>{};
    for (final entry in rows.entries) {
      final row = fromMap(_asRow(entry.value));
      parsed[keyOf == null ? entry.key : keyOf(row)] = row;
    }
    return parsed;
  }

  /// Rows held in per-parent lists (`round_instances`, `timed_instances`,
  /// `entry_rests`) flatten to one row per id, the key Hive writes them under.
  static Map<String, Object?> _effortRows<T>(
    Map<String, List<T>> store,
    Map<String, dynamic> Function(T) toMap,
    String Function(T) idOf,
  ) {
    final rows = <String, Object?>{};
    for (final entries in store.values) {
      for (final entry in entries) {
        rows[idOf(entry)] = _jsonSafeMap(toMap(entry));
      }
    }
    return rows;
  }

  static void _replaceEffortRows<T>(
    Map<String, List<T>> store,
    Map<String, Object?> rows,
    T Function(Map<String, dynamic>) fromMap,
    String Function(T) effortIdOf,
  ) {
    store.clear();
    for (final entry in rows.entries) {
      final row = fromMap(_asRow(entry.value));
      (store[effortIdOf(row)] ??= <T>[]).add(row);
    }
  }

  /// `water_log` keyed by the calendar day's UTC midnight (plan 235). The Mock
  /// stores the volume and the applied-tap ledger, not row timestamps, so a
  /// row carries the fields it can fill (D-27810).
  Map<String, Object?> _waterRows() {
    final dates = <int>{
      ..._waterVolumesByDate.keys,
      ..._waterTapIdsByDate.keys,
    };
    final rows = <String, Object?>{};
    for (final dateMs in dates) {
      final key = _dayKey(dateMs);
      final ledger = _waterTapIdsByDate[dateMs];
      rows[key.toString()] = <String, Object?>{
        'id': WaterLogEntry.idForDate(key),
        'date_ms': key,
        'volume_ml': _waterVolumesByDate[dateMs] ?? 0,
        if (ledger != null) 'applied_tap_ids': _jsonSafeList(ledger),
      };
    }
    return rows;
  }

  void _importWaterRows(Map<String, Object?> rows) {
    _waterVolumesByDate.clear();
    _waterTapIdsByDate.clear();
    for (final row in rows.values) {
      final map = _asRow(row);
      final dateMs = OmniDateUtils.localMidnightOfDayKeyMs(
        map['date_ms'] as int,
      );
      final volume = map['volume_ml'];
      _waterVolumesByDate[dateMs] = volume is int ? volume : 0;
      final ledger = map['applied_tap_ids'];
      if (ledger is List) {
        _waterTapIdsByDate[dateMs] = List<String>.from(ledger);
      }
    }
  }

  /// Every meta value a Hive meta box holds, minus the device-only ones, in
  /// the shape the Hive export produces: the prefs as they are, the
  /// tombstones under their prefixed key, and the two version ints when the
  /// Mock has them (an absent version is an absent key, as on the Hive side).
  Map<String, Object?> _exportMeta() {
    final meta = <String, Object?>{
      for (final entry in _boolPrefs.entries)
        if (!_backupDeviceOnlyMetaKeys.contains(entry.key))
          entry.key: entry.value,
      for (final entry in _stringPrefs.entries)
        if (!_backupDeviceOnlyMetaKeys.contains(entry.key))
          entry.key: entry.value,
      for (final entry in _seedEntryTouched.entries)
        '$_seedEntryTouchedKeyPrefix${entry.key}': entry.value,
    };
    final dataVersion = _dataVersion;
    if (dataVersion != null) meta[_dataVersionKey] = dataVersion;
    final catalogVersion = _catalogVersion;
    if (catalogVersion != null) meta[_catalogVersionKey] = catalogVersion;
    return meta;
  }

  /// Replaces the carried meta values and only those: a device-only key keeps
  /// the device's value, and a key the snapshot leaves out is gone, so the
  /// versions read the way a Hive store without those keys reads.
  void _importMeta(Map<String, Object?> meta) {
    for (final key in <String>[..._boolPrefs.keys, ..._stringPrefs.keys]) {
      if (_backupDeviceOnlyMetaKeys.contains(key)) continue;
      _boolPrefs.remove(key);
      _stringPrefs.remove(key);
    }
    // Every tombstone is a carried meta key, so all of them are stale.
    _seedEntryTouched.clear();

    for (final entry in meta.entries) {
      final key = entry.key;
      if (_backupDeviceOnlyMetaKeys.contains(key)) continue;
      final value = entry.value;
      if (value is bool) {
        if (key.startsWith(_seedEntryTouchedKeyPrefix)) {
          _seedEntryTouched[key.substring(
            _seedEntryTouchedKeyPrefix.length,
          )] = value;
        } else {
          _boolPrefs[key] = value;
        }
      } else if (value is String) {
        _stringPrefs[key] = value;
      }
    }

    final dataVersion = meta[_dataVersionKey];
    _dataVersion = dataVersion is int ? dataVersion : null;
    final catalogVersion = meta[_catalogVersionKey];
    _catalogVersion = catalogVersion is int ? catalogVersion : null;
  }

  /// The zone-independent day key of a local-midnight day instant: the
  /// calendar date's UTC midnight (plan 235).
  static int _dayKey(int dateMs) =>
      OmniDateUtils.dayKeyMs(OmniDateUtils.fromMs(dateMs));

  static Map<String, dynamic> _asRow(Object? value) =>
      Map<String, dynamic>.from(value as Map);

  /// A JSON-safe deep copy of a stored value (D-27803).
  static Object? _jsonSafeValue(Object? value) {
    if (value is Map) return _jsonSafeMap(value);
    if (value is List) return _jsonSafeList(value);
    return value;
  }

  static Map<String, Object?> _jsonSafeMap(Map<dynamic, dynamic> value) {
    return <String, Object?>{
      for (final entry in value.entries)
        entry.key.toString(): _jsonSafeValue(entry.value),
    };
  }

  static List<Object?> _jsonSafeList(List<dynamic> value) {
    return <Object?>[for (final item in value) _jsonSafeValue(item)];
  }

  /// D-131: a summary is deleted together with its target. Removes every
  /// summary of [scope] whose target is one of [targetIds].
  void _removeSensorSummariesTargeting(
    String scope,
    Iterable<String> targetIds,
  ) {
    final targets = targetIds.toSet();
    if (targets.isEmpty) return;
    _sensorSummaries.removeWhere(
      (_, s) => s.scope == scope && targets.contains(s.targetId),
    );
  }
}
