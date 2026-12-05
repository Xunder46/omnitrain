/// Why a sensor is silent, as the logging state derives it (plan 319):
/// S-31906 the state's `sensorNotices` lines, S-31907 the jump removing and
/// restoring the distance line.
///
/// Plan: `docs/plans/2026-11-24-319-wear-sensor-notices-plan/2026-11-24-319-wear-sensor-notices-plan.md`.
/// Plain `test()` throughout; nothing here is stored, so an in-memory store
/// only, and never a real `Future.delayed`.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/capability.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_notice_copy.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

/// Deterministic clock. Timestamps are never asserted against `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

Map<String, Object?> _slot(String id, List<String> capabilities) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': capabilities,
};

/// The sensor hardware, with the answers the test sets per case.
class _FakeSensorSource implements WatchSensorSource {
  WatchSensorPermission heartRateGrant = WatchSensorPermission.granted;
  WatchSensorPermission locationGrant = WatchSensorPermission.granted;

  @override
  Future<WatchSensorPermission> heartRatePermission() async => heartRateGrant;

  @override
  Future<WatchSensorPermission> locationPermission() async => locationGrant;

  @override
  Stream<double> heartRate() => const Stream<double>.empty();

  @override
  Stream<WatchLocationFix> location() => const Stream<WatchLocationFix>.empty();
}

void main() {
  late _Clock clock;
  late _FakeSensorSource source;
  late InMemoryWatchSessionStore store;
  late WatchSessionEngine engine;
  late WatchSensorRecorder recorder;
  bool failed = false;

  setUp(() {
    clock = _Clock(DateTime.utc(2026, 11, 24, 17));
    source = _FakeSensorSource();
    store = InMemoryWatchSessionStore();
    engine = WatchSessionEngine(store, clock: clock.call);
    recorder = WatchSensorRecorder(engine: engine, source: source, clock: clock.call);
    failed = false;
  });

  tearDown(() => recorder.stop());

  group('S-31906 the state lists why a sensor is silent', () {
    test('S-31906 a refused location permission names the distance line',
        () async {
      source.locationGrant = WatchSensorPermission.denied;
      final session = await engine.createSession(
        modality: null,
        exercises: [
          _slot('sx-r', [
            ExerciseCapability.distance,
            ExerciseCapability.time,
          ]),
        ],
      );
      await recorder.start(session);
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: recorder,
        workoutNotice: () => failed,
      );

      expect(state.sensorNotices, [WatchSensorNoticeCopy.noDistance]);
    });

    test('S-31906 a granted or unavailable location answer says nothing',
        () async {
      for (final grant in [
        WatchSensorPermission.granted,
        WatchSensorPermission.unavailable,
      ]) {
        source.locationGrant = grant;
        final session = await engine.createSession(
          modality: null,
          exercises: [
            _slot('sx-r', [
              ExerciseCapability.distance,
              ExerciseCapability.time,
            ]),
          ],
        );
        await recorder.start(session);
        final state = WatchLoggingState(
          engine: engine,
          clock: clock.call,
          sensors: recorder,
          workoutNotice: () => failed,
        );

        expect(state.sensorNotices, isEmpty);
      }
    });

    test('S-31906 a recorder never started has no answer to give', () async {
      await engine.createSession(
        modality: null,
        exercises: [
          _slot('sx-r', [
            ExerciseCapability.distance,
            ExerciseCapability.time,
          ]),
        ],
      );
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: recorder,
        workoutNotice: () => failed,
      );

      expect(state.sensorNotices, isEmpty);
    });

    test('S-31906 a lift on screen has no distance line even with the refusal',
        () async {
      source.locationGrant = WatchSensorPermission.denied;
      final session = await engine.createSession(
        modality: null,
        exercises: [
          _slot('sx-r', [
            ExerciseCapability.distance,
            ExerciseCapability.time,
          ]),
          _slot('sx-a', [
            ExerciseCapability.reps,
            ExerciseCapability.sets,
            ExerciseCapability.load,
          ]),
        ],
      );
      await recorder.start(session);
      await engine.selectExercise('sx-a');
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: recorder,
        workoutNotice: () => failed,
      );

      expect(state.sensorNotices, isEmpty);
    });

    test('S-31906 a failed workout start is said even with no recorder', () {
      failed = true;
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: null,
        workoutNotice: () => failed,
      );

      expect(state.sensorNotices, [WatchSensorNoticeCopy.noWorkout]);
    });

    test('S-31906 a failed start comes before the refused location', () async {
      failed = true;
      source.locationGrant = WatchSensorPermission.denied;
      final session = await engine.createSession(
        modality: null,
        exercises: [
          _slot('sx-r', [
            ExerciseCapability.distance,
            ExerciseCapability.time,
          ]),
        ],
      );
      await recorder.start(session);
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: recorder,
        workoutNotice: () => failed,
      );

      expect(state.sensorNotices, [
        WatchSensorNoticeCopy.noWorkout,
        WatchSensorNoticeCopy.noDistance,
      ]);
    });

    test('S-31906 a refused heart rate alone says nothing here', () async {
      source.heartRateGrant = WatchSensorPermission.denied;
      final session = await engine.createSession(
        modality: null,
        exercises: [
          _slot('sx-r', [
            ExerciseCapability.distance,
            ExerciseCapability.time,
          ]),
        ],
      );
      await recorder.start(session);
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: recorder,
        workoutNotice: () => failed,
      );

      expect(state.sensorNotices, isEmpty);
    });

    test('S-31906 with no closure handed in nothing is ever said', () async {
      final session = await engine.createSession(
        modality: null,
        exercises: [
          _slot('sx-r', [
            ExerciseCapability.distance,
            ExerciseCapability.time,
          ]),
        ],
      );
      await recorder.start(session);
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: recorder,
      );

      expect(state.sensorNotices, isEmpty);
    });
  });

  group('S-31907 the jump removes and restores the distance line', () {
    test('S-31907 the line follows the exercise on screen', () async {
      source.locationGrant = WatchSensorPermission.denied;
      final session = await engine.createSession(
        modality: null,
        exercises: [
          _slot('sx-r', [
            ExerciseCapability.distance,
            ExerciseCapability.time,
          ]),
          _slot('sx-a', [
            ExerciseCapability.reps,
            ExerciseCapability.sets,
            ExerciseCapability.load,
          ]),
        ],
      );
      await recorder.start(session);
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: recorder,
        workoutNotice: () => failed,
      );
      final onRun = state.sensorNotices;

      await engine.selectExercise('sx-a');
      final onPress = state.sensorNotices;

      await engine.selectExercise('sx-r');
      final backOnRun = state.sensorNotices;

      expect(onRun, [WatchSensorNoticeCopy.noDistance]);
      expect(onPress, isEmpty);
      expect(backOnRun, [WatchSensorNoticeCopy.noDistance]);
    });
  });
}
