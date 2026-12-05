// The route a wrist run stored is attached to the workout the phone writes
// into Health Connect (plan 329).
//
// Plan: `docs/plans/2026-11-27-329-wear-route-health-connect-plan/2026-11-27-329-wear-route-health-connect-plan.md`
//   S-32903 onSessionCompleted attaches the stored route as a draft: whole
//           route, points outside the window filtered (inclusive ends), one
//           point inside, no route, write disabled, a failed write
//   S-32904 onRouteAttached attaches the route when the ledger names the
//           session as written by this phone; already attached, not in the
//           ledger, disabled, no end and a non-sink platform attach nothing
//   S-32905 the rewrite paths after the route copy is dropped (plan 341):
//           a rewrite after a successful attach writes without a route; a
//           failed rewrite leaves the workout without a route
//
// Plain `test()` over the in-memory repository and a recording sink platform,
// copied from `test/wear_health_write_test.dart`.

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
  final Set<int> failWriteCalls = {};
  int writeCalls = 0;
  int deletes = 0;
  bool attachAnswer = true;

  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async {
    writeCalls++;
    events.add('write');
    if (failWriteCalls.contains(writeCalls)) return false;
    written.add(workout);
    return true;
  }

  @override
  Future<bool> deleteWorkouts(DateTime start, DateTime end) async {
    deletes++;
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

/// The plain gateway of the original rig, without the sink: the non-sink case.
class _PlainPlatform implements HealthPlatformService {
  final List<HealthWorkoutDraft> written = [];

  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async {
    written.add(workout);
    return true;
  }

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

class _Rig {
  _Rig._(this.repo, this.platform, this.sync);

  final MockWorkoutRepository repo;
  final _Platform platform;
  final HealthSyncService sync;
  bool writeEnabled = true;

  static Future<_Rig> create() async {
    final repo = MockWorkoutRepository();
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

  Future<void> measured(String id, double kcal) => repo.putSessionEnergy(
    SessionEnergy(
      sessionId: id,
      activeKcal: kcal,
      source: SessionEnergy.sourceMeasured,
      updatedAtMs: 1,
    ),
  );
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

TrainingSession _sessionNoEnd(String id) => TrainingSession(
  id: id,
  ownerUserId: 'u-1',
  startedAtMs: _at(0).millisecondsSinceEpoch,
  modality: Modality.resistanceLifting,
  title: 'Wear day',
  createdAtMs: _at(0).millisecondsSinceEpoch,
  updatedAtMs: _at(0).millisecondsSinceEpoch,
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

  group('S-32903 onSessionCompleted attaches the stored route', () {
    test('the whole route goes out as one draft on the session\'s window', () async {
      final rig = await _Rig.create();
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

      await rig.sync.onSessionCompleted(_session('s'));

      expect(rig.platform.events, ['write', 'attach']);
      final draft = rig.platform.attached.single;
      expect(draft.start, _at(0));
      expect(draft.end, _at(30));
      expect(draft.points, hasLength(3));
      expect(draft.points[0].at, _at(0).add(const Duration(seconds: 5)));
      expect(draft.points[0].latitude, 51.5);
      expect(draft.points[0].longitude, -0.1);
      expect(draft.points[1].at, _at(0).add(const Duration(seconds: 15)));
      expect(draft.points[1].latitude, 51.5001);
      expect(draft.points[1].longitude, -0.1);
      expect(draft.points[2].at, _at(0).add(const Duration(seconds: 25)));
      expect(draft.points[2].latitude, 51.5002);
      expect(draft.points[2].longitude, -0.1);
    });

    test('points outside the session\'s own window are filtered, ends '
        'inclusive', () async {
      // A point 5 s before the phone session's start is dropped.
      final before = await _Rig.create();
      await storeRoute(
        before,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch - 10000,
        offsets: const [5000, 15000, 25000],
      );
      await before.sync.onSessionCompleted(_session('s'));
      expect(before.platform.attached.single.points, hasLength(2));
      expect(
        before.platform.attached.single.points[0].at,
        _at(0).add(const Duration(seconds: 5)),
      );
      expect(before.platform.attached.single.points[0].latitude, 51.5001);
      expect(
        before.platform.attached.single.points[1].at,
        _at(0).add(const Duration(seconds: 15)),
      );
      expect(before.platform.attached.single.points[1].latitude, 51.5002);

      // A point 31 min after the start is past the 30 min end, dropped.
      final after = await _Rig.create();
      await storeRoute(
        after,
        's2',
        startedAtMs: _at(0).millisecondsSinceEpoch,
        offsets: const [5000, 15000, 1860000],
      );
      await after.sync.onSessionCompleted(_session('s2'));
      expect(after.platform.attached.single.points, hasLength(2));
      expect(
        after.platform.attached.single.points[0].at,
        _at(0).add(const Duration(seconds: 5)),
      );
      expect(
        after.platform.attached.single.points[1].at,
        _at(0).add(const Duration(seconds: 15)),
      );

      // A point exactly at the start and one exactly at the end are kept.
      final atEnds = await _Rig.create();
      await storeRoute(
        atEnds,
        's3',
        startedAtMs: _at(0).millisecondsSinceEpoch,
        offsets: const [0, 1800000],
      );
      await atEnds.sync.onSessionCompleted(_session('s3'));
      expect(atEnds.platform.attached.single.points, hasLength(2));
      expect(atEnds.platform.attached.single.points[0].at, _at(0));
      expect(atEnds.platform.attached.single.points[0].latitude, 51.5);
      expect(atEnds.platform.attached.single.points[1].at, _at(30));
      expect(atEnds.platform.attached.single.points[1].latitude, 51.5001);
    });

    test('fewer than 2 points inside the window attaches nothing', () async {
      final oneInside = await _Rig.create();
      await storeRoute(
        oneInside,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch - 10000,
        offsets: const [5000, 15000],
      );
      await oneInside.sync.onSessionCompleted(_session('s'));
      expect(oneInside.platform.events, ['write']);
      expect(oneInside.platform.attached, isEmpty);
      expect(
        await oneInside.repo.getSessionRoute('s'),
        isNotNull,
        reason: 'plan 341: a route that never attached keeps its copy',
      );

      final noRoute = await _Rig.create();
      await noRoute.sync.onSessionCompleted(_session('s'));
      expect(noRoute.platform.events, ['write']);
      expect(noRoute.platform.attached, isEmpty);
    });

    test('write disabled writes nothing and attaches nothing', () async {
      final rig = await _Rig.create();
      rig.writeEnabled = false;
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

      await rig.sync.onSessionCompleted(_session('s'));

      expect(rig.platform.events, isEmpty);
      expect(rig.platform.written, isEmpty);
      expect(rig.platform.attached, isEmpty);
    });

    test('a failed write attaches nothing', () async {
      final rig = await _Rig.create();
      rig.platform.failWriteCalls.add(1);
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

      await rig.sync.onSessionCompleted(_session('s'));

      expect(rig.platform.events, ['write']);
      expect(rig.platform.attached, isEmpty);
    });

    test('an attach answered false tries again on a later '
        'onRouteAttached', () async {
      final rig = await _Rig.create();
      rig.platform.attachAnswer = false;
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

      await rig.sync.onSessionCompleted(_session('s'));
      expect(rig.platform.events, ['write', 'attach']);

      await rig.sync.onRouteAttached(_session('s'));

      expect(rig.platform.events, ['write', 'attach', 'attach']);
      expect(rig.platform.attached, isEmpty);
    });

    test('a platform that is not a sink writes the workout and nothing '
        'else', () async {
      final repo = MockWorkoutRepository();
      await repo.initialize();
      final platform = _PlainPlatform();
      final sync = HealthSyncService(
        platform: platform,
        repository: repo,
        isWriteEnabled: () => true,
        isReadEnabled: () => false,
      );

      await sync.onSessionCompleted(_session('s'));

      expect(platform.written, hasLength(1));
    });
  });

  group('S-32904 onRouteAttached', () {
    test('the session the ledger names written attaches once', () async {
      final rig = await _Rig.create();
      await rig.sync.onSessionCompleted(_session('s'));
      expect(rig.platform.events, ['write']);
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

      await rig.sync.onRouteAttached(_session('s'));

      expect(rig.platform.events, ['write', 'attach']);
      expect(rig.platform.attached, hasLength(1));
      expect(rig.platform.attached.single.end, _at(30));

      await rig.sync.onRouteAttached(_session('s'));

      expect(rig.platform.events, ['write', 'attach']);
      expect(rig.platform.attached, hasLength(1));
    });

    test('a session the ledger does not name attaches nothing', () async {
      final rig = await _Rig.create();
      await rig.repo.createSession(_session('s'));
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);

      await rig.sync.onRouteAttached(_session('s'));

      expect(rig.platform.events, isEmpty);
      expect(rig.platform.attached, isEmpty);
    });

    test('write disabled and a session with no end attach nothing', () async {
      final disabled = await _Rig.create();
      disabled.writeEnabled = false;
      await storeRoute(
        disabled,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch,
        offsets: const [5000, 15000, 25000],
      );
      await disabled.sync.onRouteAttached(_session('s'));
      expect(disabled.platform.events, isEmpty);
      expect(disabled.platform.attached, isEmpty);

      final noEnd = await _Rig.create();
      await storeRoute(noEnd, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);
      await noEnd.sync.onRouteAttached(_sessionNoEnd('s'));
      expect(noEnd.platform.events, isEmpty);
      expect(noEnd.platform.attached, isEmpty);
    });

    test('a non-sink platform does not throw', () async {
      final repo = MockWorkoutRepository();
      await repo.initialize();
      final platform = _PlainPlatform();
      final sync = HealthSyncService(
        platform: platform,
        repository: repo,
        isWriteEnabled: () => true,
        isReadEnabled: () => false,
      );
      await sync.onSessionCompleted(_session('s'));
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

      await sync.onRouteAttached(_session('s'));

      expect(platform.written, hasLength(1));
    });
  });

  group('S-32905 the rewrite paths after the route copy is dropped (plan 341)',
      () {
    test('a moved end deletes and writes, with no second attach', () async {
      final rig = await _Rig.create();
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);
      await rig.sync.onSessionCompleted(_session('s'));
      expect(rig.platform.events.indexOf('attach'), 1);

      await rig.sync.rewriteWorkout(
        _session('s', endMinute: 40),
        previousEndedAtMs: _at(30).millisecondsSinceEpoch,
      );

      expect(rig.platform.events.sublist(2), ['delete', 'write']);
      final drafts = rig.platform.attached;
      expect(drafts, hasLength(1));
      expect(await rig.repo.getSessionRoute('s'), isNull);

      await rig.sync.onRouteAttached(_session('s', endMinute: 40));

      expect(rig.platform.events.sublist(2), ['delete', 'write']);
      expect(rig.platform.attached, hasLength(1));
    });

    test('new measured energy deletes and writes, with no second attach',
        () async {
      final rig = await _Rig.create();
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);
      await rig.sync.onSessionCompleted(_session('s'));

      await rig.measured('s', 412.0);
      await rig.sync.onEnergyAttached(_session('s'));

      expect(rig.platform.events.sublist(2), ['delete', 'write']);
      expect(rig.platform.attached, hasLength(1));
      expect(rig.platform.written.last.energyKcal, 412.0);
    });

    test('a failed rewrite leaves the workout without a route and nothing '
        'throws', () async {
      final rig = await _Rig.create();
      await storeRoute(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch, offsets: const [5000, 15000, 25000]);
      await rig.sync.onSessionCompleted(_session('s'));
      // The rewrite's write is the second write call of the run.
      rig.platform.failWriteCalls.add(2);

      await rig.sync.rewriteWorkout(
        _session('s', endMinute: 40),
        previousEndedAtMs: _at(30).millisecondsSinceEpoch,
      );

      expect(rig.platform.events.sublist(2), ['delete', 'write', 'write']);
      expect(rig.platform.attached, hasLength(1));

      await rig.sync.onRouteAttached(_session('s', endMinute: 40));

      expect(rig.platform.events.sublist(2), ['delete', 'write', 'write']);
      expect(rig.platform.attached, hasLength(1));
    });

    test('a rewrite for a session with no route writes without an attach', () async {
      final rig = await _Rig.create();
      await rig.sync.onSessionCompleted(_session('s'));

      await rig.sync.rewriteWorkout(
        _session('s', endMinute: 40),
        previousEndedAtMs: _at(30).millisecondsSinceEpoch,
      );

      expect(rig.platform.events, ['write', 'delete', 'write']);
      expect(rig.platform.attached, isEmpty);
    });
  });
}
