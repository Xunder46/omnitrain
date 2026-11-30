// filepath: lib/core/services/health_sync_service.dart
//
// The two opt-in health pipelines:
//
//   * write  — a completed session goes out to the platform health store
//     exactly once (gated by the `Write workouts` toggle, idempotent per
//     session id, S-008); deleting a finished session asks the store to
//     remove its workout again (plan 89, same toggle); a finished session's
//     rating becomes its workout's Workout Effort (plan 90, same toggle);
//     a catch-up that moves a finished session's end rewrites its workout to
//     the new window (plan 146c D-14634), never one the wrist saved
//     (D-14636).
//   * read   — body weight comes back on app foreground (gated by the
//     `Read body weight` toggle) and is merged into the stored
//     measurement history.
//
// Both directions are deliberately best-effort: nothing in here ever
// throws, prompts, or blocks the session lifecycle or the UI. The
// permission prompt happens only when the user flips a toggle
// (SettingsState owns the toggles); a foreground read that lacks
// permission simply yields nothing.
//
// Layer note: this is the lowest layer, so it depends on the repository and
// the platform gateway only. Toggle state arrives as callbacks rather than a
// `SettingsState` reference, and the read reports what it imported instead of
// pushing the result into `ProfileState`. The caller owns the refresh.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/models/models.dart';
import '../../data/repositories/workout_repository.dart';
import '../constants/health_constants.dart';
import '../constants/metric_ids.dart';
import '../constants/profile_measurements.dart';
import '../../watch/sensors/watch_platform_workout.dart';
import '../utils/watch_reference_sync.dart';
import 'health_effort_mapper.dart';
import 'health_modality_mapper.dart';
import 'health_platform_service.dart';

/// Namespace for imported body-weight rows, so they are distinguishable
/// from user-logged measurements.
const String _importedWeightPrefix = 'health-bodyweight-';

class HealthSyncService {
  final HealthPlatformService _platform;
  final WorkoutRepository _repository;
  final bool Function() _isWriteEnabled;
  final bool Function() _isReadEnabled;

  /// The measured energy each workout written or rewritten this run carries,
  /// so the same energy arriving again rewrites nothing (plan 307 D-30704).
  final Map<String, double> _energyWritten = {};

  /// The sessions a wrist ran, as the phone's end told this run (plan 308
  /// D-30804), so a later rewrite types the workout the way the first write did.
  final Set<String> _wristRan = {};

  /// The sessions whose route this run attached to the workout the store holds
  /// now (plan 329 D-32905). A rewrite replaces the workout, so it leaves the
  /// set before the route is attached again.
  final Set<String> _routeAttached = {};

  /// The sessions whose heart-rate series this run wrote to the store (plan 350
  /// D-35005), and the ones being written right now, so two triggers never write
  /// one series at the same time.
  final Set<String> _heartRateAttached = {};
  final Set<String> _heartRateWriting = {};

  /// Sessions deleted from the app while their series was being written: the
  /// write finishes first, then removes what it wrote (plan 350 review).
  final Set<String> _heartRateDeletedWhileWriting = {};

  /// Sessions written during this process. The persisted ledger covers
  /// restarts; this set also prevents a double fire within one run
  /// without a ledger round-trip.
  final Set<String> _writtenThisRun = {};

  /// How long the effort write waits before each retry (plan 90 D-3). Tests
  /// inject a delay they release by hand.
  final Future<void> Function(Duration) _effortRetryDelay;

  HealthSyncService({
    required HealthPlatformService platform,
    required WorkoutRepository repository,
    required bool Function() isWriteEnabled,
    required bool Function() isReadEnabled,
    Future<void> Function(Duration)? effortRetryDelay,
  }) : _platform = platform,
       _repository = repository,
       _isWriteEnabled = isWriteEnabled,
       _isReadEnabled = isReadEnabled,
       _effortRetryDelay = effortRetryDelay ?? Future<void>.delayed;

  /// Writes a completed session to the platform health store when the
  /// user has opted in. Safe to call again for the same session — the
  /// platform is touched at most once per session id.
  ///
  /// [wristRan] is true for a session a wrist ran (plan 308): the workout is
  /// then typed the way the wrist's own rule types it, so a Wear watch's workout
  /// reads as the Apple watch's does.
  Future<void> onSessionCompleted(
    TrainingSession session, {
    bool wristRan = false,
  }) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return;
    if (!_isWriteEnabled()) return;
    if (_writtenThisRun.contains(session.id)) return;
    if (wristRan) _wristRan.add(session.id);

    try {
      if (await _ledgerContains(session.id)) return;

      final energyKcal = await _measuredEnergyKcal(session.id);
      final distanceMeters = await _measuredDistanceMeters(
        session,
        wristRan: wristRan,
      );
      final written = await _platform.writeWorkout(
        HealthWorkoutDraft(
          activityKind: await _activityKindOf(session),
          start: DateTime.fromMillisecondsSinceEpoch(session.startedAtMs),
          end: DateTime.fromMillisecondsSinceEpoch(endedAtMs),
          title: session.title,
          energyKcal: energyKcal,
          distanceMeters: distanceMeters,
          activityTypeName: await _wristTypeNameOf(session, wristRan: wristRan),
        ),
      );
      if (!written) {
        // Transient failure or permission revoked in the system settings.
        // Left unrecorded so the next completion attempt can retry; the
        // toggle itself is only flipped by an explicit user action.
        return;
      }

      _writtenThisRun.add(session.id);
      if (energyKcal != null) _energyWritten[session.id] = energyKcal;
      await _rememberWritten(session.id);
      await _attachRoute(session);
      await _attachHeartRate(session);
    } catch (e) {
      debugPrint('Health workout write skipped: $e');
    }
  }

  /// Rewrites the workout of a finished session whose end moved later
  /// (D-14634), so the store's span follows the session (S-14670).
  ///
  /// The delete and the effort clear ask for `[startedAtMs, startedAtMs + 1 s)`
  /// — the start the write used and nothing that starts later (D-15501), so a
  /// workout this app wrote for a later session inside the old extended window
  /// is never touched, and a repeated move still leaves exactly one. The rating
  /// is re-applied over the new span; a session with no rating writes none. The
  /// ledger is never touched — the session stays written, and a repeated
  /// catch-up with the same end sends nothing.
  ///
  /// Only a session the ledger names is rewritten: a workout the wrist saved
  /// carries heart rate, energy and a route, and replacing it with a bare
  /// phone draft would lose them, so such a session is left entirely alone
  /// (D-14636, S-14671). Best-effort like the other paths: nothing throws, and
  /// a delete or write the platform refuses ends the call silently.
  ///
  /// D-15404: the delete runs before the write, so a new write that fails —
  /// returns false or throws — writes the span the workout had back again
  /// instead of leaving it deleted. The ledger is not touched either way: the
  /// session is still written, and the store still holds a workout for it.
  Future<void> rewriteWorkout(
    TrainingSession session, {
    required int previousEndedAtMs,
  }) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return;
    if (!_isWriteEnabled()) return;
    if (endedAtMs <= previousEndedAtMs) return;
    await _replaceWorkout(session, previousEndedAtMs: previousEndedAtMs);
  }

  /// A workout a watch measured the energy of arrives after the workout was
  /// written (plan 307 D-30704): the wrist's `completed` ends the session
  /// first and the end entry carrying the energy is imported a moment later.
  /// When the ledger names the session as written by this phone and the
  /// measured energy differs from what the workout carries, the workout is
  /// replaced once with it. A session this phone did not write (the Apple
  /// watch's own workout) is left entirely alone, the same rule as
  /// [rewriteWorkout]. Best-effort: nothing throws.
  Future<void> onEnergyAttached(TrainingSession session) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return;
    if (!_isWriteEnabled()) return;
    try {
      final energyKcal = await _measuredEnergyKcal(session.id);
      if (energyKcal == null) return;
      if (_energyWritten[session.id] == energyKcal) return;
      // The ledger check is `_replaceWorkout`'s: a session this phone did not
      // write is left alone there.
      await _replaceWorkout(
        session,
        previousEndedAtMs: endedAtMs,
        energyKcal: energyKcal,
      );
    } catch (e) {
      debugPrint('Health workout energy update skipped: $e');
    }
  }

  /// The route a wrist run stored arrives after the workout was written (plan
  /// 329 D-32905): the wrist's `completed` ends the session first and the end
  /// entry carrying the route is imported a moment later. When the ledger names
  /// the session as written by this phone, the route is attached to the
  /// workout the store holds; a session this phone did not write (the Apple
  /// watch's own workout) is left alone, and a route already attached this run
  /// is not attached twice. Best-effort: nothing throws.
  Future<void> onRouteAttached(TrainingSession session) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return;
    if (!_isWriteEnabled()) return;
    if (_routeAttached.contains(session.id)) return;
    try {
      if (!await _ledgerContains(session.id)) return;
      await _attachRoute(session);
    } catch (e) {
      debugPrint('Health route attach skipped: $e');
    }
  }

  /// The session's stored route as a draft for the platform: each point at the
  /// wrist's start plus its offset, kept only when it lies inside the phone
  /// session's own window (Health Connect refuses a route point outside it),
  /// and null when no route is stored or fewer than 2 points remain.
  Future<HealthRouteDraft?> _routeDraftFor(TrainingSession session) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return null;
    final route = await _repository.getSessionRoute(session.id);
    if (route == null) return null;
    final points = <HealthRoutePoint>[];
    for (var i = 0; i < route.points.length; i++) {
      final atMs = route.absoluteMs(i);
      if (atMs < session.startedAtMs || atMs > endedAtMs) continue;
      points.add(
        HealthRoutePoint(
          at: DateTime.fromMillisecondsSinceEpoch(atMs),
          latitude: route.points[i].lat,
          longitude: route.points[i].lon,
        ),
      );
    }
    if (points.length < 2) return null;
    return HealthRouteDraft(
      start: DateTime.fromMillisecondsSinceEpoch(session.startedAtMs),
      end: DateTime.fromMillisecondsSinceEpoch(endedAtMs),
      points: points,
    );
  }

  /// Attaches the session's route to its workout when the platform can and the
  /// session has one (plan 329 D-32904). Never throws. After a successful
  /// attach the stored copy is deleted, so a later rewrite writes the workout
  /// without a route (plan 341).
  Future<void> _attachRoute(TrainingSession session) async {
    // Tested as an Object: the two interfaces are unrelated, so the platform
    // itself does not promote to both (as `_startActiveEnergy` does).
    final Object platform = _platform;
    if (platform is! HealthWorkoutRouteSink) return;
    try {
      final draft = await _routeDraftFor(session);
      if (draft == null) return;
      if (await platform.attachRoute(draft)) {
        _routeAttached.add(session.id);
        // Health has the route: OmniTrain keeps no copy of where the run went
        // (plan 341 D-34101). A failed delete only keeps the copy.
        try {
          await _repository.deleteSessionRoute(session.id);
        } catch (e) {
          debugPrint('Health route copy not deleted: $e');
        }
      }
    } catch (e) {
      debugPrint('Health route attach skipped: $e');
    }
  }

  /// The series a wrist run stored arrives after the workout was written (plan
  /// 350 D-35006), like the route: when the ledger names the session as written
  /// by this phone, the series is written to the store. A session this phone
  /// did not write, one already written this run, or one being written now is
  /// left alone. Best-effort: nothing throws.
  Future<void> onHeartRateAttached(TrainingSession session) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return;
    if (!_isWriteEnabled()) return;
    if (_heartRateAttached.contains(session.id)) return;
    if (_heartRateWriting.contains(session.id)) return;
    try {
      if (!await _ledgerContains(session.id)) return;
      await _attachHeartRate(session);
    } catch (e) {
      debugPrint('Health heart-rate write skipped: $e');
    }
  }

  /// The session's stored series as a draft for the platform: each point at the
  /// wrist's start plus its offset, kept only when it lies inside the phone
  /// session's own window, and null when no series is stored or fewer than 2
  /// points remain (plan 350 D-35005).
  Future<HealthHeartRateDraft?> _heartRateDraftFor(
    TrainingSession session,
  ) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return null;
    final series = await _repository.getSessionHeartRate(session.id);
    if (series == null) return null;
    final points = <HealthHeartRatePoint>[];
    for (var i = 0; i < series.points.length; i++) {
      final atMs = series.absoluteMs(i);
      if (atMs < session.startedAtMs || atMs > endedAtMs) continue;
      points.add(
        HealthHeartRatePoint(
          at: DateTime.fromMillisecondsSinceEpoch(atMs),
          bpm: series.points[i].bpm,
        ),
      );
    }
    if (points.length < 2) return null;
    return HealthHeartRateDraft(
      sessionId: session.id,
      start: DateTime.fromMillisecondsSinceEpoch(session.startedAtMs),
      end: DateTime.fromMillisecondsSinceEpoch(endedAtMs),
      points: points,
    );
  }

  /// Writes the session's heart-rate series when the platform can and the
  /// session has one (plan 350 D-35005). Never throws. After a successful write
  /// the stored copy is deleted: Health holds the line now, and a later rewrite
  /// of the workout leaves the heart-rate records where they are.
  Future<void> _attachHeartRate(TrainingSession session) async {
    // Tested as an Object: the platform interfaces are unrelated.
    final Object platform = _platform;
    if (platform is! HealthHeartRateSink) return;
    if (!_heartRateWriting.add(session.id)) return;
    try {
      final draft = await _heartRateDraftFor(session);
      if (draft == null) return;
      if (await platform.writeHeartRate(draft)) {
        _heartRateAttached.add(session.id);
        try {
          await _repository.deleteSessionHeartRate(session.id);
        } catch (e) {
          debugPrint('Health heart-rate copy not deleted: $e');
        }
      }
    } catch (e) {
      debugPrint('Health heart-rate write skipped: $e');
    } finally {
      _heartRateWriting.remove(session.id);
      if (_heartRateDeletedWhileWriting.remove(session.id)) {
        await _deleteHeartRateOf(session);
      }
    }
  }

  /// Removes this app's heart-rate records of [session]'s span, best-effort.
  Future<void> _deleteHeartRateOf(TrainingSession session) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return;
    final Object platform = _platform;
    if (platform is! HealthHeartRateSink) return;
    try {
      await platform.deleteHeartRate(
        DateTime.fromMillisecondsSinceEpoch(session.startedAtMs),
        DateTime.fromMillisecondsSinceEpoch(endedAtMs),
      );
    } catch (e) {
      debugPrint('Health heart-rate delete skipped: $e');
    }
  }

  /// The energy a watch measured for the session, in whole kilocalories, or
  /// null for none and for an estimate: an estimate is never written to a
  /// health store as if it had been measured.
  Future<double?> _measuredEnergyKcal(String sessionId) async {
    try {
      final energy = await _repository.getSessionEnergy(sessionId);
      if (energy == null || energy.source != SessionEnergy.sourceMeasured) {
        return null;
      }
      final kcal = energy.activeKcal;
      return kcal.isFinite && kcal > 0 ? kcal.roundToDouble() : null;
    } catch (_) {
      return null;
    }
  }

  /// The distance a wrist measured by GPS for [session], in whole metres, or
  /// null for none (plan 332 D-33202): the sum of the distance rows of its
  /// efforts whose source is `gps`, only for a session a wrist ran. A distance
  /// typed on the phone (`entered`) or estimated is never written as measured.
  Future<double?> _measuredDistanceMeters(
    TrainingSession session, {
    bool wristRan = false,
  }) async {
    try {
      if (!await _wasRanOnWrist(session.id, wristRan: wristRan)) return null;
      final segments =
          (await _repository.getSegmentsBySession())[session.id] ?? const [];
      final effortsBySegment = await _repository.getEffortsBySegment();
      final observations = await _repository.getObservationsByEffort();
      var total = 0.0;
      for (final segment in segments) {
        for (final effort in effortsBySegment[segment.id] ?? const []) {
          for (final row in observations[effort.id] ?? const []) {
            if (row.metricId != MetricIds.distance ||
                row.valueSource != EffortObservation.sourceGps) {
              continue;
            }
            final metres = row.valueReal;
            if (metres != null && metres.isFinite && metres > 0) {
              total += metres;
            }
          }
        }
      }
      return total > 0 ? total.roundToDouble() : null;
    } catch (_) {
      return null;
    }
  }

  /// The delete-then-write at the heart of [rewriteWorkout], with the energy
  /// the session now carries (D-15404: a write that fails writes the previous
  /// span back).
  Future<void> _replaceWorkout(
    TrainingSession session, {
    required int previousEndedAtMs,
    double? energyKcal,
  }) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return;
    energyKcal ??= await _measuredEnergyKcal(session.id);
    final distanceMeters = await _measuredDistanceMeters(session);
    try {
      if (!await _ledgerContains(session.id)) return;

      final start = DateTime.fromMillisecondsSinceEpoch(session.startedAtMs);
      // D-15501: the session's own start only, so a workout this app wrote for
      // a later session is never deleted; the 1 s margin absorbs the store's
      // date rounding.
      final windowEnd = start.add(const Duration(seconds: 1));
      final end = DateTime.fromMillisecondsSinceEpoch(endedAtMs);
      // Read before the delete: a repository failure here must not leave the
      // workout deleted with nothing written in its place (D-15404).
      final activityKind = await _activityKindOf(session);
      final typeName = await _wristTypeNameOf(session);

      final deleted = await _platform.deleteWorkouts(start, windowEnd);
      if (!deleted) return;
      // The delete took the old record, route included (plan 329 D-32905):
      // the session is no longer the one whose route is attached, whatever the
      // write that follows does with the span.
      _routeAttached.remove(session.id);

      try {
        await _platform.clearWorkoutEffort(start, windowEnd);
      } catch (e) {
        debugPrint('Health workout effort clear skipped: $e');
      }

      var written = false;
      try {
        written = await _platform.writeWorkout(
          HealthWorkoutDraft(
            activityKind: activityKind,
            start: start,
            end: end,
            title: session.title,
            energyKcal: energyKcal,
            distanceMeters: distanceMeters,
            activityTypeName: typeName,
          ),
        );
      } catch (e) {
        debugPrint('Health workout write skipped: $e');
      }
      if (!written) {
        await _restorePreviousSpan(
          session,
          activityKind: activityKind,
          activityTypeName: typeName,
          start: start,
          previousEndedAtMs: previousEndedAtMs,
        );
        return;
      }
      if (energyKcal != null) _energyWritten[session.id] = energyKcal;
      await _attachRoute(session);

      final rating = session.sessionFeeling;
      final score = rating == null ? null : ratingToAppleEffort(rating);
      if (score != null) {
        await _platform.setWorkoutEffort(start, end, score);
      }
    } catch (e) {
      debugPrint('Health workout rewrite skipped: $e');
    }
  }

  /// D-15404: writes a failed rewrite's previous span back, with the rating it
  /// had — the clear took that off — so the delete the rewrite already ran
  /// cannot lose the workout (S-15409). The ledger is left as it is: the
  /// session is still written. Best-effort, like every other path here: a
  /// refusal or an error ends the call silently.
  Future<void> _restorePreviousSpan(
    TrainingSession session, {
    required HealthActivityKind activityKind,
    String? activityTypeName,
    required DateTime start,
    required int previousEndedAtMs,
  }) async {
    try {
      final end = DateTime.fromMillisecondsSinceEpoch(previousEndedAtMs);
      final written = await _platform.writeWorkout(
        HealthWorkoutDraft(
          activityKind: activityKind,
          start: start,
          end: end,
          title: session.title,
          activityTypeName: activityTypeName,
        ),
      );
      if (!written) return;

      final rating = session.sessionFeeling;
      final score = rating == null ? null : ratingToAppleEffort(rating);
      if (score != null) {
        await _platform.setWorkoutEffort(start, end, score);
      }
    } catch (e) {
      debugPrint('Health workout restore skipped: $e');
    }
  }

  /// Whether a wrist ran [sessionId]: the caller says so, this run was told so
  /// earlier, or the phone holds a watch-origin inbox row for it (the later
  /// paths after a restart).
  Future<bool> _wasRanOnWrist(String sessionId, {bool wristRan = false}) async {
    if (wristRan || _wristRan.contains(sessionId)) return true;
    return (await _repository.getWatchInboxEntriesForSession(
      sessionId,
    )).any((row) => row.origin == WatchInboxEntry.originWatch);
  }

  /// The Health Connect exercise name the wrist's own rule gives a session a
  /// wrist ran, or null for a session it did not run (plan 308 D-30804).
  ///
  /// A wrist ran it when the caller says so or this run was told so earlier, or
  /// when the phone holds a watch-origin inbox row for it (the later paths after
  /// a restart). The inputs are the session's modality and its exercises in
  /// session order, each as the slot the phone sends the wrist: its capabilities
  /// and the Health kind the phone names for it. A session with no modality uses
  /// only its first exercise, because the wrist fixes the type when the first
  /// exercise opens the workout and never retypes it. Nothing throws.
  Future<String?> _wristTypeNameOf(
    TrainingSession session, {
    bool wristRan = false,
  }) async {
    try {
      if (!await _wasRanOnWrist(session.id, wristRan: wristRan)) return null;

      // Both repositories return a session's segments and a segment's efforts in
      // the session's own order, which is the order the wrist's rule reads.
      final segments =
          (await _repository.getSegmentsBySession())[session.id] ?? const [];
      final effortsBySegment = await _repository.getEffortsBySegment();
      final exercises = {
        for (final row in await _repository.getExercises()) row.id: row,
      };
      final slots = <Map<String, Object?>>[];
      for (final segment in segments) {
        // The repository's own order: top-level position, then block position
        // (not the raw `orderIndex`, which a block can contradict).
        for (final effort in effortsBySegment[segment.id] ?? const []) {
          final exercise = exercises[effort.exerciseId];
          if (exercise == null) continue;
          slots.add({
            'capabilities': exercise.capabilities,
            'healthActivity': WatchReferenceSync.healthActivityOf(
              disciplineId: exercise.disciplineId,
              exerciseId: exercise.id,
            ),
          });
        }
      }
      final used = session.modality == null ? slots.take(1).toList() : slots;
      return WatchActivityTypes.forModalityAndExercises(
        session.modality,
        used,
      )?.wear;
    } catch (_) {
      return null;
    }
  }

  /// The discipline id every exercised row of the session must carry for the
  /// write to pick the yoga kind (D-19313 of plan 119).
  static const String _yogaDisciplineId = 'discipline-yoga';

  /// The activity kind a completed phone workout records as: Yoga when the
  /// session's segments look up to exercises ALL under the Yoga discipline
  /// (and at least one effort names an exercised id), the modality mapping
  /// otherwise — a mixed session, a deleted custom or an empty one never
  /// half-labels (S-19311).
  Future<HealthActivityKind> _activityKindOf(TrainingSession session) async {
    final effortsBySegment = await _repository.getEffortsBySegment();
    final segments = (await _repository.getSegmentsBySession())[session.id];
    if (segments == null || segments.isEmpty) {
      return mapModalityToActivityKind(session.modality);
    }
    final efforts = [
      for (final segment in segments) ...effortsBySegment[segment.id] ?? [],
    ];
    if (efforts.isEmpty) {
      return mapModalityToActivityKind(session.modality);
    }

    final rows = await _repository.getExercises();
    final disciplineById = {for (final row in rows) row.id: row.disciplineId};
    for (final effort in efforts) {
      final id = effort.exerciseId;
      if (id == null || disciplineById[id] != _yogaDisciplineId) {
        return mapModalityToActivityKind(session.modality);
      }
    }
    return HealthActivityKind.yoga;
  }

  /// When a `noWorkout` answer is tried again, counted from the first try
  /// (plan 90 D-3): a watch workout reaches the phone's store a little after
  /// the finish. After the last one the write gives up (limit L-1).
  static const List<Duration> effortRetryOffsets = [
    Duration(seconds: 20),
    Duration(seconds: 90),
    Duration(minutes: 5),
  ];

  /// The newest effort write per session, by a token no write reuses: a write
  /// whose token is no longer here was overtaken by a newer rating or by the
  /// session's delete, and drops its pending retries (S-90-4).
  final Map<String, int> _effortWriteBySession = {};
  int _effortWrites = 0;

  /// Writes a finished session's rating to its workout as Workout Effort
  /// when the user has opted in to writing workouts (plan 90 D-3).
  ///
  /// The span is the session's own `[startedAtMs, endedAtMs]`, the one the
  /// delete uses. A session with no end or no rating asks nothing. Only a
  /// `noWorkout` answer is retried, on [effortRetryOffsets]; every other
  /// answer, and any error, ends the write silently.
  Future<void> onSessionRated(TrainingSession session) async {
    final endedAtMs = session.endedAtMs;
    final rating = session.sessionFeeling;
    if (endedAtMs == null || rating == null) return;
    final score = ratingToAppleEffort(rating);
    if (score == null) return;
    if (!_isWriteEnabled()) return;

    final token = ++_effortWrites;
    _effortWriteBySession[session.id] = token;
    final start = DateTime.fromMillisecondsSinceEpoch(session.startedAtMs);
    final end = DateTime.fromMillisecondsSinceEpoch(endedAtMs);

    try {
      var waited = Duration.zero;
      for (final offset in [Duration.zero, ...effortRetryOffsets]) {
        if (offset > waited) {
          await _effortRetryDelay(offset - waited);
          waited = offset;
          if (_effortWriteBySession[session.id] != token) return;
          if (!_isWriteEnabled()) return;
        }
        final outcome = await _platform.setWorkoutEffort(start, end, score);
        if (outcome != HealthEffortOutcome.noWorkout) return;
      }
    } catch (e) {
      debugPrint('Health workout effort skipped: $e');
    } finally {
      if (_effortWriteBySession[session.id] == token) {
        _effortWriteBySession.remove(session.id);
      }
    }
  }

  /// Asks the platform store to remove the workout of a deleted, finished
  /// session when the user has opted in to writing workouts (plan 89 D-4).
  ///
  /// The window is the session's own `[startedAtMs, endedAtMs]` and nothing
  /// wider (D-5). It is asked for whether or not the ledger names the
  /// session, since a workout the watch saved has no ledger entry. A session
  /// still in progress was never written by the phone and asks nothing.
  /// Best-effort: a refusal or an error is logged and swallowed.
  Future<void> onSessionDeleted(TrainingSession session) async {
    final endedAtMs = session.endedAtMs;
    if (endedAtMs == null) return;
    if (!_isWriteEnabled()) return;

    _writtenThisRun.remove(session.id);
    _effortWriteBySession.remove(session.id);
    try {
      await _forgetWritten(session.id);
    } catch (e) {
      debugPrint('Health ledger cleanup skipped: $e');
    }

    // Plan 90 D-5: the effort first, while the workout it hangs on is still
    // there to find.
    try {
      await _platform.clearWorkoutEffort(
        DateTime.fromMillisecondsSinceEpoch(session.startedAtMs),
        DateTime.fromMillisecondsSinceEpoch(endedAtMs),
      );
    } catch (e) {
      debugPrint('Health workout effort clear skipped: $e');
    }

    try {
      await _platform.deleteWorkouts(
        DateTime.fromMillisecondsSinceEpoch(session.startedAtMs),
        DateTime.fromMillisecondsSinceEpoch(endedAtMs),
      );
    } catch (e) {
      debugPrint('Health workout delete skipped: $e');
    }

    // The heart-rate records of the span go with the workout (plan 350 D-35007):
    // they are not workouts, so the delete above leaves them. Only this app's own
    // records are removed.
    _heartRateAttached.remove(session.id);
    // A write still running for this session removes what it wrote when it
    // ends, so no partial line outlives the session.
    if (_heartRateWriting.contains(session.id)) {
      _heartRateDeletedWhileWriting.add(session.id);
    }
    await _deleteHeartRateOf(session);
  }

  /// Imports body weight from the platform store and returns the rows it
  /// wrote, so the caller can refresh whatever displays them. Empty when the
  /// toggle is off, nothing was available, or the platform refused. Called on
  /// app foreground; never prompts for permission and never throws.
  Future<List<BodyMeasurementEntry>> syncOnForeground() async {
    if (!_isReadEnabled()) return const [];

    try {
      final since = DateTime.now().subtract(
        const Duration(days: HealthPrefs.bodyWeightLookbackDays),
      );
      final samples = await _platform.readBodyWeightSince(since);
      if (samples.isEmpty) return const [];

      final imported = [for (final sample in samples) _entryFor(sample)];
      for (final entry in imported) {
        await _repository.saveMeasurementEntry(entry);
      }
      return imported;
    } catch (e) {
      debugPrint('Health body weight import skipped: $e');
      return const [];
    }
  }

  /// Deterministic id per platform sample: re-reading the same sample
  /// upserts the same row instead of appending a duplicate.
  BodyMeasurementEntry _entryFor(HealthWeightSample sample) {
    final dedupeKey =
        sample.sourceId ?? '${sample.sampledAt.millisecondsSinceEpoch}';
    return BodyMeasurementEntry(
      id: '$_importedWeightPrefix$dedupeKey',
      measurementType: ProfileMeasurements.bodyweight.type,
      value: sample.kilograms,
      unitId: ProfileMeasurements.bodyweight.unitId,
      recordedAtMs: sample.sampledAt.millisecondsSinceEpoch,
    );
  }

  Future<bool> _ledgerContains(String sessionId) async {
    final ids = await _loadLedger();
    return ids.contains(sessionId);
  }

  Future<void> _rememberWritten(String sessionId) async {
    final ids = await _loadLedger();
    if (ids.contains(sessionId)) return;
    ids.add(sessionId);
    final trimmed = ids.length > HealthPrefs.writtenSessionIdLimit
        ? ids.sublist(ids.length - HealthPrefs.writtenSessionIdLimit)
        : ids;
    await _repository.setPreferenceString(
      HealthPrefs.writtenSessionIdsKey,
      jsonEncode(trimmed),
    );
  }

  Future<void> _forgetWritten(String sessionId) async {
    final ids = await _loadLedger();
    if (!ids.remove(sessionId)) return;
    await _repository.setPreferenceString(
      HealthPrefs.writtenSessionIdsKey,
      jsonEncode(ids),
    );
  }

  Future<List<String>> _loadLedger() async {
    final raw = await _repository.getPreferenceString(
      HealthPrefs.writtenSessionIdsKey,
      defaultValue: '[]',
    );
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.whereType<String>().toList();
    } catch (_) {
      // Corrupt ledger: start over rather than blocking future writes.
      return [];
    }
  }
}
