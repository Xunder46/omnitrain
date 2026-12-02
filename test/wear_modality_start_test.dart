// The modality start: the grid's cells, the effort kind each modality logs as,
// and the start paths a tap drives (plan 314, S-31401..S-31407).
//
// Scenario mapping:
//   S-31401 the cells are the contract's rows
//           (`watch/contract/watch_modality_start_contract.json`): keys,
//           labels, hexes, order, and the spoken sentence
//   S-31402 forModality names each modality's kind, and nothing for no
//           modality or a key the table does not name
//   S-31403 a tap creates nothing: pending only, no session, no frame, no row
//   S-31404 the pick starts a session that carries the modality (one test per
//           modality): one slot, the modality's kind, no `session_started`,
//           the frame types a free start emits, and a relaunch restores it
//   S-31405 the live-session rule, arm by arm: (a) a live session with an
//           exercise takes the pick and keeps its modality, (b) an empty live
//           session is filled in place, (c) an ended session does not hold
//           the slot
//   S-31406 cancelEmptyFreeWorkout gives up only an empty active session:
//           (a) empty active, (b) with an exercise, (c) ended, (d) none
//   S-31407 an exercise added to a session logs as its modality's kind: (a)
//           the two adds into modality sessions, (b) a no-modality session
//           names no kind, (c) an explicit kind wins
//
// Plain `test()` throughout. The data scenarios run under the in-memory store
// and under Hive in a temp directory; a relaunch closes and reopens the Hive
// boxes by the same name. The harness is the one of
// `test/wear_planned_down_test.dart`, with a counting session id so a second
// session in one test has its own id.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain/core/constants/modality_config.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/core/utils/watch_reference_sync.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/start/watch_modality_start.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';

const String _protocolRoot = 'watch/sync_protocol';

/// The wrist's clock: a LOCAL 10:00 converted, so `toLocal()` lands on local
/// 10:00 of 2026-11-23 on every machine (the harness of
/// `test/wear_planned_down_test.dart`).
final DateTime _now = DateTime(2026, 11, 23, 10).toUtc();

/// Deterministic clock: nothing asserted here reads `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

/// The shared schemas, keyed the way `$ref` addresses them
/// (`test/wear_planned_down_test.dart` `_validator`).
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

/// The catalog exercises of the scenarios: one time-capable, one
/// sets/reps/load, one hold (plan 314's fixture list).
const WatchCatalogExercise _e1 = WatchCatalogExercise(
  exerciseId: 'e1',
  name: 'Easy Run',
  capabilities: ['time'],
);
const WatchCatalogExercise _e2 = WatchCatalogExercise(
  exerciseId: 'e2',
  name: 'Bench',
  capabilities: ['sets', 'reps', 'load'],
);
const WatchCatalogExercise _e3 = WatchCatalogExercise(
  exerciseId: 'e3',
  name: 'Plank',
  capabilities: ['hold'],
);

/// The kind each modality's session logs as, written out per case.
const Map<String, String> _kindOf = {
  'cardio_endurance': 'timed',
  'resistance_lifting': 'set',
  'isometric_stretching': 'drill',
  'sports': 'round',
};

List<Map<String, Object?>> _framesOf(
  List<Map<String, Object?>> frames,
  String type,
) => [
  for (final frame in frames)
    if (frame['type'] == type) frame,
];

/// `watch/contract/watch_modality_start_contract.json`, parsed.
Map<String, Object?> _contract() {
  final file = File(
    '${Directory.current.path}/watch/contract/'
    'watch_modality_start_contract.json',
  );
  return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
}

/// How the two groups build a store, remembered per scenario so a relaunch can
/// come back to the same storage (`test/wear_planned_down_test.dart` `_Env`).
class _Env {
  _Env(this.newStore);

  final WatchSessionStore Function({String? name}) newStore;
  String? lastName;
  WatchSessionStore? _lastStore;

  WatchSessionStore store({String? name}) {
    lastName = name ?? lastName ?? 'watch_session_modality';
    return _lastStore = newStore(name: lastName);
  }

  Future<WatchSessionStore> storeAgain() async {
    final last = _lastStore;
    if (last is HiveWatchSessionStore) {
      await Hive.close();
      return _lastStore = newStore(name: lastName);
    }
    return last!;
  }
}

/// One watch: a fixed clock, a store, the emitted frames, and the engine and
/// paths built over them (`test/wear_planned_down_test.dart` `_Harness`, with
/// a COUNTING session id: a second session in one test has its own id).
class _Harness {
  _Harness(
    _Env env, {
    String? name,
    SyncProtocolValidator Function()? validator,
  }) : this._(
         env,
         _Clock(_now),
         env.store(name: name),
         validator ?? _validator,
       );

  _Harness._(this.env, this.clock, this.store, this.validator);

  final _Env env;
  final _Clock clock;
  final WatchSessionStore store;
  final SyncProtocolValidator Function() validator;
  final List<Map<String, Object?>> frames = [];
  int _ids = 0;
  int _sessions = 0;

  WatchSessionEngine newEngine() => WatchSessionEngine(
    store,
    onEmit: frames.add,
    validator: validator(),
    clock: clock.call,
    idFactory: () => 'rec-${++_ids}',
    sessionIdFactory: () => 's-${++_sessions}',
  );

  WatchSessionStartPaths newPaths(WatchSessionEngine engine) =>
      WatchSessionStartPaths(
        engine: engine,
        store: store,
        validator: validator(),
        clock: clock.call,
        idFactory: () => 'cat-${++_ids}',
      );

  /// A fresh engine and paths over the same storage — a relaunch, not a
  /// hand-over. On Hive the boxes are closed and reopened by the same name.
  Future<_Harness> relaunch() async =>
      _Harness._(env, clock, await env.storeAgain(), validator);
}

void _scenarios(WatchSessionStore Function({String? name}) newStore) {
  group('S-31403 a tap creates nothing', () {
    test('S-31403 a tap creates nothing', () async {
      final harness = _Harness(_Env(newStore));
      final engine = harness.newEngine();
      final paths = harness.newPaths(engine);

      paths.beginModalityStart('sports');

      expect(paths.pendingModalityStart, 'sports');
      expect(engine.session, isNull);
      expect(harness.frames, isEmpty);
      expect((await harness.store.readAll()).sessions, isEmpty);

      paths.cancelModalityStart();

      expect(paths.pendingModalityStart, isNull);
    });
  });

  group('S-31404 the pick starts a session that carries the modality', () {
    for (final entry in _kindOf.entries) {
      final modality = entry.key;
      final kind = entry.value;

      test('S-31404 the pick starts a session that carries the modality '
          '($modality)', () async {
        final harness = _Harness(_Env(newStore));
        final engine = harness.newEngine();
        final paths = harness.newPaths(engine);

        paths.beginModalityStart(modality);
        final session = await paths.startModalityWorkout(modality, _e1);

        expect(session.modality, modality);
        expect(engine.session!.sessionId, session.sessionId);
        expect(session.exercises, hasLength(1));
        final slot = session.exercises.single;
        expect(slot['exerciseId'], 'e1');
        expect(slot['effortKind'], kind);
        // The slot id the paths' own factory minted: `sx-<exercise>` and the
        // catalog token, kept whole by the session token's 8-character rule.
        final parts = (slot['sessionExerciseId']! as String).split('~');
        expect(parts, hasLength(2));
        expect(parts[0], 'sx-e1');
        expect(parts[1], startsWith('cat-'));

        expect(paths.pendingModalityStart, isNull);
        expect(_framesOf(harness.frames, 'session_started'), isEmpty);

        // The frames are the start's own lifecycle and snapshot — the types
        // a free start emits on a fresh harness of the same kind. Its own
        // box name: rows are keyed by record id, and the two harnesses mint
        // the same ones.
        final fresh = _Harness(
          _Env(newStore),
          name: 'watch_session_modality_other',
        );
        final freshPaths = fresh.newPaths(fresh.newEngine());
        await freshPaths.startFreeWorkout();
        expect(
          [for (final frame in harness.frames) frame['type']],
          [for (final frame in fresh.frames) frame['type']],
        );

        // A relaunch restores the session as it was.
        final relaunched = await harness.relaunch();
        final relaunchedEngine = relaunched.newEngine();
        await relaunchedEngine.restore();
        expect(relaunchedEngine.session!.modality, modality);
        expect(relaunchedEngine.session!.exercises, session.exercises);
      });
    }
  });

  group('S-31405 the live-session rule, arm by arm', () {
    test(
      'S-31405a a live session with an exercise takes the pick and keeps its '
      'modality',
      () async {
        final harness = _Harness(_Env(newStore));
        final engine = harness.newEngine();
        final paths = harness.newPaths(engine);

        final first = await paths.startModalityWorkout(
          'resistance_lifting',
          _e2,
        );
        final second = await paths.startModalityWorkout('sports', _e3);

        expect(second.sessionId, first.sessionId);
        expect(
          [for (final slot in second.exercises) slot['exerciseId']],
          ['e2', 'e3'],
        );
        expect(second.modality, 'resistance_lifting');
        expect(second.exercises[1]['effortKind'], 'round');
        expect(engine.session!.sessionId, first.sessionId);
      },
    );

    test('S-31405b an empty live session is filled in place', () async {
      final harness = _Harness(_Env(newStore));
      final engine = harness.newEngine();
      final paths = harness.newPaths(engine);

      final free = await paths.startFreeWorkout();
      final filled = await paths.startModalityWorkout('cardio_endurance', _e1);

      expect(filled.sessionId, free.sessionId);
      expect(filled.exercises, hasLength(1));
      expect(filled.exercises.single['exerciseId'], 'e1');
      expect(filled.exercises.single['effortKind'], 'timed');
      expect(filled.modality, isNull);
    });

    test('S-31405c an ended session does not hold the slot', () async {
      final harness = _Harness(_Env(newStore));
      final engine = harness.newEngine();
      final paths = harness.newPaths(engine);

      final first = await paths.startModalityWorkout('cardio_endurance', _e1);
      await engine.abandonSession();
      final second = await paths.startModalityWorkout('sports', _e3);

      expect(second.sessionId, isNot(first.sessionId));
      expect(second.modality, 'sports');
      expect(second.exercises, hasLength(1));
      expect(second.exercises.single['exerciseId'], 'e3');
      expect(second.exercises.single['effortKind'], 'round');
    });
  });

  group(
    'S-31406 cancelEmptyFreeWorkout gives up only an empty active session',
    () {
      test('S-31406a an empty active session is given up', () async {
        final harness = _Harness(_Env(newStore));
        final engine = harness.newEngine();
        final paths = harness.newPaths(engine);

        await paths.startFreeWorkout();
        harness.frames.clear();

        expect(await paths.cancelEmptyFreeWorkout(), isTrue);
        expect(engine.session!.status, WatchSessionStatus.abandoned);
        final lifecycle = _framesOf(harness.frames, 'session_lifecycle');
        expect(lifecycle, hasLength(1));
        expect((lifecycle.single['payload']! as Map)['state'], 'abandoned');
      });

      test('S-31406b a session with an exercise is kept active', () async {
        final harness = _Harness(_Env(newStore));
        final engine = harness.newEngine();
        final paths = harness.newPaths(engine);

        await paths.startModalityWorkout('sports', _e3);
        harness.frames.clear();

        expect(await paths.cancelEmptyFreeWorkout(), isFalse);
        expect(engine.session!.status, WatchSessionStatus.active);
        expect(engine.session!.exercises, hasLength(1));
        expect(harness.frames, isEmpty);
      });

      test('S-31406c an ended session is left alone', () async {
        final harness = _Harness(_Env(newStore));
        final engine = harness.newEngine();
        final paths = harness.newPaths(engine);

        await paths.startFreeWorkout();
        await engine.abandonSession();
        harness.frames.clear();

        expect(await paths.cancelEmptyFreeWorkout(), isFalse);
        expect(harness.frames, isEmpty);
      });

      test('S-31406d no session is left alone', () async {
        final harness = _Harness(_Env(newStore));
        final engine = harness.newEngine();
        final paths = harness.newPaths(engine);

        expect(await paths.cancelEmptyFreeWorkout(), isFalse);
        expect(engine.session, isNull);
      });
    },
  );

  group(
    'S-31407 an exercise added to a session logs as its modality\'s kind',
    () {
      test(
        'S-31407a an added exercise takes the session modality\'s kind',
        () async {
          final harness = _Harness(_Env(newStore));
          final engine = harness.newEngine();
          final paths = harness.newPaths(engine);

          await paths.startModalityWorkout('resistance_lifting', _e2);
          final picked = await paths.addExerciseToSession(_e1);
          expect(picked.exercises.last['effortKind'], 'set');

          // The same rule for the menu's add-at-end, in a fresh `sports` session
          // started the same way. Its own box name: rows are keyed by record id,
          // and the two harnesses mint the same ones.
          final fresh = _Harness(
            _Env(newStore),
            name: 'watch_session_modality_other',
          );
          final freshEngine = fresh.newEngine();
          final freshPaths = fresh.newPaths(freshEngine);
          await freshPaths.startModalityWorkout('sports', _e2);
          final atEnd = await freshPaths.addExerciseToEnd(_e3);
          expect(atEnd.exercises.last['effortKind'], 'round');
        },
      );

      test('S-31407b a no-modality session\'s slot names no kind', () async {
        final harness = _Harness(_Env(newStore));
        final engine = harness.newEngine();
        final paths = harness.newPaths(engine);

        await paths.startFreeWorkout();
        final picked = await paths.addExerciseToSession(_e1);
        expect(picked.exercises.last.containsKey('effortKind'), isFalse);

        final fresh = _Harness(
          _Env(newStore),
          name: 'watch_session_modality_other',
        );
        final freshEngine = fresh.newEngine();
        final freshPaths = fresh.newPaths(freshEngine);
        await freshPaths.startFreeWorkout();
        final atEnd = await freshPaths.addExerciseToEnd(_e2);
        expect(atEnd.exercises.last.containsKey('effortKind'), isFalse);
      });

      test('S-31407c an explicit effortKind wins', () async {
        final harness = _Harness(_Env(newStore));
        final engine = harness.newEngine();
        final paths = harness.newPaths(engine);

        await paths.startModalityWorkout('resistance_lifting', _e2);
        final picked = await paths.addExerciseToSession(
          _e1,
          effortKind: 'timed',
        );
        expect(picked.exercises.last['effortKind'], 'timed');
      });
    },
  );
}

void main() {
  group('S-31401/2 the grid and the effort-kind table, with no store', () {
    test('S-31401 the cells are the contract\'s rows', () {
      final rows = (_contract()['gridOrder']! as List)
          .cast<Map<String, Object?>>();
      final cells = WatchModalityStart.cells;

      expect(cells.length, 4);
      expect(rows.length, 4);
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        final cell = cells[i];
        expect(cell.key, row['key']);
        expect(cell.label, row['label']);
        expect(WatchReferenceSync.accentHexOf(cell.color), row['hex']);
      }

      final pattern = _contract()['startSurfaceSentence']! as String;
      expect(pattern, 'Start <Label> workout');
      expect(
        WatchModalityStart.startSentence('Cardio'),
        pattern.replaceFirst('<Label>', 'Cardio'),
      );
      expect(
        WatchModalityStart.startSentence('Cardio'),
        'Start Cardio workout',
      );
    });

    test('S-31402 forModality names each modality\'s kind', () {
      expect(WatchEffortKind.forModality('cardio_endurance'), 'timed');
      expect(WatchEffortKind.forModality('resistance_lifting'), 'set');
      expect(WatchEffortKind.forModality('isometric_stretching'), 'drill');
      expect(WatchEffortKind.forModality('sports'), 'round');
      expect(
        WatchEffortKind.forModality('cardio_endurance'),
        ModalityConfig.configs['cardio_endurance']!.effortKind,
      );
      expect(
        WatchEffortKind.forModality('resistance_lifting'),
        ModalityConfig.configs['resistance_lifting']!.effortKind,
      );
      expect(
        WatchEffortKind.forModality('isometric_stretching'),
        ModalityConfig.configs['isometric_stretching']!.effortKind,
      );
      expect(
        WatchEffortKind.forModality('sports'),
        ModalityConfig.configs['sports']!.effortKind,
      );

      expect(WatchEffortKind.forModality(null), isNull);
      expect(WatchEffortKind.forModality('free'), isNull);
      expect(WatchEffortKind.forModality('walking'), isNull);
    });
  });

  group('Mock', () {
    _scenarios(({String? name}) => InMemoryWatchSessionStore());
  });

  group('Hive', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wear_modality_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _scenarios(
      ({String? name}) =>
          HiveWatchSessionStore(name: name ?? 'watch_session_modality'),
    );
  });
}
