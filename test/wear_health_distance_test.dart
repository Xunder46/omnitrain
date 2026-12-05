// A Wear run's GPS-measured distance reaches the Health Connect workout (plan
// 332), as an Apple run's distance reaches Fitness.
//
// Plan: `docs/plans/2026-11-27-332-wear-health-connect-distance-plan/2026-11-27-332-wear-health-connect-distance-plan.md`
//   S-33201 a wrist-run session's `gps` distances sum onto the draft
//   S-33202 an entered or estimated distance, a lift, a phone-only session:
//           no distance
//   S-33203 the rewrite paths carry the same distance
//   S-33204 the gateway over the plugin channel: whole metres, one retry
//           without them
//   S-33205 the write permission asks for the distance too (Android only)
//   S-33206 the manifest declares the distance write
//
// Plain `test()` over the in-memory repository and a recording platform.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/health_constants.dart';
import 'package:omnitrain/core/constants/metric_ids.dart';
import 'package:omnitrain/core/constants/modality.dart';
import 'package:omnitrain/core/services/health_platform_gateway_io.dart';
import 'package:omnitrain/core/services/health_platform_service.dart';
import 'package:omnitrain/core/services/health_sync_service.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';

class _Platform implements HealthPlatformService {
  final List<HealthWorkoutDraft> store = [];

  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async {
    store.add(workout);
    return true;
  }

  @override
  Future<bool> deleteWorkouts(DateTime start, DateTime end) async {
    store.removeWhere((w) => !w.start.isBefore(start) && w.start.isBefore(end));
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

DateTime _at(int minutes) => DateTime(2026, 11, 28, 9, minutes);

class _Rig {
  _Rig(this.repo, this.platform);

  final MockWorkoutRepository repo;
  final _Platform platform;

  HealthSyncService service() => HealthSyncService(
    platform: platform,
    repository: repo,
    isWriteEnabled: () => true,
    isReadEnabled: () => false,
  );

  static Future<_Rig> create() async {
    final repo = MockWorkoutRepository();
    await repo.initialize();
    return _Rig(repo, _Platform());
  }

  /// A finished session [id] (ending at minute [endMinute]) with one segment
  /// whose efforts are the [distances]: each a distance row of its metres and
  /// source (null source: a row with no source).
  Future<TrainingSession> session(
    String id, {
    List<(double, String?)> distances = const [],
    int endMinute = 30,
    String? modality,
  }) async {
    final session = TrainingSession(
      id: id,
      ownerUserId: 'u-1',
      startedAtMs: _at(0).millisecondsSinceEpoch,
      endedAtMs: _at(endMinute).millisecondsSinceEpoch,
      modality: modality,
      title: 'Wear run',
      createdAtMs: _at(0).millisecondsSinceEpoch,
      updatedAtMs: _at(endMinute).millisecondsSinceEpoch,
    );
    await repo.createSession(session);
    await repo.createSegment(
      SessionSegment(
        id: '$id-seg',
        sessionId: id,
        orderIndex: 0,
        segmentType: 'main',
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    );
    for (var i = 0; i < distances.length; i++) {
      await repo.createEffort(
        SegmentEffort(
          id: '$id-e$i',
          segmentId: '$id-seg',
          orderIndex: i,
          effortKind: 'timed',
          exerciseId: 'exercise-easy-run',
          createdAtMs: 1,
          updatedAtMs: 1,
        ),
      );
      await repo.createObservation(
        EffortObservation(
          id: '$id-o$i',
          effortId: '$id-e$i',
          metricId: MetricIds.distance,
          unitId: MetricIds.unitMeters,
          valueReal: distances[i].$1,
          valueSource: distances[i].$2,
          createdAtMs: 1,
          updatedAtMs: 1,
        ),
      );
    }
    return session;
  }

  Future<void> wristRows(String sessionId) => repo.stageWatchInboxEntry(
    WatchInboxEntry(
      entryId: 'row-$sessionId',
      watchSessionId: sessionId,
      kind: WatchInboxEntry.kindTimed,
      origin: WatchInboxEntry.originWatch,
      payload: const {},
      receivedAtMs: 1,
    ),
  );
}

void main() {
  group('S-33201 a wrist run carries its measured distance', () {
    test('the gps distances of its efforts add up, in whole metres', () async {
      final rig = await _Rig.create();
      final s = await rig.session(
        'run',
        distances: [(3200.4, EffortObservation.sourceGps), (1800.3, 'gps')],
      );

      await rig.service().onSessionCompleted(s, wristRan: true);

      expect(rig.platform.store.single.distanceMeters, 5001);
    });

    test('a session the phone holds a watch row for learns it from the inbox',
        () async {
      final rig = await _Rig.create();
      final s = await rig.session('inbox', distances: [(1000, 'gps')]);
      await rig.wristRows('inbox');

      await rig.service().onSessionCompleted(s);

      expect(rig.platform.store.single.distanceMeters, 1000);
    });
  });

  group('S-33202 nothing but a measured wrist distance is written', () {
    test('an entered, an estimated and a sourceless distance add nothing',
        () async {
      final rig = await _Rig.create();
      final s = await rig.session(
        'typed',
        distances: [
          (5000, EffortObservation.sourceEntered),
          (4000, EffortObservation.sourceEstimated),
          (3000, null),
        ],
      );

      await rig.service().onSessionCompleted(s, wristRan: true);

      expect(rig.platform.store.single.distanceMeters, isNull);
    });

    test('a measured and an entered distance: only the measured one', () async {
      final rig = await _Rig.create();
      final s = await rig.session(
        'mixed',
        distances: [(2000, 'gps'), (9000, 'entered')],
      );

      await rig.service().onSessionCompleted(s, wristRan: true);

      expect(rig.platform.store.single.distanceMeters, 2000);
    });

    test('a session no wrist ran carries none, even with a gps row', () async {
      final rig = await _Rig.create();
      final s = await rig.session('phone', distances: [(5000, 'gps')]);

      await rig.service().onSessionCompleted(s);

      expect(rig.platform.store.single.distanceMeters, isNull);
    });

    test('a lift (no distance rows) and a zero distance carry none', () async {
      final rig = await _Rig.create();
      final lift = await rig.session(
        'lift',
        modality: Modality.resistanceLifting,
      );
      await rig.service().onSessionCompleted(lift, wristRan: true);
      expect(rig.platform.store.single.distanceMeters, isNull);

      final zero = await rig.session('zero', distances: [(0, 'gps')]);
      await rig.service().onSessionCompleted(zero, wristRan: true);
      expect(rig.platform.store.last.distanceMeters, isNull);
    });
  });

  group('S-33203 the rewrite paths carry the same distance', () {
    test('a moved end replaces the workout with the distance kept', () async {
      final rig = await _Rig.create();
      final s = await rig.session('moved', distances: [(5000, 'gps')]);
      final service = rig.service();
      await service.onSessionCompleted(s, wristRan: true);
      expect(rig.platform.store.single.distanceMeters, 5000);

      final moved = TrainingSession.fromMap({
        ...s.toMap(),
        'ended_at_ms': _at(40).millisecondsSinceEpoch,
      });
      await service.rewriteWorkout(moved, previousEndedAtMs: s.endedAtMs!);

      expect(rig.platform.store, hasLength(1));
      expect(rig.platform.store.single.end, _at(40));
      expect(rig.platform.store.single.distanceMeters, 5000);
    });

    test('energy arriving later replaces the workout with the distance kept',
        () async {
      final rig = await _Rig.create();
      final s = await rig.session('late', distances: [(5000, 'gps')]);
      final service = rig.service();
      await service.onSessionCompleted(s, wristRan: true);
      await rig.repo.putSessionEnergy(
        SessionEnergy(
          sessionId: 'late',
          activeKcal: 312,
          source: SessionEnergy.sourceMeasured,
          updatedAtMs: 1,
        ),
      );

      await service.onEnergyAttached(s);

      expect(rig.platform.store, hasLength(1));
      expect(rig.platform.store.single.energyKcal, 312);
      expect(rig.platform.store.single.distanceMeters, 5000);
    });
  });

  group('S-33204 the gateway through the plugin channel', () {
    const plugin = MethodChannel('flutter_health');
    final calls = <MethodCall>[];
    var failWrites = 0;
    var writes = 0;

    setUp(() {
      calls.clear();
      writes = 0;
      failWrites = 0;
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(plugin, (call) async {
            calls.add(call);
            if (call.method == 'writeWorkoutData') {
              writes++;
              return writes > failWrites;
            }
            return true;
          });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(plugin, null),
    );

    HealthWorkoutDraft draft({double? kcal, double? metres}) =>
        HealthWorkoutDraft(
          activityKind: HealthActivityKind.cardio,
          start: DateTime.utc(2026, 11, 28, 9),
          end: DateTime.utc(2026, 11, 28, 9, 30),
          energyKcal: kcal,
          distanceMeters: metres,
        );

    List<Map<Object?, Object?>> writesSent() => [
      for (final c in calls)
        if (c.method == 'writeWorkoutData')
          Map<Object?, Object?>.from(c.arguments as Map),
    ];

    test('Android: one write with whole metres, in metres, and the calories',
        () async {
      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).writeWorkout(draft(kcal: 312, metres: 5000.4));

      expect(ok, isTrue);
      final sent = writesSent().single;
      expect(sent['totalDistance'], 5000);
      expect(sent['totalDistanceUnit'], 'METER');
      expect(sent['totalEnergyBurned'], 312);
    });

    test('a write the platform refuses is retried once without either',
        () async {
      failWrites = 1;

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).writeWorkout(draft(kcal: 312, metres: 5000));

      expect(ok, isTrue);
      final sent = writesSent();
      expect(sent, hasLength(2));
      expect([sent[0]['totalDistance'], sent[0]['totalEnergyBurned']], [
        5000,
        312,
      ]);
      expect([sent[1]['totalDistance'], sent[1]['totalEnergyBurned']], [
        null,
        null,
      ]);
    });

    test('a distance alone (no calories) is still written and retried', () async {
      failWrites = 1;

      await HealthPluginPlatformService(
        isIOS: false,
      ).writeWorkout(draft(metres: 800));

      final sent = writesSent();
      expect(sent.map((s) => s['totalDistance']).toList(), [800, null]);
    });

    test('no distance, a half metre and iOS send none', () async {
      final android = HealthPluginPlatformService(isIOS: false);
      await android.writeWorkout(draft(kcal: 100));
      await android.writeWorkout(draft(metres: 0.4));
      await HealthPluginPlatformService(
        isIOS: true,
      ).writeWorkout(draft(metres: 5000));

      expect(writesSent().map((s) => s['totalDistance']).toList(), [
        null,
        null,
        null,
      ]);
    });
  });

  group('S-33205 the write permission asks for the distance too', () {
    const plugin = MethodChannel('flutter_health');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(plugin, (call) async {
            calls.add(call);
            return true;
          });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(plugin, null),
    );

    test('Android: workout, calories and distance with one write access each',
        () async {
      await HealthPluginPlatformService(isIOS: false).requestWritePermission();

      final first = Map<Object?, Object?>.from(
        calls.firstWhere((c) => c.method == 'requestAuthorization').arguments
            as Map,
      );
      expect(first['types'], [
        'WORKOUT',
        'TOTAL_CALORIES_BURNED',
        'DISTANCE_DELTA',
      ]);
      expect(first['permissions'], [1, 1, 1]);
    });

    test('iOS asks only the workout', () async {
      await HealthPluginPlatformService(isIOS: true).requestWritePermission();

      final ask = calls.singleWhere((c) => c.method == 'requestAuthorization');
      final args = Map<Object?, Object?>.from(ask.arguments as Map);
      expect(args['types'], ['WORKOUT']);
    });
  });

  test('S-33206 the manifest declares the distance write beside the calories',
      () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync().replaceAll('\r\n', '\n');

    expect(
      manifest,
      contains(
        '<uses-permission android:name="android.permission.health.WRITE_DISTANCE" />',
      ),
    );
    expect(
      manifest.indexOf('WRITE_TOTAL_CALORIES_BURNED'),
      lessThan(manifest.indexOf('WRITE_DISTANCE')),
    );
  });
}
