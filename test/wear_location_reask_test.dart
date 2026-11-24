/// The recorder's location re-ask: a session that began on a lift asks for
/// location when the user reaches an exercise that calls for distance.
///
/// Plan 319, scenarios S-31914 and S-31915 (D-31909). The Apple wrist's rule is
/// `WatchSensorRecording.swift` (`sessionChanged`, `startLocationIfNeeded`, the
/// latch); this suite holds its Dart twin to the same register. The shell test
/// (S-31916) lives in its own file.
///
/// Fix round 1 under S-31915: (e) a second start while measuring subscribes
/// once, (f) a new start asks again after a refusal, (g) stop returns the
/// recorder to a fresh state.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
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

/// The sensor hardware, with the location answer the test sets and a fix
/// stream it drives by hand. The location permission is counted, so "asked
/// once, never twice" is an assertion rather than an assumption.
class _FakeSensorSource implements WatchSensorSource {
  WatchSensorPermission locationGrant = WatchSensorPermission.granted;

  int locationPermissionRequests = 0;

  int locationSubscriptions = 0;

  final _beats = StreamController<double>.broadcast();
  final _fixes = StreamController<WatchLocationFix>.broadcast();

  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.granted;

  @override
  Future<WatchSensorPermission> locationPermission() async {
    locationPermissionRequests++;
    return locationGrant;
  }

  @override
  Stream<double> heartRate() => _beats.stream;

  @override
  Stream<WatchLocationFix> location() {
    locationSubscriptions++;
    return _fixes.stream;
  }

  Future<void> emitFix(double metres) async {
    _fixes.add(WatchLocationFix(distanceMeters: metres));
    await pumpEventQueue();
  }

  Future<void> close() async {
    await _beats.close();
    await _fixes.close();
  }
}

void main() {
  late _Clock clock;
  late _FakeSensorSource source;
  late InMemoryWatchSessionStore store;
  late WatchSessionEngine engine;
  late WatchSessionRecord session;

  late WatchSensorRecorder recorder;

  setUp(() async {
    clock = _Clock(DateTime.utc(2026, 11, 24, 17));
    source = _FakeSensorSource();
    store = InMemoryWatchSessionStore();
    engine = WatchSessionEngine(store, clock: clock.call);

    // One session of both slots, the lift first, so it starts on the lift
    // (S-31914) and reaches the run only when the test selects it.
    session = await engine.createSession(
      modality: null,
      exercises: [
        _slot('sx-a', ['reps', 'sets', 'load']),
        _slot('sx-r', ['distance', 'time']),
      ],
    );
    recorder = WatchSensorRecorder(engine: engine, source: source);
  });

  tearDown(() => source.close());

  /// Moves the session to the run and lets the recorder hear about it.
  Future<void> reachRun() async {
    final moved = await engine.selectExercise('sx-r');
    await recorder.sessionChanged(moved!);
  }

  /// Moves the session back to the lift and lets the recorder hear about it.
  Future<void> backToLift() async {
    final moved = await engine.selectExercise('sx-a');
    await recorder.sessionChanged(moved!);
  }

  test('S-31914 starting on a lift asks nothing; reaching the run asks once '
      'and a fix is stored', () async {
    await recorder.start(session);

    expect(source.locationPermissionRequests, 0);
    expect(recorder.isMeasuringDistance, isFalse);
    expect(recorder.locationAccess, isNull);

    await reachRun();

    expect(source.locationPermissionRequests, 1);
    expect(recorder.isMeasuringDistance, isTrue);
    expect(recorder.locationAccess, WatchSensorPermission.granted);

    await source.emitFix(1500);
    expect(engine.newestSensorSample(WatchSensorKind.gps)?.value, 1500);
  });

  test(
    'S-31915 (a) measuring since the run, later changes ask never again',
    () async {
      await recorder.start(session);
      await reachRun();

      await backToLift();
      await reachRun();
      await reachRun();

      expect(source.locationPermissionRequests, 1);
      expect(recorder.isMeasuringDistance, isTrue);
    },
  );

  test('S-31915 (b) a refusal is asked once and never measuring', () async {
    source.locationGrant = WatchSensorPermission.denied;
    await recorder.start(session);

    await reachRun();

    expect(source.locationPermissionRequests, 1);
    expect(recorder.locationAccess, WatchSensorPermission.denied);
    expect(recorder.isMeasuringDistance, isFalse);

    await backToLift();
    await reachRun();
    await reachRun();

    expect(source.locationPermissionRequests, 1);
    expect(recorder.isMeasuringDistance, isFalse);
  });

  test('S-31915 (c) lift-only changes ask never', () async {
    await recorder.start(session);

    await backToLift();
    await backToLift();

    expect(source.locationPermissionRequests, 0);
    expect(recorder.locationAccess, isNull);
    expect(recorder.isMeasuringDistance, isFalse);
  });

  test(
    'S-31915 (d) the latch ends with the session: a new start asks again',
    () async {
      source.locationGrant = WatchSensorPermission.denied;
      await recorder.start(session);
      await reachRun();
      expect(source.locationPermissionRequests, 1);

      await recorder.stop();
      source.locationGrant = WatchSensorPermission.granted;

      await recorder.start(session);
      expect(source.locationPermissionRequests, 1);

      await reachRun();

      expect(source.locationPermissionRequests, 2);
      expect(recorder.isMeasuringDistance, isTrue);
      expect(recorder.locationAccess, WatchSensorPermission.granted);
    },
  );

  test('S-31915 (e) a second start while measuring subscribes once', () async {
    final runRecord = (await engine.selectExercise('sx-r'))!;
    await recorder.start(runRecord);

    expect(source.locationPermissionRequests, 1);
    expect(source.locationSubscriptions, 1);
    expect(recorder.isMeasuringDistance, isTrue);

    await recorder.start(runRecord);

    expect(source.locationSubscriptions, 1);
    expect(recorder.isMeasuringDistance, isTrue);
  });

  test('S-31915 (f) a new start asks again after a refusal', () async {
    source.locationGrant = WatchSensorPermission.denied;
    await recorder.start(session);

    final runRecord = (await engine.selectExercise('sx-r'))!;
    await recorder.sessionChanged(runRecord);
    expect(source.locationPermissionRequests, 1);
    expect(recorder.locationAccess, WatchSensorPermission.denied);

    await recorder.start(runRecord);

    expect(source.locationPermissionRequests, 2);
  });

  test('S-31915 (g) stop returns the recorder to a fresh state', () async {
    source.locationGrant = WatchSensorPermission.denied;
    await recorder.start(session);

    final runRecord = (await engine.selectExercise('sx-r'))!;
    await recorder.sessionChanged(runRecord);
    expect(source.locationPermissionRequests, 1);

    await recorder.stop();

    await recorder.sessionChanged(runRecord);

    expect(source.locationPermissionRequests, 2);
  });
}
