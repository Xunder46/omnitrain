// Watch logging surfaces — the four effort kinds, end to end.
//
// Plan: `docs/plans/2026-07-13-07-a2-watch-wrist-logging-surfaces-plan.md`.
// Scenario mapping:
//   S-001 log a set (reps + load)                            → `S-001 ...`
//   S-002 log timed work (the clock, optional measured distance) → `S-002 ...`
//   S-003 log a round                                        → `S-003 ...`
//   S-004 log a hold / drill                                 → `S-004 ...`
//   S-006 the distance is the measurement, never a dial      → `S-006 ...`
//   S-007 metric stepping                                    → watch_logging_stepping_test.dart
//   S-008 terminology parity with the phone                  → `S-008 ...`
//   S-062 zero still means "no load claim"                   → `S-062 ...`
//   S-063 the assist carries to the next set                 → `S-063 ...`
//   S-064 a leading minus renders in the user's unit         → `S-064 ...`
//   S-160 the wrist's rest has no length                     → `S-160 ...`
//   S-226 the rest ping is its own haptic entry point        → `S-226 ...`
//
// Every event asserted here is validated against the shared protocol schemas
// read from the repository — the same documents the phone's validator and the
// watchOS suite use — so "identical in shape to a phone-logged equivalent" is
// the schema's verdict, not this file's opinion.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/modality_config.dart';
import 'package:omnitrain/core/constants/modality_display.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/logging/watch_rest_screen.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';

const String _protocolRoot = 'watch/sync_protocol';

/// Deterministic clock. Timestamps in an emitted event are asserted against
/// this, never against `DateTime.now()`.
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

/// One `session_lifecycle` from the phone — its own way of saying the session
/// is over.
Map<String, Object?> _phoneLifecycle(
  String sessionId, {
  String state = WatchLifecycleState.completed,
  String messageId = 'msg-phone-lifecycle',
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_lifecycle',
  'origin': 'phone',
  'sentAt': '2026-07-13T17:01:00Z',
  'payload': {'state': state, 'at': '2026-07-13T17:01:00Z'},
};

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

/// Records what the screen asked the haptic channel to play, so the wiring from
/// a due countdown to the platform channel can be asserted rather than assumed.
/// A rest ping is counted separately: it is its own entry point, not a
/// milestone (S-226, D-251).
class _RecordingHaptics implements WatchHaptics {
  final List<WatchTimerMilestone> played = [];

  /// How many times the rest surface asked for its own ping.
  int restPings = 0;

  @override
  void play(WatchTimerMilestone milestone) {
    played.add(milestone);
  }

  @override
  void playRestPing() {
    restPings++;
  }

  /// How many times a log asked for the record's own tap (plan 289, D-28905).
  int personalRecords = 0;

  @override
  void playPersonalRecord() {
    personalRecords++;
  }

  int logged = 0;
  int nexts = 0;
  int finishes = 0;

  @override
  void playLogged() => logged++;

  @override
  void playNext() => nexts++;

  @override
  void playFinished() => finishes++;

  @override
  void playDetent() {}
}

/// The sensor hardware, with the answers a test sets per case: location
/// granted, both streams empty — the measured distance is seeded by hand with
/// `engine.appendSensorSample`.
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
  Stream<WatchLocationFix> location() =>
      const Stream<WatchLocationFix>.empty();
}

/// The stepping, terminology and effort-kind values both watch clients are held
/// to. The watchOS suite reads this same file, so a change to the table on
/// either platform fails on both.
Map<String, Object?> _contract() => _asObject(
  jsonDecode(
    File(
      '${Directory.current.path}/watch/contract/watch_logging_contract.json',
    ).readAsStringSync(),
  ),
);

/// The shared schemas, keyed the way `$ref` addresses them.
SyncProtocolValidator _validator() {
  final root = Directory('${Directory.current.path}/$_protocolRoot/schemas');
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): jsonDecode(
          file.readAsStringSync(),
        ),
  });
}

/// A logged event, with the schema's verdict on the message that carried it.
typedef _Logged = ({
  Map<String, Object?> event,
  List<SyncProtocolRejection> rejections,
});

/// Every event the surface emitted through the engine, in order. Timer messages
/// are skipped: an effort kind that starts a countdown emits one of those too.
List<_Logged> _logged(List<Map<String, Object?>> emitted) {
  final validator = _validator();
  final events = <_Logged>[];

  for (final raw in emitted) {
    final envelope = _asObject(raw);
    if (envelope['type'] != 'observations_up') continue;
    expect(envelope['origin'], 'watch');
    final rejections = validator.validateEnvelope(envelope);
    for (final event in _asObject(envelope['payload'])['events']! as List) {
      events.add((event: _asObject(event), rejections: rejections));
    }
  }

  return events;
}

/// The event the surface logged last, validated against the shared schemas.
_Logged _emittedEvent(List<Map<String, Object?>> emitted) {
  final events = _logged(emitted);
  expect(events, isNotEmpty);
  return events.last;
}

void main() {
  late _Clock clock;
  late List<Map<String, Object?>> emitted;
  late WatchSessionEngine engine;

  Future<WatchLoggingState> surfaceFor(
    String? modality,
    Map<String, Object?> slot, {
    WatchUnitPreferences units = const WatchUnitPreferences(),
    WatchSensorSource? sensorSource,
  }) async {
    engine = WatchSessionEngine(
      InMemoryWatchSessionStore(),
      clock: clock.call,
      onEmit: emitted.add,
    );
    await engine.createSession(modality: modality, exercises: [slot]);
    final recorder = sensorSource == null
        ? null
        : WatchSensorRecorder(
            engine: engine,
            source: sensorSource,
            clock: clock.call,
          );
    if (recorder != null) await recorder.start(engine.session!);
    return WatchLoggingState(
      engine: engine,
      clock: clock.call,
      units: units,
      sensors: recorder,
    );
  }

  double fieldValue(WatchLoggingState surface, String metricKey) =>
      surface.fields.firstWhere((field) => field.metricKey == metricKey).value;

  WatchMetricField fieldOf(WatchLoggingState surface, String metricKey) =>
      surface.fields.firstWhere((field) => field.metricKey == metricKey);

  setUp(() {
    clock = _Clock(DateTime.utc(2026, 7, 13, 17));
    emitted = [];
  });

  group('S-001 log a set (reps + load)', () {
    test(
      'S-001 rotary values are logged as a protocol set observation',
      () async {
        final surface = await surfaceFor(
          'resistance_lifting',
          _slot('sx-bench', ['reps', 'sets', 'load']),
        );

        // The whole logging interaction: turn the crown, confirm. Load starts at
        // the effort-kind default (0 kg) and is dialled up in 2.5 kg detents.
        surface.adjust(WatchMetricKey.reps, 2);
        surface.adjust(WatchMetricKey.weight, 33);
        await surface.log();

        final logged = _emittedEvent(emitted);
        expect(logged.rejections, isEmpty);
        expect(logged.event, containsPair('kind', 'set'));
        expect(logged.event, containsPair('reps', 12));
        expect(logged.event, containsPair('loadKg', 82.5));
        expect(logged.event, containsPair('sessionExerciseId', 'sx-bench'));
        expect(logged.event, containsPair('exerciseId', 'ex-sx-bench'));
        expect(logged.event['loggedAt'], '2026-07-13T17:00:00.000Z');
      },
    );

    test(
      'S-001 the next set is presented with the values just logged',
      () async {
        final surface = await surfaceFor(
          'resistance_lifting',
          _slot('sx-bench', ['reps', 'sets', 'load']),
        );

        surface.adjust(WatchMetricKey.reps, 2);
        surface.adjust(WatchMetricKey.weight, 33);
        await surface.log();

        expect(surface.fields, hasLength(2));
        expect(fieldValue(surface, WatchMetricKey.reps), 12);
        expect(fieldValue(surface, WatchMetricKey.weight), 82.5);
      },
    );

    test(
      'S-001 a bodyweight set offers its weight and sends it only when set',
      () async {
        final surface = await surfaceFor(
          'resistance_lifting',
          _slot('sx-pushup', ['reps', 'sets']),
        );

        expect(surface.fields.map((field) => field.metricKey), [
          WatchMetricKey.reps,
          WatchMetricKey.weight,
        ]);
        expect(fieldValue(surface, WatchMetricKey.reps), 10);
        expect(fieldValue(surface, WatchMetricKey.weight), 0);

        await surface.log();

        final logged = _emittedEvent(emitted);
        expect(logged.rejections, isEmpty);
        expect(
          logged.event.containsKey('loadKg'),
          isFalse,
          reason: 'a weight left at 0 makes no load claim',
        );
      },
    );
  });

  group('S-062 zero still means "no load claim"', () {
    test('S-062 an assisted load is emitted with its sign', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-assisted', ['reps', 'sets', 'load']),
      );

      // Eight detents down from the 0 kg default: a 20 kg band assist.
      surface.adjust(WatchMetricKey.weight, -8);
      expect(fieldValue(surface, WatchMetricKey.weight), -20);

      await surface.log();

      final logged = _emittedEvent(emitted);
      expect(logged.rejections, isEmpty);
      expect(logged.event, containsPair('loadKg', -20));
    });

    test('S-062 an untouched dial and a bodyweight set send no loadKg', () async {
      final untouched = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
      );
      await untouched.log();
      expect(_emittedEvent(emitted).event.containsKey('loadKg'), isFalse);

      emitted.clear();
      final bodyweight = await surfaceFor(
        'resistance_lifting',
        _slot('sx-pushup', ['reps', 'sets']),
      );
      await bodyweight.log();
      expect(_emittedEvent(emitted).event.containsKey('loadKg'), isFalse);
    });

    test('S-062 a drill sends its extra load and never a loadKg', () async {
      final surface = await surfaceFor(
        'isometric_stretching',
        _slot('sx-plank', ['hold', 'time']),
      );

      surface.adjust(WatchMetricKey.extraWeight, -4);
      await surface.startWork();
      await surface.log();

      final logged = _emittedEvent(emitted);
      expect(logged.rejections, isEmpty);
      expect(logged.event, containsPair('extraLoadKg', -10));
      expect(logged.event.containsKey('loadKg'), isFalse);
    });
  });

  group('S-063 the assist carries to the next set', () {
    test('S-063 the next set opens at the assisted load just logged', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-assisted', ['reps', 'sets', 'load']),
      );

      surface.adjust(WatchMetricKey.weight, -8);
      await surface.log();

      // The carry-over reads the stored `loadKg` back, sign and all; it must
      // not fall back to zero.
      expect(fieldValue(surface, WatchMetricKey.weight), -20);
    });
  });

  group('S-064 a leading minus renders in the user\'s unit', () {
    test('S-064 a negative load prints a leading minus in kg and lbs', () async {
      final kg = await surfaceFor(
        'resistance_lifting',
        _slot('sx-assisted', ['reps', 'sets', 'load']),
      );
      kg.adjust(WatchMetricKey.weight, -8);
      expect(fieldOf(kg, WatchMetricKey.weight).displayValue, '-20.0');
      expect(fieldOf(kg, WatchMetricKey.weight).unitLabel, 'kg');

      const pounds = WatchUnitPreferences(weightUnit: 'lbs');
      final lbs = await surfaceFor(
        'resistance_lifting',
        _slot('sx-assisted', ['reps', 'sets', 'load']),
        units: pounds,
      );
      final step = WatchMetricStepping.stepFor(
        WatchMetricKey.weight,
        units: pounds,
      );
      // Dial to exactly -20 kg, so the same load prints in the saved unit.
      lbs.adjust(WatchMetricKey.weight, -20 / step);
      expect(fieldValue(lbs, WatchMetricKey.weight), -20);
      expect(fieldOf(lbs, WatchMetricKey.weight).displayValue, '-44.1');
      expect(fieldOf(lbs, WatchMetricKey.weight).unitLabel, 'lbs');
    });

    test('S-064 a zero load never prints a signed zero', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-assisted', ['reps', 'sets', 'load']),
      );

      // A fractional detent that rounds to zero must not leave a "-0.0"
      // behind: zero is zero.
      surface.adjust(WatchMetricKey.weight, -0.0001);
      expect(fieldOf(surface, WatchMetricKey.weight).displayValue, '0.0');
    });
  });

  group('S-002 log timed work (the clock, optional measured distance)', () {
    test(
      'S-002 duration is logged as a window from Start to the Log tap',
      () async {
        final surface = await surfaceFor(
          'cardio_endurance',
          _slot('sx-run', ['time', 'distance']),
        );

        expect(surface.effortKind, 'timed');
        await surface.startWork();

        clock.advance(const Duration(seconds: 300));
        await surface.log();

        final logged = _emittedEvent(emitted);
        expect(logged.rejections, isEmpty);
        expect(logged.event, containsPair('kind', 'timed'));
        expect(
          logged.event,
          containsPair('startedAt', '2026-07-13T17:00:00.000Z'),
        );
        expect(
          logged.event,
          containsPair('endedAt', '2026-07-13T17:05:00.000Z'),
        );
      },
    );

    test('S-002 the next effort presents no dialled rows', () async {
      final surface = await surfaceFor(
        'cardio_endurance',
        _slot('sx-run', ['time', 'distance']),
      );

      await surface.startWork();
      await surface.log();

      // A timed effort carries no length or distance dial (plan 330,
      // D-33003): the next effort cannot open on a stale value, because the
      // clock is its only length.
      expect(surface.fields, isEmpty);
      expect(surface.isAwaitingStart, isTrue);
    });

    test(
      'S-002 an exercise that cannot cover distance offers no distance',
      () async {
        final surface = await surfaceFor(
          'cardio_endurance',
          _slot('sx-row', ['time']),
        );

        // A timed effort offers a row only while it is measured (plan 330,
        // D-33003); there is no duration row any more.
        expect(surface.fields, isEmpty);
      },
    );
  });

  group('S-003 log a round', () {
    test('S-003 the round carries the terminology the phone uses', () async {
      final surface = await surfaceFor(
        'sports',
        _slot('sx-period', ['time', 'rounds']),
      );

      expect(surface.effortKind, 'round');
      expect(surface.roundsLabel, ModalityDisplay.getRoundsLabel('sports'));
    });

    test('sports names the round length a period, others a round', () async {
      final sports = await surfaceFor(
        'sports',
        _slot('sx-period', ['time', 'rounds']),
      );
      final lifting = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bag', ['time', 'rounds']),
      );

      expect(
        fieldOf(sports, WatchMetricKey.roundDuration).label,
        'Period length',
      );
      expect(
        fieldOf(lifting, WatchMetricKey.roundDuration).label,
        'Round length',
      );
    });

    test(
      'S-003 logging a round numbers it and follows it with a rest, '
      'not a countdown',
      () async {
        final surface = await surfaceFor(
          'sports',
          _slot('sx-period', ['time', 'rounds']),
        );

        expect(surface.nextRoundNumber, 1);
        await surface.startWork();
        await surface.log();

        final logged = _emittedEvent(emitted);
        expect(logged.rejections, isEmpty);
        expect(logged.event, containsPair('kind', 'round'));
        expect(logged.event, containsPair('roundNumber', 1));

        expect(surface.nextRoundNumber, 2);
        // The next period waits for its own Start; the log opens a count-up
        // rest with no length instead of a countdown (plan 330, D-33004).
        expect(
          engine.timerFor(WatchTimerKind.round)!.state,
          WatchTimerState.stopped,
        );
        expect(
          engine.timerFor(WatchTimerKind.rest)!.plannedDurationMs,
          isNull,
        );
      },
    );

    test(
      'S-003 a round that ran its countdown ends when the countdown did',
      () async {
        final surface = await surfaceFor(
          'sports',
          _slot('sx-period', ['time', 'rounds']),
        );

        await surface.startWork();
        final countdown = engine.timerFor(WatchTimerKind.round)!;
        final roundEnd = countdown.startedAt.add(
          Duration(milliseconds: countdown.plannedDurationMs!),
        );

        // The user looks down twenty seconds after the round is over.
        clock.advance(const Duration(seconds: 200));
        await surface.log();

        final logged = _emittedEvent(emitted).event;
        expect(logged, containsPair('roundNumber', 1));
        expect(
          logged['endedAt'],
          utcIso(roundEnd),
          reason:
              'the round ended when its countdown did, not when it was seen',
        );
        expect(
          logged['startedAt'],
          utcIso(countdown.startedAt),
          reason: 'the round is the countdown\'s own window',
        );
      },
    );
  });

  group('S-004 log a hold / drill', () {
    test('S-004 the held window and the extra load are logged together', () async {
      final surface = await surfaceFor(
        'isometric_stretching',
        _slot('sx-plank', ['hold', 'time']),
      );

      expect(surface.effortKind, 'drill');
      surface.adjust(WatchMetricKey.extraWeight, -4);

      await surface.startWork();
      clock.advance(const Duration(seconds: 60));
      await surface.log();

      final logged = _emittedEvent(emitted);
      expect(logged.rejections, isEmpty);
      expect(logged.event, containsPair('kind', 'hold'));
      expect(
        logged.event,
        containsPair('startedAt', '2026-07-13T17:00:00.000Z'),
      );
      expect(logged.event, containsPair('endedAt', '2026-07-13T17:01:00.000Z'));
      expect(logged.event, containsPair('extraLoadKg', -10));
    });
  });

  group('S-006 the distance is the measurement, never a dial', () {
    test('S-006 with no measurement, no distance is offered or logged',
        () async {
      final surface = await surfaceFor(
        'cardio_endurance',
        _slot('sx-ride', ['time', 'distance']),
      );

      // A distance row exists only while the wrist is measuring (plan 330,
      // D-33003); without a fix the event makes no distance claim.
      expect(surface.fields, isEmpty);

      await surface.startWork();
      clock.advance(const Duration(minutes: 2));
      await surface.log();

      final logged = _emittedEvent(emitted);
      expect(logged.rejections, isEmpty);
      expect(logged.event.containsKey('distanceMeters'), isFalse);
    });

    test('S-006 the measured distance reaches the observation with its source',
        () async {
      final surface = await surfaceFor(
        'cardio_endurance',
        _slot('sx-run', ['time', 'distance']),
        sensorSource: _FakeSensorSource(),
      );
      expect(surface.isMeasuringDistance, isTrue);

      // The location subscription's baseline: 100 m covered before the
      // effort began.
      await engine.appendSensorSample(
        kind: WatchSensorKind.gps,
        value: 100,
        recordedAt: clock.now.subtract(const Duration(seconds: 10)),
      );
      await surface.startWork();

      clock.advance(const Duration(minutes: 2));
      await engine.appendSensorSample(
        kind: WatchSensorKind.gps,
        value: 500,
        recordedAt: clock.now,
      );
      clock.advance(const Duration(minutes: 2));
      await engine.appendSensorSample(
        kind: WatchSensorKind.gps,
        value: 1200,
        recordedAt: clock.now,
      );

      // While the clock runs, the row shows the metres of the effort's own
      // window, read-only: 400 m after the baseline, then 700 more.
      expect(
        surface.fields.map((field) => field.metricKey),
        [WatchMetricKey.distance],
      );
      expect(fieldValue(surface, WatchMetricKey.distance), 1100);

      clock.advance(const Duration(minutes: 1));
      await surface.log();

      final logged = _emittedEvent(emitted);
      expect(logged.rejections, isEmpty);
      expect(logged.event, containsPair('distanceMeters', 1100.0));
      expect(logged.event, containsPair('distanceSource', 'gps'));
    });

    test('S-006 the logging layer asks no location service for anything', () {
      final sources = Directory('${Directory.current.path}/lib/watch/logging')
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'));

      for (final source in sources) {
        // The measurement's own vocabulary is legitimate here (plan 330): the
        // sensor kind of a stored fix, the source label a measured distance
        // travels with, and the stored-kind word in the doc comments. A
        // location dependency is not.
        var text = source.readAsStringSync();
        for (final token in const [
          'WatchSensorKind.gps',
          "'gps'",
          '`gps`',
        ]) {
          text = text.replaceAll(token, '');
        }
        text = text.toLowerCase();
        for (final dependency in const [
          'geolocator',
          'location service',
          'gps',
        ]) {
          expect(
            text.contains(dependency),
            isFalse,
            reason: '${source.path} must not depend on $dependency',
          );
        }
      }
    });
  });

  group('S-008 terminology parity with the phone', () {
    test(
      'S-008 every modality keeps the phone\'s round term on the wrist',
      () async {
        for (final modality
            in ModalityConfig.configs.keys.whereType<String>()) {
          final surface = await surfaceFor(
            modality,
            _slot('sx-round', ['time', 'rounds']),
          );

          expect(
            surface.roundsLabel,
            ModalityDisplay.getRoundsLabel(modality),
            reason: '$modality must read the same on the wrist as on the phone',
          );
          expect(
            ModalityDisplay.getRoundsLabel(modality),
            ModalityConfig.getRoundsLabel(modality),
            reason: 'the two phone-side label helpers must not disagree',
          );
        }
      },
    );

    test('S-008 free training falls back to a set surface', () async {
      final surface = await surfaceFor(
        null,
        _slot('sx-free', ['reps', 'load']),
      );

      expect(surface.effortKind, 'set');
      expect(surface.roundsLabel, ModalityDisplay.getRoundsLabel(null));
    });

    test('S-008 the shared contract carries the phone\'s own labels', () {
      final labels = (_contract()['roundsLabels']! as List)
          .cast<Map<String, Object?>>();

      for (final entry in labels) {
        expect(
          ModalityDisplay.getRoundsLabel(entry['modality'] as String?),
          entry['label'],
          reason:
              'the wrist asserts against this file, so the phone must agree '
              'with it for ${entry['modality']}',
        );
      }
    });

    test(
      'S-008 the first capability present decides the effort kind',
      () async {
        final precedence = (_contract()['capabilityPrecedence']! as List)
            .cast<String>();
        final kinds = (_contract()['effortKindByMetric']! as Map)
            .cast<String, String>();

        // Each capability in turn, leading a slot that carries every one after
        // it: the leading capability is the one that must win.
        for (var index = 0; index < precedence.length; index++) {
          final surface = await surfaceFor(
            'resistance_lifting',
            _slot('sx-$index', precedence.sublist(index)),
          );

          expect(
            surface.effortKind,
            kinds[precedence[index]],
            reason: '${precedence[index]} leads ${precedence.sublist(index)}',
          );
        }
      },
    );
  });

  group('Surfaces refuse what they cannot log', () {
    test('no session means nothing to log', () async {
      final orphan = WatchLoggingState(
        engine: WatchSessionEngine(
          InMemoryWatchSessionStore(),
          clock: clock.call,
        ),
        clock: clock.call,
      );

      expect(orphan.canLog, isFalse);
      expect(orphan.fields, isEmpty);
      expect(orphan.log, throwsStateError);
    });

    test('S-52 the wrist\'s own End closes the logging surface', () async {
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(
        store,
        clock: clock.call,
        onEmit: emitted.add,
        validator: _validator(),
      );
      await engine.createSession(
        modality: null,
        exercises: [_slot('sx-free', ['reps', 'load'])],
      );
      final surface = WatchLoggingState(engine: engine, clock: clock.call);
      await surface.log();

      await engine.finishSession();
      expect(engine.session!.status, WatchSessionStatus.completed);

      // The count after the end includes the `session_end` row the engine
      // appends; the refused log must add nothing to it.
      final afterEnd = (await store.readAll()).observations.length;

      expect(
        surface.canLog,
        isFalse,
        reason: 'a finished session is not a surface to log into',
      );
      expect(surface.fields, isEmpty);

      await expectLater(surface.log(), throwsStateError);
      expect(
        (await store.readAll()).observations.length,
        afterEnd,
        reason: 'the refused log appended no observation row',
      );
    });

    test('S-52 a session the phone ended is not a surface to log into', () async {
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(
        store,
        clock: clock.call,
        onEmit: emitted.add,
        validator: _validator(),
      );
      await engine.createSession(
        modality: null,
        exercises: [_slot('sx-free', ['reps', 'load'])],
      );
      final surface = WatchLoggingState(engine: engine, clock: clock.call);
      await surface.log();
      final sessionId = engine.session!.sessionId;

      clock.advance(const Duration(minutes: 1));
      expect(await engine.applyMessage(_phoneLifecycle(sessionId)), isTrue);
      expect(engine.session!.status, WatchSessionStatus.completed);

      final afterEnd = (await store.readAll()).observations.length;

      expect(
        surface.canLog,
        isFalse,
        reason: 'S-52 a session the phone ended is not a surface to log into',
      );
      expect(surface.fields, isEmpty);

      await expectLater(surface.log(), throwsStateError);
      expect(
        (await store.readAll()).observations.length,
        afterEnd,
        reason: 'the refused log appended no observation row',
      );
    });
  });

  group('The surface the user taps', () {
    Future<WatchLoggingState> pumpSurface(
      WidgetTester tester, {
      required String? modality,
      required Map<String, Object?> slot,
    }) async {
      final surface = await surfaceFor(modality, slot);
      await tester.pumpWidget(
        MaterialApp(home: WatchLoggingScreen(state: surface)),
      );
      await tester.pump();
      return surface;
    }

    testWidgets('two deliberate interactions log a set', (tester) async {
      final surface = await pumpSurface(
        tester,
        modality: 'resistance_lifting',
        slot: _slot('sx-bench', ['reps', 'sets', 'load']),
      );

      // One rotary turn on the reps row, then one confirm. Two interactions,
      // and the set is logged — nothing else is in the way.
      await tester.drag(
        find.text('Reps'),
        const Offset(0, -2 * WatchLoggingScreen.pointsPerDetent),
      );
      await tester.pump();

      final reps = fieldValue(surface, WatchMetricKey.reps);
      expect(reps, greaterThan(10), reason: 'the turn moved the value');

      await tester.tap(find.text('Log'));
      await tester.pump();

      final logged = _emittedEvent(emitted);
      expect(logged.rejections, isEmpty);
      expect(logged.event, containsPair('reps', reps.toInt()));
      // The cue's later taps are timers (plan 337): let the pattern play out.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('the surface reads in the phone\'s terms', (tester) async {
      final surface = await pumpSurface(
        tester,
        modality: 'sports',
        slot: _slot('sx-period', ['time', 'rounds']),
      );

      // The modality's own word names the period's one row, its length
      // (plan 330, D-33003).
      expect(fieldOf(surface, WatchMetricKey.roundDuration).label,
          'Period length');
      expect(find.text('Period length'), findsOneWidget);
      // A period is timed work: its one button starts the clock (plan 330b).
      expect(find.text('Start'), findsOneWidget);
      expect(surface.canLog, isTrue);
    });

    testWidgets('half a detent is carried, not rounded off', (tester) async {
      final surface = await pumpSurface(
        tester,
        modality: 'resistance_lifting',
        slot: _slot('sx-bench', ['reps', 'sets', 'load']),
      );
      final before = fieldValue(surface, WatchMetricKey.reps);

      // Rotary input arrives as a scroll, so this is the crown's own path —
      // free of the touch slop that would swallow a sub-detent drag.
      final centre = tester.getCenter(find.text('Reps'));
      void turn(double travel) => tester.binding.handlePointerEvent(
        PointerScrollEvent(position: centre, scrollDelta: Offset(0, travel)),
      );

      const half = WatchLoggingScreen.pointsPerDetent / 2;

      turn(-half);
      await tester.pump();
      expect(
        fieldValue(surface, WatchMetricKey.reps),
        before,
        reason: 'half a detent is not a step',
      );

      turn(-half);
      await tester.pump();
      expect(
        fieldValue(surface, WatchMetricKey.reps),
        before + 1,
        reason: 'the two halves add up to the one detent the user turned',
      );
    });

    testWidgets('S-160 a rest is a count-up with no "left" line', (
      tester,
    ) async {
      final surface = await pumpSurface(
        tester,
        modality: 'resistance_lifting',
        slot: _slot('sx-bench', ['reps', 'sets', 'load']),
      );

      await tester.tap(find.text('Log'));
      await tester.pump();

      expect(
        surface.timerFor(WatchTimerKind.rest)!.plannedDurationMs,
        isNull,
        reason: 'a rest starts with no preset length',
      );
      expect(
        find.textContaining('left'),
        findsNothing,
        reason: 'a rest has no length, so there is no remaining time to show',
      );
      expect(find.text('Log'), findsOneWidget, reason: 'the surface stays up');
      // The cue's later taps are timers (plan 337): let the pattern play out.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a due countdown reaches the injected haptic channel', (
      tester,
    ) async {
      final haptics = _RecordingHaptics();
      final surface = await surfaceFor(
        'sports',
        _slot('sx-round', ['time', 'rounds']),
      );
      final length = fieldValue(surface, WatchMetricKey.roundDuration);

      // Start begins the round's countdown (plan 330, D-33001); the screen is
      // pumped after, so the countdown runs while the screen does not.
      await surface.startWork();
      final startedAt = clock.now;

      await tester.pumpWidget(
        MaterialApp(
          home: WatchLoggingScreen(state: surface, haptics: haptics),
        ),
      );
      await tester.pump();

      // Coming back is the moment its haptic is owed.
      clock.advance(const Duration(minutes: 5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(
        haptics.played,
        [
          WatchTimerMilestone(
            kind: WatchTimerKind.round,
            at: startedAt.add(Duration(seconds: length.toInt())),
          ),
        ],
        reason:
            'the screen must hand a due countdown to the channel it was '
            'given, not to the platform one',
      );
    });

    testWidgets('S-226 the rest surface pings through its own entry point, '
        'never a milestone', (tester) async {
      final haptics = _RecordingHaptics();
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-bench', ['reps', 'sets', 'load']),
        units: const WatchUnitPreferences(restPingSeconds: 30),
      );

      await surface.log();
      expect(surface.isResting, isTrue, reason: 'logging a set opens a rest');

      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            haptics: haptics,
            onNext: () {},
          ),
        ),
      );
      await tester.pump();

      // The screen's own one-second tick, driven across the rest.
      for (var i = 0; i < 90; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }

      expect(
        haptics.restPings,
        3,
        reason: 'S-226 one tap at each multiple of the interval',
      );
      expect(
        haptics.played,
        isEmpty,
        reason: 'S-226 the ping is its own entry point, not a milestone',
      );
      expect(
        WatchTimerHaptics(engine).poll(clock.now),
        isEmpty,
        reason: 'S-226 the timer haptics owe a rest nothing',
      );

      expect(find.text('sx-bench · Set 1 done'), findsOneWidget);
      expect(find.text('1:30'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);

      // Dispose the screen so its ticker does not outlive the test.
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Banned-framings audit', () {
    test('S-901 no coaching-theater strings in the logging surfaces', () {
      const banned = [
        'should',
        'try to',
        'consider',
        'great job',
        'warning',
        'recovery',
        'readiness',
      ];

      final files = [
        for (final root in const [
          'lib/watch/logging',
          'lib/watch/nutrition',
          'lib/watch/debug',
        ])
          ...Directory('${Directory.current.path}/$root')
              .listSync()
              .whereType<File>()
              .where((file) => file.path.endsWith('.dart')),
        // The native surfaces are new surfaces too, and their strings are read
        // by the same rule.
        for (final surface in const [
          'WatchLoggingView.swift',
          'WatchNutritionView.swift',
          // The water bar's spoken copy (plan 96 D-46, S-94c-6).
          'WatchWater.swift',
        ])
          File(
            '${Directory.current.path}/watch/watchos/Sources/'
            'WatchSessionEngine/$surface',
          ),
      ];
      expect(files, isNotEmpty);
      expect(
        files.where((file) => file.path.endsWith('.swift')),
        isNotEmpty,
        reason:
            'the watchOS surfaces must be scanned, not just the Flutter one',
      );

      final quoted = [RegExp(r"'([^'\n]*)'"), RegExp(r'"([^"\n]*)"')];
      for (final file in files) {
        final raw = file.readAsStringSync();
        final literals = quoted
            .expand((pattern) => pattern.allMatches(raw))
            .map((match) => match.group(1) ?? '')
            .join('\n')
            .toLowerCase();

        for (final term in banned) {
          expect(
            literals.contains(term),
            isFalse,
            reason: '${file.path} carries banned framing "$term"',
          );
        }
      }
    });
  });
}
