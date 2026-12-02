// The bodyweight weight row: a set effort always offers reps and weight,
// whatever the exercise's capabilities (plan 320, D-32001).
//
// Plan: `docs/plans/2026-11-24-320-wear-bodyweight-load-plan/
// 2026-11-24-320-wear-bodyweight-load-plan.md`
//   S-32001 the field keys per slot, each alone in a session
//   S-32002 the dialled weight is logged; an untouched dial claims no load
//   S-32003 an assisted (negative) load logs with its sign; the wire floor
//   S-32004 a planned bodyweight set starts from its row and advances
//   S-32005 the last logged weight carries to the next set
//   S-32006 the weight row reads in the saved unit (pounds)
//
// Plain `test()` throughout; the fixture clock is moved by hand (no real-clock
// thresholds, never a real `Future.delayed`). The harness is copied from
// `test/watch_logging_surfaces_test.dart`, not imported from it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/core/sync_protocol/wire_limits.dart';
import 'package:omnitrain/core/utils/unit_formatter.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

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

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

/// The shared schemas, keyed the way `$ref` addresses them.
SyncProtocolValidator _validator() {
  final root = Directory(
    '${Directory.current.path}/watch/sync_protocol/schemas',
  );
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

/// Every event the surface emitted through the engine, in order.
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
  }) async {
    engine = WatchSessionEngine(
      InMemoryWatchSessionStore(),
      clock: clock.call,
      onEmit: emitted.add,
    );
    await engine.createSession(modality: modality, exercises: [slot]);
    return WatchLoggingState(engine: engine, clock: clock.call, units: units);
  }

  double fieldValue(WatchLoggingState surface, String metricKey) =>
      surface.fields.firstWhere((field) => field.metricKey == metricKey).value;

  WatchMetricField fieldOf(WatchLoggingState surface, String metricKey) =>
      surface.fields.firstWhere((field) => field.metricKey == metricKey);

  setUp(() {
    clock = _Clock(DateTime.utc(2026, 7, 13, 17));
    emitted = [];
  });

  group('S-32001 the field keys a set effort offers', () {
    test('S-32001 a push-up without load offers reps and weight', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-p', ['reps', 'sets']),
      );

      expect(surface.fields.map((field) => field.metricKey), [
        WatchMetricKey.reps,
        WatchMetricKey.weight,
      ]);
    });

    test(
      'S-32001 a reps-only slot in free training offers reps and weight',
      () async {
        final surface = await surfaceFor(null, _slot('sx-p', ['reps']));

        expect(surface.fields.map((field) => field.metricKey), [
          WatchMetricKey.reps,
          WatchMetricKey.weight,
        ]);
      },
    );

    test('S-32001 a loaded bench press offers reps and weight', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-b', ['reps', 'sets', 'load']),
      );

      expect(surface.fields.map((field) => field.metricKey), [
        WatchMetricKey.reps,
        WatchMetricKey.weight,
      ]);
    });

    test('S-32001 a plank offers the extra weight alone', () async {
      final surface = await surfaceFor(
        'isometric_stretching',
        _slot('sx-h', ['hold', 'time']),
      );

      // The hold's length is its clock now (plan 330): the plank keeps only
      // its extra-weight row.
      expect(surface.fields.map((field) => field.metricKey), [
        WatchMetricKey.extraWeight,
      ]);
    });

    test(
      'S-32001 a run that has measured nothing offers no row yet',
      () async {
        final surface = await surfaceFor(
          'cardio_endurance',
          _slot('sx-r', ['distance', 'time']),
        );

        // A timed effort has no duration row any more (plan 330), and its
        // distance row exists only while the running window covers movement.
        expect(surface.fields, isEmpty);
      },
    );

    test(
      'S-32001 a timed slot without distance offers no row',
      () async {
        final surface = await surfaceFor(
          'cardio_endurance',
          _slot('sx-r', ['time']),
        );

        // No distance capability and no duration row any more (plan 330):
        // the effort's length is its clock.
        expect(surface.fields, isEmpty);
      },
    );
  });

  group('S-32002 the dialled weight is logged', () {
    test('S-32002 the dialled weight reaches the event and the store; an '
        'untouched dial claims no load', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-p', ['reps', 'sets']),
      );

      surface.adjust(WatchMetricKey.weight, 4);
      expect(fieldValue(surface, WatchMetricKey.weight), 10.0);

      await surface.log();

      final logged = _emittedEvent(emitted);
      expect(logged.rejections, isEmpty);
      expect(logged.event, containsPair('reps', 10));
      expect(logged.event, containsPair('loadKg', 10.0));
      expect(engine.entries.last.payload['loadKg'], 10.0);

      final untouched = await surfaceFor(
        'resistance_lifting',
        _slot('sx-p', ['reps', 'sets']),
      );
      await untouched.log();
      expect(
        _emittedEvent(emitted).event.containsKey('loadKg'),
        isFalse,
        reason: 'a weight left at 0 makes no load claim',
      );
    });
  });

  group('S-32003 the assist and the wire floor', () {
    test(
      'S-32003 an assisted dial logs its negative load, sign kept',
      () async {
        final surface = await surfaceFor(
          'resistance_lifting',
          _slot('sx-p', ['reps', 'sets']),
        );

        surface.adjust(WatchMetricKey.weight, -8);
        expect(fieldValue(surface, WatchMetricKey.weight), -20.0);

        await surface.log();

        final logged = _emittedEvent(emitted);
        expect(logged.rejections, isEmpty);
        expect(logged.event, containsPair('loadKg', -20.0));
      },
    );

    test('S-32003 a huge negative dial stops at the wire floor', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-p', ['reps', 'sets']),
      );

      surface.adjust(WatchMetricKey.weight, -1000);
      expect(fieldValue(surface, WatchMetricKey.weight), WireLimits.minLoadKg);
      // Pinned so a change of the floor is noticed, not absorbed.
      expect(WireLimits.minLoadKg, -200.0);
    });
  });

  group('S-32004 a planned bodyweight set starts from its row', () {
    test('S-32004 set 1 opens on its row; logging moves to row 2', () async {
      final surface = await surfaceFor('resistance_lifting', {
        ..._slot('sx-p', ['reps', 'sets']),
        'plannedSets': [
          {'reps': 8, 'loadKg': 5.0},
          {'reps': 6, 'loadKg': 7.5},
        ],
      });

      expect(surface.setCaption, 'Set 1 of 2');
      expect(fieldValue(surface, WatchMetricKey.reps), 8);
      expect(fieldValue(surface, WatchMetricKey.weight), 5.0);

      clock.advance(const Duration(seconds: 5));
      await surface.log();

      expect(surface.setCaption, 'Set 2 of 2');
      expect(fieldValue(surface, WatchMetricKey.reps), 6);
      expect(fieldValue(surface, WatchMetricKey.weight), 7.5);
    });
  });

  group('S-32005 the last logged weight carries', () {
    test('S-32005 the next set opens at the weight just logged', () async {
      final surface = await surfaceFor(
        'resistance_lifting',
        _slot('sx-p', ['reps', 'sets']),
      );

      surface.adjust(WatchMetricKey.weight, 4);
      await surface.log();

      clock.advance(const Duration(seconds: 5));
      expect(fieldValue(surface, WatchMetricKey.weight), 10.0);
    });
  });

  group('S-32006 the weight row reads in the saved unit', () {
    test(
      'S-32006 a pound dial shows pounds and stores its kilograms',
      () async {
        final surface = await surfaceFor(
          'resistance_lifting',
          _slot('sx-p', ['reps', 'sets']),
          units: const WatchUnitPreferences(weightUnit: 'lbs'),
        );

        expect(fieldValue(surface, WatchMetricKey.weight), 0);

        surface.adjust(WatchMetricKey.weight, 4);
        final field = fieldOf(surface, WatchMetricKey.weight);
        expect(field.unitLabel, 'lbs');
        expect(field.displayValue, '20.0');
        // The canonical value is the kilograms the user dialled: four 5 lb
        // detents. The dial quantizes to the thousandth, so the read is held
        // to that grid, not to the double's last bit.
        expect(
          field.value,
          closeTo(UnitFormatter.toKilograms(20, 'lbs'), 0.001),
        );
      },
    );
  });
}
