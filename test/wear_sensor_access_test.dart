/// What the recorder and the platform workout remember about a silent sensor
/// (plan 319).
///
/// Plain `test()` only: the answers are memory-only, so nothing here needs a
/// store harness, and no case waits on a real `Future.delayed`.
///   S-31901 the recorder keeps the permission answers
///   S-31902 stop clears the location answer and keeps the heart-rate one
///   S-31904 the platform workout remembers a failed start
///   S-31908 the notice words
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/watch/sensors/watch_platform_workout.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_notice_copy.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

/// Deterministic clock, never `DateTime.now()`.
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

/// The sensor hardware, with the permission answers the test sets and a count
/// of the location asks, so "a lift never asks" is an assertion.
class _FakeSensorSource implements WatchSensorSource {
  WatchSensorPermission heartRateGrant = WatchSensorPermission.granted;
  WatchSensorPermission locationGrant = WatchSensorPermission.granted;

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
  Stream<double> heartRate() => _beats.stream;

  @override
  Stream<WatchLocationFix> location() => _fixes.stream;

  void close() {
    _beats.close();
    _fixes.close();
  }
}

/// A store that can tell whether its last `begin` failed, with the answer the
/// test flips.
class _OutcomeStore
    implements WatchPlatformWorkoutStore, WatchWorkoutOutcomeSource {
  bool failBegin = false;
  bool throwBegin = false;

  @override
  bool get lastBeginFailed => failBegin;

  @override
  Future<void> begin(String activityType) async {
    if (throwBegin) throw StateError('boom');
  }

  @override
  Future<void> end() async {}

  @override
  Future<List<String>> inProgressActivityTypes() async => const [];
}

/// A store that cannot tell: not an outcome source at all.
class _PlainStore implements WatchPlatformWorkoutStore {
  @override
  Future<void> begin(String activityType) async {}

  @override
  Future<void> end() async {}

  @override
  Future<List<String>> inProgressActivityTypes() async => const [];
}

void main() {
  late _Clock clock;
  late _FakeSensorSource source;
  late InMemoryWatchSessionStore store;
  late WatchSessionEngine engine;

  WatchSensorRecorder newRecorder() =>
      WatchSensorRecorder(engine: engine, source: source, clock: clock.call);

  setUp(() {
    clock = _Clock(DateTime.utc(2026, 11, 24, 17));
    source = _FakeSensorSource();
    store = InMemoryWatchSessionStore();
    engine = WatchSessionEngine(store, clock: clock.call);
  });

  tearDown(() => source.close());

  group('S-31901 the recorder keeps the permission answers', () {
    test('denied on a distance exercise', () async {
      source.heartRateGrant = WatchSensorPermission.denied;
      source.locationGrant = WatchSensorPermission.denied;
      final recorder = newRecorder();
      expect(recorder.heartRateAccess, isNull);
      expect(recorder.locationAccess, isNull);

      await recorder.start(
        await engine.createSession(
          modality: 'cardio_endurance',
          exercises: [
            _slot('sx-r', ['distance', 'time']),
          ],
        ),
      );

      expect(recorder.heartRateAccess, WatchSensorPermission.denied);
      expect(recorder.locationAccess, WatchSensorPermission.denied);
    });

    test('denied on a lift never asks for location', () async {
      source.heartRateGrant = WatchSensorPermission.denied;
      source.locationGrant = WatchSensorPermission.denied;
      final recorder = newRecorder();

      await recorder.start(
        await engine.createSession(
          modality: 'resistance_lifting',
          exercises: [
            _slot('sx-a', ['reps', 'sets', 'load']),
          ],
        ),
      );

      expect(recorder.heartRateAccess, WatchSensorPermission.denied);
      expect(recorder.locationAccess, isNull);
      expect(source.locationPermissionRequests, 0);
    });

    test('granted reads granted', () async {
      source.heartRateGrant = WatchSensorPermission.granted;
      source.locationGrant = WatchSensorPermission.granted;
      final recorder = newRecorder();

      await recorder.start(
        await engine.createSession(
          modality: 'cardio_endurance',
          exercises: [
            _slot('sx-r', ['distance', 'time']),
          ],
        ),
      );

      expect(recorder.heartRateAccess, WatchSensorPermission.granted);
      expect(recorder.locationAccess, WatchSensorPermission.granted);
    });

    test('unavailable reads unavailable', () async {
      source.heartRateGrant = WatchSensorPermission.unavailable;
      source.locationGrant = WatchSensorPermission.unavailable;
      final recorder = newRecorder();

      await recorder.start(
        await engine.createSession(
          modality: 'cardio_endurance',
          exercises: [
            _slot('sx-r', ['distance', 'time']),
          ],
        ),
      );

      expect(recorder.heartRateAccess, WatchSensorPermission.unavailable);
      expect(recorder.locationAccess, WatchSensorPermission.unavailable);
    });
  });

  test('S-31901 a start on a lift forgets the location answer of the last session',
      () async {
    source.heartRateGrant = WatchSensorPermission.denied;
    source.locationGrant = WatchSensorPermission.denied;
    final recorder = newRecorder();

    await recorder.start(
      await engine.createSession(
        modality: 'cardio_endurance',
        exercises: [
          _slot('sx-r', ['distance', 'time']),
        ],
      ),
    );
    expect(recorder.locationAccess, WatchSensorPermission.denied);

    // The wrist holds one session at a time, so the lift's record comes from a
    // second engine; the recorder is started again without a stop in between.
    final liftEngine = WatchSessionEngine(
      InMemoryWatchSessionStore(),
      clock: clock.call,
    );
    final lift = await liftEngine.createSession(
      modality: 'resistance_lifting',
      exercises: [
        _slot('sx-a', ['reps', 'sets', 'load']),
      ],
    );
    await recorder.start(lift);

    expect(recorder.locationAccess, isNull);
    expect(
      source.locationPermissionRequests,
      1,
      reason: 'a lift never asks for location',
    );
  });

  group('S-31902 stop clears location, keeps heart rate', () {
    test('the next start reads fresh answers', () async {
      source.heartRateGrant = WatchSensorPermission.denied;
      source.locationGrant = WatchSensorPermission.denied;
      final recorder = newRecorder();

      await recorder.start(
        await engine.createSession(
          modality: 'cardio_endurance',
          exercises: [
            _slot('sx-r', ['distance', 'time']),
          ],
        ),
      );
      await recorder.stop();

      expect(recorder.locationAccess, isNull);
      expect(recorder.heartRateAccess, WatchSensorPermission.denied);

      source.heartRateGrant = WatchSensorPermission.granted;
      source.locationGrant = WatchSensorPermission.granted;
      await recorder.start(
        await engine.createSession(
          modality: 'cardio_endurance',
          exercises: [
            _slot('sx-r', ['distance', 'time']),
          ],
        ),
      );

      expect(recorder.heartRateAccess, WatchSensorPermission.granted);
      expect(recorder.locationAccess, WatchSensorPermission.granted);
    });
  });

  group('S-31904 the platform workout remembers a failed start', () {
    test(
      'a failing store: true after start, kept by end, reset by start',
      () async {
        final failing = _OutcomeStore()..failBegin = true;
        final workout = WatchPlatformWorkout(store: failing);
        expect(workout.openFailed, isFalse);

        await workout.start(
          await engine.createSession(
            modality: 'resistance_lifting',
            exercises: [
              _slot('sx-a', ['reps', 'sets', 'load']),
            ],
          ),
        );
        expect(workout.openFailed, isTrue);

        await workout.end();
        expect(workout.openFailed, isTrue);

        failing.failBegin = false;
        await workout.start(
          await engine.createSession(
            modality: 'resistance_lifting',
            exercises: [
              _slot('sx-a', ['reps', 'sets', 'load']),
            ],
          ),
        );
        expect(workout.openFailed, isFalse);
      },
    );

    test('a succeeding store reads false', () async {
      final workout = WatchPlatformWorkout(store: _OutcomeStore());

      await workout.start(
        await engine.createSession(
          modality: 'resistance_lifting',
          exercises: [
            _slot('sx-a', ['reps', 'sets', 'load']),
          ],
        ),
      );
      expect(workout.openFailed, isFalse);
    });

    test('a store that cannot tell reads false', () async {
      final workout = WatchPlatformWorkout(store: _PlainStore());

      await workout.start(
        await engine.createSession(
          modality: 'resistance_lifting',
          exercises: [
            _slot('sx-a', ['reps', 'sets', 'load']),
          ],
        ),
      );
      expect(workout.openFailed, isFalse);
    });
  });

  test('S-31904 a start that throws leaves no stale failure', () async {
    final failing = _OutcomeStore()..failBegin = true;
    final workout = WatchPlatformWorkout(store: failing);
    final session = await engine.createSession(
      modality: 'resistance_lifting',
      exercises: [
        _slot('sx-a', ['reps', 'sets', 'load']),
      ],
    );

    await workout.start(session);
    expect(workout.openFailed, isTrue);

    failing.throwBegin = true;
    await expectLater(workout.start(session), throwsStateError);
    expect(
      workout.openFailed,
      isFalse,
      reason: 'the next start clears the flag before it can go stale',
    );
  });

  test('S-31904 WatchSessionSensors reports the workout failure', () async {
    source.heartRateGrant = WatchSensorPermission.denied;
    final failing = _OutcomeStore()..failBegin = true;
    final sensors = WatchSessionSensors(
      platform: WatchPlatformWorkout(store: failing),
      recorder: newRecorder(),
    );
    final session = await engine.createSession(
      modality: 'resistance_lifting',
      exercises: [
        _slot('sx-a', ['reps', 'sets', 'load']),
      ],
    );

    await sensors.start(session);
    expect(sensors.workoutOpenFailed, isTrue);
    expect(sensors.recorder.heartRateAccess, WatchSensorPermission.denied);

    await sensors.stop();
    final succeeding = WatchSessionSensors(
      platform: WatchPlatformWorkout(store: _OutcomeStore()),
      recorder: newRecorder(),
    );
    await succeeding.start(session);
    expect(succeeding.workoutOpenFailed, isFalse);
  });

  test('S-31908 the notice words', () {
    expect(
      WatchSensorNoticeCopy.noHeartRate,
      'No heart rate, sensor permission is off',
    );
    expect(
      WatchSensorNoticeCopy.noDistance,
      'No distance, location permission is off',
    );
    expect(WatchSensorNoticeCopy.noWorkout, "Workout didn't start");
    expect(
      WatchSensorNoticeCopy.noHeartRateNoWorkout,
      'No heart rate, the workout did not start',
    );
  });
}
