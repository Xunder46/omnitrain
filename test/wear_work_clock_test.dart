// The Wear wrist's work clock (plan 330a): timed, held and round efforts run
// against a stored clock, and one button reads Start and then Log. A Dart twin
// of Apple's `WatchTimedWorkTests` (`watch/watchos/Tests/WatchSessionEngineTests`).
//
// Plan: `docs/plans/2026-11-27-330-wear-work-clock-plan/2026-11-27-330-wear-work-clock-plan.md`.
//   S-33001 timed work is the window from Start to Log          (S-1300)
//   S-33002 Log before Start stores nothing                     (S-1301)
//   S-33003 a hold keeps its extra load                         (S-1302A, S-062)
//   S-33004 a period counts down and Log is not a round button  (S-1303, S-1304)
//   S-33005 Start ends a rest; every effort starts a rest       (S-1305, S-3502-3505)
//   S-33006 the clock is the stored timers                      (S-1306, S-1312)
//   S-33007 a phone clock belongs to its slot                   (S-6004)
//   S-33008 a phone clear offers Start again                    (S-6331)
//   S-33009 the rows per kind and the window distance           (S-3403-3408)
//   S-33010 the period's length                                 (S-3405, S-3407)
//   S-33011 Start names its slot on the wire                    (S-6002)
//   S-33012 the old paths are gone (source guards)
//   S-33013 an expired period is announced once                 (haptics)
//
// Skipped Apple arms, with the reason: the focus-ahead-of-engine Start guard (the
// Dart pager has no focus, plan 330 D-33008) and the announce-once-across-rebuilt-
// models arm (the Dart haptic poll is owned by one screen state).
//
// Plain `test()`: the engine runs over an in-memory store and an injected clock.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';

class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

Map<String, Object?> _slot(
  String id,
  List<String> capabilities, {
  Map<String, Object?> extra = const {},
}) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': capabilities,
  ...extra,
};

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

SyncProtocolValidator _validator() {
  final root = Directory('${Directory.current.path}/watch/sync_protocol/schemas');
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'):
            jsonDecode(file.readAsStringSync()),
  });
}

/// The sensor hardware: location granted, both streams empty (the measured
/// distance is seeded by hand with `engine.appendSensorSample`).
class _FakeSensorSource implements WatchSensorSource {
  @override
  Future<WatchSensorPermission> heartRatePermission() async =>
      WatchSensorPermission.granted;

  @override
  Future<WatchSensorPermission> locationPermission() async =>
      WatchSensorPermission.granted;

  @override
  Stream<double> heartRate() => const Stream<double>.empty();

  @override
  Stream<WatchLocationFix> location() => const Stream<WatchLocationFix>.empty();
}

final DateTime _t0 = DateTime.utc(2026, 11, 27, 10);

class _Rig {
  _Rig._(this.engine, this.clock, this.emitted, this.session);

  final WatchSessionEngine engine;
  final _Clock clock;
  final List<Map<String, Object?>> emitted;
  final WatchSessionRecord session;

  static Future<_Rig> create({
    String? modality,
    required List<Map<String, Object?>> slots,
  }) async {
    final clock = _Clock(_t0);
    final emitted = <Map<String, Object?>>[];
    final engine = WatchSessionEngine(
      InMemoryWatchSessionStore(),
      clock: clock.call,
      onEmit: emitted.add,
    );
    final session = await engine.createSession(
      modality: modality,
      exercises: slots,
    );
    return _Rig._(engine, clock, emitted, session);
  }

  WatchLoggingState surface({int? roundPresetMs, WatchSensorRecorder? sensors}) =>
      WatchLoggingState(
        engine: engine,
        clock: clock.call,
        roundPresetMs: roundPresetMs,
        sensors: sensors,
      );

  /// The events the surface logged, in order, with the schema's verdict.
  List<Map<String, Object?>> logged() {
    final validator = _validator();
    final events = <Map<String, Object?>>[];
    for (final envelope in emitted) {
      if (envelope['type'] != 'observations_up') continue;
      expect(
        validator.validateEnvelope(envelope),
        isEmpty,
        reason: 'the logged event validates against the shared schemas',
      );
      for (final event in _asObject(envelope['payload'])['events']! as List) {
        events.add(_asObject(event));
      }
    }
    return events;
  }

  Map<String, Object?> phoneTimers(
    String messageId,
    Map<String, Object?> timers,
  ) => {
    'protocolVersion': SyncProtocolValidator.protocolVersion,
    'messageId': messageId,
    'sessionId': session.sessionId,
    'type': 'timer_state',
    'origin': 'phone',
    'sentAt': utcIso(clock.now),
    'payload': {'timers': timers},
  };

  Map<String, Object?> phoneTimer(
    String kind, {
    String? slotId,
    int? plannedDurationMs,
  }) => {
    'kind': kind,
    'state': 'running',
    'startedAt': utcIso(clock.now),
    'accumulatedPauseMs': 0,
    'sessionExerciseId': ?slotId,
    'plannedDurationMs': ?plannedDurationMs,
  };
}

DateTime _at(Map<String, Object?> event, String key) =>
    DateTime.parse(event[key]! as String).toUtc();

void main() {
  group('S-33001 timed work is the window from Start to Log', () {
    test('S-33001 testS1300: Start 10:00:00, Log 10:12:34', () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();

      expect(surface.isTimedWork, isTrue);
      expect(surface.primaryTitle, 'Start');
      expect(surface.workReadout, '0:00');

      await surface.startWork();
      expect(surface.isWorkRunning, isTrue);
      expect(surface.primaryTitle, 'Log');

      rig.clock.advance(const Duration(minutes: 12, seconds: 34));
      await surface.log();

      final event = rig.logged().single;
      expect(event['kind'], 'timed');
      expect(_at(event, 'startedAt'), DateTime.utc(2026, 11, 27, 10, 0, 0));
      expect(_at(event, 'endedAt'), DateTime.utc(2026, 11, 27, 10, 12, 34));
      expect(event.containsKey('distanceMeters'), isFalse);
      final timer = rig.engine.timerFor(WatchTimerKind.elapsed)!;
      expect(timer.state, WatchTimerState.stopped);
      expect(timer.stoppedAt, DateTime.utc(2026, 11, 27, 10, 12, 34));
    });
  });

  group('S-33002 Log before Start stores nothing', () {
    for (final (modality, caps) in const [
      ('cardio_endurance', ['time', 'distance']),
      ('isometric_stretching', ['hold', 'time']),
      ('sports', ['rounds']),
    ]) {
      test('S-33002 testS1301: $modality', () async {
        final rig = await _Rig.create(
          modality: modality,
          slots: [_slot('sx-a', caps)],
        );
        final surface = rig.surface();

        await expectLater(surface.log(), throwsStateError);

        expect(rig.engine.entries, isEmpty);
        expect(rig.emitted.where((e) => e['type'] == 'observations_up'), isEmpty);
      });
    }
  });

  group('S-33003 a hold keeps its extra load', () {
    test('S-33003 testS1302A: -4 detents, Start, Log', () async {
      final rig = await _Rig.create(
        modality: 'isometric_stretching',
        slots: [_slot('sx-plank', ['hold', 'time'])],
      );
      final surface = rig.surface();

      expect([for (final f in surface.fields) f.metricKey], ['extra-weight']);
      surface.adjust(WatchMetricKey.extraWeight, -4);
      expect(surface.fields.single.value, -10);

      await surface.startWork();
      expect([for (final f in surface.fields) f.metricKey], ['extra-weight']);
      rig.clock.advance(const Duration(seconds: 45));
      await surface.log();

      final event = rig.logged().single;
      expect(event['kind'], 'hold');
      expect(event['extraLoadKg'], -10);
      expect(event.containsKey('loadKg'), isFalse);
      expect(_at(event, 'startedAt'), _t0);
      expect(_at(event, 'endedAt'), _t0.add(const Duration(seconds: 45)));
      expect(
        rig.engine.timerFor(WatchTimerKind.hold)!.state,
        WatchTimerState.stopped,
      );
    });
  });

  group('S-33004 a period counts down and Log is not a round button', () {
    test('S-33004 testS1303: preset 3:00, early log, no next countdown', () async {
      final rig = await _Rig.create(
        modality: 'sports',
        slots: [_slot('sx-spar', ['rounds'])],
      );
      final surface = rig.surface();

      expect(surface.workReadout, '3:00');
      expect(surface.primaryTitle, 'Start');
      expect([for (final f in surface.fields) f.metricKey], ['round-duration']);

      await surface.startWork();
      expect(rig.engine.timerFor(WatchTimerKind.round)!.plannedDurationMs, 180000);
      expect(surface.fields, isEmpty, reason: 'no length row once it runs');

      rig.clock.advance(const Duration(seconds: 45));
      expect(surface.workReadout, '2:15');
      await surface.log();

      final event = rig.logged().single;
      expect(event['kind'], 'round');
      expect(event['roundNumber'], 1);
      expect(_at(event, 'startedAt'), _t0);
      expect(_at(event, 'endedAt'), _t0.add(const Duration(seconds: 45)));
      expect(surface.primaryTitle, 'Start', reason: 'the next period needs Start');
      expect(surface.isWorkRunning, isFalse);
      expect(
        rig.engine.timerFor(WatchTimerKind.round)!.state,
        WatchTimerState.stopped,
        reason: 'no countdown starts by itself',
      );
    });

    test('S-33004 testS1304: a late log ends where the countdown did', () async {
      final rig = await _Rig.create(
        modality: 'sports',
        slots: [_slot('sx-spar', ['rounds'])],
      );
      final surface = rig.surface();
      await surface.startWork();
      rig.clock.advance(const Duration(seconds: 10));
      await surface.log();

      // The second period: Start again, then look away for 200 s.
      await surface.startWork();
      final secondStart = rig.clock.now;
      rig.clock.advance(const Duration(seconds: 200));
      expect(surface.workReadout, '0:00');
      await surface.log();

      final event = rig.logged().last;
      expect(event['roundNumber'], 2);
      expect(_at(event, 'startedAt'), secondStart);
      expect(
        _at(event, 'endedAt'),
        secondStart.add(const Duration(seconds: 180)),
        reason: 'a period that ran past zero ends at zero',
      );
    });

    for (final (modality, line) in const [
      ('sports', 'Period 2'),
      ('cardio_endurance', 'Interval 2'),
      ('resistance_lifting', 'Round 2'),
      (null, 'Round 2'),
    ]) {
      test('S-33004 testS1303: the period line in ${modality ?? 'free training'}',
          () async {
        final rig = await _Rig.create(
          modality: modality,
          slots: [_slot('sx-r', ['rounds'])],
        );
        final surface = rig.surface();
        expect(surface.periodLine, line.replaceAll('2', '1'));

        await surface.startWork();
        rig.clock.advance(const Duration(seconds: 5));
        await surface.log();

        expect(surface.periodLine, line);
      });
    }
  });

  group('S-33005 Start ends a rest; every effort starts a rest', () {
    test('S-33005 testS1305: Start ends the rest at its own instant', () async {
      final rig = await _Rig.create(
        slots: [
          _slot('sx-bench', ['reps', 'sets', 'load']),
          _slot('sx-run', ['time', 'distance']),
        ],
      );
      final surface = rig.surface();

      await surface.log();
      expect(surface.isResting, isTrue);

      await rig.engine.selectExercise('sx-run');
      rig.clock.advance(const Duration(seconds: 20));
      final startInstant = rig.clock.now;
      await surface.startWork();

      final rest = rig.engine.timerFor(WatchTimerKind.rest)!;
      expect(rest.state, WatchTimerState.stopped);
      expect(rest.stoppedAt, startInstant);
      expect(surface.isResting, isFalse);
      expect(surface.isWorkRunning, isTrue);
    });

    for (final (name, caps) in const [
      ('a timed entry', ['time', 'distance']),
      ('a hold', ['hold', 'time']),
      ('a period', ['rounds']),
      ('a set', ['reps', 'sets', 'load']),
    ]) {
      test('S-33005 testS3502/3503: $name starts a count-up rest', () async {
        final rig = await _Rig.create(slots: [_slot('sx-a', caps)]);
        final surface = rig.surface();

        await surface.startWork();
        rig.clock.advance(const Duration(seconds: 30));
        await surface.log();

        final rest = rig.engine.timerFor(WatchTimerKind.rest)!;
        expect(rest.state, WatchTimerState.running);
        expect(rest.plannedDurationMs, isNull, reason: 'a rest has no length');
        expect(surface.isResting, isTrue);
      });
    }

    test('S-33005 testS3504: the next Start ends the rest it walks into', () async {
      final rig = await _Rig.create(
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();
      await surface.startWork();
      rig.clock.advance(const Duration(seconds: 60));
      await surface.log();
      rig.clock.advance(const Duration(seconds: 25));
      final secondStart = rig.clock.now;

      await surface.startWork();

      expect(rig.engine.timerFor(WatchTimerKind.rest)!.stoppedAt, secondStart);
      expect(surface.isWorkRunning, isTrue);
    });
  });

  group('S-33006 the clock is the stored timers', () {
    test('S-33006 testS1306 / testS1312: a rebuilt state reads the same clock',
        () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      await rig.surface().startWork();
      rig.clock.advance(const Duration(minutes: 3));

      final rebuilt = rig.surface();

      expect(rebuilt.isWorkRunning, isTrue);
      expect(rebuilt.primaryTitle, 'Log');
      expect(rebuilt.workElapsedSeconds(), 180);
      expect(rebuilt.workReadout, '3:00');
    });
  });

  group('S-33006 Start is a no-op when it has nothing to do', () {
    test('S-33006 a second Start while the clock runs changes nothing', () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();
      await surface.startWork();
      rig.clock.advance(const Duration(seconds: 30));

      await surface.startWork();

      expect(rig.engine.timerFor(WatchTimerKind.elapsed)!.startedAt, _t0);
      expect(surface.workElapsedSeconds(), 30);
    });

    test('S-33006 a set has no clock: Log, no readout, Start does nothing', () async {
      final rig = await _Rig.create(
        slots: [_slot('sx-bench', ['reps', 'sets', 'load'])],
      );
      final surface = rig.surface();

      expect(surface.isTimedWork, isFalse);
      expect(surface.primaryTitle, 'Log');
      expect(surface.workReadout, isNull);
      expect(surface.workRemainingSeconds(), isNull);

      await surface.startWork();

      expect(rig.engine.timerFor(WatchTimerKind.elapsed), isNull);
      expect(rig.engine.timerFor(WatchTimerKind.hold), isNull);
      expect(rig.engine.timerFor(WatchTimerKind.round), isNull);
      expect(rig.emitted.where((e) => e['type'] == 'timer_state'), isEmpty);
    });
  });

  group('S-33007 a phone clock belongs to its slot', () {
    test('S-33007 testS6004A: another slot\'s phone clock is not this one',
        () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [
          _slot('sx-run', ['time', 'distance']),
          _slot('sx-other', ['time', 'distance']),
        ],
      );
      final surface = rig.surface();

      await rig.engine.applyMessage(
        rig.phoneTimers('m-other', {
          WatchTimerKind.elapsed: rig.phoneTimer(
            WatchTimerKind.elapsed,
            slotId: 'sx-other',
          ),
        }),
      );

      expect(surface.isWorkRunning, isFalse);
      expect(surface.primaryTitle, 'Start');
    });

    test('S-33007 testS6004A: a phone clock for this slot is the clock',
        () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();

      await rig.engine.applyMessage(
        rig.phoneTimers('m-this', {
          WatchTimerKind.elapsed: rig.phoneTimer(
            WatchTimerKind.elapsed,
            slotId: 'sx-run',
          ),
        }),
      );

      expect(surface.isWorkRunning, isTrue);
      expect(surface.primaryTitle, 'Log');
    });

    test('S-33007 testS6004A: a phone clock with no slot shows for the current slot',
        () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();

      await rig.engine.applyMessage(
        rig.phoneTimers('m-none', {
          WatchTimerKind.elapsed: rig.phoneTimer(WatchTimerKind.elapsed),
        }),
      );

      expect(surface.isWorkRunning, isTrue);
    });

    test('S-33007 testS6004A: a clock the wrist started survives a jump',
        () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [
          _slot('sx-run', ['time', 'distance']),
          _slot('sx-other', ['time', 'distance']),
        ],
      );
      final surface = rig.surface();
      await surface.startWork();

      await rig.engine.selectExercise('sx-other');

      expect(surface.isWorkRunning, isTrue);
      expect(surface.primaryTitle, 'Log');
    });
  });

  group('S-33008 a phone clear offers Start again', () {
    test('S-33008 testS6331A: the phone clears its own clock', () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();
      await rig.engine.applyMessage(
        rig.phoneTimers('m-start', {
          WatchTimerKind.elapsed: rig.phoneTimer(
            WatchTimerKind.elapsed,
            slotId: 'sx-run',
          ),
        }),
      );
      expect(surface.isWorkRunning, isTrue);

      rig.clock.advance(const Duration(seconds: 30));
      final clearedAt = rig.clock.now;
      await rig.engine.applyMessage(
        rig.phoneTimers('m-clear', {WatchTimerKind.elapsed: null}),
      );

      expect(surface.isWorkRunning, isFalse);
      expect(surface.primaryTitle, 'Start');
      final timer = rig.engine.timerFor(WatchTimerKind.elapsed)!;
      expect(timer.state, WatchTimerState.stopped);
      expect(timer.stoppedAt, clearedAt);
    });

    test('S-33008 testS6331B: the clear stops a clock the wrist started', () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();
      await surface.startWork();
      rig.clock.advance(const Duration(seconds: 30));

      await rig.engine.applyMessage(
        rig.phoneTimers('m-clear-wrist', {WatchTimerKind.elapsed: null}),
      );

      expect(surface.isWorkRunning, isFalse);
      expect(surface.primaryTitle, 'Start');
    });

    test('S-33008 testS6331C: a clear of another kind leaves the clock running',
        () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();
      await surface.startWork();
      rig.clock.advance(const Duration(seconds: 30));

      await rig.engine.applyMessage(
        rig.phoneTimers('m-clear-hold', {WatchTimerKind.hold: null}),
      );

      expect(surface.isWorkRunning, isTrue);
    });
  });

  group('S-33009 the rows per kind and the window distance', () {
    test('S-33009 testS3408: the rows each kind keeps', () async {
      final rig = await _Rig.create(
        slots: [
          _slot('sx-bench', ['reps', 'sets', 'load']),
          _slot('sx-run', ['time', 'distance']),
          _slot('sx-plank', ['hold', 'time']),
          _slot('sx-spar', ['rounds']),
        ],
      );
      final surface = rig.surface();
      List<String> keys() => [for (final f in surface.fields) f.metricKey];

      expect(keys(), ['reps', 'weight']);
      await rig.engine.selectExercise('sx-run');
      expect(keys(), isEmpty, reason: 'a timed effort has no rows without GPS');
      await rig.engine.selectExercise('sx-plank');
      expect(keys(), ['extra-weight']);
      expect(surface.fields.single.label, 'Load');
      await rig.engine.selectExercise('sx-spar');
      expect(keys(), ['round-duration']);
      expect(surface.fields.single.displayValue, '3:00');
    });

    test('S-33009: the distance is the effort\'s own window, with its source',
        () async {
      final rig = await _Rig.create(
        modality: 'cardio_endurance',
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final recorder = WatchSensorRecorder(
        engine: rig.engine,
        source: _FakeSensorSource(),
        clock: rig.clock.call,
      );
      await recorder.start(rig.session);
      final surface = rig.surface(sensors: recorder);
      expect(surface.isMeasuringDistance, isTrue);
      expect(surface.fields, isEmpty, reason: 'nothing is measured before Start');

      // A session total of 100 m is already on the log when Start is tapped.
      await rig.engine.appendSensorSample(
        kind: WatchSensorKind.gps,
        value: 100,
        recordedAt: rig.clock.now,
      );
      await surface.startWork();
      rig.clock.advance(const Duration(seconds: 20));
      await rig.engine.appendSensorSample(
        kind: WatchSensorKind.gps,
        value: 130,
        recordedAt: rig.clock.now,
      );
      rig.clock.advance(const Duration(seconds: 20));
      await rig.engine.appendSensorSample(
        kind: WatchSensorKind.gps,
        value: 160,
        recordedAt: rig.clock.now,
      );

      expect([for (final f in surface.fields) f.metricKey], ['distance']);
      expect(surface.fields.single.value, 60);
      expect(surface.fields.single.isMeasured, isTrue);

      rig.clock.advance(const Duration(seconds: 20));
      await surface.log();
      await recorder.stop();

      final event = rig.logged().single;
      expect(event['distanceMeters'], 60);
      expect(event['distanceSource'], 'gps');
    });
  });

  group('S-33010 the period\'s length', () {
    test('S-33010 testS3405: the phone\'s number, then the wrist\'s dial',
        () async {
      final rig = await _Rig.create(
        modality: 'sports',
        slots: [
          _slot('sx-spar', ['rounds'], extra: {'roundDurationSecs': 240}),
          _slot('sx-drill', ['rounds']),
        ],
      );
      final surface = rig.surface();

      expect(surface.plannedRoundMs, 240000);
      expect(surface.workReadout, '4:00');

      surface.adjust(WatchMetricKey.roundDuration, 2);
      expect(surface.plannedRoundMs, 250000);
      await surface.startWork();
      expect(
        rig.engine.timerFor(WatchTimerKind.round)!.plannedDurationMs,
        250000,
      );
      rig.clock.advance(const Duration(seconds: 5));
      await surface.log();

      expect(surface.workReadout, '4:10', reason: 'the length carries to the next period');
      await rig.engine.selectExercise('sx-drill');
      expect(surface.workReadout, '3:00', reason: 'and never to another slot');
    });

    test('S-33010 testS3407: a length never falls below one second', () async {
      final rig = await _Rig.create(
        modality: 'sports',
        slots: [_slot('sx-spar', ['rounds'])],
      );
      final surface = rig.surface();

      surface.adjust(WatchMetricKey.roundDuration, -1000);

      expect(surface.plannedRoundMs, 1000);
    });

    test('S-33010: the catalog carries the number only for a round', () {
      const round = WatchCatalogExercise(
        exerciseId: 'e-r',
        name: 'Spar',
        capabilities: ['rounds'],
        roundDurationSecs: 90,
      );
      const lift = WatchCatalogExercise(
        exerciseId: 'e-l',
        name: 'Bench',
        capabilities: ['reps', 'sets', 'load'],
        roundDurationSecs: 90,
      );

      expect(round.toSlot()['roundDurationSecs'], 90);
      expect(lift.toSlot().containsKey('roundDurationSecs'), isFalse);
      expect(round.toJson()['roundDurationSecs'], 90);
      expect(
        WatchCatalogExercise.fromJson({
          'exerciseId': 'e',
          'name': 'n',
          'capabilities': ['rounds'],
          'roundDurationSecs': 0,
        }).roundDurationSecs,
        isNull,
      );
      expect(WatchCatalogExercise.roundSeconds(45), 45);
      expect(WatchCatalogExercise.roundSeconds(0), isNull);
      expect(WatchCatalogExercise.roundSecondsFromMillis(400), 1);
      expect(WatchCatalogExercise.roundSecondsFromMillis(2500), 3);
      expect(WatchCatalogExercise.roundSecondsFromMillis(-5), isNull);
      expect(WatchCatalogExercise.roundSecondsFromMillis(null), isNull);
    });
  });

  group('S-33010 the catalog and the logging state agree on what a round is', () {
    // `WatchCatalogExercise.toSlot` keeps a local copy of the effort-kind
    // resolution (the state imports the catalog, so it cannot import the
    // state); this pins the two together (plan 330 review).
    final cases = <(List<String>, String?)>[
      (['rounds'], null),
      (['time', 'rounds'], null),
      (['hold', 'time'], null),
      (['hold', 'rounds'], null),
      (['reps', 'sets', 'load'], null),
      (['time', 'distance'], null),
      (['reps', 'rounds'], null),
      (['time', 'distance'], 'round'),
      (['rounds'], 'timed'),
      (['reps'], 'round'),
      (['rounds'], 'not-a-kind'),
      (<String>[], null),
    ];
    for (final (capabilities, declared) in cases) {
      test('S-33010 $capabilities declared ${declared ?? 'nothing'}', () {
        final exercise = WatchCatalogExercise(
          exerciseId: 'e',
          name: 'n',
          capabilities: capabilities,
          roundDurationSecs: 90,
        );
        final slot = exercise.toSlot(effortKind: declared);

        expect(
          slot.containsKey('roundDurationSecs'),
          WatchEffortKind.ofSlot(slot) == WatchEffortKind.round,
          reason: 'toSlot writes the length exactly when the logging state '
              'resolves the slot as a round',
        );
      });
    }
  });

  group('S-33011 Start names its slot on the wire', () {
    for (final (name, caps, kind, planned) in const [
      ('timed', ['time', 'distance'], WatchTimerKind.elapsed, null),
      ('hold', ['hold', 'time'], WatchTimerKind.hold, null),
      ('round', ['rounds'], WatchTimerKind.round, 180000),
    ]) {
      test('S-33011 testS6002A: a $name Start carries its slot', () async {
        final rig = await _Rig.create(slots: [_slot('sx-a', caps)]);
        final surface = rig.surface();
        rig.emitted.clear();

        await surface.startWork();

        final timers = rig.emitted
            .where((e) => e['type'] == 'timer_state')
            .map((e) => _asObject(_asObject(e['payload'])['timers']))
            .toList();
        final sent = timers.map((t) => t[kind]).whereType<Map>().last;
        expect(sent['sessionExerciseId'], 'sx-a');
        expect(sent['plannedDurationMs'], planned);
      });
    }

    test('S-33011 testS6002: the rest after a Log carries no slot', () async {
      final rig = await _Rig.create(
        slots: [_slot('sx-run', ['time', 'distance'])],
      );
      final surface = rig.surface();
      await surface.startWork();
      rig.clock.advance(const Duration(seconds: 30));
      rig.emitted.clear();

      await surface.log();

      final rests = rig.emitted
          .where((e) => e['type'] == 'timer_state')
          .map((e) => _asObject(_asObject(e['payload'])['timers'])['rest'])
          .whereType<Map>()
          .toList();
      expect(rests, isNotEmpty);
      expect(rests.last.containsKey('sessionExerciseId'), isFalse);
    });
  });

  group('S-33012 the old paths are gone', () {
    test('S-33012: the dialled window and the round follow-on are removed', () {
      final source = File(
        '${Directory.current.path}/lib/watch/logging/watch_logging_state.dart',
      ).readAsStringSync().replaceAll('\r\n', '\n');

      expect(source, contains('await _engine.startTimer(WatchTimerKind.rest);'));
      expect(source, isNot(contains('loggedAt.subtract(')));
      expect(source, isNot(contains('_windowPayload(loggedAt, distance:')));
      expect(
        source,
        contains("throw StateError('start the effort first, then log it');"),
      );
      expect(
        File(
          '${Directory.current.path}/lib/core/constants/effort_defaults.dart',
        ).readAsStringSync(),
        contains('roundDuration'),
        reason: 'the phone\'s own table is untouched',
      );
    });
  });

  group('S-33013 an expired period is announced once', () {
    test('S-33013: one poll announces it, the next does not', () async {
      final rig = await _Rig.create(
        modality: 'sports',
        slots: [_slot('sx-spar', ['rounds'])],
      );
      final surface = rig.surface();
      final haptics = WatchTimerHaptics(rig.engine);
      await surface.startWork();
      rig.clock.advance(const Duration(seconds: 200));

      expect(haptics.poll(rig.clock.now), hasLength(1));
      expect(haptics.poll(rig.clock.now), isEmpty);
    });
  });
}
