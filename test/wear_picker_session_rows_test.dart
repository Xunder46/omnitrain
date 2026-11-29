// Plan 340 group B: the picker's leading session rows and the two lists that
// read them (S-34017, S-34003, S-34018).
//
// The production change under test is `inSessionRows` /
// `availablePickerExercises` / `selectExercise` on
// `lib/watch/start/watch_session_start_paths.dart` and the leading rows,
// `_select` and `keepPosition` on `lib/watch/start/watch_exercise_picker.dart`.
// Each test name carries the scenario id it is meant to keep alive when the
// lead mutates one of those lines.
//
// Mock-first: an in-memory store, a fixed fallback list handed to the paths
// (no catalog, no radio, no platform channels), and never a real
// `Future.delayed` inside `testWidgets`; every state the screen reads is
// arranged with awaits BEFORE the first `pumpWidget`, and every wait is an
// explicit `pump` with a duration (`pumpAndSettle` is never used — the picker
// is a pushed route and a route transition plus timers never settle here).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_exercise_picker.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';

/// The paths over a fixed three-exercise fallback list: `Bench`, `Row`,
/// `Squat` — ids `ex-bench` / `ex-row` / `ex-squat`, ids no engine default
/// mints. `addableExercises` sorts the list A to Z, so the order is Bench,
/// Row, Squat.
class _Paths extends WatchSessionStartPaths {
  _Paths({required super.engine, required super.store});

  /// How many times a pick on the workout's own row reached the paths.
  int selects = 0;

  @override
  Future<WatchSessionRecord?> selectExercise(String slotId) {
    selects++;
    return super.selectExercise(slotId);
  }

  @override
  List<WatchCatalogExercise> get fallbackExercises => const [
    WatchCatalogExercise(
      exerciseId: 'ex-bench',
      name: 'Bench',
      capabilities: <String>['sets', 'reps', 'load'],
    ),
    WatchCatalogExercise(
      exerciseId: 'ex-row',
      name: 'Row',
      capabilities: <String>['sets', 'reps', 'load'],
    ),
    WatchCatalogExercise(
      exerciseId: 'ex-squat',
      name: 'Squat',
      capabilities: <String>['sets', 'reps', 'load'],
    ),
  ];
}

Map<String, Object?> _slot(String slotId, String exerciseId, String name) =>
    <String, Object?>{
      'sessionExerciseId': slotId,
      'exerciseId': exerciseId,
      'name': name,
      'capabilities': <String>['reps', 'sets', 'load'],
    };

/// A live two-slot resistance session over a fresh in-memory store: Bench
/// first, then Row — or, with `superset`, a second Bench slot instead.
Future<(_Paths, WatchSessionEngine)> _live({bool superset = false}) async {
  final store = InMemoryWatchSessionStore();
  final engine = WatchSessionEngine(store, onEmit: (_) async {});
  final paths = _Paths(engine: engine, store: store);
  await engine.createSession(
    modality: 'resistance_lifting',
    exercises: <Map<String, Object?>>[
      _slot('sx-bench', 'ex-bench', 'Bench'),
      superset
          ? _slot('sx-bench-2', 'ex-bench', 'Bench')
          : _slot('sx-row', 'ex-row', 'Row'),
    ],
  );
  return (paths, engine);
}

/// The picker screen open at 400x1200 over a live session: a host button
/// pushes it, so a pick's pop is a real pop. Not `pumpAndSettle`.
Future<(_Paths, WatchSessionEngine, List<WatchSessionRecord>)> _openScreen(
  WidgetTester tester, {
  required bool keep,
}) async {
  final (paths, engine) = await _live();
  final captured = <WatchSessionRecord>[];
  tester.view.physicalSize = const Size(400, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => WatchExercisePickerScreen(
                    paths: paths,
                    keepPosition: keep,
                    onExerciseAdded: captured.add,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return (paths, engine, captured);
}

/// Lets a popped picker retire: `pump()` without a duration advances no clock,
/// so no timer can fire here; the stepped frames only walk the route's exit
/// transition out.
Future<void> _afterPop(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    if (find.byType(WatchExercisePickerScreen).evaluate().isEmpty) return;
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    "S-34017 the session's ladder is the leading rows and the list loses what "
    'the ladder holds',
    () async {
      final (paths, _) = await _live();

      final rows = paths.inSessionRows;
      expect(rows, hasLength(2));
      expect([for (final row in rows) row.slotId], ['sx-bench', 'sx-row']);
      expect([for (final row in rows) row.exercise.name], ['Bench', 'Row']);
      expect(
        [for (final exercise in paths.availablePickerExercises) exercise.name],
        ['Squat'],
      );
    },
  );

  test('S-34017 no running workout: no leading rows, the whole list', () async {
    final bareStore = InMemoryWatchSessionStore();
    final bareEngine = WatchSessionEngine(bareStore, onEmit: (_) async {});
    final bare = _Paths(engine: bareEngine, store: bareStore);
    expect(bare.inSessionRows, isEmpty);
    expect(
      [for (final exercise in bare.availablePickerExercises) exercise.name],
      [for (final exercise in bare.addableExercises) exercise.name],
      reason: 'nothing is on the ladder, so the picker offers the whole list',
    );
    expect(
      [for (final exercise in bare.addableExercises) exercise.name],
      ['Bench', 'Row', 'Squat'],
    );

    // A completed workout lends no rows either: only a live ACTIVE session
    // does.
    final (paths, engine) = await _live();
    await engine.finishSession();
    expect(paths.inSessionRows, isEmpty);
    expect(
      [for (final exercise in paths.availablePickerExercises) exercise.name],
      ['Bench', 'Row', 'Squat'],
    );
  });

  test('S-34017 a superset keeps a row per slot', () async {
    final (paths, _) = await _live(superset: true);

    final rows = paths.inSessionRows;
    expect(rows, hasLength(2));
    expect([for (final row in rows) row.slotId], ['sx-bench', 'sx-bench-2']);
    expect([for (final row in rows) row.exercise.name], ['Bench', 'Bench']);
    expect(
      [for (final exercise in paths.availablePickerExercises) exercise.name],
      ['Row', 'Squat'],
      reason: 'Bench is on the ladder once; it is offered once, not twice',
    );
  });

  test(
    'S-34017 selectExercise moves to a held slot and refuses a gone one',
    () async {
      final (paths, engine) = await _live();

      final moved = await paths.selectExercise('sx-row');
      expect(moved, isNotNull);
      expect(moved!.currentExerciseIndex, 1);
      expect(engine.session!.exercises.length, 2);

      final refused = await paths.selectExercise('sx-nope');
      expect(refused, isNull);
      expect(engine.session!.currentExerciseIndex, 1);

      // No session at all: null, and nothing thrown.
      final bareStore = InMemoryWatchSessionStore();
      final bareEngine = WatchSessionEngine(bareStore, onEmit: (_) async {});
      final bare = _Paths(engine: bareEngine, store: bareStore);
      expect(await bare.selectExercise('sx-row'), isNull);

      // An ended session is no live one: null, and the stored row keeps the
      // position it was left at.
      await engine.finishSession();
      final ended = engine.session!.currentExerciseIndex;
      expect(await paths.selectExercise('sx-row'), isNull);
      expect(engine.session!.currentExerciseIndex, ended);
    },
  );

  testWidgets("S-34003 the picker lists the workout's own rows first and never "
      're-offers one', (tester) async {
    await _openScreen(tester, keep: false);

    expect(find.text('Bench'), findsOneWidget);
    expect(find.text('Row'), findsOneWidget);
    expect(find.text('Squat'), findsOneWidget);

    final benchTop = tester.getTopLeft(find.text('Bench')).dy;
    final rowTop = tester.getTopLeft(find.text('Row')).dy;
    final squatTop = tester.getTopLeft(find.text('Squat')).dy;
    expect(benchTop, lessThan(rowTop));
    expect(rowTop, lessThan(squatTop));

    // The workout's own rows are the prominent ones; the plain list is not.
    expect(
      find.ancestor(
        of: find.text('Bench'),
        matching: find.byType(FilledButton),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: find.text('Row'), matching: find.byType(FilledButton)),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.text('Squat'),
        matching: find.byType(OutlinedButton),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    "S-34003 a tap on the workout's own row moves to it and adds nothing",
    (tester) async {
      final (_, engine, captured) = await _openScreen(tester, keep: false);

      await tester.tap(find.text('Row'));
      await _afterPop(tester);

      expect(engine.session!.exercises.length, 2);
      expect(engine.session!.currentExerciseIndex, 1);
      expect(captured, hasLength(1));
      expect(
        find.byType(WatchExercisePickerScreen),
        findsNothing,
        reason: 'a pick on the ladder dismisses the list like any pick does',
      );
    },
  );

  testWidgets('S-34003 a tap on an available row still appends and follows', (
    tester,
  ) async {
    final (_, engine, captured) = await _openScreen(tester, keep: false);

    await tester.tap(find.text('Squat'));
    await _afterPop(tester);

    final exercises = engine.session!.exercises;
    expect(exercises.length, 3);
    expect(exercises.last['exerciseId'], 'ex-squat');
    expect(engine.session!.currentExerciseIndex, 2);
    expect(captured, hasLength(1));
  });

  testWidgets(
    'S-34018 the Add list offers the whole list and appends at the end',
    (tester) async {
      final (_, engine, _) = await _openScreen(tester, keep: true);

      expect(find.text('Bench'), findsOneWidget);
      expect(find.text('Row'), findsOneWidget);
      expect(find.text('Squat'), findsOneWidget);
      for (final name in ['Bench', 'Row', 'Squat']) {
        expect(
          find.ancestor(
            of: find.text(name),
            matching: find.byType(FilledButton),
          ),
          findsNothing,
          reason: 'the Add list has no jump rows',
        );
        expect(
          find.ancestor(
            of: find.text(name),
            matching: find.byType(OutlinedButton),
          ),
          findsOneWidget,
        );
      }

      await tester.tap(find.text('Bench'));
      await _afterPop(tester);

      final exercises = engine.session!.exercises;
      expect(exercises.length, 3);
      expect(exercises.last['exerciseId'], 'ex-bench');
      expect(
        engine.session!.currentExerciseIndex,
        0,
        reason: 'the position did not move',
      );
    },
  );

  for (final side in const [400.0, 192.0]) {
    testWidgets(
      'S-34003 ${side.round()}dp a ladder holding the whole list still shows '
      'its own rows, not the empty-list sentence',
      (tester) async {
        final store = InMemoryWatchSessionStore();
        final engine = WatchSessionEngine(store, onEmit: (_) async {});
        final paths = _Paths(engine: engine, store: store);
        await engine.createSession(
          modality: 'resistance_lifting',
          exercises: <Map<String, Object?>>[
            _slot('sx-bench', 'ex-bench', 'Bench'),
            _slot('sx-row', 'ex-row', 'Row'),
            _slot('sx-squat', 'ex-squat', 'Squat'),
          ],
        );
        tester.view.physicalSize = Size(side, side == 400 ? 1200 : side);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(home: WatchExercisePickerScreen(paths: paths)),
        );
        await tester.pump();

        expect(paths.availablePickerExercises, isEmpty);
        expect(find.text('Bench'), findsOneWidget);
        expect(find.text('Row'), findsOneWidget);
        expect(find.text('Squat'), findsOneWidget);
        expect(
          find.text('No exercises yet. Search on the phone and send one over.'),
          findsNothing,
        );
      },
    );
  }

  testWidgets(
    'S-34003 two taps on the workout\'s own row inside one frame move once',
    (tester) async {
      final (paths, engine, captured) = await _openScreen(tester, keep: false);

      final row = find.text('Row');
      await tester.tap(row);
      await tester.tap(row, warnIfMissed: false);
      await _afterPop(tester);

      expect(
        paths.selects,
        1,
        reason: 'the second tap is refused by the guard',
      );
      expect(captured, hasLength(1), reason: 'one hand-back, not two');
      expect(engine.session!.currentExerciseIndex, 1);
    },
  );
}
