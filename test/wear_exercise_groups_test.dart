// The exercise groups the picker's list is read in, the list's modality and
// the recommendation the list carries (plan 315, S-31501..S-31505).
//
// Scenario mapping:
//   S-31501 the groups are a stable partition with the phone's words
//   S-31502a..e each arm of the "titled only when both are non-empty" guard
//   S-31503 carrying replaces only the recommendation
//   S-31504a..g each arm of the `listModality` rule
//   S-31504h an empty-string modality counts as none
//   S-31505 a recent exercise carries the phone's recommendation
//   S-31505b an exercise only a recent knows keeps its own list
//   S-31505c the routine catalog's fallback does not override the phone's list
//   S-31505d the routine catalog's fallback gives a recommendation too
//
// The pure scenarios run plain, before the store groups; the stored ones run
// under the in-memory store and under Hive in a temp directory.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/start/watch_exercise_groups.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';

const String _protocolRoot = 'watch/sync_protocol';

final DateTime _g1 = DateTime.utc(2026, 1, 5, 10);

class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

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

Map<String, Object?> _batchEnvelope({
  required String version,
  required int index,
  required int batchCount,
  required int totalCount,
  required DateTime generatedAt,
  required List<Map<String, Object?>> exercises,
}) => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-exercises-$version-$index',
  'type': 'exercises_down',
  'origin': 'phone',
  'sentAt': utcIso(generatedAt),
  'payload': <String, Object?>{
    'generatedAt': utcIso(generatedAt),
    'catalogVersion': version,
    'batchIndex': index,
    'batchCount': batchCount,
    'totalCount': totalCount,
    'exercises': exercises,
  },
};

Map<String, Object?> _exercise(String id) {
  const names = <String, String>{
    'x1': 'Alpha',
    'x2': 'Bravo',
    'x3': 'Charlie',
    'x4': 'Delta',
  };
  const recommended = <String, List<String>>{
    'x1': ['cardio_endurance'],
    'x3': ['cardio_endurance', 'sports'],
    // The wire enum (envelope.schema.json) has no `mystery` key, so the list
    // carries the fourth valid one; the unknown-key rule is tested purely in
    // S-31502e, where no validator sits between the test and the code.
    'x4': ['isometric_stretching'],
  };
  return <String, Object?>{
    'exerciseId': id,
    'name': names[id]!,
    'capabilities': const ['time'],
    if (recommended[id] != null) 'recommendedFor': recommended[id],
  };
}

/// `v-g`: one batch holding the whole list, in the order the phone sent it —
/// not the alphabetical one.
Map<String, Object?> _vgEnvelope() => _batchEnvelope(
  version: 'v-g',
  index: 0,
  batchCount: 1,
  totalCount: 4,
  generatedAt: _g1,
  exercises: [
    _exercise('x2'),
    _exercise('x1'),
    _exercise('x4'),
    _exercise('x3'),
  ],
);

class _Harness {
  _Harness({required this.store}) : clock = _Clock(_g1);

  final _Clock clock;
  final WatchSessionStore store;
  final List<Map<String, Object?>> emitted = [];
  int _ids = 0;
  int _sessions = 0;

  WatchSessionEngine newEngine() => WatchSessionEngine(
    store,
    onEmit: emitted.add,
    validator: _validator(),
    clock: clock.call,
    idFactory: () => 'rec-${++_ids}',
    sessionIdFactory: () => 's-${++_sessions}',
  );

  WatchSessionStartPaths newPaths(WatchSessionEngine engine) =>
      WatchSessionStartPaths(
        engine: engine,
        store: store,
        validator: _validator(),
        clock: clock.call,
        idFactory: () => 'cat-${++_ids}',
      );

  /// A fresh paths over the same storage — a relaunch, not a hand-over.
  WatchSessionStartPaths relaunch() => newPaths(newEngine());
}

List<String> _ids(List<WatchCatalogExercise> exercises) => [
  for (final exercise in exercises) exercise.exerciseId,
];

WatchCatalogExercise _byId(List<WatchCatalogExercise> exercises, String id) =>
    exercises.singleWhere((exercise) => exercise.exerciseId == id);

const _bravo = WatchCatalogExercise(
  exerciseId: 'x2',
  name: 'Bravo',
  capabilities: ['time'],
);
const _alpha = WatchCatalogExercise(
  exerciseId: 'x1',
  name: 'Alpha',
  capabilities: ['time'],
  recommendedFor: ['cardio_endurance'],
);
const _delta = WatchCatalogExercise(
  exerciseId: 'x4',
  name: 'Delta',
  capabilities: ['time'],
  recommendedFor: ['mystery'],
);
const _charlie = WatchCatalogExercise(
  exerciseId: 'x3',
  name: 'Charlie',
  capabilities: ['time'],
  recommendedFor: ['cardio_endurance', 'sports'],
);

/// The four, in the order the phone's list names them.
const _phoneOrder = [_bravo, _alpha, _delta, _charlie];

/// The Alpha a session slot holds: `fromSlot` reads no recommendation off a
/// slot, so a recent is built without one, the way the wrist's own sessions
/// store them.
const _recentAlpha = WatchCatalogExercise(
  exerciseId: 'x1',
  name: 'Alpha',
  capabilities: ['time'],
);

/// The Echo a session slot holds: an exercise only the routine catalog's
/// fallback names, so the wrist's own rows carry no recommendation for it.
const _recentEcho = WatchCatalogExercise(
  exerciseId: 'x5',
  name: 'Echo',
  capabilities: ['time'],
);

/// The Alpha a session slot holds when a test builds the slot itself: the
/// `sessionExercise` shape the engine's slots take, no recommendation.
const _alphaSlot = <String, Object?>{
  'sessionExerciseId': 'slot-x1',
  'exerciseId': 'x1',
  'name': 'Alpha',
  'capabilities': ['time'],
};

void main() {
  group('S-31501/2/3 the groups, the carry, in memory', () {
    test(
      'S-31501 the groups are a stable partition with the phone\'s words',
      () {
        final groups = deriveExerciseGroups(
          _phoneOrder,
          modality: 'cardio_endurance',
        );

        expect(groups, hasLength(2));
        expect(groups[0].title, 'Recommended');
        expect(groups[0].title, WatchExerciseCopy.recommendedGroupTitle);
        expect(_ids(groups[0].exercises), ['x1', 'x3']);
        expect(groups[1].title, 'Other');
        expect(groups[1].title, WatchExerciseCopy.otherGroupTitle);
        expect(_ids(groups[1].exercises), ['x2', 'x4']);
        expect(
          [..._ids(groups[0].exercises), ..._ids(groups[1].exercises)],
          unorderedEquals(['x1', 'x2', 'x3', 'x4']),
          reason: 'the groups together are the input once each, none dropped',
        );
      },
    );

    test('S-31502a a null modality is one untitled group of all four', () {
      final groups = deriveExerciseGroups(_phoneOrder);

      expect(groups, hasLength(1));
      expect(groups.single.title, isNull);
      expect(_ids(groups.single.exercises), ['x2', 'x1', 'x4', 'x3']);
    });

    test(
      'S-31502b a modality nobody recommends is one untitled group of all four',
      () {
        final groups = deriveExerciseGroups(_phoneOrder, modality: 'walking');

        expect(groups, hasLength(1));
        expect(groups.single.title, isNull);
        expect(_ids(groups.single.exercises), ['x2', 'x1', 'x4', 'x3']);
      },
    );

    test(
      'S-31502c a modality everything recommends is one untitled group of all four',
      () {
        final allRecommended = [
          for (final exercise in _phoneOrder)
            exercise.carrying(recommendedFor: const ['cardio_endurance']),
        ];

        final groups = deriveExerciseGroups(
          allRecommended,
          modality: 'cardio_endurance',
        );

        expect(groups, hasLength(1));
        expect(groups.single.title, isNull);
        expect(_ids(groups.single.exercises), ['x2', 'x1', 'x4', 'x3']);
      },
    );

    test('S-31502d an empty list gives no groups at all', () {
      expect(deriveExerciseGroups(const [], modality: 'cardio_endurance'), []);
    });

    test('S-31502e an unknown modality key is a key like any other', () {
      final groups = deriveExerciseGroups(_phoneOrder, modality: 'mystery');

      expect(groups, hasLength(2));
      expect(groups[0].title, 'Recommended');
      expect(_ids(groups[0].exercises), ['x4']);
      expect(groups[1].title, 'Other');
      expect(_ids(groups[1].exercises), ['x2', 'x1', 'x3']);
    });

    test('S-31503 carrying replaces only the recommendation', () {
      final lifted = _alpha.carrying(
        recommendedFor: const ['resistance_lifting'],
      );

      expect(lifted.exerciseId, 'x1');
      expect(lifted.name, 'Alpha');
      expect(lifted.capabilities, ['time']);
      expect(lifted.recommendedFor, ['resistance_lifting']);

      final plain = _alpha.carrying(recommendedFor: []);

      expect(plain.recommendedFor, []);
      expect(
        plain.toJson().containsKey('recommendedFor'),
        isFalse,
        reason: 'an empty recommendation is omitted from the wire form',
      );

      expect(_alpha.recommendedFor, ['cardio_endurance']);
      expect(_alpha.exerciseId, 'x1');
      expect(_alpha.name, 'Alpha');
      expect(_alpha.capabilities, ['time']);
    });
  });

  group('Mock', () {
    _scenarios(({String? name}) => InMemoryWatchSessionStore());
  });

  group('Hive', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wear_groups_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _scenarios(
      ({String? name}) =>
          HiveWatchSessionStore(name: name ?? 'watch_session_groups'),
    );
  });
}

void _scenarios(WatchSessionStore Function({String? name}) newStore) {
  /// The phone's list, applied and active: the engine the paths read through,
  /// and the paths themselves.
  Future<({WatchSessionEngine engine, WatchSessionStartPaths paths})>
  appliedList(_Harness harness) async {
    final engine = harness.newEngine();
    final paths = harness.newPaths(engine);
    final result = await paths.applyExercisesDown(_vgEnvelope());
    expect(
      result.decision.accepted,
      isTrue,
      reason:
          'the fixture envelope must pass the real validator: '
          '${result.decision.rejections}',
    );
    expect(result.activated, isTrue);
    return (engine: engine, paths: paths);
  }

  test('S-31504a nothing pending and no session gives no modality', () async {
    final harness = _Harness(store: newStore());
    final (:engine, :paths) = await appliedList(harness);

    expect(paths.listModality, isNull);
  });

  test(
    'S-31504b a pending start with no session is the pending modality',
    () async {
      final harness = _Harness(store: newStore());
      final (:engine, :paths) = await appliedList(harness);

      paths.beginModalityStart('cardio_endurance');

      expect(paths.listModality, 'cardio_endurance');
    },
  );

  test(
    'S-31504c the pending start wins over a live session that holds nothing',
    () async {
      final harness = _Harness(store: newStore());
      final (:engine, :paths) = await appliedList(harness);

      final held = await engine.createSession(
        modality: 'resistance_lifting',
        exercises: const [],
      );
      expect(held.status, 'active');
      expect(held.exercises, isEmpty);

      paths.beginModalityStart('cardio_endurance');

      expect(paths.listModality, 'cardio_endurance');
    },
  );

  test(
    'S-31504d a live session that holds an exercise ranks by its own modality',
    () async {
      final harness = _Harness(store: newStore());
      final (:engine, :paths) = await appliedList(harness);

      await paths.startModalityWorkout('resistance_lifting', _recentAlpha);
      paths.beginModalityStart('cardio_endurance');

      expect(paths.listModality, 'resistance_lifting');
    },
  );

  test(
    'S-31504e a live session with no pending start is its own modality',
    () async {
      final harness = _Harness(store: newStore());
      final (:engine, :paths) = await appliedList(harness);

      await paths.startModalityWorkout('sports', _recentAlpha);

      expect(paths.listModality, 'sports');
    },
  );

  test('S-31504f an ended session counts as none', () async {
    final harness = _Harness(store: newStore());
    final (:engine, :paths) = await appliedList(harness);

    await paths.startModalityWorkout('sports', _recentAlpha);
    await engine.abandonSession();
    expect(paths.listModality, isNull);

    paths.beginModalityStart('cardio_endurance');
    expect(
      paths.listModality,
      'cardio_endurance',
      reason: 'the pending start wins when no live session holds an exercise',
    );
  });

  test('S-31504g a live session with an empty modality gives none', () async {
    final harness = _Harness(store: newStore());
    final (:engine, :paths) = await appliedList(harness);

    await paths.startFreeWorkout();

    expect(paths.listModality, isNull);
  });

  test('S-31504h1 an empty-string modality with a slot is none', () async {
    final harness = _Harness(store: newStore());
    final (:engine, :paths) = await appliedList(harness);

    final held = await engine.createSession(
      modality: '',
      exercises: [_alphaSlot],
    );
    expect(held.status, 'active');
    expect(held.modality, '');
    expect(held.exercises, hasLength(1));

    expect(paths.listModality, isNull);
  });

  test(
    'S-31504h2 an empty-string modality with a slot is none even pending',
    () async {
      final harness = _Harness(store: newStore());
      final (:engine, :paths) = await appliedList(harness);

      await engine.createSession(modality: '', exercises: [_alphaSlot]);
      paths.beginModalityStart('cardio_endurance');

      expect(
        paths.listModality,
        isNull,
        reason:
            'the session holds an exercise, so it ranks by its own, '
            'which is none',
      );
    },
  );

  test('S-31504h3 an empty empty session is the pending modality', () async {
    final harness = _Harness(store: newStore());
    final (:engine, :paths) = await appliedList(harness);

    final held = await engine.createSession(modality: '', exercises: const []);
    expect(held.status, 'active');

    paths.beginModalityStart('cardio_endurance');

    expect(paths.listModality, 'cardio_endurance');
  });

  test(
    'S-31505 a recent exercise carries the phone\'s recommendation',
    () async {
      final harness = _Harness(store: newStore());
      final (:engine, :paths) = await appliedList(harness);

      // The wrist's own past session: an Alpha slot that carries no
      // recommendation, ended, so `_recentlyUsed` reads it out of the store.
      await paths.startModalityWorkout('resistance_lifting', _recentAlpha);
      await engine.abandonSession();

      final next = harness.relaunch();
      await next.restore();

      final fallback = next.fallbackExercises;
      expect(_byId(fallback, 'x1').recommendedFor, ['cardio_endurance']);
      expect(_byId(fallback, 'x3').recommendedFor, [
        'cardio_endurance',
        'sports',
      ]);
      expect(_byId(fallback, 'x4').recommendedFor, ['isometric_stretching']);
      expect(_byId(fallback, 'x2').recommendedFor, []);

      final fallbackIds = _ids(fallback);
      expect(fallbackIds.first, 'x1', reason: 'the recent comes first');
      expect(
        fallbackIds,
        unorderedEquals(['x1', 'x2', 'x3', 'x4']),
        reason: 'every id once, its order otherwise unchanged',
      );
      expect(_ids(next.addableExercises), ['x1', 'x2', 'x3', 'x4']);
    },
  );

  test('S-31505b an exercise only a recent knows keeps its own list', () async {
    final harness = _Harness(store: newStore());
    final (:engine, :paths) = await appliedList(harness);

    await paths.startModalityWorkout(
      'resistance_lifting',
      const WatchCatalogExercise(
        exerciseId: 'x9',
        name: 'Zulu',
        capabilities: ['time'],
      ),
    );
    await engine.abandonSession();

    final next = harness.relaunch();
    await next.restore();

    expect(_byId(next.fallbackExercises, 'x9').recommendedFor, []);
  });

  test(
    'S-31505c the routine catalog\'s fallback does not override the phone\'s list',
    () async {
      final harness = _Harness(store: newStore());
      final (:engine, :paths) = await appliedList(harness);

      final catalog = await paths.applyRoutinesDown(_routinesDown());
      expect(catalog.decision.accepted, isTrue);
      expect(catalog.applied, isTrue);

      await paths.startModalityWorkout('resistance_lifting', _recentAlpha);
      await engine.abandonSession();

      final next = harness.relaunch();
      await next.restore();

      expect(
        _byId(next.fallbackExercises, 'x3').recommendedFor,
        ['cardio_endurance', 'sports'],
        reason: 'the phone list\'s mention is the first one and wins',
      );
    },
  );

  test(
    'S-31505d the routine catalog\'s fallback gives a recommendation too',
    () async {
      final harness = _Harness(store: newStore());
      final (:engine, :paths) = await appliedList(harness);

      final catalog = await paths.applyRoutinesDown(_echoRoutinesDown());
      expect(
        catalog.decision.accepted,
        isTrue,
        reason: catalog.decision.rejections.toString(),
      );
      expect(catalog.applied, isTrue);

      // The wrist's own past session on x5, built without a recommendation —
      // the way S-31505 makes a recent — so the recent comes first in the
      // list.
      await paths.startModalityWorkout('resistance_lifting', _recentEcho);
      await engine.abandonSession();

      final next = harness.relaunch();
      await next.restore();

      expect(
        _byId(next.fallbackExercises, 'x5').recommendedFor,
        ['sports'],
        reason:
            'the routine catalog\'s fallback is a source of '
            'recommendations too, once the phone\'s list is silent',
      );
      expect(_byId(next.addableExercises, 'x5').recommendedFor, ['sports']);
    },
  );
}

/// One `routines_down` whose fallback names Charlie with an EMPTY
/// recommendation, and whose one routine needs Charlie — the smallest message
/// the validator accepts with a routine in it.
Map<String, Object?> _routinesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-groups',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': utcIso(_g1),
  'payload': <String, Object?>{
    'generatedAt': utcIso(_g1),
    'routines': <Object?>[
      <String, Object?>{
        'routineId': 'routine-groups',
        'name': 'Group Routine',
        'updatedAt': utcIso(_g1),
        'segments': <Object?>[
          <String, Object?>{
            'segmentId': 'seg-groups',
            'name': 'Main',
            'efforts': <Object?>[
              <String, Object?>{
                'effortId': 'eff-groups',
                'exerciseId': 'x3',
                'exerciseName': 'Charlie',
                'effortKind': 'set',
                'capabilities': const ['sets', 'reps', 'load'],
                'targets': <String, Object?>{'sets': 3, 'reps': 5},
              },
            ],
          },
        ],
      },
    ],
    'fallbackExercises': <Object?>[
      <String, Object?>{
        'exerciseId': 'x3',
        'name': 'Charlie',
        'capabilities': const ['time'],
      },
    ],
  },
};

/// One `routines_down` whose one routine needs Echo (`x5`, an exercise the
/// phone's `exercises_down` list does not name) and whose fallback names Echo
/// WITH a recommendation — the routine catalog's fallback is then the only
/// mention of a recommendation for the id.
Map<String, Object?> _echoRoutinesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-echo',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': utcIso(_g1),
  'payload': <String, Object?>{
    'generatedAt': utcIso(_g1),
    'routines': <Object?>[
      <String, Object?>{
        'routineId': 'routine-echo',
        'name': 'Echo Routine',
        'updatedAt': utcIso(_g1),
        'segments': <Object?>[
          <String, Object?>{
            'segmentId': 'seg-echo',
            'name': 'Main',
            'efforts': <Object?>[
              <String, Object?>{
                'effortId': 'eff-echo',
                'exerciseId': 'x5',
                'exerciseName': 'Echo',
                'effortKind': 'set',
                'capabilities': const ['sets', 'reps', 'load'],
                'targets': <String, Object?>{'sets': 3, 'reps': 5},
              },
            ],
          },
        ],
      },
    ],
    'fallbackExercises': <Object?>[
      <String, Object?>{
        'exerciseId': 'x5',
        'name': 'Echo',
        'capabilities': const ['time'],
        'recommendedFor': const ['sports'],
      },
    ],
  },
};
