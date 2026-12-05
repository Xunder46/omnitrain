// The Wear logging state reads the phone's planned sets: the caption and the
// plan-first starting values (plan 318, unit 318a; no screen).
//
// Plan: `docs/plans/2026-11-23-318-wear-planned-sets-plan/
// 2026-11-23-318-wear-planned-sets-plan.md`
//   S-31801 the caption counts: Set 1 of 3 → Set 2 of 3 → Set 4 of 4 → Set 5 of 5
//   S-31802 no caption without a set plan: no key, empty list, hold, timed,
//           round, and a session with no exercise
//   S-31803 a planned set starts from its row, not from the last set logged
//   S-31804 a row with no loadKg is a planned load of 0
//   S-31805 past the planned rows the old chain stands
//   S-31806 a row with no reps falls back to the kind's default reps
//   S-31807 a dialled value wins and does not persist onto the next set
//   S-31809 the caption and the values are derived on read: a phone set moves
//           them on the next read
//   S-31810 the plan keys survive the store (Mock and Hive)
//   S-31811 the planned values reach the wire: stored and emitted
//   S-31812 per slot: a dial stays with its slot; each slot reads its own plan
//   S-31813 a bodyweight set: a caption, reps and a weight row from its plan
//
// Plain `test()` throughout; the fixture clock is moved by hand (no real-clock
// thresholds, never a real `Future.delayed`). Every engine-backed test runs
// under the in-memory store and under Hive in a temp directory (Hive opened in
// `setUp`, closed in `tearDown`). Values are read as canonical `field.value`
// (kilograms) — `test/watch_dialled_per_exercise_test.dart` spells the same
// reads.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';

final DateTime _base = DateTime.utc(2026, 1, 5, 10);

String _stamp(DateTime instant) => instant.toUtc().toIso8601String();

class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

/// Alpha Press's planned rows: the third carries no `loadKg`.
const List<Map<String, Object?>> _alphaRows = [
  {'reps': 8, 'loadKg': 40.0},
  {'reps': 6, 'loadKg': 42.5},
  {'reps': 5},
];

/// Bravo Row's planned rows.
const List<Map<String, Object?>> _bravoRows = [
  {'reps': 12, 'loadKg': 20.0},
  {'reps': 10, 'loadKg': 22.5},
];

/// One fixture slot: `sx-<id>` / `ex-<id>` (Alpha `a`, Bravo `b`).
Map<String, Object?> _slot(
  String id, {
  required String name,
  List<String> capabilities = const ['reps', 'sets', 'load'],
  String? effortKind,
  List<Map<String, Object?>>? plannedSets,
}) {
  final slot = <String, Object?>{
    'sessionExerciseId': 'sx-$id',
    'exerciseId': 'ex-$id',
    'name': name,
    'capabilities': capabilities,
  };
  if (plannedSets != null) slot['plannedSets'] = plannedSets;
  if (effortKind != null) slot['effortKind'] = effortKind;
  return slot;
}

/// The Alpha / Bravo ladder: Alpha plans 3 rows, Bravo 2.
List<Map<String, Object?>> _alphaBravoLadder() => [
  _slot('a', name: 'Alpha Press', plannedSets: _alphaRows),
  _slot('b', name: 'Bravo Row', plannedSets: _bravoRows),
];

/// The protocol's shared schemas, keyed the way `$ref` addresses them
/// (`test/wear_rest_labels_test.dart` spells the same helper).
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

WatchSessionEngine _engine(
  WatchSessionStore store,
  DateTime Function() clock, [
  void Function(Map<String, Object?> message)? onEmit,
]) => WatchSessionEngine(
  store,
  clock: clock,
  validator: _validator(),
  onEmit: onEmit,
);

WatchLoggingState _surface(
  WatchSessionEngine engine,
  _Clock clock,
  String Function() idFactory,
) => WatchLoggingState(engine: engine, clock: clock.call, idFactory: idFactory);

/// The canonical value a field carries (kilograms for weight).
double _value(WatchLoggingState surface, String metricKey) =>
    surface.fields.singleWhere((row) => row.metricKey == metricKey).value;

/// One phone `session_snapshot` carrying the session's news whole, the payload
/// shape `test/wear_rest_labels_test.dart` spells (the engine's validator is
/// on, so the shape is the protocol's, not this file's).
Map<String, Object?> _snapshotEnvelope({
  required String sessionId,
  required String messageId,
  required String sentAt,
  required int revision,
  required int currentExerciseIndex,
  required List<Map<String, Object?>> exercises,
  List<Map<String, Object?>> entries = const [],
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_snapshot',
  'origin': 'phone',
  'sentAt': sentAt,
  'payload': <String, Object?>{
    'sessionId': sessionId,
    'revision': revision,
    'status': WatchSessionStatus.active,
    'currentExerciseIndex': currentExerciseIndex,
    'exercises': exercises,
    'entries': entries,
    'timers': <String, Object?>{},
  },
};

/// One set entry the phone carries on a snapshot, the shape
/// `test/wear_rest_labels_test.dart`'s `_carriedSet` spells.
Map<String, Object?> _carriedSet({
  required String entryId,
  required String slotId,
  required int reps,
  required double loadKg,
  required String loggedAt,
}) => {
  'entryId': entryId,
  'eventId': entryId,
  'kind': 'set',
  'loggedAt': loggedAt,
  'sessionExerciseId': slotId,
  'exerciseId': 'ex-${slotId.substring(3)}',
  'reps': reps,
  'loadKg': loadKg,
};

void main() {
  group('S-31801..S-31813 (Mock)', () {
    _scenarios(({String? name}) => InMemoryWatchSessionStore());
  });

  group('S-31801..S-31813 (Hive)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wear_planned_sets_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _scenarios(
      ({String? name}) =>
          HiveWatchSessionStore(name: name ?? 'wear_planned_sets_store'),
    );
  });
}

void _scenarios(WatchSessionStore Function({String? name}) newStore) {
  test(
    'S-31801 the caption counts the sets the slot holds',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's318-01'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: _alphaBravoLadder(),
      );
      final surface = _surface(engine, clock, () => 'obs-31801-${ids++}');

      expect(surface.setCaption, 'Set 1 of 3');

      clock.now = _base.add(const Duration(seconds: 10));
      await surface.log();
      expect(surface.setCaption, 'Set 2 of 3');

      // One of the sets as a phone entry: the snapshot carries the wrist's own
      // entry back plus one more set for the same slot.
      clock.now = _base.add(const Duration(seconds: 40));
      final applied = await engine.applyMessage(
        _snapshotEnvelope(
          sessionId: engine.session!.sessionId,
          messageId: 'snap-31801',
          sentAt: _stamp(clock.now),
          revision: engine.session!.revision + 1,
          currentExerciseIndex: 0,
          exercises: _alphaBravoLadder(),
          entries: [
            for (final entry in engine.entries) entry.payload,
            _carriedSet(
              entryId: 'e-phone-31801',
              slotId: 'sx-a',
              reps: 8,
              loadKg: 40.0,
              loggedAt: _stamp(_base.add(const Duration(seconds: 30))),
            ),
          ],
        ),
      );
      expect(applied, isTrue, reason: 'fixture: the snapshot applies');
      expect(surface.setCaption, 'Set 3 of 3');

      clock.now = _base.add(const Duration(seconds: 50));
      await surface.log();
      expect(surface.setCaption, 'Set 4 of 4');

      clock.now = _base.add(const Duration(seconds: 60));
      await surface.log();
      expect(surface.setCaption, 'Set 5 of 5');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31802 a slot with no plannedSets key has no caption',
    () async {
      final clock = _Clock(_base);
      final engine = _engine(newStore(name: 's318-02a'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press')],
      );
      final surface = _surface(engine, clock, () => 'obs-31802a');

      expect(surface.setCaption, isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31802 an empty plannedSets has no caption',
    () async {
      final clock = _Clock(_base);
      final engine = _engine(newStore(name: 's318-02b'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press', plannedSets: const [])],
      );
      final surface = _surface(engine, clock, () => 'obs-31802b');

      expect(surface.setCaption, isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31802 a hold slot carrying set rows never reads the key',
    () async {
      final clock = _Clock(_base);
      final engine = _engine(newStore(name: 's318-02c'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: [
          _slot(
            'c',
            name: 'Charlie Plank',
            capabilities: const ['hold', 'time'],
            effortKind: WatchEffortKind.drill,
            plannedSets: _alphaRows,
          ),
        ],
      );
      final surface = _surface(engine, clock, () => 'obs-31802c');

      expect(surface.effortKind, WatchEffortKind.drill);
      expect(surface.setCaption, isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31802 a timed slot carrying set rows never reads the key',
    () async {
      final clock = _Clock(_base);
      final engine = _engine(newStore(name: 's318-02d'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'cardio_endurance',
        exercises: [
          _slot(
            't',
            name: 'Tango Ride',
            capabilities: const ['time'],
            effortKind: WatchEffortKind.timed,
            plannedSets: _alphaRows,
          ),
        ],
      );
      final surface = _surface(engine, clock, () => 'obs-31802d');

      expect(surface.effortKind, WatchEffortKind.timed);
      expect(surface.setCaption, isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31802 a slot declaring round never reads the key',
    () async {
      final clock = _Clock(_base);
      final engine = _engine(newStore(name: 's318-02e'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'sports',
        exercises: [
          _slot(
            'd',
            name: 'Delta Match',
            capabilities: const ['rounds', 'time'],
            effortKind: WatchEffortKind.round,
            plannedSets: _alphaRows,
          ),
        ],
      );
      final surface = _surface(engine, clock, () => 'obs-31802e');

      expect(surface.effortKind, WatchEffortKind.round);
      expect(surface.setCaption, isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31802 a session with no exercise has no caption',
    () async {
      final clock = _Clock(_base);
      final engine = _engine(newStore(name: 's318-02f'), clock.call);
      await engine.restore();
      await engine.createSession(modality: null, exercises: const []);
      final surface = _surface(engine, clock, () => 'obs-31802f');

      expect(surface.canLog, isFalse);
      expect(surface.setCaption, isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31803 a planned set starts from its row, not from the last logged',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's318-03'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press', plannedSets: _alphaRows)],
      );
      final surface = _surface(engine, clock, () => 'obs-31803-${ids++}');

      expect(_value(surface, WatchMetricKey.reps), 8);
      expect(_value(surface, WatchMetricKey.weight), 40.0);

      surface.adjust(WatchMetricKey.reps, 4);
      expect(_value(surface, WatchMetricKey.reps), 12);

      clock.now = _base.add(const Duration(seconds: 10));
      final logged = await surface.log();
      expect(logged.payload['reps'], 12, reason: 'the dial is what was logged');
      expect(
        _value(surface, WatchMetricKey.reps),
        6,
        reason: 'row 2, not the 12 just logged',
      );
      expect(_value(surface, WatchMetricKey.weight), 42.5);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31804 a row with no loadKg is a planned load of 0',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's318-04'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press', plannedSets: _alphaRows)],
      );
      final surface = _surface(engine, clock, () => 'obs-31804-${ids++}');

      clock.now = _base.add(const Duration(seconds: 10));
      await surface.log();
      clock.now = _base.add(const Duration(seconds: 20));
      await surface.log();

      expect(_value(surface, WatchMetricKey.reps), 5);
      expect(
        _value(surface, WatchMetricKey.weight),
        0.0,
        reason: 'never the last logged 42.5',
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31805 past the planned rows the old chain stands',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's318-05'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press', plannedSets: _alphaRows)],
      );
      final surface = _surface(engine, clock, () => 'obs-31805-${ids++}');

      clock.now = _base.add(const Duration(seconds: 10));
      await surface.log();
      clock.now = _base.add(const Duration(seconds: 20));
      await surface.log();

      // Set 3: dial reps +2 (5 → 7) and the weight up to exactly 45.0, reading
      // the detent the saved step needs.
      surface.adjust(WatchMetricKey.reps, 2);
      expect(_value(surface, WatchMetricKey.reps), 7);
      final step = WatchMetricStepping.stepFor(
        WatchMetricKey.weight,
        units: surface.units,
      );
      final detents = ((45.0 - _value(surface, WatchMetricKey.weight)) / step)
          .round();
      surface.adjust(WatchMetricKey.weight, detents.toDouble());
      expect(_value(surface, WatchMetricKey.weight), 45.0);

      clock.now = _base.add(const Duration(seconds: 30));
      final logged = await surface.log();
      expect(logged.payload['reps'], 7);
      expect(logged.payload['loadKg'], 45.0);

      // Set 4: no row 4 — the last logged values carry over.
      expect(_value(surface, WatchMetricKey.reps), 7);
      expect(_value(surface, WatchMetricKey.weight), 45.0);
      expect(surface.setCaption, 'Set 4 of 4');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31806 a row with no reps keeps the kind default for reps',
    () async {
      final clock = _Clock(_base);

      // The twin with no plannedSets, whose reps read the kind default.
      final twinEngine = _engine(newStore(name: 's318-06a'), clock.call);
      await twinEngine.restore();
      await twinEngine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press')],
      );
      final twin = _surface(twinEngine, clock, () => 'obs-31806-twin');
      final defaultReps = _value(twin, WatchMetricKey.reps);

      // The planned session whose only row carries no reps.
      final engine = _engine(newStore(name: 's318-06b'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [
          _slot(
            'a',
            name: 'Alpha Press',
            plannedSets: const [
              {'loadKg': 30.0},
            ],
          ),
        ],
      );
      final surface = _surface(engine, clock, () => 'obs-31806-main');

      expect(_value(surface, WatchMetricKey.reps), defaultReps);
      expect(_value(surface, WatchMetricKey.weight), 30.0);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31807 a dialled value wins and does not persist onto the next set',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's318-07'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press', plannedSets: _alphaRows)],
      );
      final surface = _surface(engine, clock, () => 'obs-31807-${ids++}');

      surface.adjust(WatchMetricKey.reps, 2);
      expect(
        _value(surface, WatchMetricKey.reps),
        10,
        reason: 'the dial wins over the planned 8',
      );

      clock.now = _base.add(const Duration(seconds: 10));
      final logged = await surface.log();
      expect(logged.payload['reps'], 10);

      expect(
        _value(surface, WatchMetricKey.reps),
        6,
        reason: 'the dial did not persist onto set 2',
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31809 the caption and the values are derived on read',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's318-09'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press', plannedSets: _alphaRows)],
      );
      final surface = _surface(engine, clock, () => 'obs-31809-${ids++}');

      expect(surface.setCaption, 'Set 1 of 3');
      expect(_value(surface, WatchMetricKey.reps), 8);

      clock.now = _base.add(const Duration(seconds: 30));
      final first = await engine.applyMessage(
        _snapshotEnvelope(
          sessionId: engine.session!.sessionId,
          messageId: 'snap-31809a',
          sentAt: _stamp(clock.now),
          revision: engine.session!.revision + 1,
          currentExerciseIndex: 0,
          exercises: _alphaBravoLadder().take(1).toList(),
          entries: [
            _carriedSet(
              entryId: 'e-phone-31809a',
              slotId: 'sx-a',
              reps: 8,
              loadKg: 40.0,
              loggedAt: _stamp(_base.add(const Duration(seconds: 20))),
            ),
          ],
        ),
      );
      expect(first, isTrue, reason: 'fixture: the first snapshot applies');
      expect(surface.setCaption, 'Set 2 of 3');
      expect(_value(surface, WatchMetricKey.reps), 6);
      expect(_value(surface, WatchMetricKey.weight), 42.5);

      clock.now = _base.add(const Duration(seconds: 60));
      final second = await engine.applyMessage(
        _snapshotEnvelope(
          sessionId: engine.session!.sessionId,
          messageId: 'snap-31809b',
          sentAt: _stamp(clock.now),
          revision: engine.session!.revision + 2,
          currentExerciseIndex: 0,
          exercises: _alphaBravoLadder().take(1).toList(),
          entries: [
            _carriedSet(
              entryId: 'e-phone-31809a',
              slotId: 'sx-a',
              reps: 8,
              loadKg: 40.0,
              loggedAt: _stamp(_base.add(const Duration(seconds: 20))),
            ),
            _carriedSet(
              entryId: 'e-phone-31809b',
              slotId: 'sx-a',
              reps: 6,
              loadKg: 42.5,
              loggedAt: _stamp(_base.add(const Duration(seconds: 50))),
            ),
          ],
        ),
      );
      expect(second, isTrue, reason: 'fixture: the second snapshot applies');
      expect(surface.setCaption, 'Set 3 of 3');
      expect(_value(surface, WatchMetricKey.reps), 5);
      expect(_value(surface, WatchMetricKey.weight), 0.0);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31810 the plan keys survive the store after a restore',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final store = newStore(name: 's318-10');
      final engine = _engine(store, clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press', plannedSets: _alphaRows)],
      );
      final surface = _surface(engine, clock, () => 'obs-31810-${ids++}');
      clock.now = _base.add(const Duration(seconds: 10));
      await surface.log();

      final restored = _engine(store, clock.call);
      await restored.restore();
      final restoredSurface = _surface(
        restored,
        clock,
        () => 'obs-31810-r-${ids++}',
      );
      expect(restoredSurface.setCaption, 'Set 2 of 3');
      expect(_value(restoredSurface, WatchMetricKey.reps), 6);
      expect(_value(restoredSurface, WatchMetricKey.weight), 42.5);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31811 the planned values reach the wire stored and emitted',
    () async {
      final clock = _Clock(_base);
      final emitted = <Map<String, Object?>>[];
      final engine = _engine(
        newStore(name: 's318-11'),
        clock.call,
        emitted.add,
      );
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('a', name: 'Alpha Press', plannedSets: _alphaRows)],
      );
      final surface = _surface(engine, clock, () => 'obs-31811');

      clock.now = _base.add(const Duration(seconds: 10));
      final stored = await surface.log();

      expect(stored.payload['reps'], 8);
      expect(stored.payload['loadKg'], 40.0);
      expect(
        engine.entries.last.payload['reps'],
        8,
        reason: 'the stored entry carries the planned reps',
      );
      expect(engine.entries.last.payload['loadKg'], 40.0);

      final ups = emitted
          .where((envelope) => envelope['type'] == 'observations_up')
          .toList();
      expect(ups, hasLength(1), reason: 'the set is the only event emitted');
      final events = (ups.single['payload'] as Map<String, Object?>)['events'];
      expect(events, isA<List>());
      final event = (events as List).single as Map<String, Object?>;
      expect(event['kind'], 'set');
      expect(event['reps'], 8);
      expect(event['loadKg'], 40.0);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31812 each slot reads its own plan; the dial stays with its slot',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's318-12'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: _alphaBravoLadder(),
      );
      final surface = _surface(engine, clock, () => 'obs-31812-${ids++}');

      surface.adjust(WatchMetricKey.reps, 4);
      expect(_value(surface, WatchMetricKey.reps), 12);

      expect(await engine.selectExercise('sx-b'), isNotNull);
      expect(engine.currentExercise?['sessionExerciseId'], 'sx-b');
      expect(surface.setCaption, 'Set 1 of 2');
      expect(_value(surface, WatchMetricKey.reps), 12, reason: 'Bravo row 1');
      expect(_value(surface, WatchMetricKey.weight), 20.0);

      expect(await engine.selectExercise('sx-a'), isNotNull);
      expect(engine.currentExercise?['sessionExerciseId'], 'sx-a');
      expect(
        _value(surface, WatchMetricKey.reps),
        12,
        reason: 'the dial was Alpha work, and Alpha still holds it',
      );
      expect(surface.setCaption, 'Set 1 of 3');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31813 a bodyweight set has a caption, reps and a weight row from its plan',
    () async {
      final clock = _Clock(_base);
      final engine = _engine(newStore(name: 's318-13'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [
          _slot(
            'a',
            name: 'Alpha Press',
            capabilities: const ['reps', 'sets'],
            plannedSets: _alphaRows,
          ),
        ],
      );
      final surface = _surface(engine, clock, () => 'obs-31813');

      expect(surface.setCaption, 'Set 1 of 3');
      expect(surface.fields.map((row) => row.metricKey), [
        WatchMetricKey.reps,
        WatchMetricKey.weight,
      ]);
      expect(_value(surface, WatchMetricKey.reps), 8);
      expect(_value(surface, WatchMetricKey.weight), 40.0);

      clock.now = _base.add(const Duration(seconds: 10));
      final logged = await surface.log();
      expect(logged.payload['reps'], 8);
      expect(logged.payload['loadKg'], 40.0);

      expect(_value(surface, WatchMetricKey.reps), 6, reason: 'row 2');
      expect(_value(surface, WatchMetricKey.weight), 42.5);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
