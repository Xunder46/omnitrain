// Once Health Connect has the route, OmniTrain keeps no copy of where the run
// went (plan 341).
//
// Plan: `docs/plans/2026-11-27-341-wear-route-copy-dropped-plan/2026-11-27-341-wear-route-copy-dropped-plan.md`
//   S-34101 a stored route attached successfully at completion leaves no copy
//   S-34102 an attach that answers false keeps the copy; a later
//           onRouteAttached attaches it and then deletes it
//   S-34103 an attach that succeeds and a delete that throws: nothing throws,
//           the copy is kept and nothing attaches again
//   S-34104 the accepted limit: the end moves later after the copy was
//           deleted, so the rewrite writes the workout without a route
//   S-34106 write disabled or the platform not a sink: the stored route is
//           untouched
//
// Plain `test()` over the in-memory repository and a recording sink platform,
// copied from `test/wear_route_health_sync_test.dart`.

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/modality.dart';
import 'package:omnitrain/core/services/health_platform_service.dart';
import 'package:omnitrain/core/services/health_sync_service.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';

class _Platform implements HealthPlatformService, HealthWorkoutRouteSink {
  final List<String> events = [];
  final List<HealthRouteDraft> attached = [];
  final List<HealthWorkoutDraft> written = [];
  bool attachAnswer = true;

  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async {
    events.add('write');
    written.add(workout);
    return true;
  }

  @override
  Future<bool> deleteWorkouts(DateTime start, DateTime end) async {
    events.add('delete');
    return true;
  }

  @override
  Future<bool> attachRoute(HealthRouteDraft route) async {
    events.add('attach');
    if (!attachAnswer) return false;
    attached.add(route);
    return true;
  }

  @override
  Future<bool> requestWritePermission() async => true;

  @override
  Future<bool> requestReadPermission() async => true;

  @override
  Future<HealthEffortOutcome> setWorkoutEffort(
    DateTime start,
    DateTime end,
    int score,
  ) async => HealthEffortOutcome.unavailable;

  @override
  Future<bool> clearWorkoutEffort(DateTime start, DateTime end) async => true;

  @override
  Future<List<HealthWeightSample>> readBodyWeightSince(DateTime since) async =>
      const [];
}

/// The plain gateway, without the sink: the non-sink case.
class _PlainPlatform implements HealthPlatformService {
  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async => true;

  @override
  Future<bool> deleteWorkouts(DateTime start, DateTime end) async => true;

  @override
  Future<bool> requestWritePermission() async => true;

  @override
  Future<bool> requestReadPermission() async => true;

  @override
  Future<HealthEffortOutcome> setWorkoutEffort(
    DateTime start,
    DateTime end,
    int score,
  ) async => HealthEffortOutcome.unavailable;

  @override
  Future<bool> clearWorkoutEffort(DateTime start, DateTime end) async => true;

  @override
  Future<List<HealthWeightSample>> readBodyWeightSince(DateTime since) async =>
      const [];
}

class _FailingDeleteRepo extends MockWorkoutRepository {
  bool failDelete = false;

  @override
  Future<void> deleteSessionRoute(String sessionId) async {
    if (failDelete) throw StateError('route delete failed');
    await super.deleteSessionRoute(sessionId);
  }
}

class _Rig {
  _Rig._(this.repo, this.platform, this.sync);

  final _FailingDeleteRepo repo;
  final _Platform platform;
  final HealthSyncService sync;
  bool writeEnabled = true;

  static Future<_Rig> create() async {
    final repo = _FailingDeleteRepo();
    await repo.initialize();
    final platform = _Platform();
    late _Rig rig;
    final sync = HealthSyncService(
      platform: platform,
      repository: repo,
      isWriteEnabled: () => rig.writeEnabled,
      isReadEnabled: () => false,
    );
    rig = _Rig._(repo, platform, sync);
    return rig;
  }
}

DateTime _at(int minutes) => DateTime(2026, 11, 22, 9, minutes);

TrainingSession _session(String id, {int endMinute = 30}) => TrainingSession(
  id: id,
  ownerUserId: 'u-1',
  startedAtMs: _at(0).millisecondsSinceEpoch,
  endedAtMs: _at(endMinute).millisecondsSinceEpoch,
  modality: Modality.resistanceLifting,
  title: 'Wear day',
  createdAtMs: _at(0).millisecondsSinceEpoch,
  updatedAtMs: _at(endMinute).millisecondsSinceEpoch,
);

void main() {
  Future<void> storeRoute(
    _Rig rig,
    String id, {
    required int startedAtMs,
    required List<int> offsets,
  }) async => rig.repo.putSessionRoute(
    SessionRoute(
      sessionId: id,
      startedAtMs: startedAtMs,
      points: [
        for (var i = 0; i < offsets.length; i++)
          SessionRoutePoint(tMs: offsets[i], lat: 51.5 + i * 0.0001, lon: -0.1),
      ],
      updatedAtMs: 1,
    ),
  );

  test('S-34101 a stored route attached at completion leaves no copy', () async {
    final rig = await _Rig.create();
    await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

    await rig.sync.onSessionCompleted(_session('s'));

    expect(rig.platform.attached, hasLength(1));
    expect(rig.platform.events, ['write', 'attach']);
    expect(await rig.repo.getSessionRoute('s'), isNull);
  });

  test('S-34102 an attach answered false keeps the copy and a later '
      'onRouteAttached deletes it', () async {
    final rig = await _Rig.create();
    rig.platform.attachAnswer = false;
    await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

    await rig.sync.onSessionCompleted(_session('s'));

    final kept = await rig.repo.getSessionRoute('s');
    expect(kept, isNotNull);

    rig.platform.attachAnswer = true;
    await rig.sync.onRouteAttached(_session('s'));

    expect(rig.platform.attached, hasLength(1));
    expect(rig.platform.events, ['write', 'attach', 'attach']);
    expect(await rig.repo.getSessionRoute('s'), isNull);
  });

  test('S-34103 a delete that throws keeps the copy and nothing throws',
      () async {
    final rig = await _Rig.create();
    rig.repo.failDelete = true;
    await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

    await rig.sync.onSessionCompleted(_session('s'));

    expect(rig.platform.attached, hasLength(1));
    expect(await rig.repo.getSessionRoute('s'), isNotNull);

    rig.repo.failDelete = false;
    await rig.sync.onRouteAttached(_session('s'));

    expect(rig.platform.attached, hasLength(1));
    expect(rig.platform.events, ['write', 'attach']);
  });

  test('S-34104 a moved end after the copy was dropped writes without a '
      'route', () async {
    final rig = await _Rig.create();
    await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);
    await rig.sync.onSessionCompleted(_session('s'));
    expect(await rig.repo.getSessionRoute('s'), isNull);

    await rig.sync.rewriteWorkout(
      _session('s', endMinute: 40),
      previousEndedAtMs: _at(30).millisecondsSinceEpoch,
    );

    expect(rig.platform.events, ['write', 'attach', 'delete', 'write']);
    expect(rig.platform.attached, hasLength(1));
  });

  test('S-34106 write disabled or a non-sink platform keeps the route',
      () async {
    final disabled = await _Rig.create();
    disabled.writeEnabled = false;
    await storeRoute(disabled, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

    await disabled.sync.onSessionCompleted(_session('s'));
    await disabled.sync.onRouteAttached(_session('s'));

    expect(disabled.platform.events, isEmpty);
    expect(disabled.platform.attached, isEmpty);
    final kept = await disabled.repo.getSessionRoute('s');
    expect(kept, isNotNull);
    expect(kept!.points, hasLength(3));

    final repo = _FailingDeleteRepo();
    await repo.initialize();
    final sync = HealthSyncService(
      platform: _PlainPlatform(),
      repository: repo,
      isWriteEnabled: () => true,
      isReadEnabled: () => false,
    );
    await repo.putSessionRoute(
      SessionRoute(
        sessionId: 's',
        startedAtMs: _at(0).millisecondsSinceEpoch,
        points: const [
          SessionRoutePoint(tMs: 5000, lat: 51.5, lon: -0.1),
          SessionRoutePoint(tMs: 15000, lat: 51.5001, lon: -0.1),
        ],
        updatedAtMs: 1,
      ),
    );

    await sync.onSessionCompleted(_session('s'));
    await sync.onRouteAttached(_session('s'));

    final plainKept = await repo.getSessionRoute('s');
    expect(plainKept, isNotNull);
    expect(plainKept!.points, hasLength(2));
  });
}
