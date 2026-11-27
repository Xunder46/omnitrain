// The Wear location event carries the fix, and the recorder feeds the route
// keeper (plan 326a).
//
//   S-32604 the location event is a map {distance, latitude, longitude,
//           accuracy, timeMillis} over the mocked EventChannel, and a bare
//           number stays a coordinate-less total; the WearSensors.kt source
//           builds the map from the same fix the tracker accepted
//   S-32605 the recorder owns the keeper: it opens it when measuring starts,
//           feeds it every fix with coordinates, closes it at stop, and hands
//           the saved route over `takeRoute()` once

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/sensors/wear_sensor_source.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

const EventChannel _location = EventChannel(WearSensorSource.locationName);

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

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

/// The sensor hardware, with the location permission granted by default and a
/// fix stream the test drives by hand.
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

  Future<void> emitFix(WatchLocationFix fix) async {
    _fixes.add(fix);
    await pumpEventQueue();
  }

  Future<void> close() async {
    await _beats.close();
    await _fixes.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('S-32604 the location event is a map over the channel', () {
    tearDown(() {
      _messenger.setMockStreamHandler(_location, null);
    });

    test(
      'the map becomes a fix with coordinates, the bare number a total only',
      () async {
        _messenger.setMockStreamHandler(
          _location,
          MockStreamHandler.inline(
            onListen: (arguments, events) {
              events.success({
                'distance': 12.5,
                'latitude': 51.5,
                'longitude': -0.1,
                'accuracy': 8.0,
                'timeMillis': 1764064800000,
              });
              events.success(7);
            },
          ),
        );
        final fixes = <WatchLocationFix>[];

        final subscription = WearSensorSource().location().listen(fixes.add);
        await _settle();
        await subscription.cancel();

        expect(fixes, hasLength(2));
        final mapped = fixes.first;
        expect(mapped.distanceMeters, 12.5);
        expect(mapped.latitude, 51.5);
        expect(mapped.longitude, -0.1);
        expect(mapped.accuracyMeters, 8.0);
        expect(
          mapped.at,
          DateTime.fromMillisecondsSinceEpoch(1764064800000, isUtc: true),
        );
        expect(mapped.at, DateTime.utc(2025, 11, 25, 10));
        final point = mapped.routePoint;
        expect(point, isNotNull);
        expect(point!.latitude, 51.5);
        expect(point.longitude, -0.1);
        expect(point.accuracyMeters, 8.0);
        expect(point.at, DateTime.utc(2025, 11, 25, 10));

        final bare = fixes.last;
        expect(bare.distanceMeters, 7.0);
        expect(bare.latitude, isNull);
        expect(bare.routePoint, isNull);
      },
    );

    test('a partial map keeps the total, and unusable events are dropped',
        () async {
      _messenger.setMockStreamHandler(
        _location,
        MockStreamHandler.inline(
          onListen: (arguments, events) {
            events.success({
              'distance': 3.0,
              'latitude': 1.0,
              'longitude': 2.0,
              'accuracy': 4.0,
            });
            events.success({'latitude': 1.0});
            events.success('nope');
            events.success({
              'distance': 5.0,
              'latitude': 'bad',
              'longitude': 2.0,
              'accuracy': 4.0,
              'timeMillis': 1764064800000,
            });
          },
        ),
      );
      final fixes = <WatchLocationFix>[];

      final subscription = WearSensorSource().location().listen(fixes.add);
      await _settle();
      await subscription.cancel();

      expect(fixes, hasLength(2));
      final missingTime = fixes.first;
      expect(missingTime.distanceMeters, 3.0);
      expect(missingTime.latitude, isNull);
      expect(missingTime.routePoint, isNull);

      final stringLatitude = fixes.last;
      expect(stringLatitude.distanceMeters, 5.0);
      expect(stringLatitude.routePoint, isNull);
    });

    test('the WearSensors.kt source sends the map after the tracker gate',
        () {
      final kotlin = File(
        'android/app/src/wear/kotlin/dev/sasha/omnitrain/WearSensors.kt',
      ).readAsStringSync().replaceAll('\r\n', '\n');

      expect(kotlin, contains('"distance" to total,'));
      expect(kotlin, contains('"latitude" to fix.latitude,'));
      expect(kotlin, contains('"longitude" to fix.longitude,'));
      expect(kotlin, contains('"accuracy" to fix.accuracy.toDouble(),'));
      expect(kotlin, contains('"timeMillis" to fix.time,'));
      expect(kotlin, contains('main.post { locationSink?.success(event) }'));
      expect(kotlin, isNot(contains('main.post { locationSink?.success(total) }')));

      final totalAt = kotlin.indexOf('val total = tracker.accept(');
      final eventAt = kotlin.indexOf('val event = mapOf(');
      expect(totalAt, greaterThanOrEqualTo(0));
      expect(eventAt, greaterThan(totalAt));
      final gateAt = kotlin.indexOf(') ?: continue');
      expect(gateAt, greaterThan(totalAt));
      expect(gateAt, lessThan(eventAt));
    });
  });

  group('S-32605 the recorder feeds the route keeper', () {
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

      // The run first, so `start` measures distance from the beginning.
      session = await engine.createSession(
        modality: null,
        exercises: [
          _slot('sx-r', ['distance', 'time']),
          _slot('sx-a', ['reps', 'sets', 'load']),
        ],
      );
      recorder = WatchSensorRecorder(
        engine: engine,
        source: source,
        clock: clock.call,
      );
    });

    tearDown(() => source.close());

    WatchLocationFix fix(
      double metres,
      double dLat,
      int sec, {
      double acc = 5,
    }) => WatchLocationFix(
      distanceMeters: metres,
      latitude: 51.5 + dLat,
      longitude: -0.1,
      accuracyMeters: acc,
      at: session.startedAt.add(Duration(seconds: sec)),
    );

    /// Emits a fix and stamps the clock forward, so every recorded sample has
    /// its own `recordedAt` (the sample id is derived from it).
    Future<void> emit(WatchLocationFix f) async {
      clock.advance(const Duration(seconds: 1));
      await source.emitFix(f);
    }

    test('a moving run saves the route, taken once', () async {
      expect(session.startedAt, DateTime.utc(2026, 11, 24, 17));

      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(20.0, 0.00018, 15));
      await emit(fix(40.0, 0.00036, 25));
      await emit(fix(60.1, 0.00054, 35));
      await recorder.stop();

      final route = recorder.takeRoute();
      expect(route, hasLength(4));
      expect(route![0].latitude, 51.5);
      expect(route[1].latitude, 51.5 + 0.00018);
      expect(route[2].latitude, 51.5 + 0.00036);
      expect(route[3].latitude, 51.5 + 0.00054);
      expect(recorder.takeRoute(), isNull);
    });

    test('a standing workout saves no route', () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(5.0, 0.00004, 15));
      await emit(fix(9.0, 0.00008, 25));
      await recorder.stop();

      expect(recorder.takeRoute(), isNull);
    });

    test('a session that never measures distance touches no keeper', () async {
      // The wrist holds one session: a fresh engine so the lift-only session
      // is the one this recorder sees.
      final liftEngine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      final liftOnly = await liftEngine.createSession(
        modality: null,
        exercises: [
          _slot('sx-a', ['reps', 'sets', 'load']),
        ],
      );
      final liftRecorder = WatchSensorRecorder(
        engine: liftEngine,
        source: source,
        clock: clock.call,
      );

      await liftRecorder.start(liftOnly);
      expect(source.locationPermissionRequests, 0);
      expect(source.locationSubscriptions, 0);

      await liftRecorder.stop();
      expect(liftRecorder.takeRoute(), isNull);
      expect(source.locationSubscriptions, 0);
    });

    test('a coordinate-less fix records its distance and joins no route',
        () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(const WatchLocationFix(distanceMeters: 100));
      expect(engine.newestSensorSample(WatchSensorKind.gps)?.value, 100);
      await emit(fix(155.7, 0.0005, 15));
      expect(engine.newestSensorSample(WatchSensorKind.gps)?.value, 155.7);
      await recorder.stop();

      final route = recorder.takeRoute();
      expect(route, hasLength(2));
      expect(route![0].latitude, 51.5);
      expect(route[1].latitude, 51.5 + 0.0005);
    });

    test('takeRoute is null while the session is still measuring', () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(60.1, 0.00054, 35));

      expect(recorder.takeRoute(), isNull);
    });

    test('a new start clears the untaken route', () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(60.1, 0.00054, 35));
      await recorder.stop();

      await recorder.start(session);
      expect(recorder.takeRoute(), isNull);
    });

    test('a fix taken before the session started never enters the route',
        () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, -10)); // 10 s before startedAt
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(60.1, 0.00054, 15)); // 60 m in 10 s, 6 m/s
      await recorder.stop();

      final route = recorder.takeRoute();
      expect(route, hasLength(2));
      expect(route![0].at, session.startedAt.add(const Duration(seconds: 5)));
    });

    test('a fix worse than the accuracy gate never enters the route',
        () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(100.0, 0.0009, 15, acc: 60));
      await recorder.stop();

      expect(recorder.takeRoute(), isNull);
    });

    test('S-32702 routeFor answers while measuring, after stop, and is taken once',
        () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(30.0, 0.00027, 15));
      await emit(fix(60.0, 0.00054, 25));

      final peeked = recorder.routeFor(session.sessionId);
      expect(peeked, hasLength(3));
      expect(peeked![0].latitude, 51.5);

      await emit(fix(70.0, 0.00063, 35));
      expect(recorder.routeFor(session.sessionId), hasLength(4));

      await recorder.stop();
      expect(recorder.routeFor(session.sessionId), hasLength(4));

      final taken = recorder.takeRoute();
      expect(taken, hasLength(4));
      expect(recorder.routeFor(session.sessionId), isNull);
    });

    test('S-32702 routeFor is null for any other session id', () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(30.0, 0.00027, 15));
      await emit(fix(60.0, 0.00054, 25));

      expect(recorder.routeFor('another-session'), isNull);
    });

    test('S-32702 a standing run answers null through routeFor', () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(5.0, 0.00004, 15));
      await emit(fix(9.0, 0.00008, 25));
      expect(recorder.routeFor(session.sessionId), isNull);

      await recorder.stop();
      expect(recorder.routeFor(session.sessionId), isNull);
    });

    test('S-32702 a session that never measures answers null through routeFor',
        () async {
      final liftEngine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      final liftOnly = await liftEngine.createSession(
        modality: null,
        exercises: [
          _slot('sx-a', ['reps', 'sets', 'load']),
        ],
      );
      final liftRecorder = WatchSensorRecorder(
        engine: liftEngine,
        source: source,
        clock: clock.call,
      );

      await liftRecorder.start(liftOnly);
      expect(liftRecorder.routeFor(liftOnly.sessionId), isNull);

      await liftRecorder.stop();
      expect(liftRecorder.routeFor(liftOnly.sessionId), isNull);
    });

    test('S-32702 a new start forgets the old session id', () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(30.0, 0.00027, 15));
      await emit(fix(60.0, 0.00054, 25));
      await emit(fix(70.0, 0.00063, 35));
      await recorder.stop();
      expect(recorder.routeFor(session.sessionId), hasLength(4));

      await recorder.start(session);
      expect(recorder.routeFor(session.sessionId), isNull);
    });
  });
}
