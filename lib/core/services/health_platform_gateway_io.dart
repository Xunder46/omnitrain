// filepath: lib/core/services/health_platform_gateway_io.dart
//
// Native gateway for the platform health store, backed by the `health`
// package (13.x), which covers Apple Health (HealthKit) and Android
// Health Connect behind one API. Plugin decision per the plan
// (`2026-07-13-04-pr3-platform-health-integration-plan.md`, step 1):
// one package for both platforms rather than two SDK-specific
// integrations.
//
// Platform facts that shape this file:
//
//   * `health` imports `dart:io`, so it is only ever compiled into the
//     io variant of `health_platform_gateway.dart`.
//   * `writeWorkoutData` validates the activity type against the
//     current platform's set and throws `HealthException` on a
//     cross-over, so kinds translate per platform.
//   * Every public method swallows platform errors and reports failure
//     (false / empty list) — the contract documented on
//     [HealthPlatformService].

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:health/health.dart';

import '../constants/health_constants.dart';
import 'health_platform_service.dart';

/// Creates the platform gateway. Desktop targets have no writable health
/// store, so they get the no-op gateway and keep the app fully usable.
HealthPlatformService createHealthPlatformService() {
  if (!Platform.isIOS && !Platform.isAndroid) {
    return const UnavailableHealthPlatformService();
  }
  return HealthPluginPlatformService();
}

/// Translates an app-owned activity kind to a platform activity type.
///
/// The per-platform split is mandatory, not cosmetic: several workout
/// types exist on exactly one platform (TRADITIONAL_STRENGTH_TRAINING
/// and FLEXIBILITY are iOS-only; STRENGTH_TRAINING is Android-only) and
/// crossing them throws. The chosen values are pinned by
/// `test/health_platform_mapper_test.dart`.
///
/// Where the app cannot be more specific than the modality (cardio and
/// sport cover many activities), the generic OTHER type is used instead
/// of guessing a discipline the session does not record.
HealthWorkoutActivityType pluginActivityTypeFor(
  HealthActivityKind kind, {
  required bool isIOS,
}) {
  switch (kind) {
    case HealthActivityKind.strength:
      return isIOS
          ? HealthWorkoutActivityType.TRADITIONAL_STRENGTH_TRAINING
          : HealthWorkoutActivityType.STRENGTH_TRAINING;
    case HealthActivityKind.cardio:
      return HealthWorkoutActivityType.OTHER;
    case HealthActivityKind.flexibility:
      // FLEXIBILITY is iOS-only, and Health Connect has no stretching
      // type exposed by this plugin — Android falls back to the generic
      // type rather than mislabelling stretching as, say, YOGA.
      return isIOS
          ? HealthWorkoutActivityType.FLEXIBILITY
          : HealthWorkoutActivityType.OTHER;
    case HealthActivityKind.sport:
      return HealthWorkoutActivityType.OTHER;
    case HealthActivityKind.yoga:
      // HealthKit's YOGA and Health Connect's YOGA are both in the plugin's
      // platform sets (health 13.3.1: _isOnIOS/_isOnAndroid carry it).
      return HealthWorkoutActivityType.YOGA;
    case HealthActivityKind.conditioning:
      return HealthWorkoutActivityType.HIGH_INTENSITY_INTERVAL_TRAINING;
    case HealthActivityKind.other:
      return HealthWorkoutActivityType.OTHER;
  }
}

/// The Health Connect type each name of the Wear wrist's table writes as
/// (plan 308 D-30803). The names are the wrist's (`WatchActivityTypes`, the
/// `wear` column); a name Health Connect has no entry for in the plugin is
/// written as the generic type, as the phone already does for flexibility.
const Map<String, HealthWorkoutActivityType> healthConnectTypeByWearName = {
  'exercise_type_running': HealthWorkoutActivityType.RUNNING,
  'exercise_type_biking': HealthWorkoutActivityType.BIKING,
  'exercise_type_swimming': HealthWorkoutActivityType.SWIMMING_POOL,
  'exercise_type_rowing': HealthWorkoutActivityType.ROWING,
  'exercise_type_walking': HealthWorkoutActivityType.WALKING,
  'exercise_type_hiking': HealthWorkoutActivityType.HIKING,
  'exercise_type_strength_training':
      HealthWorkoutActivityType.STRENGTH_TRAINING,
  'exercise_type_calisthenics': HealthWorkoutActivityType.CALISTHENICS,
  'exercise_type_yoga': HealthWorkoutActivityType.YOGA,
  'exercise_type_boxing': HealthWorkoutActivityType.BOXING,
  'exercise_type_martial_arts': HealthWorkoutActivityType.MARTIAL_ARTS,
  'exercise_type_cross_training':
      HealthWorkoutActivityType.HIGH_INTENSITY_INTERVAL_TRAINING,
  'exercise_type_tennis': HealthWorkoutActivityType.TENNIS,
  'exercise_type_badminton': HealthWorkoutActivityType.BADMINTON,
  'exercise_type_table_tennis': HealthWorkoutActivityType.TABLE_TENNIS,
  'exercise_type_squash': HealthWorkoutActivityType.SQUASH,
  'exercise_type_volleyball': HealthWorkoutActivityType.VOLLEYBALL,
  'exercise_type_basketball': HealthWorkoutActivityType.BASKETBALL,
  'exercise_type_baseball': HealthWorkoutActivityType.BASEBALL,
  'exercise_type_cricket': HealthWorkoutActivityType.CRICKET,
  'exercise_type_golf': HealthWorkoutActivityType.GOLF,
  'exercise_type_rugby': HealthWorkoutActivityType.RUGBY,
  'exercise_type_american_football':
      HealthWorkoutActivityType.AMERICAN_FOOTBALL,
  'exercise_type_rock_climbing': HealthWorkoutActivityType.ROCK_CLIMBING,
  // No entry in the plugin: the generic type.
  'exercise_type_flexibility': HealthWorkoutActivityType.OTHER,
  'exercise_type_stretching': HealthWorkoutActivityType.OTHER,
  'exercise_type_football': HealthWorkoutActivityType.OTHER,
  'exercise_type_other_workout': HealthWorkoutActivityType.OTHER,
};

/// One active-energy sample as the pure bucketing sees it: when it started and
/// its kcal, or null for a value that is not numeric.
typedef ActiveEnergyPoint = ({DateTime dateFrom, num? kcal});

/// One day's query: [start, end) and the interval length in seconds.
typedef ActiveEnergyDayQuery =
    Future<List<ActiveEnergyPoint>> Function(
      DateTime start,
      DateTime end,
      int intervalSeconds,
    );

/// The local day that begins at [dayStart]: from its local midnight to the NEXT
/// local midnight by calendar arithmetic, so a DST day is 23 h or 25 h long.
({DateTime start, DateTime end, int seconds}) activeEnergyDayBounds(
  DateTime dayStart,
) {
  final start = DateTime(dayStart.year, dayStart.month, dayStart.day);
  final end = DateTime(dayStart.year, dayStart.month, dayStart.day + 1);
  return (start: start, end: end, seconds: end.difference(start).inSeconds);
}

/// Sums [points] per local day. A point belongs to the day in [dayStarts]
/// whose bounds contain its `dateFrom` (`start <= dateFrom < end`); points of
/// one day are summed; a non-numeric point (kcal null) is skipped and never
/// creates a day. A day with at least one numeric point is in the result, even
/// when the sum is 0.0. Keys are the day-start epoch milliseconds.
Map<int, double> activeEnergyTotalsByDay({
  required List<DateTime> dayStarts,
  required Iterable<ActiveEnergyPoint> points,
}) {
  final totals = <int, double>{};
  for (final day in dayStarts) {
    final bounds = activeEnergyDayBounds(day);
    for (final p in points) {
      final kcal = p.kcal;
      if (kcal == null) continue;
      if (p.dateFrom.isBefore(bounds.start) ||
          !p.dateFrom.isBefore(bounds.end)) {
        continue;
      }
      final key = bounds.start.millisecondsSinceEpoch;
      totals[key] = (totals[key] ?? 0.0) + kcal.toDouble();
    }
  }
  return totals;
}

/// The Runner's own Workout Effort channel (plan 90 D-6,
/// `ios/Runner/HealthEffortChannel.swift`). iOS only.
const String healthEffortChannelName = 'omnitrain/health_effort';

/// `health`-package-backed gateway. Constructed only on iOS/Android —
/// see [createHealthPlatformService]. [isIOS] and [effortChannel] are
/// injectable so the iOS-only channel use is testable off device.
/// [dayQuery] overrides the plugin's per-day interval query, so the
/// active-energy read (plan 208 D-18) is testable on the host.
class HealthPluginPlatformService
    implements
        HealthPlatformService,
        HealthActiveEnergySource,
        HealthWorkoutRouteSink,
        HealthHeartRateSink {
  HealthPluginPlatformService({
    bool? isIOS,
    MethodChannel? effortChannel,
    ActiveEnergyDayQuery? dayQuery,
  }) : _isIOS = isIOS ?? Platform.isIOS,
       _effortChannel =
           effortChannel ?? const MethodChannel(healthEffortChannelName),
       _dayQueryOverride = dayQuery;

  final Health _health = Health();
  final bool _isIOS;
  final MethodChannel _effortChannel;
  final ActiveEnergyDayQuery? _dayQueryOverride;

  /// Switching "Write workouts" on also asks for Workout Effort (plan 90
  /// OQ-4). The effort request goes first and includes the workout type, so
  /// the owner sees one Health sheet; its answer never decides the result.
  @override
  Future<bool> requestWritePermission() async {
    await _invokeEffort('requestAuthorization');
    // Health Connect inserts the exercise session and its calories in one call
    // (plan 307 D-30705), so the calories and distance permissions are asked
    // with the workout's; iOS has no such type here.
    final granted = await _requestPermission([
      HealthDataType.WORKOUT,
      if (!_isIOS) HealthDataType.TOTAL_CALORIES_BURNED,
      // The measured distance of a Wear run (plan 332 D-33203), written in the
      // same Health Connect call as the session and its calories.
      if (!_isIOS) HealthDataType.DISTANCE_DELTA,
    ], write: true);
    // The route of a Wear run (plan 329 D-32902): a second, Android-only request
    // after the workout write was granted. Its answer never decides the toggle.
    if (granted && !_isIOS) {
      await _requestRoutePermission();
      // The heart-rate line of a Wear run (plan 350 D-35002): a third,
      // Android-only request. Its answer never decides the toggle.
      await _requestHeartRatePermission();
    }
    return granted;
  }

  /// Asks Health Connect for exercise routes (the plugin adds reading and
  /// writing exercise with it). Best-effort: a denial or an error only means
  /// the workout is written without a map.
  Future<void> _requestRoutePermission() async {
    try {
      await _health.requestAuthorization(
        [HealthDataType.WORKOUT_ROUTE],
        permissions: [HealthDataAccess.READ_WRITE],
      );
    } catch (e) {
      debugPrint('Health route permission request failed: $e');
    }
  }

  /// Asks Health Connect for permission to write heart rate (plan 350 D-35002).
  /// Best-effort: a denial or an error only means the workout has no heart-rate
  /// line.
  Future<void> _requestHeartRatePermission() async {
    try {
      await _health.requestAuthorization(
        [HealthDataType.HEART_RATE],
        permissions: [HealthDataAccess.WRITE],
      );
    } catch (e) {
      debugPrint('Health heart-rate permission request failed: $e');
    }
  }

  @override
  Future<bool> requestReadPermission() async {
    return _requestPermission([HealthDataType.WEIGHT], write: false);
  }

  @override
  Future<bool> requestActiveEnergyReadPermission() =>
      _requestPermission([HealthDataType.ACTIVE_ENERGY_BURNED], write: false);

  @override
  Future<Map<int, double>> readDailyActiveEnergy(
    List<DateTime> dayStarts,
  ) async {
    final query = _dayQueryOverride ?? _pluginDayQuery;
    final totals = <int, double>{};
    for (final day in dayStarts) {
      final bounds = activeEnergyDayBounds(day);
      try {
        final points = await query(bounds.start, bounds.end, bounds.seconds);
        totals.addAll(
          activeEnergyTotalsByDay(dayStarts: [bounds.start], points: points),
        );
      } catch (e) {
        // A day whose query fails (Health Connect missing, a plugin error) is
        // left out; the other days stand. Never throws (D-18).
        debugPrint('Health active energy read skipped (${bounds.start}): $e');
      }
    }
    return totals;
  }

  /// The plugin call behind the seam: iOS runs HealthKit's statistics sum,
  /// Android Health Connect's `aggregateGroupByDuration`, one query per local
  /// day.
  Future<List<ActiveEnergyPoint>> _pluginDayQuery(
    DateTime start,
    DateTime end,
    int intervalSeconds,
  ) async {
    final points = await _health.getHealthIntervalDataFromTypes(
      startDate: start,
      endDate: end,
      types: [HealthDataType.ACTIVE_ENERGY_BURNED],
      interval: intervalSeconds,
    );
    return [
      for (final p in points)
        (
          dateFrom: p.dateFrom,
          kcal: p.value is NumericHealthValue
              ? (p.value as NumericHealthValue).numericValue
              : null,
        ),
    ];
  }

  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async {
    final energy = workout.energyKcal;
    final kcal = energy == null || !energy.isFinite || energy <= 0
        ? null
        : energy.round();
    final metres = workout.distanceMeters;
    // Whole metres, Android only: iOS reads the Apple watch's own workout.
    final distance =
        _isIOS || metres == null || !metres.isFinite || metres < 0.5
        ? null
        : metres.round();
    // Health Connect writes the session, its calories and its distance in one
    // all-or-nothing call, so a missing calories or distance permission fails
    // the whole write; the workout is then written without them (plan 307
    // D-30705, widened by plan 332 D-33201).
    if ((kcal != null && kcal > 0) || distance != null) {
      if (await _writeWorkoutOnce(workout, kcal, distance)) return true;
    }
    return _writeWorkoutOnce(workout, null, null);
  }

  /// The wrist's own type on Android when the draft names one the table maps
  /// (plan 308), else the coarse kind mapping.
  HealthWorkoutActivityType _activityTypeOf(HealthWorkoutDraft workout) {
    final named = workout.activityTypeName;
    if (!_isIOS && named != null) {
      final type = healthConnectTypeByWearName[named];
      if (type != null) return type;
    }
    return pluginActivityTypeFor(workout.activityKind, isIOS: Platform.isIOS);
  }

  Future<bool> _writeWorkoutOnce(
    HealthWorkoutDraft workout,
    int? kcal,
    int? distance,
  ) async {
    try {
      return await _health.writeWorkoutData(
        activityType: _activityTypeOf(workout),
        start: workout.start,
        end: workout.end,
        totalEnergyBurned: kcal,
        totalDistance: distance,
        title: workout.title,
      );
    } catch (e) {
      debugPrint('Health write skipped (${workout.activityKind.name}): $e');
      return false;
    }
  }

  /// Attaches a route to the workout Health Connect holds for
  /// [route.start], [route.end] (plan 329 D-32903): finds the workout's uuid by
  /// reading the window back, then runs the plugin's route builder. Android
  /// only; never throws.
  @override
  Future<bool> attachRoute(HealthRouteDraft route) async {
    if (_isIOS || route.points.length < 2) return false;
    String? builderId;
    try {
      final workouts = await _health.getHealthDataFromTypes(
        types: [HealthDataType.WORKOUT],
        startTime: route.start.subtract(const Duration(minutes: 1)),
        endTime: route.end.add(const Duration(minutes: 1)),
      );
      const tolerance = Duration(seconds: 1);
      HealthDataPoint? ours;
      var bestGap = tolerance + const Duration(milliseconds: 1);
      for (final workout in workouts) {
        final startGap = workout.dateFrom.difference(route.start).abs();
        final endGap = workout.dateTo.difference(route.end).abs();
        if (startGap > tolerance || endGap > tolerance) continue;
        if (startGap < bestGap) {
          ours = workout;
          bestGap = startGap;
        }
      }
      if (ours == null) return false;

      builderId = await _health.startWorkoutRoute();
      final inserted = await _health.insertWorkoutRouteData(
        builderId: builderId,
        locations: [
          for (final point in route.points)
            WorkoutRouteLocation(
              latitude: point.latitude,
              longitude: point.longitude,
              timestamp: point.at,
            ),
        ],
      );
      if (!inserted) throw StateError('the route builder refused the points');
      await _health.finishWorkoutRoute(
        builderId: builderId,
        workoutUuid: ours.uuid,
      );
      return true;
    } catch (e) {
      debugPrint('Health route attach skipped: $e');
      final id = builderId;
      if (id != null) {
        try {
          await _health.discardWorkoutRoute(id);
        } catch (_) {}
      }
      return false;
    }
  }

  /// Writes the series, one record per reading (plan 350 D-35003): the plugin
  /// makes a record with one sample per call, so the calls are sequential and
  /// the first failure stops the rest. Each record spans one second from its
  /// reading (Health Connect wants an interval record's start before its end)
  /// and carries a deterministic client id, so writing the same series again
  /// updates the records in place instead of duplicating them. Android only;
  /// never throws.
  @override
  Future<bool> writeHeartRate(HealthHeartRateDraft draft) async {
    if (_isIOS || draft.points.length < 2) return false;
    try {
      for (var i = 0; i < draft.points.length; i++) {
        final point = draft.points[i];
        final ok = await _health.writeHealthData(
          value: point.bpm.round().toDouble(),
          unit: HealthDataUnit.BEATS_PER_MINUTE,
          type: HealthDataType.HEART_RATE,
          startTime: point.at,
          endTime: point.at.add(const Duration(seconds: 1)),
          clientRecordId: 'omnitrain-hr-${draft.sessionId}-$i',
          clientRecordVersion: 1,
        );
        if (!ok) return false;
      }
      return true;
    } catch (e) {
      debugPrint('Health heart-rate write skipped: $e');
      return false;
    }
  }

  @override
  Future<bool> deleteHeartRate(DateTime start, DateTime end) async {
    if (_isIOS) return false;
    try {
      return await _health.delete(
        type: HealthDataType.HEART_RATE,
        startTime: start,
        endTime: end,
      );
    } catch (e) {
      debugPrint('Health heart-rate delete skipped: $e');
      return false;
    }
  }

  @override
  Future<bool> deleteWorkouts(DateTime start, DateTime end) async {
    try {
      // iOS: the plugin deletes only this app's own workouts whose start
      // lies in [start, end) (`.strictStartDate` + `HKSource.default()`),
      // so a back-to-back neighbour or another app's workout is never hit.
      return await _health.delete(
        type: HealthDataType.WORKOUT,
        startTime: start,
        endTime: end,
      );
    } catch (e) {
      debugPrint('Health workout delete skipped: $e');
      return false;
    }
  }

  // Plan 90 D-1, D-6, D-7: the `health` plugin has no Workout Effort
  // support, so these go through the Runner's own channel on iOS only;
  // Android answers "unavailable" without any work.
  @override
  Future<HealthEffortOutcome> setWorkoutEffort(
    DateTime start,
    DateTime end,
    int score,
  ) async {
    final answer = await _invokeEffort('set', {
      'start': start.millisecondsSinceEpoch,
      'end': end.millisecondsSinceEpoch,
      'score': score,
    });
    return HealthEffortOutcome.values.firstWhere(
      (outcome) => outcome.name == answer,
      orElse: () => HealthEffortOutcome.unavailable,
    );
  }

  @override
  Future<bool> clearWorkoutEffort(DateTime start, DateTime end) async {
    final answer = await _invokeEffort('clear', {
      'start': start.millisecondsSinceEpoch,
      'end': end.millisecondsSinceEpoch,
    });
    return answer == 'cleared';
  }

  /// The channel's string answer, or null off iOS or on any error.
  Future<String?> _invokeEffort(String method, [Object? arguments]) async {
    if (!_isIOS) return null;
    try {
      final answer = await _effortChannel.invokeMethod<Object?>(
        method,
        arguments,
      );
      return answer is String ? answer : null;
    } catch (e) {
      debugPrint('Health effort $method skipped: $e');
      return null;
    }
  }

  @override
  Future<List<HealthWeightSample>> readBodyWeightSince(DateTime since) async {
    try {
      final points = await _health.getHealthDataFromTypes(
        types: [HealthDataType.WEIGHT],
        startTime: since,
        endTime: DateTime.now(),
      );

      final samples = <HealthWeightSample>[];
      for (final point in points) {
        final value = point.value;
        if (value is! NumericHealthValue) continue;
        samples.add(
          HealthWeightSample(
            sourceId: point.uuid,
            sampledAt: point.dateFrom,
            kilograms: weightToKilograms(
              value: value.numericValue.toDouble(),
              unitLabel: point.unit.name,
            ),
          ),
        );
      }
      return samples;
    } catch (e) {
      debugPrint('Health body weight read skipped: $e');
      return const [];
    }
  }

  Future<bool> _requestPermission(
    List<HealthDataType> types, {
    required bool write,
  }) async {
    try {
      return await _health.requestAuthorization(
        types,
        // One access entry per type: the plugin refuses a list of another
        // length (plan 307: the workout and its calories are asked together).
        permissions: List.filled(
          types.length,
          write ? HealthDataAccess.WRITE : HealthDataAccess.READ,
        ),
      );
    } catch (e) {
      debugPrint('Health permission request failed: $e');
      return false;
    }
  }
}
