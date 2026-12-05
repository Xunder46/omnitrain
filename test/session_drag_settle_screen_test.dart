// Plan 345 P3 — the drag settle screen tests (S-34502..S-34505 of
// docs/plans/2026-11-29-345-drag-polish-plan/
// 2026-11-29-345-drag-polish-plan.md):
//
//   S-34502 holding a card mid-drag (loose session row, row inside a block,
//           routine editor card) shows no elevated Material above it — the
//           shared `omniReorderProxyDecorator` is passed to every list
//   S-34503 a slow effort write: the dropped order shows at once and stays
//           when the write completes (loose)
//   S-34504 the same inside a block
//   S-34505 a failed effort write: the dropped order shows, then the true
//           (old) order comes back when the override is cleared (loose and
//           inside a block)
//
// Harness copied from test/session_drag_reorder_screen_test.dart (plan 343)
// and test/session_routine_card_width_test.dart (plan 342). Mock repository
// only (no Hive, no real Future.delayed — FakeAsync). Plain pump frames
// everywhere: the live session screen holds a 1 s periodic ticker, so
// `pumpAndSettle` would chase it forever. The order on screen is read as the
// vertical order of the exercise names, never through state.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/routine/routine_setup_screen.dart';
import 'package:omnitrain/features/session/workout_session_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/exercise/omni_exercise_row.dart';

import 'helpers/fake_preferences_service.dart';
import 'helpers/fake_timer_alert_service.dart';

const Size _surface = Size(390, 844);

typedef _Effort = ({String id, String name});

typedef _Deps = ({
  WorkoutState workoutState,
  RoutineState routineState,
  SettingsState settingsState,
  MockWorkoutRepository repo,
  List<_Effort> efforts,
  String? blockId,
  List<String> blockIds,
});

/// A repo whose effort writes wait until the test opens the gate
/// (S-34503/04). The gate is set after the session is built and before the
/// drag, so the setup writes are not held.
class _SlowRepo extends MockWorkoutRepository {
  Completer<void>? gate;

  /// Holds the n-th `updateEffort` call (1-based, counted from [calls] = 0)
  /// until its completer completes (S-34507).
  final Map<int, Completer<void>> holdAtCall = {};
  int calls = 0;

  @override
  Future<void> updateEffort(SegmentEffort effort) async {
    calls++;
    await holdAtCall[calls]?.future;
    await gate?.future;
    await super.updateEffort(effort);
  }
}

/// A repo whose effort writes fail (S-34505).
class _FailingRepo extends MockWorkoutRepository {
  bool failing = false;

  @override
  Future<void> updateEffort(SegmentEffort effort) async {
    if (failing) throw StateError('write failed');
    await super.updateEffort(effort);
  }
}

Future<MockWorkoutRepository> _freshRepo([MockWorkoutRepository? repo]) async {
  final r = repo ?? MockWorkoutRepository();
  await r.initialize();
  // Same suppression the plan 343 harness applies: first-run coach marks
  // would sit over the list's controls.
  await r.setPreferenceBool('hint_seen_exercise_info', true);
  await r.setPreferenceBool('hint_seen_exercise_notes', true);
  return r;
}

/// [count] distinct set+load+reps exercises of the seed catalog.
Future<List<Exercise>> _pickExercises(
  MockWorkoutRepository repo,
  int count,
) async {
  final seen = <String>{};
  final picked = <Exercise>[];
  for (final exercise in await repo.getExercises()) {
    if (!(exercise.capabilities.contains('sets') &&
        exercise.capabilities.contains('load') &&
        exercise.capabilities.contains('reps'))) {
      continue;
    }
    if (!seen.add(exercise.name)) continue;
    picked.add(exercise);
    if (picked.length == count) break;
  }
  expect(
    picked.length,
    count,
    reason: 'the seed catalog must hold $count distinct set exercises',
  );
  return picked;
}

Future<_Deps> _baseDeps(MockWorkoutRepository repo) async {
  final settingsState = SettingsState(repo, FakePreferencesService());
  await settingsState.initialize();
  return (
    workoutState: WorkoutState(repo),
    routineState: RoutineState(repo),
    settingsState: settingsState,
    repo: repo,
    efforts: const <_Effort>[],
    blockId: null,
    blockIds: const <String>[],
  );
}

/// A live resistance session with [count] loose set exercises A, B, C...
Future<_Deps> _looseSession({
  int count = 3,
  MockWorkoutRepository? repo,
}) async {
  final r = await _freshRepo(repo);
  final d = await _baseDeps(r);
  await d.workoutState.createNewSession(modality: 'resistance_lifting');
  final efforts = <_Effort>[
    for (final exercise in await _pickExercises(r, count))
      (
        id: await d.workoutState.addExerciseToSession(exercise),
        name: exercise.name,
      ),
  ];
  return (
    workoutState: d.workoutState,
    routineState: d.routineState,
    settingsState: d.settingsState,
    repo: r,
    efforts: efforts,
    blockId: null,
    blockIds: const <String>[],
  );
}

/// [loose A, Block(P, Q, ...), loose B] (the plan 343 recipe): A and the
/// block's [blockSize] exercises are added, the block takes the place after
/// the standalone exercises, its exercises are assigned to it, then B lands
/// behind the block.
Future<_Deps> _blockBetweenSession({
  int blockSize = 2,
  MockWorkoutRepository? repo,
}) async {
  final r = await _freshRepo(repo);
  final d = await _baseDeps(r);
  await d.workoutState.createNewSession(modality: 'resistance_lifting');
  final exercises = await _pickExercises(r, blockSize + 2);
  final a = await d.workoutState.addExerciseToSession(exercises[0]);
  final ids = <String>[
    for (var i = 0; i < blockSize; i++)
      await d.workoutState.addExerciseToSession(exercises[i + 1]),
  ];
  final blockId = await d.workoutState.addSessionBlock(name: 'Main Block');
  final inBlock = <_Effort>[];
  for (var i = 0; i < blockSize; i++) {
    await d.workoutState.assignEffortToBlock(ids[i], blockId);
    inBlock.add((id: ids[i], name: exercises[i + 1].name));
  }
  final b = await d.workoutState.addExerciseToSession(exercises[blockSize + 1]);
  final efforts = [
    (id: a, name: exercises[0].name),
    ...inBlock,
    (id: b, name: exercises[blockSize + 1].name),
  ];
  return (
    workoutState: d.workoutState,
    routineState: d.routineState,
    settingsState: d.settingsState,
    repo: r,
    efforts: efforts,
    blockId: blockId,
    blockIds: const <String>[],
  );
}

int _pumpCounter = 0;

Future<void> _pumpSessionList(WidgetTester tester, _Deps d) async {
  await tester.binding.setSurfaceSize(_surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  // A unique root key per fixture: pumpWidget updates (not unmounts) a root
  // whose runtimeType and key match, so a second fixture in the same test
  // would otherwise reuse the first screen's element.
  _pumpCounter++;
  await tester.pumpWidget(
    KeyedSubtree(
      key: ValueKey('p345-$_pumpCounter'),
      child: MaterialApp(
        home: WorkoutSessionScreen(
          workoutState: d.workoutState,
          routineState: d.routineState,
          sessionSummaryService: SessionSummaryService(d.repo),
          timerAlertService: FakeTimerAlertService(),
          settingsState: d.settingsState,
        ),
      ),
    ),
  );
  for (var i = 0; i < 12; i++) {
    await tester.pump();
    if (find.text(d.efforts.first.name).evaluate().isNotEmpty) return;
  }
  fail('the session list did not render');
}

// ── Routine editor harness (copied from
//    test/session_routine_card_width_test.dart, bounded pumps instead of
//    pumpAndSettle and two exercises so a card can be held) ────────────────

typedef _RoutineFixture = ({
  RoutineState routineState,
  WorkoutState workoutState,
  List<String> exerciseNames,
});

/// A routine whose one block holds two set exercises, so a card can be held
/// and dropped behind its neighbour.
Future<_RoutineFixture> _routineFixture() async {
  final repo = await _freshRepo();
  final workoutState = WorkoutState(repo);
  final routineState = RoutineState(repo);
  routineState.setAutosaveEnabled(false);
  await routineState.createNewRoutine('Drag Hold Routine');
  final names = <String>[];
  for (final exercise in await _pickExercises(repo, 2)) {
    await routineState.addExerciseToRoutine(exercise, 'set');
    names.add(exercise.name);
  }
  return (
    routineState: routineState,
    workoutState: workoutState,
    exerciseNames: names,
  );
}

Future<void> _pumpRoutineEditor(WidgetTester tester, _RoutineFixture f) async {
  await tester.binding.setSurfaceSize(_surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  // Pre-existing, out of this test's scope: the editor's Focus Modality
  // dropdown overflows its row at a 390 px surface. Layout still completes,
  // so the overflow reports are drained while pumping.
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exception.toString().contains('RenderFlex overflowed')) return;
    previous?.call(details);
  };
  try {
    await f.routineState.saveRoutine();
    final templateId = f.routineState.currentTemplate!.id;
    _pumpCounter++;
    await tester.pumpWidget(
      KeyedSubtree(
        key: ValueKey('p345-$_pumpCounter'),
        child: MaterialApp(
          home: RoutineSetupScreen(
            routineState: f.routineState,
            workoutState: f.workoutState,
            templateId: templateId,
          ),
        ),
      ),
    );
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.text(f.exerciseNames.first).evaluate().isNotEmpty) return;
    }
    fail('the routine editor did not render');
  } finally {
    FlutterError.onError = previous;
  }
}

// ── Measurements and drag helpers (copied from the plan 343 harness) ────────

/// Bounded pump frames at a real step: animations progress, the Mock store's
/// futures resolve between frames, and the 1 s ticker cannot trap the loop.
Future<void> _pumpFrames(
  WidgetTester tester, {
  int times = 12,
  Duration step = const Duration(milliseconds: 100),
}) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(step);
  }
}

Rect _rowRect(WidgetTester tester, String name) => tester.getRect(
  find
      .ancestor(of: find.text(name), matching: find.byType(OmniExerciseRow))
      .first,
);

/// The names in the vertical order the screen shows them.
List<String> _screenOrder(WidgetTester tester, List<String> names) {
  final placed = [for (final name in names) (name: name, y: _top(tester, name))]
    ..sort((a, b) => a.y.compareTo(b.y));
  return [for (final placed in placed) placed.name];
}

double _top(WidgetTester tester, String name) =>
    tester.getTopLeft(find.text(name)).dy;

/// The drag that moves a row down past its neighbour: the dragged row's
/// centre must cross the neighbour's centre.
double _oneDown(Rect dragged, Rect neighbour, {double slack = 6}) =>
    neighbour.center.dy - dragged.center.dy + slack;

/// Picks the held drag up and moves it [by] without releasing; the caller
/// inspects the screen while it is held and then closes the gesture.
Future<TestGesture> _holdDrag(
  WidgetTester tester,
  Finder handle,
  Offset by,
) async {
  final gesture = await tester.startGesture(tester.getCenter(handle));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveBy(Offset(0, by.dy / 2));
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveBy(Offset(0, by.dy / 2));
  await tester.pump(const Duration(milliseconds: 100));
  // The same settle frames `_dragHandle` takes before `up()`: the drag proxy
  // catches up with the pointer, so the release maps deterministically.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return gesture;
}

/// A drop calls `moveExerciseTo`, which awaits the Mock store; plain frames
/// let the move, the reload and the reorder animation finish. The settle
/// frames before `up()` let the drag proxy catch up with the pointer, so the
/// release maps the final pointer position deterministically.
Future<void> _dragHandle(WidgetTester tester, Finder handle, Offset by) async {
  final gesture = await _holdDrag(tester, handle, by);
  await gesture.up();
  await _pumpFrames(tester);
}

/// Drags [from]'s handle down past [below] in one gesture (the plan 343
/// recipe: the pointer must sit well past the last neighbour's slot, because
/// the rows shift mid-drag).
Future<void> _dragLooseDown(
  WidgetTester tester, {
  required _Effort from,
  required List<_Effort> below,
}) async {
  final lastRect = _rowRect(tester, below.last.name);
  final dragBy =
      (lastRect.bottom + 114) - _rowRect(tester, from.name).center.dy;
  await _dragHandle(tester, _dragOf(from.id), Offset(0, dragBy));
}

Finder _dragOf(String effortId) =>
    find.byKey(Key('exercise_tile_drag_$effortId'));

/// The routine editor's handle: the `Icons.drag_indicator` inside the held
/// row's `ReorderableDragStartListener`.
Finder _routineHandleOf(String name) => find.descendant(
  of: find
      .ancestor(of: find.text(name), matching: find.byType(OmniExerciseRow))
      .first,
  matching: find.byType(ReorderableDragStartListener),
);

/// S-34502's assertion: every `Material` above the held card sits flat. The
/// default proxy wraps the lifted row in a `Material` with elevation — the
/// full-width band the plan removes — so this fails while that proxy is used.
void _expectHeldCardSitsFlat(WidgetTester tester, String heldName) {
  final materials = tester.widgetList<Material>(
    find.ancestor(of: find.text(heldName), matching: find.byType(Material)),
  );
  expect(
    materials,
    isNotEmpty,
    reason: 'the held "$heldName" must sit under at least one Material',
  );
  for (final material in materials) {
    expect(
      material.elevation,
      0,
      reason: 'a Material above the held "$heldName" is elevated',
    );
  }
}

/// The store rows' order keys: the order a failed move must leave untouched.
List<List<Object?>> _storeRows(_Deps d) => [
  for (final row in d.workoutState.getExercisesWithEntries())
    [
      row['id'],
      row['topLevelOrderIndex'],
      row['executionOrder'],
      row['blockId'],
      row['blockOrderIndex'],
    ],
];

void main() {
  testWidgets('S-34502a holding a loose session card mid-drag shows no '
      'elevated Material above it', (tester) async {
    final d = await _looseSession();
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await _pumpSessionList(tester, d);

    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [a.name, b.name, c.name],
      reason: 'fixture: the three loose exercises in the order added',
    );

    final lastRect = _rowRect(tester, c.name);
    final dragBy = (lastRect.bottom + 114) - _rowRect(tester, a.name).center.dy;
    final gesture = await _holdDrag(tester, _dragOf(a.id), Offset(0, dragBy));
    _expectHeldCardSitsFlat(tester, a.name);

    await gesture.up();
    await _pumpFrames(tester);
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, c.name, a.name],
      reason: 'the held drag still drops A two places down',
    );
  });

  testWidgets('S-34502b holding a card inside a block mid-drag shows no '
      'elevated Material above it', (tester) async {
    final d = await _blockBetweenSession();
    final (a, p, q, b) = (
      d.efforts[0],
      d.efforts[1],
      d.efforts[2],
      d.efforts[3],
    );
    await _pumpSessionList(tester, d);

    expect(
      _screenOrder(tester, [a.name, p.name, q.name, b.name]),
      [a.name, p.name, q.name, b.name],
      reason: 'fixture: A, the block (P, Q), then B',
    );

    final dragBy = _oneDown(_rowRect(tester, p.name), _rowRect(tester, q.name));
    final gesture = await _holdDrag(tester, _dragOf(p.id), Offset(0, dragBy));
    _expectHeldCardSitsFlat(tester, p.name);

    await gesture.up();
    await _pumpFrames(tester);
    expect(
      _screenOrder(tester, [a.name, p.name, q.name, b.name]),
      [a.name, q.name, p.name, b.name],
      reason: 'the held drag still drops P below Q inside the block',
    );
  });

  testWidgets('S-34502c holding a routine editor card mid-drag shows no '
      'elevated Material above it', (tester) async {
    final f = await _routineFixture();
    final (first, second) = (f.exerciseNames[0], f.exerciseNames[1]);
    await _pumpRoutineEditor(tester, f);

    expect(
      _screenOrder(tester, [first, second]),
      [first, second],
      reason: 'fixture: the two exercises in the order added',
    );

    final dragBy = _oneDown(_rowRect(tester, first), _rowRect(tester, second));
    final gesture = await _holdDrag(
      tester,
      _routineHandleOf(first),
      Offset(0, dragBy),
    );
    _expectHeldCardSitsFlat(tester, first);

    await gesture.up();
    await _pumpFrames(tester);
    expect(
      _screenOrder(tester, [first, second]),
      [second, first],
      reason: 'the held drag still drops the first card below the second',
    );
  });

  testWidgets('S-34503 a slow effort write: the dropped loose order shows '
      'while the write is pending and stays after it completes', (
    tester,
  ) async {
    final repo = _SlowRepo();
    final d = await _looseSession(repo: repo);
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await _pumpSessionList(tester, d);

    // The gate is set after the session is built and before the drag, so
    // the setup writes were not held.
    repo.gate = Completer<void>();
    await _dragLooseDown(tester, from: a, below: [b, c]);

    await tester.pump();
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, c.name, a.name],
      reason: 'the dropped order shows while the write is pending',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, c.name, a.name],
      reason: 'the dropped order holds while the write is still pending',
    );

    repo.gate!.complete();
    await _pumpFrames(tester);
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, c.name, a.name],
      reason: 'the dropped order stays after the write completed',
    );
  });

  testWidgets('S-34504 a slow effort write: the dropped in-block order shows '
      'while the write is pending and stays after it completes', (
    tester,
  ) async {
    final repo = _SlowRepo();
    final d = await _blockBetweenSession(repo: repo);
    final (a, p, q, b) = (
      d.efforts[0],
      d.efforts[1],
      d.efforts[2],
      d.efforts[3],
    );
    await _pumpSessionList(tester, d);

    repo.gate = Completer<void>();
    final dragBy = _oneDown(_rowRect(tester, p.name), _rowRect(tester, q.name));
    await _dragHandle(tester, _dragOf(p.id), Offset(0, dragBy));

    await tester.pump();
    expect(
      _screenOrder(tester, [a.name, p.name, q.name, b.name]),
      [a.name, q.name, p.name, b.name],
      reason: 'the dropped order shows while the write is pending',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      _screenOrder(tester, [a.name, p.name, q.name, b.name]),
      [a.name, q.name, p.name, b.name],
      reason: 'the dropped order holds while the write is still pending',
    );

    repo.gate!.complete();
    await _pumpFrames(tester);
    expect(
      _screenOrder(tester, [a.name, p.name, q.name, b.name]),
      [a.name, q.name, p.name, b.name],
      reason: 'the dropped order stays after the write completed',
    );
  });

  testWidgets('S-34505a a failed effort write: the true order comes back '
      'when the override is cleared', (tester) async {
    final repo = _FailingRepo();
    final d = await _looseSession(repo: repo);
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await _pumpSessionList(tester, d);
    final storeBefore = _storeRows(d);

    repo.failing = true;
    await _dragLooseDown(tester, from: a, below: [b, c]);
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [a.name, b.name, c.name],
      reason: 'the failed move is cleared and the true order is drawn',
    );
    expect(
      _storeRows(d),
      storeBefore,
      reason: 'the failed write changed nothing in the store',
    );

    await _pumpFrames(tester, times: 3);
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [a.name, b.name, c.name],
      reason: 'the true order stays drawn',
    );
    expect(
      _storeRows(d),
      storeBefore,
      reason: 'the failed write still changed nothing in the store',
    );
  });

  testWidgets('S-34505b a failed effort write: the true order comes back '
      'when the override is cleared', (tester) async {
    final repo = _FailingRepo();
    final d = await _blockBetweenSession(repo: repo);
    final (a, p, q, b) = (
      d.efforts[0],
      d.efforts[1],
      d.efforts[2],
      d.efforts[3],
    );
    await _pumpSessionList(tester, d);
    final storeBefore = _storeRows(d);

    repo.failing = true;
    final dragBy = _oneDown(_rowRect(tester, p.name), _rowRect(tester, q.name));
    await _dragHandle(tester, _dragOf(p.id), Offset(0, dragBy));
    expect(
      _screenOrder(tester, [a.name, p.name, q.name, b.name]),
      [a.name, p.name, q.name, b.name],
      reason: 'the failed move is cleared and the true order is drawn',
    );
    expect(
      _storeRows(d),
      storeBefore,
      reason: 'the failed write changed nothing in the store',
    );

    await _pumpFrames(tester, times: 3);
    expect(
      _screenOrder(tester, [a.name, p.name, q.name, b.name]),
      [a.name, p.name, q.name, b.name],
      reason: 'the true order stays drawn',
    );
    expect(
      _storeRows(d),
      storeBefore,
      reason: 'the failed write still changed nothing in the store',
    );
  });

  testWidgets('S-34506 a pending drop whose rows are replaced by the same '
      'number of different ids neither throws nor misdraws', (tester) async {
    final repo = _SlowRepo();
    final d = await _looseSession(repo: repo);
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    // A fourth catalog exercise, never added to the session: the same
    // deterministic pick the fixture used for A, B, C, one past them.
    final fourth = (await _pickExercises(repo, 4))[3];
    await _pumpSessionList(tester, d);

    repo.gate = Completer<void>();
    await _dragLooseDown(tester, from: a, below: [b, c]);
    await tester.pump();
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, c.name, a.name],
      reason: 'the dropped order shows while the write is pending',
    );

    // While the drop write is still pending, the drawn rows are replaced by
    // the same number of rows with different ids — through the screen's own
    // flows, the only ones that reload the drawn rows while a drop is
    // pending: C is removed by its tile menu, then a fourth exercise is
    // added through the picker. The stale drop order no longer names every
    // row and must fall back to the rows that exist.
    await tester.tap(find.byKey(Key('exercise_tile_menu_${c.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(Key('exercise_tile_remove_${c.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('exercise-tile-remove-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(c.name), findsNothing, reason: 'C was removed');

    await tester.tap(find.byKey(const Key('add-exercise')));
    await tester.pump();
    await _pumpFrames(tester, times: 6);
    expect(find.text('Select Exercise'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, fourth.name);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 100));
    // The search field's own EditableText carries the same string; tap the
    // picker tile's Text, not the field.
    await tester.tap(
      find
          .descendant(
            of: find.byType(ListTile),
            matching: find.text(fourth.name),
          )
          .first,
    );
    // The add lands on the new exercise's detail view; back to the list.
    await tester.pump();
    await _pumpFrames(tester, times: 6);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.arrow_back));
    await tester.pump();
    await _pumpFrames(tester);

    expect(
      tester.takeException(),
      isNull,
      reason: 'a stale drop order must not throw while it is drawn',
    );
    expect(find.text(c.name), findsNothing, reason: 'C was removed');
    expect(find.text(a.name), findsOneWidget);
    expect(find.text(b.name), findsOneWidget);
    expect(find.text(fourth.name), findsOneWidget);

    repo.gate!.complete();
    await _pumpFrames(tester);

    expect(
      tester.takeException(),
      isNull,
      reason: 'no exception after the pending write completes either',
    );
    expect(find.text(c.name), findsNothing, reason: 'C stays removed');
    expect(find.text(a.name), findsOneWidget);
    expect(find.text(b.name), findsOneWidget);
    expect(find.text(fourth.name), findsOneWidget);
  });

  testWidgets('S-34507 two overlapping drops: the second is applied to the '
      'order the first leaves, and its order stays drawn until it ends', (
    tester,
  ) async {
    final repo = _SlowRepo();
    final d = await _looseSession(repo: repo);
    final (a, b, c) = (d.efforts[0], d.efforts[1], d.efforts[2]);
    await _pumpSessionList(tester, d);

    // The first move (A to the end) renumbers all three loose rows (B 1→0,
    // C 2→1, A 0→2), so it makes three `updateEffort` writes; the second
    // move (C one place down, after the first leaves B, C, A) leaves B's
    // index unchanged and rewrites only A and C, so its first write is call
    // 4. Each move's first write is held on its own completer; the old
    // `gate` stays null so the per-call holds are the only holds.
    final first = Completer<void>();
    final second = Completer<void>();
    repo.calls = 0;
    repo.holdAtCall[1] = first;
    repo.holdAtCall[4] = second;

    await _dragLooseDown(tester, from: a, below: [b, c]);
    await tester.pump();
    expect(
      repo.calls,
      1,
      reason: 'only the first move\'s first write has started and is held',
    );
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, c.name, a.name],
      reason: 'the first drop shows its order while its first write is held',
    );

    // The second drop, while the first move is still parked on its held
    // write. C sits second-to-last in the drawn order, so one place down is
    // the last slot — the proven large-offset bottom drop (`_dragLooseDown`);
    // a neighbour-centre + 6 px drag stops one slot short of past the last
    // row and lands as a no-op drop.
    await _dragLooseDown(tester, from: c, below: [a]);
    await tester.pump();
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, a.name, c.name],
      reason: 'the second drop draws its own order over the first drop\'s',
    );

    // Only the first move's first write was held: completing it lets the
    // first move's second and third writes (calls 2 and 3) pass, so the
    // first move ends and reloads; the queued second move then starts and
    // its first write (call 4) waits on `second`.
    first.complete();
    await _pumpFrames(tester);
    expect(
      repo.calls,
      4,
      reason:
          'the first move made three writes and the second move\'s '
          'first write is held',
    );
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, a.name, c.name],
      reason:
          'the first move ends but must not clear the second drop\'s '
          'order; the second write waits on the second completer',
    );

    second.complete();
    await _pumpFrames(tester);
    expect(
      _screenOrder(tester, [a.name, b.name, c.name]),
      [b.name, a.name, c.name],
      reason: 'the second move applied B, A, C to the state the first left',
    );
    expect(
      [
        for (final row in d.workoutState.getExercisesWithEntries())
          row['id'] as String,
      ],
      [b.id, a.id, c.id],
      reason:
          'the store rows (topLevelOrderIndex/executionOrder order) '
          'hold B, A, C',
    );
  });
}
