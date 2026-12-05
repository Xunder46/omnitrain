// The wrist engine puts the route on the session end, and the shell wires the
// recorder in as the route source (plan 327).
//
// Plan: `docs/plans/2026-11-26-327-wear-route-wire-plan/2026-11-26-327-wear-route-wire-plan.md`
//   S-32701 the engine asks the route source for a completed session's end
//   S-32705 the recorder and the engine wired the way `wear_main.dart` wires
//           them: a moving run's route rides the end in both stop orders, a
//           standing run sends none, and the shell's wiring is as stated
//
// Mock-first. Plain `test()` for the state layer; no `testWidgets`, no real
// `Future.delayed`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/sensors/watch_route_keeper.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

class _Clock {
  _Clock(this.now);
  DateTime now;
  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

final DateTime _t0 = DateTime.utc(2026, 11, 25, 10);

SyncProtocolValidator _validator() {
  final root = Directory(
    '${Directory.current.path}/watch/sync_protocol/schemas',
  );
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'):
            jsonDecode(file.readAsStringSync()),
  });
}

WatchRoutePoint pt(int sec, double lat, double lon) => WatchRoutePoint(
  latitude: lat,
  longitude: lon,
  accuracyMeters: 5,
  at: _t0.add(Duration(seconds: sec)),
);

final List<Map<String, Object?>> _expectedWire = [
  {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
  {'tMs': 15000, 'lat': 51.50018, 'lon': -0.1},
  {'tMs': 25000, 'lat': 51.50036, 'lon': -0.09965},
];

Map<String, Object?> _slot(String id, [List<String>? capabilities]) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': capabilities ?? ['reps', 'sets', 'load'],
};

class _Rig {
  _Rig()
    : clock = _Clock(_t0),
      store = InMemoryWatchSessionStore() {
    engine = WatchSessionEngine(
      store,
      clock: clock.call,
      onEmit: emitted.add,
      validator: _validator(),
    );
  }

  final _Clock clock;
  final InMemoryWatchSessionStore store;
  final List<Map<String, Object?>> emitted = [];
  late final WatchSessionEngine engine;

  Future<WatchSessionRecord> start({String source = 'watch'}) =>
      engine.createSession(
        modality: 'resistance_lifting',
        source: source,
        exercises: [_slot('slotA'), _slot('slotB')],
      );

  /// A session whose first exercise measures distance, so the recorder's GPS
  /// policy opens the route keeper for it.
  Future<WatchSessionRecord> startDistance() => engine.createSession(
    modality: 'resistance_lifting',
    exercises: [
      _slot('sx-r', ['distance', 'time']),
      _slot('sx-a', ['reps', 'sets', 'load']),
    ],
  );

  Map<String, Object?>? sessionEnd(String sessionId) {
    for (final frame in engine.pendingObservations()) {
      for (final event in (frame['payload']! as Map)['events'] as List) {
        final map = (event as Map).cast<String, Object?>();
        if (map['kind'] == WatchObservationKind.sessionEnd) return map;
      }
    }
    return null;
  }
}

/// The sensor hardware, with the permissions granted by default and streams the
/// test drives by hand (copied from `test/wear_route_recording_test.dart`).
class _FakeSensorSource implements WatchSensorSource {
  final _beats = StreamController<double>.broadcast();
  final _fixes = StreamController<WatchLocationFix>.broadcast();

  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.granted;

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.granted;

  @override
  Stream<double> heartRate() => _beats.stream;

  @override
  Stream<WatchLocationFix> location() => _fixes.stream;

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
  group('S-32701 the engine asks the route source for a completed end', () {
    test('a completed own session carries the route, validator accepted',
        () async {
      final rig = _Rig();
      await rig.start();
      rig.engine.routeSource = (id) => [
        pt(5, 51.5, -0.1),
        pt(15, 51.50018, -0.1),
        pt(25, 51.500360123456, -0.099649876),
      ];
      rig.clock.advance(const Duration(minutes: 30));
      await rig.engine.finishSession();

      final end = rig.sessionEnd(rig.engine.session!.sessionId);
      expect(end, isNotNull);
      expect(end!['route'], _expectedWire);
    });

    test('an abandoned session carries no route key', () async {
      final rig = _Rig();
      await rig.start();
      rig.engine.routeSource = (id) => [
        pt(5, 51.5, -0.1),
        pt(15, 51.50018, -0.1),
        pt(25, 51.50036, -0.1),
      ];
      rig.clock.advance(const Duration(minutes: 30));
      await rig.engine.abandonSession();

      final end = rig.sessionEnd(rig.engine.session!.sessionId);
      expect(end, isNotNull);
      expect(end!.containsKey('route'), isFalse);
    });

    test('a routeSource never set sends no route', () async {
      final rig = _Rig();
      await rig.start();
      rig.clock.advance(const Duration(minutes: 30));
      await rig.engine.finishSession();

      final end = rig.sessionEnd(rig.engine.session!.sessionId);
      expect(end, isNotNull);
      expect(end!.containsKey('route'), isFalse);
    });

    test('a routeSource returning null sends no route', () async {
      final rig = _Rig();
      await rig.start();
      rig.engine.routeSource = (id) => null;
      rig.clock.advance(const Duration(minutes: 30));
      await rig.engine.finishSession();

      final end = rig.sessionEnd(rig.engine.session!.sessionId);
      expect(end, isNotNull);
      expect(end!.containsKey('route'), isFalse);
    });

    test('a followed completed session carries its route and followed: true',
        () async {
      final rig = _Rig();
      await rig.start(source: 'phone');
      rig.engine.routeSource = (id) => [
        pt(5, 51.5, -0.1),
        pt(15, 51.50018, -0.1),
        pt(25, 51.50036, -0.1),
      ];
      rig.clock.advance(const Duration(minutes: 30));
      await rig.engine.finishSession();

      final end = rig.sessionEnd(rig.engine.session!.sessionId);
      expect(end, isNotNull);
      expect(end!['followed'], true);
      expect(end['route'], [
        {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
        {'tMs': 15000, 'lat': 51.50018, 'lon': -0.1},
        {'tMs': 25000, 'lat': 51.50036, 'lon': -0.1},
      ]);
    });

    test('a point before the start is dropped, a short or empty route none',
        () async {
      final early = _Rig();
      await early.start();
      early.engine.routeSource = (id) => [
        pt(-5, 51.4, -0.1),
        pt(5, 51.5, -0.1),
        pt(15, 51.50018, -0.1),
        pt(25, 51.500360123456, -0.099649876),
      ];
      early.clock.advance(const Duration(minutes: 30));
      await early.engine.finishSession();
      expect(
        early.sessionEnd(early.engine.session!.sessionId)!['route'],
        _expectedWire,
      );

      final single = _Rig();
      await single.start();
      single.engine.routeSource = (id) => [pt(5, 51.5, -0.1)];
      single.clock.advance(const Duration(minutes: 30));
      await single.engine.finishSession();
      expect(
        single.sessionEnd(single.engine.session!.sessionId)!.containsKey(
          'route',
        ),
        isFalse,
      );

      final empty = _Rig();
      await empty.start();
      empty.engine.routeSource = (id) => [];
      empty.clock.advance(const Duration(minutes: 30));
      await empty.engine.finishSession();
      expect(
        empty.sessionEnd(empty.engine.session!.sessionId)!.containsKey('route'),
        isFalse,
      );
    });

    test('the source is asked with the ended session\'s id', () async {
      final rig = _Rig();
      await rig.start();
      final asked = <String>[];
      rig.engine.routeSource = (id) {
        asked.add(id);
        return [
          pt(5, 51.5, -0.1),
          pt(15, 51.50018, -0.1),
          pt(25, 51.50036, -0.1),
        ];
      };
      final sessionId = rig.engine.session!.sessionId;
      rig.clock.advance(const Duration(minutes: 30));
      await rig.engine.finishSession();

      expect(asked, [sessionId]);
    });
  });

  group('S-32705 the recorder and the engine wired as wear_main wires them',
      () {
    late _Rig rig;
    late _FakeSensorSource source;
    late WatchSessionRecord session;
    late WatchSensorRecorder recorder;
    late List<WatchRoutePoint>? Function(String) recorderRouteFor;

    setUp(() async {
      rig = _Rig();
      source = _FakeSensorSource();
      session = await rig.startDistance();
      recorder = WatchSensorRecorder(
        engine: rig.engine,
        source: source,
        clock: rig.clock.call,
      );
      rig.engine.routeSource = recorder.routeFor;
      recorderRouteFor = recorder.routeFor;
    });

    tearDown(() => source.close());

    WatchLocationFix fix(double dLat, double metres, int sec) =>
        WatchLocationFix(
          distanceMeters: metres,
          latitude: 51.5 + dLat,
          longitude: -0.1,
          accuracyMeters: 5,
          at: session.startedAt.add(Duration(seconds: sec)),
        );

    /// Emits a fix and stamps the clock forward, so every recorded sample has
    /// its own `recordedAt` (the sample id is derived from it).
    Future<void> emit(WatchLocationFix f) async {
      rig.clock.advance(const Duration(seconds: 1));
      await source.emitFix(f);
    }

    test('the end carries the route while the sensors are still running',
        () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(0.00027, 30.0, 15));
      await emit(fix(0.00054, 60.0, 25));
      await rig.engine.finishSession();

      expect(recorderRouteFor(session.sessionId), hasLength(3));
      final end = rig.sessionEnd(session.sessionId);
      expect(end, isNotNull);
      expect(end!['route'], [
        {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
        {'tMs': 15000, 'lat': 51.50027, 'lon': -0.1},
        {'tMs': 25000, 'lat': 51.50054, 'lon': -0.1},
      ]);
    });

    test('the route survives the sensors being stopped first', () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(0.00027, 30.0, 15));
      await emit(fix(0.00054, 60.0, 25));
      await recorder.stop();
      await rig.engine.finishSession();

      final end = rig.sessionEnd(session.sessionId);
      expect(end, isNotNull);
      expect(end!['route'], [
        {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
        {'tMs': 15000, 'lat': 51.50027, 'lon': -0.1},
        {'tMs': 25000, 'lat': 51.50054, 'lon': -0.1},
      ]);
    });

    test('a standing run sends no route', () async {
      await recorder.start(session);
      await emit(fix(0.0, 0.0, 5));
      await emit(fix(0.00004, 5.0, 15));
      await emit(fix(0.00008, 9.0, 25));
      await rig.engine.finishSession();

      final end = rig.sessionEnd(session.sessionId);
      expect(end, isNotNull);
      expect(end!.containsKey('route'), isFalse);
    });

    test('wear_main.dart builds the recorder as a variable and wires it',
        () {
      final text = File(
        'lib/watch/wear_main.dart',
      ).readAsStringSync().replaceAll('\r\n', '\n');

      expect(
        text,
        contains(
          'final recorder = WatchSensorRecorder(engine: engine, source: sensorSource);',
        ),
      );
      expect(text, contains('engine.routeSource = recorder.routeFor;'));
      expect(text, contains('recorder: recorder,'));
      expect(
        text,
        isNot(
          contains('recorder: WatchSensorRecorder(engine: engine, source: sensorSource),'),
        ),
      );
      expect(
        text.indexOf('engine.routeSource = recorder.routeFor;'),
        lessThan(text.indexOf('final sensors = WatchSessionSensors(')),
      );
    });
  });
}
