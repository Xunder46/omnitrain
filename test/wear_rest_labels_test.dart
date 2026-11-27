// The Wear rest labels: the rule, the state getter and leaveRest (plan 316).
//
// Plan: `docs/plans/2026-11-23-316-wear-rest-lines-plan/
// 2026-11-23-316-wear-rest-lines-plan.md`
//   S-31601 a set under its plan stays on the slot
//   S-31602 a met plan moves Next to the following exercise
//   S-31603 a met following plan is named by name alone
//   S-31604 the wrap: the last is followed by the first
//   S-31605 one exercise: the unplanned and the met lines
//   S-31606 a hold counts holds and reads its own word
//   S-31607 an interval counts intervals and reads its own word
//   S-31608 an unplanned round keeps the period line; a planned round is counted
//   S-31609 an empty ladder and a nameless slot say nothing
//   S-31610 the plan keys never mix; a planless value is the key's absence
//   S-31611 the engine path: the getter reads the engine, and the phone's set
//           arriving on a snapshot moves the line
//   S-31612 leaveRest moves first and ends the rest after
//   S-31615 the plan keys survive the store (Mock and Hive)
//
// Plain `test()` throughout; the fixture clock is moved by hand (no real-clock
// thresholds). The engine-backed groups (S-31611, S-31612, S-31615) run under
// the in-memory store and under Hive in a temp directory (Hive opened in
// `setUp`, closed in `tearDown`).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_rest_labels.dart';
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

/// One fixture slot: `sx-<id>` / `ex-<id>` (Alpha `a`, Bravo `b`, Charlie `c`).
Map<String, Object?> _slot(
  String id, {
  required String name,
  List<String> capabilities = const ['reps', 'load'],
  String? effortKind,
  int? plannedSetsRows,
  Object? plannedEfforts,
}) => {
  'sessionExerciseId': 'sx-$id',
  'exerciseId': 'ex-$id',
  'name': name,
  'capabilities': capabilities,
  ?effortKind: effortKind,
  if (plannedSetsRows != null)
    'plannedSets': [
      for (var i = 0; i < plannedSetsRows; i++) {'reps': 8, 'loadKg': 40.0},
    ],
  'plannedEfforts': ?plannedEfforts,
};

var _entrySeq = 0;

/// One effort entry the rule reads: `kind` on the slot named in the payload.
WatchObservationRecord _entry(String kind, String slotId) =>
    WatchObservationRecord(
      recordId: 'r-316-${_entrySeq++}',
      sessionId: 's-316',
      recordedAt: _base,
      kind: kind,
      payload: {'sessionExerciseId': 'sx-$slotId'},
    );

void _expectLabels(
  WatchRestLabels labels,
  String now,
  String next, [
  String? slotId,
  String? reason,
]) {
  expect(labels.now, now, reason: reason);
  expect(labels.next, next, reason: reason);
  expect(labels.nextSlotId, slotId, reason: reason);
}

/// The protocol's shared schemas, keyed the way `$ref` addresses them
/// (`test/wear_position_echo_test.dart` spells the same helper).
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
  DateTime Function() clock,
) => WatchSessionEngine(store, clock: clock, validator: _validator());

WatchLoggingState _surface(
  WatchSessionEngine engine,
  _Clock clock,
  String Function() idFactory,
) => WatchLoggingState(engine: engine, clock: clock.call, idFactory: idFactory);

/// One phone `session_snapshot` carrying the session's news whole, the payload
/// shape `test/wear_position_echo_test.dart`'s S-31710 spells (the engine's
/// validator is on, so the shape is the protocol's, not this file's).
Map<String, Object?> _snapshotEnvelope({
  required String sessionId,
  required String messageId,
  required String sentAt,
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
    'revision': 5,
    'status': WatchSessionStatus.active,
    'currentExerciseIndex': currentExerciseIndex,
    'exercises': exercises,
    'entries': entries,
    'timers': <String, Object?>{},
  },
};

/// One set entry the phone carries on a snapshot, the shape
/// `test/wear_position_echo_test.dart`'s `_carriedSet` spells.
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

/// The Alpha / Bravo ladder, the S-31601 fixture: Alpha plans 3 sets, Bravo 2.
List<Map<String, Object?>> _alphaBravoLadder() => [
  _slot('a', name: 'Alpha Press', plannedSetsRows: 3),
  _slot('b', name: 'Bravo Row', plannedSetsRows: 2),
];

void main() {
  group('S-31601..S-31610 the pure rule', () {
    test('S-31601 a set under its plan stays on the slot', () {
      final labels = deriveRestLabels(
        sessionExercises: _alphaBravoLadder(),
        entries: [_entry(WatchObservationKind.set, 'a')],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(labels, 'Alpha Press · Set 1 done', 'Next set: Set 2 of 3');
    });

    test('S-31601 an exercise jumped to with nothing logged says its name and '
        'Set 1', () {
      final labels = deriveRestLabels(
        sessionExercises: _alphaBravoLadder(),
        entries: const [],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(labels, 'Alpha Press', 'Next set: Set 1 of 3');
    });

    test('S-31602 a met plan moves Next to the following exercise', () {
      final labels = deriveRestLabels(
        sessionExercises: _alphaBravoLadder(),
        entries: [
          _entry(WatchObservationKind.set, 'a'),
          _entry(WatchObservationKind.set, 'a'),
          _entry(WatchObservationKind.set, 'a'),
        ],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(
        labels,
        'Alpha Press · Set 3 done',
        'Next exercise: Bravo Row · Set 1 of 2',
        'sx-b',
      );
    });

    test('S-31603 a met following plan is named by name alone', () {
      final labels = deriveRestLabels(
        sessionExercises: _alphaBravoLadder(),
        entries: [
          for (var i = 0; i < 3; i++) _entry(WatchObservationKind.set, 'a'),
          for (var i = 0; i < 2; i++) _entry(WatchObservationKind.set, 'b'),
        ],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(
        labels,
        'Alpha Press · Set 3 done',
        'Next exercise: Bravo Row',
        'sx-b',
      );
    });

    test('S-31604 the wrap: the last is followed by the first', () {
      final met = deriveRestLabels(
        sessionExercises: _alphaBravoLadder(),
        entries: [
          for (var i = 0; i < 3; i++) _entry(WatchObservationKind.set, 'a'),
          for (var i = 0; i < 2; i++) _entry(WatchObservationKind.set, 'b'),
        ],
        currentIndex: 1,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(
        met,
        'Bravo Row · Set 2 done',
        'Next exercise: Alpha Press',
        'sx-a',
      );

      final short = deriveRestLabels(
        sessionExercises: _alphaBravoLadder(),
        entries: [
          _entry(WatchObservationKind.set, 'a'),
          for (var i = 0; i < 2; i++) _entry(WatchObservationKind.set, 'b'),
        ],
        currentIndex: 1,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(
        short,
        'Bravo Row · Set 2 done',
        'Next exercise: Alpha Press · Set 2 of 3',
        'sx-a',
      );
    });

    test('S-31605 one exercise: the unplanned line, then nothing planned', () {
      final unplanned = deriveRestLabels(
        sessionExercises: [_slot('a', name: 'Alpha Press')],
        entries: [_entry(WatchObservationKind.set, 'a')],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(unplanned, 'Alpha Press · Set 1 done', 'Next set: Set 2');

      final met = deriveRestLabels(
        sessionExercises: [_slot('a', name: 'Alpha Press', plannedSetsRows: 3)],
        entries: [
          for (var i = 0; i < 3; i++) _entry(WatchObservationKind.set, 'a'),
        ],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(met, 'Alpha Press · Set 3 done', 'Nothing planned next');
    });

    test('S-31606 a hold counts holds and reads its own word', () {
      final ladder = [
        _slot(
          'c',
          name: 'Charlie Plank',
          capabilities: ['hold', 'time'],
          effortKind: WatchEffortKind.drill,
          plannedEfforts: 3,
        ),
        _slot('b', name: 'Bravo Row', plannedSetsRows: 2),
      ];

      final under = deriveRestLabels(
        sessionExercises: ladder,
        entries: [_entry(WatchObservationKind.hold, 'c')],
        currentIndex: 0,
        effortKind: WatchEffortKind.drill,
      );
      _expectLabels(under, 'Charlie Plank', 'Next set: Hold 2 of 3');

      final met = deriveRestLabels(
        sessionExercises: ladder,
        entries: [
          for (var i = 0; i < 3; i++) _entry(WatchObservationKind.hold, 'c'),
        ],
        currentIndex: 0,
        effortKind: WatchEffortKind.drill,
      );
      _expectLabels(
        met,
        'Charlie Plank',
        'Next exercise: Bravo Row · Set 1 of 2',
        'sx-b',
      );
    });

    test('S-31607 an interval counts intervals and reads its own word', () {
      final ladder = [
        _slot(
          'a',
          name: 'Alpha Ride',
          capabilities: ['time'],
          effortKind: WatchEffortKind.timed,
          plannedEfforts: 2,
        ),
        _slot('b', name: 'Bravo Row', plannedSetsRows: 2),
      ];

      final under = deriveRestLabels(
        sessionExercises: ladder,
        entries: [_entry(WatchObservationKind.timed, 'a')],
        currentIndex: 0,
        effortKind: WatchEffortKind.timed,
        roundNoun: 'Interval',
      );
      _expectLabels(under, 'Alpha Ride', 'Next set: Interval 2 of 2');

      final met = deriveRestLabels(
        sessionExercises: ladder,
        entries: [
          for (var i = 0; i < 2; i++) _entry(WatchObservationKind.timed, 'a'),
        ],
        currentIndex: 0,
        effortKind: WatchEffortKind.timed,
        roundNoun: 'Interval',
      );
      _expectLabels(
        met,
        'Alpha Ride',
        'Next exercise: Bravo Row · Set 1 of 2',
        'sx-b',
      );
    });

    test('S-31608 an unplanned round keeps the period line; a planned round is '
        'counted', () {
      final ladder = [
        _slot(
          'd',
          name: 'Delta Match',
          capabilities: ['rounds'],
          effortKind: WatchEffortKind.round,
        ),
        _slot('b', name: 'Bravo Row', plannedSetsRows: 2),
      ];

      final unplanned = deriveRestLabels(
        sessionExercises: ladder,
        entries: [_entry(WatchObservationKind.round, 'd')],
        currentIndex: 0,
        effortKind: WatchEffortKind.round,
        nextRound: 'Period 2',
        roundNoun: 'Period',
      );
      _expectLabels(unplanned, 'Delta Match', 'Next set: Period 2');

      final planned = deriveRestLabels(
        sessionExercises: [
          _slot(
            'd',
            name: 'Delta Match',
            capabilities: ['rounds'],
            effortKind: WatchEffortKind.round,
            plannedEfforts: 2,
          ),
          _slot('b', name: 'Bravo Row', plannedSetsRows: 2),
        ],
        entries: [_entry(WatchObservationKind.round, 'd')],
        currentIndex: 0,
        effortKind: WatchEffortKind.round,
        nextRound: 'Period 2',
        roundNoun: 'Period',
      );
      _expectLabels(planned, 'Delta Match', 'Next set: Period 2 of 2');
    });

    test('S-31609 an empty ladder and a nameless slot say nothing', () {
      final empty = deriveRestLabels(
        sessionExercises: const [],
        entries: const [],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(empty, 'No exercise', 'Nothing planned next');

      final nameless = deriveRestLabels(
        sessionExercises: [
          {'sessionExerciseId': 'sx-a', 'exerciseId': 'ex-a'},
        ],
        entries: const [],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(nameless, 'No exercise', 'Nothing planned next');
    });

    test('S-31610 a set slot reads plannedSets, a non-set slot reads '
        'plannedEfforts, and the keys never mix', () {
      final setSlot = deriveRestLabels(
        sessionExercises: [
          _slot(
            'a',
            name: 'Alpha Press',
            effortKind: WatchEffortKind.set,
            plannedSetsRows: 3,
            plannedEfforts: 5,
          ),
        ],
        entries: [_entry(WatchObservationKind.set, 'a')],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(
        setSlot,
        'Alpha Press · Set 1 done',
        'Next set: Set 2 of 3',
      );

      final drillSlot = deriveRestLabels(
        sessionExercises: [
          _slot(
            'c',
            name: 'Charlie Plank',
            capabilities: ['hold', 'time'],
            effortKind: WatchEffortKind.drill,
            plannedSetsRows: 3,
            plannedEfforts: 2,
          ),
        ],
        entries: [_entry(WatchObservationKind.hold, 'c')],
        currentIndex: 0,
        effortKind: WatchEffortKind.drill,
      );
      _expectLabels(drillSlot, 'Charlie Plank', 'Next set: Hold 2 of 2');
    });

    test('S-31610 a planless value is the key\'s absence: the slot reads as an '
        'unplanned hold', () {
      for (final planless in [0, 1.5, '3']) {
        final labels = deriveRestLabels(
          sessionExercises: [
            _slot(
              'c',
              name: 'Charlie Plank',
              capabilities: ['hold', 'time'],
              effortKind: WatchEffortKind.drill,
              plannedEfforts: planless,
            ),
            _slot('b', name: 'Bravo Row', plannedSetsRows: 2),
          ],
          entries: [_entry(WatchObservationKind.hold, 'c')],
          currentIndex: 0,
          effortKind: WatchEffortKind.drill,
        );
        _expectLabels(
          labels,
          'Charlie Plank',
          'Next exercise: Bravo Row · Set 1 of 2',
          'sx-b',
          'plannedEfforts $planless is the key\'s absence',
        );
      }
    });

    test('S-31610 an unplanned hold with one effort is done, so Next names it '
        'alone', () {
      final labels = deriveRestLabels(
        sessionExercises: [
          _slot('a', name: 'Alpha Press', plannedSetsRows: 3),
          _slot(
            'c',
            name: 'Charlie Plank',
            capabilities: ['hold', 'time'],
            effortKind: WatchEffortKind.drill,
          ),
        ],
        entries: [
          for (var i = 0; i < 3; i++) _entry(WatchObservationKind.set, 'a'),
          _entry(WatchObservationKind.hold, 'c'),
        ],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(
        labels,
        'Alpha Press · Set 3 done',
        'Next exercise: Charlie Plank',
        'sx-c',
      );
    });

    test(
      'S-31610 an effort past the plan reads as its own last number, and the '
      'line moves on',
      () {
        final labels = deriveRestLabels(
          sessionExercises: _alphaBravoLadder(),
          entries: [
            for (var i = 0; i < 4; i++) _entry(WatchObservationKind.set, 'a'),
          ],
          currentIndex: 0,
          effortKind: WatchEffortKind.set,
        );
        _expectLabels(
          labels,
          'Alpha Press · Set 4 done',
          'Next exercise: Bravo Row · Set 1 of 2',
          'sx-b',
        );
      },
    );
    test('S-31610 a hold carrying only plannedSets is named by its name alone',
        () {
      // Charlie is a drill whose slot carries only `plannedSets`: the set plan
      // is a set slot's key alone, so an unplanned hold with nothing logged is
      // named by its name alone, never with a set count.
      final labels = deriveRestLabels(
        sessionExercises: [
          _slot('a', name: 'Alpha Press', plannedSetsRows: 3),
          _slot(
            'c',
            name: 'Charlie Plank',
            capabilities: ['hold', 'time'],
            effortKind: WatchEffortKind.drill,
            plannedSetsRows: 3,
          ),
        ],
        entries: [
          for (var i = 0; i < 3; i++) _entry(WatchObservationKind.set, 'a'),
        ],
        currentIndex: 0,
        effortKind: WatchEffortKind.set,
      );
      _expectLabels(
        labels,
        'Alpha Press · Set 3 done',
        'Next exercise: Charlie Plank',
        'sx-c',
      );
    });
  });

  group('S-31611, S-31612, S-31615 the engine path (Mock)', () {
    _engineScenarios(({String? name}) => InMemoryWatchSessionStore());
  });

  group('S-31611, S-31612, S-31615 the engine path (Hive)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wear_rest_labels_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _engineScenarios(
      ({String? name}) =>
          HiveWatchSessionStore(name: name ?? 'wear_rest_labels_store'),
    );
  });
}

void _engineScenarios(WatchSessionStore Function({String? name}) newStore) {
  test('S-31611 restLabels reads the engine, and the phone\'s set on a snapshot '
      'moves the line', () async {
    final clock = _Clock(_base);
    var ids = 0;
    final engine = _engine(newStore(name: 's316-11'), clock.call);
    await engine.restore();
    await engine.createSession(
      modality: 'resistance_lifting',
      exercises: _alphaBravoLadder(),
    );
    final surface = _surface(engine, clock, () => 'obs-31611-${ids++}');

    await surface.log();
    expect(
      surface.restLabels,
      const WatchRestLabels(
        now: 'Alpha Press · Set 1 done',
        next: 'Next set: Set 2 of 3',
      ),
    );

    // The phone's own set arrives on a snapshot: it carries the wrist's entry
    // back (re-stated, never doubled) plus one more set for the same slot, and
    // it keeps the session's id with a sentAt later than any earlier snapshot.
    final applied = await engine.applyMessage(
      _snapshotEnvelope(
        sessionId: engine.session!.sessionId,
        messageId: 'snap-31611',
        sentAt: _stamp(_base.add(const Duration(seconds: 30))),
        currentExerciseIndex: 0,
        exercises: _alphaBravoLadder(),
        entries: [
          for (final entry in engine.entries) entry.payload,
          _carriedSet(
            entryId: 'e-phone-31611',
            slotId: 'sx-a',
            reps: 8,
            loadKg: 40.0,
            loggedAt: _stamp(_base.add(const Duration(seconds: 20))),
          ),
        ],
      ),
    );
    expect(applied, isTrue, reason: 'fixture: the snapshot applies');
    expect(
      surface.restLabels,
      const WatchRestLabels(
        now: 'Alpha Press · Set 2 done',
        next: 'Next set: Set 3 of 3',
      ),
    );
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'S-31612 leaveRest moves first and ends the rest after',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's316-12a'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: _alphaBravoLadder(),
      );
      final surface = _surface(engine, clock, () => 'obs-31612a-${ids++}');
      for (var i = 0; i < 3; i++) {
        clock.now = _base.add(Duration(seconds: 10 * i));
        await surface.log();
      }
      expect(surface.isResting, isTrue, reason: 'fixture: a set starts a rest');

      final calls = <String>[];
      final moved = await surface.leaveRest(
        advance: (slotId) async {
          calls.add(slotId);
          expect(
            surface.isResting,
            isTrue,
            reason: 'the rest still runs inside advance',
          );
          // The menu's jump: the recording closure moves the session the way
          // wear_app passes `_menu.jump`.
          return await engine.selectExercise(slotId) != null;
        },
      );
      expect(calls, ['sx-b']);
      expect(moved, 'sx-b');
      expect(
        surface.isResting,
        isFalse,
        reason: 'the rest ended after the move',
      );
      expect(engine.currentExercise?['sessionExerciseId'], 'sx-b');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31612 a refused jump keeps the exercise and still ends the rest',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's316-12b'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: _alphaBravoLadder(),
      );
      final surface = _surface(engine, clock, () => 'obs-31612b-${ids++}');
      for (var i = 0; i < 3; i++) {
        clock.now = _base.add(Duration(seconds: 10 * i));
        await surface.log();
      }

      final calls = <String>[];
      final moved = await surface.leaveRest(
        advance: (slotId) async {
          calls.add(slotId);
          return false;
        },
      );
      expect(calls, ['sx-b']);
      expect(moved, isNull);
      expect(engine.currentExercise?['sessionExerciseId'], 'sx-a');
      expect(surface.isResting, isFalse);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31612 with sets left, Next never jumps',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final engine = _engine(newStore(name: 's316-12c'), clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: _alphaBravoLadder(),
      );
      final surface = _surface(engine, clock, () => 'obs-31612c-${ids++}');
      await surface.log();

      final calls = <String>[];
      final moved = await surface.leaveRest(
        advance: (slotId) async {
          calls.add(slotId);
          return true;
        },
      );
      expect(calls, isEmpty);
      expect(moved, isNull);
      expect(engine.currentExercise?['sessionExerciseId'], 'sx-a');
      expect(surface.isResting, isFalse);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test('S-31615 the plan keys survive the store: the S-31601 lines after a '
      'restore', () async {
    final clock = _Clock(_base);
    var ids = 0;
    final store = newStore(name: 's316-15a');
    final engine = _engine(store, clock.call);
    await engine.restore();
    await engine.createSession(
      modality: 'resistance_lifting',
      exercises: _alphaBravoLadder(),
    );
    final surface = _surface(engine, clock, () => 'obs-31615a-${ids++}');
    await surface.log();

    final restored = _engine(store, clock.call);
    await restored.restore();
    final restoredSurface = _surface(
      restored,
      clock,
      () => 'obs-31615a-r-${ids++}',
    );
    expect(
      restoredSurface.restLabels,
      const WatchRestLabels(
        now: 'Alpha Press · Set 1 done',
        next: 'Next set: Set 2 of 3',
      ),
    );
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'S-31615 the plan keys survive the store: the S-31606 hold lines after a '
    'restore',
    () async {
      final clock = _Clock(_base);
      var ids = 0;
      final store = newStore(name: 's316-15b');
      final engine = _engine(store, clock.call);
      await engine.restore();
      await engine.createSession(
        modality: 'isometric_stretching',
        exercises: [
          _slot(
            'c',
            name: 'Charlie Plank',
            capabilities: ['hold', 'time'],
            effortKind: WatchEffortKind.drill,
            plannedEfforts: 3,
          ),
          _slot('b', name: 'Bravo Row', plannedSetsRows: 2),
        ],
      );
      final surface = _surface(engine, clock, () => 'obs-31615b-${ids++}');
      await surface.startWork();
      clock.now = clock.now.add(const Duration(seconds: 12));
      await surface.log();

      final restored = _engine(store, clock.call);
      await restored.restore();
      final restoredSurface = _surface(
        restored,
        clock,
        () => 'obs-31615b-r-${ids++}',
      );
      expect(
        restoredSurface.restLabels,
        const WatchRestLabels(
          now: 'Charlie Plank',
          next: 'Next set: Hold 2 of 3',
        ),
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'S-31608 the state names the round the way the modality does',
    () async {
      const slot = {
        'sessionExerciseId': 'sx-m',
        'exerciseId': 'ex-m',
        'name': 'Delta Match',
        'effortKind': 'round',
        'capabilities': ['time', 'rounds'],
      };
      final cases = <(String, String?, String)>[
        ('s316-08a', 'sports', 'Next set: Period 2'),
        ('s316-08b', 'cardio_endurance', 'Next set: Interval 2'),
        ('s316-08c', null, 'Next set: Round 2'),
      ];
      for (final (name, modality, next) in cases) {
        final clock = _Clock(_base);
        final engine = _engine(newStore(name: name), clock.call);
        await engine.restore();
        await engine.createSession(modality: modality, exercises: [slot]);
        final surface = _surface(engine, clock, () => 'obs-31608-$name');
        await surface.startWork();
        clock.now = clock.now.add(const Duration(minutes: 3));
        await surface.log();
        // A logged round starts a count-up rest now, never the next
        // countdown; restLabels is derived from the entries either way.
        expect(
          engine.timerFor(WatchTimerKind.round)?.state,
          WatchTimerState.stopped,
          reason: 'the round clock stopped at the log',
        );
        expect(
          engine.timerFor(WatchTimerKind.rest)?.state,
          WatchTimerState.running,
          reason: 'the log starts a rest instead of the next countdown',
        );
        expect(
          surface.restLabels,
          WatchRestLabels(now: 'Delta Match', next: next),
          reason: 'modality $modality',
        );
      }
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
