// Steps on the Wear wrist, the Dart half (plan 340).
//
// Plan: `docs/plans/2026-11-27-340-wear-small-parity-items-plan/2026-11-27-340-wear-small-parity-items-plan.md`
//   S-34009 the steps chain and the timed entry's step total
//   S-34019 the recorder and the Wear source
//
// Mock-first. Plain `test()` only; no real clock thresholds: the fixture clock
// is advanced by hand.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/sensors/wear_sensor_source.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_sensor_summaries.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

class _Clock {
  _Clock(this.now);
  DateTime now;
  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

final DateTime _t0 = DateTime.utc(2026, 11, 29, 9);

DateTime _t(int seconds) => _t0.add(Duration(seconds: seconds));

WatchSensorSampleRecord _steps(
  double count,
  int seconds, {
  String session = 's',
  int sequence = 0,
}) => WatchSensorSampleRecord(
  recordId: 'steps-$session-$seconds-$sequence',
  sessionId: session,
  recordedAt: _t(seconds),
  kind: WatchSensorKind.steps,
  value: count,
  sequence: sequence,
);

WatchSensorSampleRecord _bpm(double beats, int seconds) =>
    WatchSensorSampleRecord(
      recordId: 'hr-$seconds-$beats',
      sessionId: 's',
      recordedAt: _t(seconds),
      kind: WatchSensorKind.heartRate,
      value: beats,
    );

Map<String, Object?> _slot(String id, List<String> capabilities) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': capabilities,
};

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

class _StepsSource implements WatchSensorSource, WatchStepsSource {
  WatchSensorPermission grant = WatchSensorPermission.granted;
  int permissionAsks = 0;
  final _counts = StreamController<double>.broadcast();

  bool get hasListener => _counts.hasListener;

  @override
  Future<WatchSensorPermission> stepsPermission() async {
    permissionAsks++;
    return grant;
  }

  @override
  Stream<double> steps() => _counts.stream;

  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Stream<double> heartRate() => const Stream.empty();

  @override
  Stream<WatchLocationFix> location() => const Stream.empty();

  Future<void> add(double count) async {
    _counts.add(count);
    await pumpEventQueue();
  }
}

class _PlainSource implements WatchSensorSource {
  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.unavailable;

  @override
  Stream<double> heartRate() => const Stream.empty();

  @override
  Stream<WatchLocationFix> location() => const Stream.empty();
}

class _Rig {
  _Rig({bool validate = true})
    : clock = _Clock(_t0),
      store = InMemoryWatchSessionStore() {
    engine = WatchSessionEngine(
      store,
      clock: clock.call,
      onEmit: emitted.add,
      validator: validate ? _validator() : null,
    );
  }

  final _Clock clock;
  final InMemoryWatchSessionStore store;
  final List<Map<String, Object?>> emitted = [];
  late final WatchSessionEngine engine;

  Future<WatchSessionRecord> start() => engine.createSession(
    modality: 'resistance_lifting',
    source: 'watch',
    exercises: [
      _slot('sx-a', ['reps', 'sets', 'load']),
    ],
  );

  Future<WatchLoggingState> surface(
    String modality,
    List<Map<String, Object?>> slots,
  ) async {
    await engine.createSession(modality: modality, exercises: slots);
    return WatchLoggingState(engine: engine, clock: clock.call);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('S-34009 the steps chain', () {
    int? total(
      List<WatchSensorSampleRecord> samples, {
      int from = 0,
      int to = 1000,
    }) => WatchSensorSummaries.steps(
      samples,
      _t0.add(Duration(seconds: from)),
      _t0.add(Duration(seconds: to)),
    );

    test('S-34009 steps sums a window from the cumulative counter', () {
      final samples = [_steps(100, 0), _steps(140, 10), _steps(190, 20)];

      // The chain starts at the last count before the window (100), then the
      // 40 and the 50 the two inside counts add.
      expect(total(samples, from: 5, to: 25), 90);
      // A window holding all three starts from base zero.
      expect(total(samples, from: 0, to: 25), 190);
    });

    test('S-34009 a smaller count is a restart', () {
      expect(
        total(
          [_steps(100, 0), _steps(140, 10), _steps(30, 20), _steps(70, 30)],
          from: 0,
          to: 30,
        ),
        210,
        reason: '100 + 40 + (the restarted 30) + 40',
      );
    });

    test('S-34009 a measured zero is zero and no sample is null', () {
      expect(total([_steps(0, 5)], from: 0, to: 10), 0);
      expect(total([_steps(0, 5)], from: 10, to: 20), isNull);
      expect(total([_bpm(120, 5)], from: 0, to: 10), isNull);
      expect(total([_steps(double.nan, 1), _steps(-5, 2), _steps(12, 3)]), 12);
      // A bad sample LAST does not telescope away: a negative one would count
      // as a restart (-5) and an infinite one would be infinite.
      expect(total([_steps(12, 1), _steps(-5, 2)]), 12);
      expect(total([_steps(12, 1), _steps(double.infinity, 2)]), 12);
    });

    test(
      'S-34009 a timed effort carries the step total of its own window',
      () async {
        final rig = _Rig();
        final surface = await rig.surface('cardio_endurance', [
          _slot('sx-run', ['time', 'distance']),
        ]);

        rig.clock.advance(const Duration(minutes: 4));
        await rig.engine.appendSensorSample(
          kind: WatchSensorKind.steps,
          value: 40,
          recordedAt: rig.clock.now,
        );
        rig.clock.advance(const Duration(minutes: 1));
        await surface.startWork(); // the window begins here
        rig.clock.advance(const Duration(seconds: 10));
        await rig.engine.appendSensorSample(
          kind: WatchSensorKind.steps,
          value: 100,
          recordedAt: rig.clock.now,
        );
        rig.clock.advance(const Duration(seconds: 40));
        await rig.engine.appendSensorSample(
          kind: WatchSensorKind.steps,
          value: 160,
          recordedAt: rig.clock.now,
        );
        rig.clock.advance(const Duration(minutes: 4, seconds: 10));
        final stored = await surface.log();

        expect(stored.kind, WatchObservationKind.timed);
        expect(stored.payload['steps'], 120);
        expect(stored.payload['steps'], isA<int>());

        final validator = _validator();
        for (final frame in rig.emitted) {
          if (frame['type'] != 'observations_up') continue;
          expect(
            validator.validateEnvelope(frame),
            isEmpty,
            reason: 'a wrist frame the schemas refused: ${frame['messageId']}',
          );
        }
      },
    );

    test('S-34009 no step sample inside the window sends no steps', () async {
      final outside = _Rig();
      final outsideSurface = await outside.surface('cardio_endurance', [
        _slot('sx-run', ['time', 'distance']),
      ]);
      await outside.engine.appendSensorSample(
        kind: WatchSensorKind.steps,
        value: 40,
        recordedAt: _t0.add(const Duration(minutes: 1)),
      );
      await outside.engine.appendSensorSample(
        kind: WatchSensorKind.steps,
        value: 90,
        recordedAt: _t0.add(const Duration(minutes: 15)),
      );
      outside.clock.advance(const Duration(minutes: 5));
      await outsideSurface.startWork();
      outside.clock.advance(const Duration(minutes: 5));
      final loggedOutside = await outsideSurface.log();
      expect(loggedOutside.payload.containsKey('steps'), isFalse);

      final none = _Rig();
      final noneSurface = await none.surface('cardio_endurance', [
        _slot('sx-run', ['time', 'distance']),
      ]);
      none.clock.advance(const Duration(minutes: 5));
      await noneSurface.startWork();
      none.clock.advance(const Duration(minutes: 5));
      final loggedNone = await noneSurface.log();
      expect(loggedNone.payload.containsKey('steps'), isFalse);

      final zero = _Rig();
      final zeroSurface = await zero.surface('cardio_endurance', [
        _slot('sx-run', ['time', 'distance']),
      ]);
      zero.clock.advance(const Duration(minutes: 5));
      await zeroSurface.startWork();
      zero.clock.advance(const Duration(minutes: 1));
      await zero.engine.appendSensorSample(
        kind: WatchSensorKind.steps,
        value: 0,
        recordedAt: zero.clock.now,
      );
      zero.clock.advance(const Duration(minutes: 4));
      final loggedZero = await zeroSurface.log();
      expect(loggedZero.payload['steps'], 0);
    });

    test('S-34009 only a timed entry carries steps', () async {
      final stepsAt = List.generate(
        3,
        (minute) => _t0.add(Duration(minutes: minute + 1)),
      );

      // A set: no window of its own.
      final setRig = _Rig();
      final setSurface = await setRig.surface('resistance_lifting', [
        _slot('sx-bench', ['reps', 'sets', 'load']),
      ]);
      for (final at in stepsAt) {
        await setRig.engine.appendSensorSample(
          kind: WatchSensorKind.steps,
          value: 100,
          recordedAt: at,
        );
      }
      setRig.clock.advance(const Duration(minutes: 5));
      final loggedSet = await setSurface.log();
      expect(loggedSet.kind, WatchObservationKind.set);
      expect(loggedSet.payload.containsKey('steps'), isFalse);

      // A hold: a window, but the wire takes `steps` for a timed entry only.
      final holdRig = _Rig();
      final holdSurface = await holdRig.surface('isometric_stretching', [
        _slot('sx-plank', ['hold', 'time']),
      ]);
      for (final at in stepsAt) {
        await holdRig.engine.appendSensorSample(
          kind: WatchSensorKind.steps,
          value: 100,
          recordedAt: at,
        );
      }
      holdRig.clock.advance(const Duration(minutes: 5));
      await holdSurface.startWork();
      holdRig.clock.advance(const Duration(minutes: 1));
      final loggedHold = await holdSurface.log();
      expect(loggedHold.kind, WatchObservationKind.hold);
      expect(loggedHold.payload.containsKey('steps'), isFalse);

      // A round: the same, over its countdown window.
      final roundRig = _Rig();
      final roundSurface = await roundRig.surface('sports', [
        _slot('sx-period', ['time', 'rounds']),
      ]);
      for (final at in stepsAt) {
        await roundRig.engine.appendSensorSample(
          kind: WatchSensorKind.steps,
          value: 100,
          recordedAt: at,
        );
      }
      await roundRig.engine.startTimer(
        WatchTimerKind.round,
        plannedDurationMs: 60000,
      );
      roundRig.clock.advance(const Duration(minutes: 1));
      final loggedRound = await roundSurface.log();
      expect(loggedRound.kind, WatchObservationKind.round);
      expect(loggedRound.payload.containsKey('steps'), isFalse);
    });
  });

  group('S-34019 the recorder and the Wear source', () {
    test(
      'S-34019 the recorder stores each count and stops listening at stop',
      () async {
        final rig = _Rig();
        final session = await rig.start();
        final source = _StepsSource();
        final recorder = WatchSensorRecorder(
          engine: rig.engine,
          source: source,
          clock: rig.clock.call,
        );

        await recorder.start(session);
        expect(source.hasListener, isTrue);
        await source.add(12);
        rig.clock.advance(const Duration(seconds: 3));
        await source.add(30);

        List<double> stored() => [
          for (final sample in rig.engine.sensorSamples)
            if (sample.kind == WatchSensorKind.steps) sample.value,
        ];
        expect(stored(), [12.0, 30.0]);
        expect(
          stored().first,
          isNot(stored().last),
          reason: 'the rows are stamped with their own instants',
        );

        await recorder.stop();
        expect(source.hasListener, isFalse);
        rig.clock.advance(const Duration(seconds: 3));
        await source.add(45);
        expect(stored(), [12.0, 30.0]);
      },
    );

    test('S-34019 a refused or absent steps source records none', () async {
      for (final grant in [
        WatchSensorPermission.denied,
        WatchSensorPermission.unavailable,
      ]) {
        final rig = _Rig();
        final session = await rig.start();
        final source = _StepsSource()..grant = grant;
        final recorder = WatchSensorRecorder(
          engine: rig.engine,
          source: source,
          clock: rig.clock.call,
        );

        await recorder.start(session);
        await source.add(9);

        expect(source.permissionAsks, 1);
        expect(rig.engine.sensorSamples, isEmpty);
        expect(source.hasListener, isFalse);
        await recorder.stop();
      }

      final rig = _Rig();
      final session = await rig.start();
      final recorder = WatchSensorRecorder(
        engine: rig.engine,
        source: _PlainSource(),
        clock: rig.clock.call,
      );

      await recorder.start(session);

      expect(rig.engine.sensorSamples, isEmpty);
      await recorder.stop();
    });

    test(
      'S-34019 the Wear source asks for steps through the activity permission and remembers one refusal',
      () async {
        const sensors = MethodChannel('omnitrain/wear_sensors/methods');
        final asked = <String>[];
        var answer = 'granted';
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(sensors, (call) async {
              asked.add(call.method);
              return answer;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(sensors, null),
        );

        for (final entry in {
          'granted': WatchSensorPermission.granted,
          'denied': WatchSensorPermission.denied,
          'unavailable': WatchSensorPermission.unavailable,
        }.entries) {
          answer = entry.key;
          expect(
            await WearSensorSource().stepsPermission(),
            entry.value,
            reason: 'the native answer "${entry.key}" maps to ${entry.value}',
          );
        }
        expect(asked, everyElement('activeEnergyPermission'));

        asked.clear();
        answer = 'denied';
        final source = WearSensorSource();
        expect(await source.stepsPermission(), WatchSensorPermission.denied);
        expect(
          await source.activeEnergyPermission(),
          WatchSensorPermission.denied,
        );
        expect(asked, [
          'activeEnergyPermission',
        ], reason: 'a refusal is asked once per source');

        answer = 'granted';
        expect(
          await WearSensorSource().stepsPermission(),
          WatchSensorPermission.granted,
          reason: 'a new source asks again',
        );
        expect(asked, hasLength(2));
      },
    );

    test(
      'S-34019 the Wear source streams the numbers of its steps channel',
      () async {
        const steps = EventChannel('test/steps');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockStreamHandler(
              steps,
              MockStreamHandler.inline(
                onListen: (arguments, events) {
                  events
                    ..success(12)
                    ..success(30.5)
                    ..success('x')
                    ..endOfStream();
                },
              ),
            );
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockStreamHandler(steps, null),
        );
        final source = WearSensorSource(stepsEvents: steps);

        // `_numbers` drops anything that is not a number, so the string never
        // reaches the listener.
        expect(await source.steps().toList(), [12.0, 30.5]);
        expect(WearSensorSource.stepsName, 'omnitrain/wear_sensors/steps');
      },
    );
  });
}
