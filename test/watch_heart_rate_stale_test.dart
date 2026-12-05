/// A stale heart rate on the wrist logging surface: the newest beat is
/// trusted for 15 s, then the readout drops to `--` until the next beat.
///
/// Plan: `docs/plans/2026-12-02-355-watch-hr-stale-and-rating-close-plan/
/// 2026-12-02-355-watch-hr-stale-and-rating-close-plan.md`, scenarios
/// S-35506 to S-35510. The same register runs in
/// `watch/watchos/Tests/WatchSessionEngineTests/WatchHeartRateStaleTests.swift`,
/// and both suites read `watch/contract/watch_sensor_contract.json`.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/capability.dart';
import 'package:omnitrain/core/constants/modality.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/sensors/watch_platform_workout.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

/// Deterministic clock. Sensor timestamps are asserted against this, never
/// against `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

Map<String, Object?> _slot(String id, List<String> capabilities) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': capabilities,
};

/// The sensor hardware, with the permissions the user granted and two streams
/// the test drives. Every subscription is counted, so "was the radio woken for
/// work that has no distance" is an assertion rather than an assumption.
class _FakeSensorSource implements WatchSensorSource {
  WatchSensorPermission heartRateGrant = WatchSensorPermission.granted;
  WatchSensorPermission locationGrant = WatchSensorPermission.granted;

  int heartRateSubscriptions = 0;
  int locationSubscriptions = 0;
  int locationPermissionRequests = 0;

  final _beats = StreamController<double>.broadcast();
  final _fixes = StreamController<WatchLocationFix>.broadcast();

  @override
  Future<WatchSensorPermission> heartRatePermission() async => heartRateGrant;

  @override
  Future<WatchSensorPermission> locationPermission() async {
    locationPermissionRequests++;
    return locationGrant;
  }

  @override
  Stream<double> heartRate() {
    heartRateSubscriptions++;
    return _beats.stream;
  }

  @override
  Stream<WatchLocationFix> location() {
    locationSubscriptions++;
    return _fixes.stream;
  }

  Future<void> beat(double beatsPerMinute) async {
    _beats.add(beatsPerMinute);
    await pumpEventQueue();
  }

  Future<void> fix(double cumulativeMetres) async {
    _fixes.add(WatchLocationFix(distanceMeters: cumulativeMetres));
    await pumpEventQueue();
  }

  Future<void> close() async {
    await _beats.close();
    await _fixes.close();
  }
}

/// The health store, as the watch sees it: sessions it started, and whatever a
/// previous process left in progress.
class _FakePlatformStore implements WatchPlatformWorkoutStore {
  final List<String> begun = [];
  final List<String> ended = [];

  /// What the health store reports as still running — the shape a kill leaves
  /// behind.
  final List<String> inProgress = [];

  @override
  Future<void> begin(String activityType) async {
    begun.add(activityType);
    inProgress.add(activityType);
  }

  @override
  Future<void> end() async {
    if (inProgress.isNotEmpty) ended.add(inProgress.removeAt(0));
  }

  @override
  Future<List<String>> inProgressActivityTypes() async =>
      List.unmodifiable(inProgress);
}

void main() {
  late _Clock clock;
  late _FakeSensorSource source;
  late _FakePlatformStore health;
  late InMemoryWatchSessionStore store;
  late WatchSessionEngine engine;

  Future<WatchSessionSensors> sensorsFor() async {
    final sensors = WatchSessionSensors(
      platform: WatchPlatformWorkout(store: health),
      recorder: WatchSensorRecorder(
        engine: engine,
        source: source,
        clock: clock.call,
      ),
    );
    addTearDown(sensors.stop);
    return sensors;
  }

  Future<WatchSessionRecord> sessionFor(
    String? modality, {
    Map<String, Object?>? slot,
  }) => engine.createSession(modality: modality, exercises: [?slot]);

  setUp(() {
    clock = _Clock(DateTime.utc(2026, 7, 13, 17));
    source = _FakeSensorSource();
    health = _FakePlatformStore();
    store = InMemoryWatchSessionStore();
    engine = WatchSessionEngine(store, clock: clock.call);
  });

  tearDown(() => source.close());

  group('S-35506..S-35510 a stale heart rate shows --', () {
    Future<WatchLoggingState> startedState() async {
      final sensors = await sensorsFor();
      final session = await sessionFor(
        Modality.cardioEndurance,
        slot: _slot('sx-run', [
          ExerciseCapability.time,
          ExerciseCapability.distance,
        ]),
      );
      await sensors.start(session);
      return WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: sensors.recorder,
      );
    }

    test('S-35512 a beat stamped in the future still prints', () async {
      final state = await startedState();

      await source.beat(143);
      // The wrist's clock is corrected 20 s back: the stored beat is now in the future.
      clock.advance(const Duration(seconds: -20));

      expect(state.sensorLabels.heartRate, '143');
    });

    test('S-35506 a beat exactly at the freshness edge still prints', () async {
      final state = await startedState();

      await source.beat(143);
      clock.advance(const Duration(seconds: 15));

      expect(state.sensorLabels.heartRate, '143');
    });

    test('S-35507 a beat older than the freshness edge reads --', () async {
      final state = await startedState();

      await source.beat(143);
      clock.advance(const Duration(seconds: 16));

      expect(state.sensorLabels.heartRate, '--');
      expect(state.heartRateLabel, '--');
    });

    test('S-35508 the next beat revives the readout', () async {
      final state = await startedState();

      await source.beat(143);
      clock.advance(const Duration(seconds: 16));
      expect(state.sensorLabels.heartRate, '--');

      await source.beat(151);

      expect(state.sensorLabels.heartRate, '151');
    });

    test('S-35509 with no beat stored there is nothing to print', () async {
      final state = await startedState();

      clock.advance(const Duration(seconds: 60));

      expect(state.sensorLabels.heartRate, isNull);
    });

    testWidgets('S-35510 the surface swaps the stale beat for --', (
      tester,
    ) async {
      await sessionFor(
        Modality.cardioEndurance,
        slot: _slot('sx-run', [
          ExerciseCapability.time,
          ExerciseCapability.distance,
        ]),
      );
      await engine.appendSensorSample(
        kind: WatchSensorKind.heartRate,
        value: 143,
      );

      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: WatchSensorRecorder(
          engine: engine,
          source: source,
          clock: clock.call,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(home: WatchLoggingScreen(state: state)),
      );
      await tester.pump();
      expect(find.textContaining('143 bpm'), findsWidgets);

      clock.advance(const Duration(seconds: 16));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('-- bpm'), findsWidgets);
      expect(find.textContaining('143 bpm'), findsNothing);

      // Dispose the screen so its ticker does not outlive the test.
      await tester.pumpWidget(const SizedBox());
    });
  });
}
